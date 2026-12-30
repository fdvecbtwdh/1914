extends Node

## 更新检查 autoload `UpdateChecker`（不要 class_name；autoload 名即 UpdateChecker）
## 数据源：GitHub Releases（仓库 public，不需要 token）
##   API:  https://api.github.com/repos/fdvecbtwdh/1914/releases/latest
##   兜底: GET https://github.com/fdvecbtwdh/1914/releases/latest → 302 Location: .../releases/tag/vX.Y.Z
##         （只有 tag，没有更新说明；API 被限流 / 失败时用）
##
## 行为：启动后延迟约 1s 自动查一次（6 小时内最多查一次、headless 不自动查）；
##   --no-update-check 关闭自动检查，--update-check 启动时强制查一次，--update-url=<url> 换 API 地址。
## 结果通过信号交给 UI（主菜单横幅 / 设置「关于」页 / 调试菜单 `update` 命令）。

signal check_started()
signal update_available(info: Dictionary)          ## 有比当前版本新的 release
signal up_to_date(current: String, latest: String) ## 已是最新（或无法判断谁新）
signal check_failed(message: String)
signal version_skipped(version: String)            ## 用户点了「不再提示此版本」

const REPO := "fdvecbtwdh/1914"
const API_URL := "https://api.github.com/repos/fdvecbtwdh/1914/releases/latest"
const LATEST_PAGE_URL := "https://github.com/fdvecbtwdh/1914/releases/latest"
const RELEASES_PAGE_URL := "https://github.com/fdvecbtwdh/1914/releases"
const CHECK_INTERVAL_SEC := 6 * 3600
const STARTUP_DELAY_SEC := 1.0
const HTTP_TIMEOUT_SEC := 8.0

const CFG_SECTION := "update"
const CFG_LAST_CHECK := "last_check_unix"
const CFG_SKIPPED := "skipped_version"

var _http: HTTPRequest = null
var _phase := "idle"          # idle / api / fallback
var _checking := false
var _info: Dictionary = {}    # 最近一次拿到的 release（规范化后，见 parse_release_json）
var _has_update := false
var _api_url := API_URL


func _ready() -> void:
	_http = HTTPRequest.new()
	_http.name = "UpdateHttp"
	_http.timeout = HTTP_TIMEOUT_SEC
	add_child(_http)
	_http.request_completed.connect(_on_request_completed)
	_api_url = _api_url_from_args()
	if _has_arg("--no-update-check"):
		return
	# headless（CI / 测试）不自动联网；显式 --update-check 时仍然查
	if DisplayServer.get_name() == "headless" and not _has_arg("--update-check"):
		return
	call_deferred("_auto_check_deferred")


func _auto_check_deferred() -> void:
	await get_tree().create_timer(STARTUP_DELAY_SEC).timeout
	if _has_arg("--update-check"):
		check_now(true)
		return
	var last := last_check_unix()
	var now := int(Time.get_unix_time_from_system())
	if last > 0 and now >= last and now - last < CHECK_INTERVAL_SEC:
		return  # 间隔内不重复自动检查
	check_now(false)


# ═══════════════ 公开 API ═══════════════

func current_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", "0.0.0"))


func is_checking() -> bool:
	return _checking


func is_update_available() -> bool:
	return _has_update


## 最近一次拿到的 release 信息（还没查过是空字典）
func get_last_info() -> Dictionary:
	return _info


## 开始检查。force = true 时是手动触发（忽略 6 小时间隔；调用方自己决定要不要理 skipped）。
## 返回 false 表示已经在检查中，不会重复发请求。
func check_now(force := true) -> bool:
	if _checking:
		return false
	if _http == null:
		return false
	_checking = true
	_phase = "api"
	check_started.emit()
	var headers := PackedStringArray([
		"Accept: application/vnd.github+json",
		"User-Agent: 1914-game/" + current_version(),
	])
	_http.max_redirects = 8
	var err := _http.request(_api_url, headers)
	if err != OK:
		_start_fallback("HTTP 请求创建失败（错误码 %d）" % err)
	return true


func skipped_version() -> String:
	return str(_read_cfg().get_value(CFG_SECTION, CFG_SKIPPED, ""))


## 「不再提示此版本」：记下版本号，主菜单横幅不再为它弹出（设置里手动检查仍能看到）
func skip_version(version: String) -> void:
	var v := str(version).strip_edges()
	if v == "":
		return
	if not _cfg_writable():
		printerr("[UpdateChecker] cannot parse %s — skipped version not saved" % _cfg_path())
		return
	var cfg := _read_cfg()
	cfg.set_value(CFG_SECTION, CFG_SKIPPED, v)
	var err := cfg.save(_cfg_path())
	if err != OK:
		printerr("[UpdateChecker] failed to save skipped version (%d): %s" % [err, _cfg_path()])
	version_skipped.emit(v)


func last_check_unix() -> int:
	return int(_read_cfg().get_value(CFG_SECTION, CFG_LAST_CHECK, 0))


## 当前平台对应的安装包下载地址（Windows → *Windows*.zip，Android → *Android*.apk）；没有返回 ""
static func asset_url_for_platform(info: Dictionary, os_name: String = "") -> String:
	var osn := os_name if os_name != "" else OS.get_name()
	var want := ""
	var ext := ""
	if osn == "Windows":
		want = "windows"
		ext = ".zip"
	elif osn == "Android":
		want = "android"
		ext = ".apk"
	else:
		return ""
	var raw_assets = info.get("assets", [])
	if not (raw_assets is Array):
		return ""
	for a in (raw_assets as Array):
		if not (a is Dictionary):
			continue
		var ad: Dictionary = a
		var nm := _s(ad.get("name")).to_lower()
		if nm.contains(want) and nm.ends_with(ext):
			return _s(ad.get("url"))
	return ""


# ═══════════════ 版本比较（纯函数，可单测） ═══════════════

## "v1.2.3" / "1.2" / "v1.2.3-beta.1" → [1, 2, 3]（只取主数字段）；无法解析返回 []
static func parse_version(s: String) -> Array:
	var t := str(s).strip_edges()
	while t.begins_with("v") or t.begins_with("V"):
		t = t.substr(1)
	# 去掉预发布 / build 后缀：1.2.3-beta.1+abc → 1.2.3
	var cut := t
	for sep in ["-", "+"]:
		var i := cut.find(sep)
		if i >= 0:
			cut = cut.substr(0, i)
	var out: Array = []
	if cut == "":
		return out
	for part in cut.split("."):
		var p := str(part).strip_edges()
		if p == "":
			continue
		if not p.is_valid_int():
			return []
		out.append(p.to_int())
	return out


## 只把 -alpha / -beta / -rc / -dev / -pre / -nightly 这类后缀当预发布；
## 其它 `-` 后缀（如 0.2.0-hotfix1）不参与「正式版 > 预发布版」判定，否则会把它误判成比 0.2.0 更旧。
static func _is_prerelease(s: String) -> bool:
	var t := str(s).strip_edges()
	if t.find("-") < 0:
		return false
	var low := t.to_lower()
	var suffix := low.substr(low.find("-") + 1)
	for pre in ["alpha", "beta", "rc", "dev", "pre", "nightly"]:
		if suffix.begins_with(pre):
			return true
	return false


## a > b → 1，a == b → 0，a < b → -1；任一方无法解析返回 0
static func compare_versions(a: String, b: String) -> int:
	var pa := parse_version(a)
	var pb := parse_version(b)
	if pa.is_empty() or pb.is_empty():
		return 0
	var n: int = maxi(pa.size(), pb.size())
	for i in range(n):
		var va: int = int(pa[i]) if i < pa.size() else 0
		var vb: int = int(pb[i]) if i < pb.size() else 0
		if va != vb:
			return 1 if va > vb else -1
	# 数字相同：正式版 > 预发布版（1.0.0 > 1.0.0-beta）
	var pre_a := _is_prerelease(a)
	var pre_b := _is_prerelease(b)
	if pre_a != pre_b:
		return -1 if pre_a else 1
	return 0


static func is_newer(latest: String, current: String) -> bool:
	return compare_versions(latest, current) > 0


## "v0.2.0" → "0.2.0"
static func normalize_version(tag: String) -> String:
	var t := str(tag).strip_edges()
	while t.begins_with("v") or t.begins_with("V"):
		t = t.substr(1)
	return t


## 解析 GitHub releases/latest 的 JSON 响应 → 规范化字典；解析失败/缺 tag 返回 {}
static func parse_release_json(text: String) -> Dictionary:
	# 用 JSON 实例而不是 JSON.parse_string：解析失败时不会往引擎日志里刷 ERROR
	var j := JSON.new()
	if j.parse(text) != OK:
		return {}
	var parsed = j.data
	if parsed == null or not (parsed is Dictionary):
		return {}
	var d: Dictionary = parsed
	var tag := _s(d.get("tag_name"))
	if tag == "":
		# GitHub API 的 draft release 可能没有 tag_name；没有 tag 就没法比版本
		return {}
	var assets: Array = []
	var raw_assets = d.get("assets", [])
	if raw_assets is Array:
		for a in raw_assets:
			if a is Dictionary:
				var ad: Dictionary = a
				assets.append({
					"name": _s(ad.get("name")),
					"url": _s(ad.get("browser_download_url")),
					"size": int(ad.get("size", 0)) if ad.get("size") is int or ad.get("size") is float else 0,
				})
	var name_s := _s(d.get("name"))
	return {
		"version": normalize_version(tag),
		"tag": tag,
		"name": name_s if name_s != "" else tag,
		"body": _s(d.get("body")),
		"html_url": _s(d.get("html_url")),
		"published_at": _s(d.get("published_at")),
		"prerelease": bool(d.get("prerelease", false)) if d.get("prerelease") is bool else false,
		"assets": assets,
		"from_fallback": false,
	}


## JSON 里显式 null / 非字符串字段不要变成 "<null>"（str(null) 就是 "<null>"）
static func _s(v: Variant) -> String:
	return str(v) if v is String else ""


# ═══════════════ HTTP 回调 ═══════════════

func _start_fallback(reason: String) -> void:
	if _http == null:
		_finish_failed(reason)
		return
	_phase = "fallback"
	_http.max_redirects = 0   # 不跟随跳转，直接拿 302 的 Location
	var err := _http.request(LATEST_PAGE_URL, PackedStringArray(["User-Agent: 1914-game/" + current_version()]))
	if err != OK:
		_finish_failed(reason)


func _on_request_completed(result: int, response_code: int, headers: PackedStringArray, body: PackedByteArray) -> void:
	if _phase == "api":
		if result == HTTPRequest.RESULT_SUCCESS and response_code == 200:
			var info := parse_release_json(body.get_string_from_utf8())
			if not info.is_empty():
				_finish(info, "api")
				return
			_start_fallback("API 返回内容无法解析")
			return
		_start_fallback("API 请求失败（result=%d, code=%d）" % [result, response_code])
		return
	if _phase == "fallback":
		if response_code in [301, 302, 303, 307, 308]:
			var loc := _header_value(headers, "location")
			var tag := _tag_from_url(loc)
			if tag != "":
				# Location 可能是相对路径（"/owner/repo/releases/tag/v1.2.3"），补成绝对地址，
				# 否则 UpdatePanel 会把本地路径交给 OS.shell_open
				if loc.begins_with("/"):
					loc = "https://github.com" + loc
				elif not (loc.begins_with("http://") or loc.begins_with("https://")):
					loc = RELEASES_PAGE_URL + "/tag/" + tag
				_finish({
					"version": normalize_version(tag),
					"tag": tag,
					"name": tag,
					"body": "",
					"html_url": loc,
					"published_at": "",
					"prerelease": false,
					"assets": [],
					"from_fallback": true,
				}, "fallback")
				return
		_finish_failed("请求失败（result=%d, code=%d）" % [result, response_code])
		return
	# 理论上不会到这里（比如被外部手动调了 request_completed）
	_finish_failed("未知状态（phase=%s）" % _phase)


func _finish(info: Dictionary, source: String) -> void:
	_info = info
	_checking = false
	_phase = "idle"
	var v := str(info.get("version", ""))
	_has_update = is_newer(v, current_version())
	_mark_checked()
	if _has_update:
		print("[UpdateChecker] update available: %s (current %s, source=%s)" % [v, current_version(), source])
		update_available.emit(info)
	else:
		print("[UpdateChecker] up to date (%s, latest %s, source=%s)" % [current_version(), v, source])
		up_to_date.emit(current_version(), v)


func _finish_failed(msg: String) -> void:
	_checking = false
	_phase = "idle"
	print("[UpdateChecker] check failed: %s" % msg)
	check_failed.emit(msg)


# ═══════════════ 内部工具 ═══════════════

func _cfg_path() -> String:
	var s := get_node_or_null("/root/Settings")
	if s != null:
		var p = s.get("config_path")
		if p is String and str(p) != "":
			return str(p)
	return "user://settings.cfg"


func _read_cfg() -> ConfigFile:
	var cfg := ConfigFile.new()
	var p := _cfg_path()
	if FileAccess.file_exists(p):
		if cfg.load(p) != OK:
			# 返回空 ConfigFile 前先记一条；调用方 save 前会检查 cfg 是否真的可写（见 _cfg_writable）
			printerr("[UpdateChecker] cannot parse %s" % p)
	return cfg


func _cfg_writable() -> bool:
	var p := _cfg_path()
	if not FileAccess.file_exists(p):
		return true
	var probe := ConfigFile.new()
	return probe.load(p) == OK


func _mark_checked() -> void:
	if not _cfg_writable():
		return  # 文件损坏时不要用空 ConfigFile 覆盖，否则其它节全丢
	var cfg := _read_cfg()
	cfg.set_value(CFG_SECTION, CFG_LAST_CHECK, int(Time.get_unix_time_from_system()))
	var err := cfg.save(_cfg_path())
	if err != OK:
		printerr("[UpdateChecker] failed to save last_check (%d): %s" % [err, _cfg_path()])


static func _header_value(headers: PackedStringArray, key: String) -> String:
	var k := key.to_lower()
	for h in headers:
		var s := str(h)
		var i := s.find(":")
		if i > 0 and s.substr(0, i).strip_edges().to_lower() == k:
			return s.substr(i + 1).strip_edges()
	return ""


## ".../releases/tag/v0.2.0" → "v0.2.0"；不是 release tag 链接返回 ""
static func _tag_from_url(url: String) -> String:
	var idx := str(url).find("/releases/tag/")
	if idx < 0:
		return ""
	var rest := str(url).substr(idx + "/releases/tag/".length())
	# 去掉 query / fragment
	for sep in ["?", "#"]:
		var j := rest.find(sep)
		if j >= 0:
			rest = rest.substr(0, j)
	if rest.find("/") >= 0:
		rest = rest.substr(0, rest.find("/"))
	return rest.strip_edges()


static func _has_arg(flag: String) -> bool:
	for a in OS.get_cmdline_user_args():
		if str(a) == flag:
			return true
	for a2 in OS.get_cmdline_args():
		if str(a2) == flag:
			return true
	return false


static func _api_url_from_args() -> String:
	for args in [OS.get_cmdline_user_args(), OS.get_cmdline_args()]:
		for a in args:
			var s := str(a)
			if s.begins_with("--update-url="):
				var u := s.substr("--update-url=".length()).strip_edges()
				if u.begins_with("http://") or u.begins_with("https://"):
					return u
	return API_URL

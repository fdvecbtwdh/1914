extends Node

## 更新检查回归 — UpdateChecker 纯函数 / release 解析 / 状态机（注入响应，不联网）/ 更新面板 / 主菜单横幅 / 设置「关于」页
## Run: godot --headless --path . res://tests/test_update_scene.tscn
## 退出码 0 = 全部通过

const TMP_CFG := "user://test_update_tmp.cfg"

var _failures := 0
var _checks := 0


func _ready() -> void:
	await _run_all()
	_cleanup()
	print("\n========== UPDATE TEST SUMMARY ==========")
	print("Checks: %d, Failures: %d" % [_checks, _failures])
	if _failures == 0:
		print("ALL UPDATE TESTS PASSED")
	else:
		printerr("%d UPDATE TEST(S) FAILED" % _failures)
	get_tree().quit(_failures)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("  PASS: " + msg)
	else:
		_failures += 1
		printerr("  FAIL: " + msg)


func _remove_tmp() -> void:
	if FileAccess.file_exists(TMP_CFG):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_CFG))


func _cleanup() -> void:
	# 撤掉测试对 autoload 状态的污染
	var uc = get_node_or_null("/root/UpdateChecker")
	if uc != null:
		if uc._http != null and uc.is_checking():
			uc._http.cancel_request()
		uc._checking = false
		uc._phase = "idle"
		uc._has_update = false
		uc._info = {}
	Settings.config_path = Settings.CONFIG_PATH
	_remove_tmp()


func _run_all() -> void:
	await get_tree().process_frame
	_test_version_helpers()
	_test_parse_release()
	_test_assets()
	_test_url_helpers()
	_test_state_machine()
	_test_skip_version()
	await _test_update_panel()
	await _test_main_menu_banner()
	await _test_settings_about()
	_test_debug_command()


## ── 1. 版本比较 ──

func _test_version_helpers() -> void:
	print("[version helpers]")
	_check(UpdateChecker.parse_version("v0.2.0") == [0, 2, 0], "parse_version v0.2.0 → [0,2,0]")
	_check(UpdateChecker.parse_version("1.2") == [1, 2], "parse_version 1.2 → [1,2]")
	_check(UpdateChecker.parse_version("v1.2.3-beta.1") == [1, 2, 3], "parse_version strips prerelease suffix")
	_check(UpdateChecker.parse_version("1.2.3+abc") == [1, 2, 3], "parse_version strips build suffix")
	_check(UpdateChecker.parse_version("").is_empty(), "parse_version empty → []")
	_check(UpdateChecker.parse_version("not-a-version").is_empty(), "parse_version garbage → []")
	_check(UpdateChecker.parse_version("banana").is_empty(), "parse_version banana → [] (v-prefix stripped, then invalid)")

	_check(UpdateChecker.compare_versions("v0.1.0", "0.1.0") == 0, "v0.1.0 == 0.1.0")
	_check(UpdateChecker.compare_versions("0.2.0", "0.1.0") == 1, "0.2.0 > 0.1.0")
	_check(UpdateChecker.compare_versions("0.1.0", "0.2.0") == -1, "0.1.0 < 0.2.0")
	_check(UpdateChecker.compare_versions("0.1.10", "0.1.9") == 1, "0.1.10 > 0.1.9 (numeric, not lexical)")
	_check(UpdateChecker.compare_versions("1.0.0", "1.0") == 0, "1.0.0 == 1.0")
	_check(UpdateChecker.compare_versions("1.0.0", "1.0.0-beta") == 1, "release beats prerelease (1.0.0 > 1.0.0-beta)")
	_check(UpdateChecker.compare_versions("1.0.0-beta", "1.0.0") == -1, "prerelease is older than release")
	_check(UpdateChecker.compare_versions("garbage", "1.0.0") == 0, "unparseable version compares equal (safe)")
	# 非预发布含义的 "-" 后缀（hotfix 等）不能判成更旧
	_check(UpdateChecker.compare_versions("0.2.0-hotfix1", "0.2.0") == 0,
		"0.2.0-hotfix1 is not treated as older than 0.2.0")
	_check(UpdateChecker.compare_versions("1.0.0-rc1", "1.0.0") == -1, "1.0.0-rc1 is still a prerelease")

	_check(UpdateChecker.is_newer("v0.2.0", "0.1.0"), "is_newer(v0.2.0, 0.1.0)")
	_check(not UpdateChecker.is_newer("v0.1.0", "0.1.0"), "is_newer(v0.1.0, 0.1.0) is false")
	_check(not UpdateChecker.is_newer("0.0.9", "0.1.0"), "is_newer(0.0.9, 0.1.0) is false")
	_check(UpdateChecker.normalize_version("v0.2.0") == "0.2.0", "normalize_version strips v")
	_check(UpdateChecker.normalize_version("0.2.0") == "0.2.0", "normalize_version keeps plain version")


## ── 2. release JSON 解析 ──

func _test_parse_release() -> void:
	print("[parse release]")
	var uc = get_node_or_null("/root/UpdateChecker")
	_check(uc != null, "UpdateChecker autoload exists under /root")
	var cfg_version := str(ProjectSettings.get_setting("application/config/version", ""))
	_check(UpdateChecker.current_version() == cfg_version and cfg_version != "",
		"current_version reads project.godot (%s), got %s" % [cfg_version, UpdateChecker.current_version()])
	_check(not UpdateChecker.parse_version(cfg_version).is_empty(),
		"project.godot config/version is a parseable version (%s)" % cfg_version)

	var json_text := JSON.stringify({
		"tag_name": "v0.2.0",
		"name": "1914 v0.2.0",
		"body": "## What's Changed\n* stuff",
		"html_url": "https://github.com/fdvecbtwdh/1914/releases/tag/v0.2.0",
		"published_at": "2027-01-02T03:04:05Z",
		"prerelease": false,
		"assets": [
			{"name": "1914-Windows.zip", "browser_download_url": "https://example.com/1914-Windows.zip", "size": 123},
			{"name": "1914-Android.apk", "browser_download_url": "https://example.com/1914-Android.apk", "size": 456},
		],
	})
	var info := UpdateChecker.parse_release_json(json_text)
	_check(not info.is_empty(), "parse_release_json returns info")
	_check(info.get("version") == "0.2.0", "version normalized to 0.2.0")
	_check(info.get("tag") == "v0.2.0", "tag kept as v0.2.0")
	_check(str(info.get("name")) == "1914 v0.2.0", "name parsed")
	_check(str(info.get("body", "")).contains("What's Changed"), "body parsed")
	_check(str(info.get("html_url", "")).ends_with("/releases/tag/v0.2.0"), "html_url parsed")
	_check(info.get("assets", []).size() == 2, "2 assets parsed")
	_check(info.get("from_fallback") == false, "from_fallback false for API payload")
	# GitHub 某些 release 的 body/name/html_url 是 null：不能变成 "<null>"
	var nulls := UpdateChecker.parse_release_json(JSON.stringify({
		"tag_name": "v1.2.3", "name": null, "body": null, "html_url": null, "assets": null,
	}))
	_check(not nulls.is_empty() and str(nulls.get("body")) == "", "null body → empty string (not '<null>')")
	_check(not nulls.is_empty() and str(nulls.get("name")) == "v1.2.3", "null name falls back to tag")
	_check(not nulls.is_empty() and str(nulls.get("html_url")) == "", "null html_url → empty string")
	_check(not nulls.is_empty() and nulls.get("assets") is Array and nulls.get("assets").is_empty(),
		"null assets → []")
	_check(UpdateChecker.asset_url_for_platform({"assets": "oops"}, "Windows") == "",
		"non-array assets is tolerated by asset_url_for_platform")
	_check(UpdateChecker.asset_url_for_platform({"assets": null}, "Windows") == "",
		"null assets is tolerated by asset_url_for_platform")
	_check(UpdateChecker.parse_release_json("not json").is_empty(), "invalid JSON → {}")
	_check(UpdateChecker.parse_release_json("{}").is_empty(), "missing tag_name → {}")
	_check(UpdateChecker.parse_release_json("[]").is_empty(), "non-object JSON → {}")
	_check(UpdateChecker.parse_release_json("").is_empty(), "empty text → {}")


## ── 3. 平台对应的下载地址 ──

func _test_assets() -> void:
	print("[assets]")
	var info := {
		"assets": [
			{"name": "1914-Android.apk", "url": "https://example.com/a.apk", "size": 1},
			{"name": "1914-Windows.zip", "url": "https://example.com/w.zip", "size": 2},
		],
	}
	_check(UpdateChecker.asset_url_for_platform(info, "Windows") == "https://example.com/w.zip", "Windows picks -Windows.zip")
	_check(UpdateChecker.asset_url_for_platform(info, "Android") == "https://example.com/a.apk", "Android picks -Android.apk")
	_check(UpdateChecker.asset_url_for_platform(info, "Linux") == "", "Linux has no asset")
	_check(UpdateChecker.asset_url_for_platform({"assets": []}, "Windows") == "", "no assets → empty")
	_check(UpdateChecker.asset_url_for_platform({}, "Windows") == "", "missing assets key → empty")
	var fallback_info := {"assets": [], "from_fallback": true}
	_check(UpdateChecker.asset_url_for_platform(fallback_info, "Windows") == "", "fallback info (no assets) → empty")


## ── 4. URL / header 小工具 ──

func _test_url_helpers() -> void:
	print("[url helpers]")
	_check(UpdateChecker._tag_from_url("https://github.com/fdvecbtwdh/1914/releases/tag/v0.2.0") == "v0.2.0",
		"_tag_from_url extracts v0.2.0")
	_check(UpdateChecker._tag_from_url("https://github.com/x/y/releases/tag/v0.2.0?foo=1") == "v0.2.0",
		"_tag_from_url strips query")
	_check(UpdateChecker._tag_from_url("https://github.com/x/y/releases") == "", "non-tag URL → empty")
	var headers := PackedStringArray(["Date: now", "Location: https://github.com/a/b/releases/tag/v1.0.0", "Server: x"])
	_check(UpdateChecker._header_value(headers, "location").begins_with("https://github.com/a/b"), "header lookup is case-insensitive")
	_check(UpdateChecker._header_value(headers, "x-missing") == "", "missing header → empty")


## ── 5. 状态机：注入假响应（不联网）──

func _test_state_machine() -> void:
	print("[state machine]")
	var uc: Node = get_node("/root/UpdateChecker")
	# 用临时配置文件，避免写用户的 user://settings.cfg；预置 [i18n] 节检查不被破坏
	Settings.config_path = TMP_CFG
	_remove_tmp()
	var pre := ConfigFile.new()
	pre.set_value("i18n", "language", "zh_CN")
	pre.save(TMP_CFG)

	var got := []
	var got_up := []
	var got_fail := []
	var cb_avail := func(info: Dictionary): got.append(info)
	var cb_up := func(cur: String, latest: String): got_up.append([cur, latest])
	var cb_fail := func(msg: String): got_fail.append(msg)
	UpdateChecker.update_available.connect(cb_avail)
	UpdateChecker.up_to_date.connect(cb_up)
	UpdateChecker.check_failed.connect(cb_fail)

	# (a) API 200 + 更新的版本
	uc._phase = "api"
	uc._on_request_completed(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), _json_body({
		"tag_name": "v9.9.9", "name": "1914 v9.9.9", "body": "big update",
		"html_url": "https://github.com/fdvecbtwdh/1914/releases/tag/v9.9.9",
		"assets": [{"name": "1914-Windows.zip", "browser_download_url": "https://x/w.zip", "size": 5}],
	}))
	_check(got.size() == 1, "update_available emitted once for newer release")
	_check(got.size() == 1 and str(got[0].get("version")) == "9.9.9", "update_available carries version 9.9.9")
	_check(UpdateChecker.is_update_available(), "is_update_available() true")
	_check(str(UpdateChecker.get_last_info().get("version")) == "9.9.9", "get_last_info() returns latest")
	_check(not UpdateChecker.is_checking(), "is_checking() false after completion")
	_check(UpdateChecker.last_check_unix() > 0, "last_check_unix recorded")
	var after := ConfigFile.new()
	after.load(TMP_CFG)
	_check(str(after.get_value("i18n", "language", "")) == "zh_CN", "saving update state keeps [i18n] section")
	_check(after.has_section_key("update", "last_check_unix"), "last_check_unix persisted in [update]")

	# (b) API 200 + 同一个版本 → up_to_date
	uc._phase = "api"
	uc._on_request_completed(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), _json_body({
		"tag_name": "v0.1.0", "name": "1914 v0.1.0", "body": "",
		"html_url": "https://github.com/fdvecbtwdh/1914/releases/tag/v0.1.0", "assets": [],
	}))
	_check(got_up.size() == 1, "up_to_date emitted for same version")
	_check(not UpdateChecker.is_update_available(), "is_update_available() false for same version")
	_check(got.size() == 1, "update_available not emitted again")

	# (c) API 失败 → 走 fallback（不直接失败）
	uc._phase = "api"
	uc._on_request_completed(HTTPRequest.RESULT_SUCCESS, 403, PackedStringArray(), PackedByteArray())
	_check(uc._phase == "fallback", "API 403 switches to fallback (302 probe)")
	# _start_fallback 会真的发起一次 302 探测请求；测试里不联网，立刻取消，
	# 否则 _http 一直被占着，后面的用例会拿到 ERR_BUSY
	uc._http.cancel_request()

	# (d) fallback 302 + Location → from_fallback info
	var loc_headers := PackedStringArray(["Location: https://github.com/fdvecbtwdh/1914/releases/tag/v8.0.0"])
	uc._on_request_completed(HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED, 302, loc_headers, PackedByteArray())
	_check(got.size() == 2 and got[1].get("from_fallback") == true, "fallback emits update_available(from_fallback=true)")
	_check(got.size() == 2 and str(got[1].get("version")) == "8.0.0", "fallback version parsed from Location")
	_check(got.size() == 2 and got[1].get("assets", []).size() == 0, "fallback info has no assets")

	# (d2) Location 是相对路径 → 补成 https://github.com 开头的绝对地址
	uc._phase = "fallback"
	uc._on_request_completed(HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED, 302,
		PackedStringArray(["Location: /fdvecbtwdh/1914/releases/tag/v6.0.0"]), PackedByteArray())
	_check(got.size() == 3 and str(got[2].get("version")) == "6.0.0", "relative Location still yields the tag")
	_check(got.size() == 3 and str(got[2].get("html_url", "")).begins_with("https://github.com/"),
		"relative Location is expanded to an absolute URL")

	# (e) fallback 也失败 → check_failed
	uc._phase = "fallback"
	uc._on_request_completed(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray())
	_check(got_fail.size() == 1, "check_failed emitted when fallback also fails")
	_check(not UpdateChecker.is_checking(), "not checking after failure")

	UpdateChecker.update_available.disconnect(cb_avail)
	UpdateChecker.up_to_date.disconnect(cb_up)
	UpdateChecker.check_failed.disconnect(cb_fail)


func _json_body(d: Dictionary) -> PackedByteArray:
	return JSON.stringify(d).to_utf8_buffer()


## ── 6. 跳过版本 ──

func _test_skip_version() -> void:
	print("[skip version]")
	Settings.config_path = TMP_CFG
	var uc: Node = get_node("/root/UpdateChecker")
	uc._has_update = true
	uc._info = {"version": "9.9.9"}
	UpdateChecker.skip_version("9.9.9")
	_check(UpdateChecker.skipped_version() == "9.9.9", "skip_version stored")
	var cfg := ConfigFile.new()
	cfg.load(TMP_CFG)
	_check(str(cfg.get_value("i18n", "language", "")) == "zh_CN", "skip_version keeps other sections")
	UpdateChecker.skip_version("")
	_check(UpdateChecker.skipped_version() == "9.9.9", "skip_version('') is ignored")


## ── 7. 更新详情面板 ──

func _test_update_panel() -> void:
	print("[update panel]")
	var info := {
		"version": "9.9.9",
		"tag": "v9.9.9",
		"name": "1914 v9.9.9",
		"body": "## What's Changed\n* new cards\n* bug fixes",
		"html_url": "https://github.com/fdvecbtwdh/1914/releases/tag/v9.9.9",
		"published_at": "2027-01-02T03:04:05Z",
		"assets": [{"name": "1914-Windows.zip", "url": "https://example.com/w.zip", "size": 1}],
		"from_fallback": false,
	}
	var panel: UpdatePanel = UpdatePanel.open(self, info)
	_check(panel != null and panel.is_inside_tree(), "UpdatePanel.open adds panel to the tree")
	await get_tree().process_frame

	var texts: Array[String] = []
	var button_texts: Array[String] = []
	_collect_texts(panel, texts, button_texts)
	_check(_any_contains(texts, "9.9.9"), "panel shows the new version")
	_check(_any_contains(texts, "What's Changed"), "panel shows release notes body")
	_check(_any_contains(texts, "2027-01-02"), "panel shows publish date")
	_check(button_texts.has(I18n.t("打开发布页面")), "panel has 'Open release page' button")
	_check(button_texts.has(I18n.t("关闭")), "panel has 'Close' button")
	_check(button_texts.has(I18n.t("不再提示此版本")), "panel has 'don't notify' button")
	var want_dl := ""
	match OS.get_name():
		"Windows": want_dl = I18n.t("下载 Windows 版")
		"Android": want_dl = I18n.t("下载 Android 版")
	if want_dl != "":
		_check(button_texts.has(want_dl), "panel has platform download button (%s)" % want_dl)
	else:
		_check(not button_texts.has(I18n.t("下载")), "no download button on unsupported platform (%s)" % OS.get_name())

	# headless 下「打开发布页面」不能崩：只写状态
	var status := panel.get_node_or_null("UpdateRoot/UpdatePanelBox/MarginContainer/VBoxContainer/StatusLabel")
	if status == null:
		status = _find_label_named(panel, "StatusLabel")
	panel._open_url("https://example.com/x")
	if status != null:
		_check((status as Label).text != "", "headless _open_url writes a status message")
	panel._open_url("")
	if status != null:
		_check((status as Label).text != "", "empty url sets a status message instead of crashing")

	# 重复打开：复用同一个面板，不叠两层
	var panel2: UpdatePanel = UpdatePanel.open(self, {
		"version": "9.9.10", "tag": "v9.9.10", "body": "even newer notes",
		"html_url": "https://example.com/r2", "assets": [],
	})
	_check(panel2 == panel, "UpdatePanel.open reuses the already-open panel")
	await get_tree().process_frame
	texts = []
	button_texts = []
	_collect_texts(panel2, texts, button_texts)
	_check(_any_contains(texts, "9.9.10"), "reused panel is rebuilt with the new info")
	panel = panel2

	# 点「不再提示此版本」→ 记下 skipped_version
	panel._on_skip_pressed()
	_check(UpdateChecker.skipped_version() == "9.9.10", "skip button records skipped version")

	# 关闭按钮
	panel._close()
	await get_tree().process_frame
	_check(not is_instance_valid(panel), "close frees the panel")


func _collect_texts(node: Node, texts: Array[String], button_texts: Array[String]) -> void:
	if node is Label:
		texts.append((node as Label).text)
	elif node is RichTextLabel:
		texts.append((node as RichTextLabel).text)
	elif node is Button:
		button_texts.append((node as Button).text)
	for c in node.get_children():
		_collect_texts(c, texts, button_texts)


func _any_contains(list: Array[String], needle: String) -> bool:
	for s in list:
		if s.contains(needle):
			return true
	return false


func _find_label_named(root: Node, nm: String) -> Node:
	if root is Node and root.name == nm:
		return root
	for c in root.get_children():
		var f := _find_label_named(c, nm)
		if f != null:
			return f
	return null


## ── 8. 主菜单横幅 ──

func _test_main_menu_banner() -> void:
	print("[main menu banner]")
	Settings.config_path = TMP_CFG
	var menu = load("res://scenes/main_menu.tscn").instantiate()
	add_child(menu)
	await get_tree().process_frame

	var info := {"version": "7.7.7", "tag": "v7.7.7", "body": "notes", "html_url": "https://example.com/r", "assets": []}
	UpdateChecker.update_available.emit(info)
	await get_tree().process_frame
	_check(menu._has_update_banner(), "main menu shows update banner on update_available")
	var btn: Button = menu._update_btn
	_check(btn != null and btn.text.contains("7.7.7"), "banner button text contains the version")
	_check(btn != null and btn.text == I18n.t("发现新版本 v%s — 点击查看更新内容") % "7.7.7", "banner text uses i18n template")

	# 点击横幅 → 打开更新详情面板
	btn.pressed.emit()
	await get_tree().process_frame
	var p := _find_update_panel(self)
	_check(p != null, "clicking banner opens UpdatePanel")
	if p != null:
		p._close()
		await get_tree().process_frame

	# 「不再提示此版本」→ 已存在的横幅立刻撤掉
	UpdateChecker.skip_version("7.7.7")
	await get_tree().process_frame
	_check(not menu._has_update_banner(), "skipping the version removes the existing banner")

	# 已跳过该版本 → 不再弹横幅（含主菜单重进时的缓存路径）
	menu.queue_free()
	await get_tree().process_frame
	UpdateChecker.skip_version("7.7.7")
	var uc: Node = get_node("/root/UpdateChecker")
	uc._info = info
	uc._has_update = true
	menu = load("res://scenes/main_menu.tscn").instantiate()
	add_child(menu)
	await get_tree().process_frame
	UpdateChecker.update_available.emit(info)
	await get_tree().process_frame
	_check(not menu._has_update_banner(), "skipped version does not show the banner")
	menu.queue_free()
	await get_tree().process_frame


func _find_update_panel(node: Node) -> Node:
	if node is UpdatePanel:
		return node
	for c in node.get_children():
		var f := _find_update_panel(c)
		if f != null:
			return f
	return null


## ── 9. 设置「关于」页接线 ──

func _test_settings_about() -> void:
	print("[settings about tab]")
	var panel := SettingsPanel.open(self)
	_check(panel != null, "SettingsPanel.open works")
	await get_tree().process_frame
	var button_texts: Array[String] = []
	var texts: Array[String] = []
	_collect_texts(panel, texts, button_texts)
	_check(button_texts.has(I18n.t("检查更新")), "about tab has the 'Check for updates' button")

	# 直接驱动回调（不联网）：发现新版本 → 打开更新面板；已是最新 → 状态行提示
	panel._on_update_found({"version": "9.9.9", "tag": "v9.9.9", "body": "notes", "html_url": "https://example.com/r", "assets": []})
	await get_tree().process_frame
	var up := _find_update_panel(self)
	_check(up != null, "_on_update_found opens UpdatePanel")
	if up != null:
		up._close()
		await get_tree().process_frame
	panel._on_update_none("0.1.0", "0.1.0")
	await get_tree().process_frame
	texts = []
	button_texts = []
	_collect_texts(panel, texts, button_texts)
	_check(_any_contains(texts, "0.1.0"), "up-to-date status mentions current version")
	panel._close()
	await get_tree().process_frame


## ── 10. 调试命令 ──

func _test_debug_command() -> void:
	print("[debug command]")
	Settings.config_path = TMP_CFG
	# 命令会调 check_now(true) 发一次 HTTP 请求；headless 下无帧推进不会真的完成，
	# 随后在 _cleanup 里 cancel + 复位状态
	var res := DebugOps.run_command(null, "update")
	_check(res != "", "DebugOps 'update' returns a message (%s)" % res)
	_check(not res.begins_with(I18n.t("错误")), "DebugOps 'update' does not error")
	var help_text := DebugOps.help_text()
	_check(help_text.contains("update"), "help_text lists the update command")

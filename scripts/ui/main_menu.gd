extends Control

## 主菜单 — 本地对战 / 局域网创建 / 加入（手输 IP 或 UDP 自动发现）
## 布局基于视口尺寸自适应（stretch canvas_items 下根节点 size 即逻辑分辨率）

var _status: Label
var _ip_edit: LineEdit
var _discover_btn: Button
var _title: Label
var _subtitle: Label
var _box: VBoxContainer
var _relay_url_edit: LineEdit
var _relay_room_edit: LineEdit
var _tr_bindings: Array = []
## 发现新版本时在右侧弹出的横幅（点击打开更新详情面板）
var _update_banner: PanelContainer = null
var _update_btn: Button = null
var _update_info: Dictionary = {}
var _update_version: String = ""

## 默认中继服务器（部署后改成你的域名，见 docs/server-relay-protocol.md）
const DEFAULT_RELAY_URL := "ws://127.0.0.1:24566"


func _ready() -> void:
	_build_ui()
	_relayout()
	resized.connect(_relayout)
	NetworkManager.net_status.connect(func(s: String): _status.text = s)
	NetworkManager.hosts_found.connect(_on_hosts_found)
	I18n.language_changed.connect(_on_language_changed)
	# 更新提示：UpdateChecker 查到的（或之前已缓存的）新版本 → 右侧横幅
	UpdateChecker.update_available.connect(_on_update_available)
	UpdateChecker.version_skipped.connect(_on_update_skipped)
	if UpdateChecker.is_update_available():
		_on_update_available(UpdateChecker.get_last_info())


func _build_ui() -> void:
	BetaBanner.attach(self)  # 顶部测试版本提示（全场景公共 UI）

	_title = Label.new()
	_title.text = "1914"
	_title.add_theme_font_size_override("font_size", 48)
	add_child(_title)

	_subtitle = Label.new()
	_subtitle.text = tr("第一次世界大战卡牌对战")
	_bind_tr(_subtitle, "text", "第一次世界大战卡牌对战")
	_subtitle.add_theme_font_size_override("font_size", 14)
	_subtitle.add_theme_color_override("font_color", Color(0.6, 0.6, 0.6))
	add_child(_subtitle)

	_box = VBoxContainer.new()
	_box.custom_minimum_size = Vector2(260, 0)
	_box.add_theme_constant_override("separation", 12)
	add_child(_box)

	_add_button(_box, "本地对战（同屏）", func(): GameManager.start_local_game())

	# ── 人机对战（三档难度） ──
	var ai_label := Label.new()
	ai_label.text = tr("— 人机对战 —")
	_bind_tr(ai_label, "text", "— 人机对战 —")
	ai_label.add_theme_font_size_override("font_size", 12)
	ai_label.add_theme_color_override("font_color", Color(0.55, 0.55, 0.55))
	_box.add_child(ai_label)
	var ai_row := HBoxContainer.new()
	ai_row.add_theme_constant_override("separation", 8)
	_box.add_child(ai_row)
	_add_button_to(ai_row, "简单", func(): GameManager.start_ai_game("easy"))
	_add_button_to(ai_row, "普通", func(): GameManager.start_ai_game("normal"))
	_add_button_to(ai_row, "困难", func(): GameManager.start_ai_game("hard"))

	_add_button(_box, "创建局域网游戏", _on_lan_create_pressed)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_box.add_child(row)
	_ip_edit = LineEdit.new()
	_ip_edit.text = str(Settings.get_value("last_host_ip"))
	_ip_edit.placeholder_text = tr("主机 IP")
	_bind_tr(_ip_edit, "placeholder_text", "主机 IP")
	_ip_edit.custom_minimum_size = Vector2(160, 0)
	row.add_child(_ip_edit)
	_add_button_to(row, "加入游戏", _on_join_pressed)

	_discover_btn = _add_button(_box, "搜索局域网主机", _on_discover_pressed)

	# ── 跨网联机（中继，手机流量/异地可用） ──
	var relay_label := Label.new()
	relay_label.text = tr("— 跨网联机 —")
	_bind_tr(relay_label, "text", "— 跨网联机 —")
	relay_label.add_theme_font_size_override("font_size", 12)
	relay_label.add_theme_color_override("font_color", Color(0.55, 0.55, 0.55))
	_box.add_child(relay_label)

	_relay_url_edit = LineEdit.new()
	_relay_url_edit.text = str(Settings.get_value("relay_url"))
	_relay_url_edit.placeholder_text = tr("中继服务器地址")
	_bind_tr(_relay_url_edit, "placeholder_text", "中继服务器地址")
	_relay_url_edit.custom_minimum_size = Vector2(260, 0)
	_box.add_child(_relay_url_edit)

	var relay_row := HBoxContainer.new()
	relay_row.add_theme_constant_override("separation", 8)
	_box.add_child(relay_row)
	_relay_room_edit = LineEdit.new()
	_relay_room_edit.text = "%04d" % (randi() % 10000)
	_relay_room_edit.placeholder_text = tr("房间码")
	_bind_tr(_relay_room_edit, "placeholder_text", "房间码")
	_relay_room_edit.custom_minimum_size = Vector2(100, 0)
	relay_row.add_child(_relay_room_edit)
	_add_button_to(relay_row, "创建房间", _on_relay_create_pressed)
	_add_button_to(relay_row, "加入房间", _on_relay_join_pressed)

	_add_button(_box, "设置", _on_settings_pressed)
	_add_button(_box, "退出", func(): GameManager.quit_game())

	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", Color(0.7, 0.7, 0.5))
	_status.text = tr("本机地址: %s") % " | ".join(_local_lan_ips())
	add_child(_status)


func _bind_tr(obj: Object, prop: String, key: String) -> void:
	_tr_bindings.append({"obj": obj, "prop": prop, "key": key})


func _on_language_changed(_lang: String) -> void:
	for b in _tr_bindings:
		var obj = b["obj"]
		if obj != null and is_instance_valid(obj):
			obj.set(str(b["prop"]), tr(str(b["key"])))
	if _update_btn != null and is_instance_valid(_update_btn) and _update_version != "":
		_update_btn.text = tr("发现新版本 v%s — 点击查看更新内容") % _update_version


## UpdateChecker 发现新版本 → 右侧横幅（「不再提示此版本」的跳过不弹）
func _on_update_available(info: Dictionary) -> void:
	var v := str(info.get("version", ""))
	if v == "" or v == UpdateChecker.skipped_version():
		return
	_update_info = info
	_update_version = v
	_show_update_banner()


## 用户点了「不再提示此版本」→ 主菜单上已存在的横幅立刻撤掉
func _on_update_skipped(version: String) -> void:
	if version == "" or version != _update_version:
		return
	if _update_banner != null and is_instance_valid(_update_banner):
		_update_banner.queue_free()
	_update_banner = null
	_update_btn = null
	_update_info = {}
	_update_version = ""


func _show_update_banner() -> void:
	if _update_banner != null and is_instance_valid(_update_banner):
		# 已有横幅：版本可能变了（连续检查），只更新文案
		if _update_btn != null and is_instance_valid(_update_btn):
			_update_btn.text = tr("发现新版本 v%s — 点击查看更新内容") % _update_version
		return
	_update_banner = PanelContainer.new()
	_update_banner.name = "UpdateBanner"
	_update_banner.mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.22, 0.12, 0.92)
	sb.set_corner_radius_all(4)
	_update_banner.add_theme_stylebox_override("panel", sb)
	add_child(_update_banner)
	_update_btn = Button.new()
	_update_btn.name = "UpdateButton"
	_update_btn.text = tr("发现新版本 v%s — 点击查看更新内容") % _update_version
	_update_btn.custom_minimum_size = Vector2(360, 40)
	_update_btn.pressed.connect(func(): UpdatePanel.open(self, _update_info))
	_update_banner.add_child(_update_btn)
	_relayout()


func _has_update_banner() -> bool:
	return _update_banner != null and is_instance_valid(_update_banner)


## 视口自适应布局：菜单列垂直居中偏上，状态栏贴底
func _relayout() -> void:
	var vs := size
	_title.position = Vector2(40, 30)
	_subtitle.position = Vector2(42, 92)
	_box.position = Vector2(40, max(118.0, min(150.0, vs.y * 0.20)))
	_status.position = Vector2(40, vs.y - 46)
	_status.size = Vector2(max(400.0, vs.x - 80.0), 30)
	# 更新横幅：右上角（在调试按钮 y=118 之上，菜单列在左侧不冲突）
	if _has_update_banner():
		var bw := 380.0
		var bh := 52.0
		_update_banner.position = Vector2(max(0.0, vs.x - bw - 16.0), 44.0)
		_update_banner.size = Vector2(bw, bh)


func _add_button(parent: Node, text: String, handler: Callable) -> Button:
	return _add_button_to(parent, text, handler)


func _add_button_to(parent: Node, text: String, handler: Callable) -> Button:
	var btn := Button.new()
	btn.text = tr(text)
	_bind_tr(btn, "text", text)
	btn.custom_minimum_size = Vector2(220, 36)
	btn.pressed.connect(handler)
	parent.add_child(btn)
	return btn


func _on_settings_pressed() -> void:
	SettingsPanel.open(self)


func _on_lan_create_pressed() -> void:
	var ip := _ip_edit.text.strip_edges()
	if ip != "":
		Settings.set_value("last_host_ip", ip)
	GameManager.start_host_game()


func _on_join_pressed() -> void:
	var ip := _ip_edit.text.strip_edges()
	if ip == "":
		_status.text = tr("请输入主机 IP，或使用搜索")
		return
	Settings.set_value("last_host_ip", ip)
	GameManager.start_join_game(ip)


func _on_discover_pressed() -> void:
	_discover_btn.disabled = true
	_status.text = tr("正在搜索局域网主机…（约 3 秒）")
	NetworkManager.hosts_found.connect(func(_h): _discover_btn.disabled = false, CONNECT_ONE_SHOT)
	NetworkManager.start_discovery(3.0)


func _relay_args() -> Array:
	var url := _relay_url_edit.text.strip_edges()
	var room := _relay_room_edit.text.strip_edges().to_upper()
	if url == "" or room == "":
		_status.text = tr("请填写中继服务器地址和房间码")
		return []
	# 与 Settings 校验一致：http(s) 之类非法地址既不保存也会让 WebSocket 连接失败
	if not (url.begins_with("ws://") or url.begins_with("wss://")):
		_status.text = tr("中继地址必须以 ws:// 或 wss:// 开头")
		return []
	return [url, room]


func _on_relay_create_pressed() -> void:
	var args := _relay_args()
	if args.is_empty():
		return
	Settings.set_value("relay_url", args[0])
	GameManager.start_host_relay(args[0], args[1])


func _on_relay_join_pressed() -> void:
	var args := _relay_args()
	if args.is_empty():
		return
	Settings.set_value("relay_url", args[0])
	GameManager.start_join_relay(args[0], args[1])


func _on_hosts_found(found: Array) -> void:
	if found.is_empty():
		_status.text = tr("未发现局域网主机（确认对方已点「创建局域网游戏」）")
		return
	var ips: Array[String] = []
	for h in found:
		ips.append(h["ip"])
	_status.text = tr("发现主机: %s（已填入 IP，点「加入游戏」）") % ", ".join(ips)
	_ip_edit.text = found[0]["ip"]


func _local_lan_ips() -> Array[String]:
	var out: Array[String] = []
	for ip in IP.get_local_addresses():
		var s := str(ip)
		if s.begins_with("192.168.") or s.begins_with("10.") or s.begins_with("172."):
			out.append(s)
	if out.is_empty():
		out.append("127.0.0.1")
	return out

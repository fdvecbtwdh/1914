extends CanvasLayer
class_name SettingsPanel

## 设置面板（主菜单「设置」打开）— CanvasLayer 60，带 8 个标签页：
## 通用 / 显示 / 界面 / 对局 / 联机 / 调试 / 键位 / 关于
## 所有值即时读/写 Settings（autoload）与 Keybinds（autoload）；语言切换用 I18n。

const PANEL_MAX_W := 720.0
const PANEL_MAX_H := 560.0

var _root: Control = null
var _mask: ColorRect = null
var _panel: PanelContainer = null
var _tabs: TabContainer = null
var _close_btn: Button = null
var _status_label: Label = null

var _check_controls: Array = []
var _option_controls: Array = []
var _rebind_buttons: Dictionary = {}
var _relay_edit: LineEdit = null
var _ip_edit: LineEdit = null
var _confirm_defaults_row: HBoxContainer = null
var _capturing_action: String = ""


func _init() -> void:
	layer = 60


static func open(host: Node) -> SettingsPanel:
	if host == null:
		return null
	var tree := host.get_tree()
	if tree == null:
		return null
	var scene := tree.current_scene
	var parent: Node = scene if scene != null else tree.root
	for c in parent.get_children():
		if c is SettingsPanel:
			return c as SettingsPanel
	var panel := SettingsPanel.new()
	panel.name = "SettingsPanel"
	parent.add_child(panel)
	return panel


func _ready() -> void:
	_build_ui()
	_relayout()
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(_relayout):
		vp.size_changed.connect(_relayout)
	I18n.language_changed.connect(_on_language_changed)
	Settings.changed.connect(_on_setting_changed)
	Keybinds.bindings_changed.connect(_on_bindings_changed)


# ── 输入 ──────────────────────────────────────────────────────────

func _input(event: InputEvent) -> void:
	if _capturing_action != "":
		if event is InputEventKey:
			var key := event as InputEventKey
			if key.pressed and not key.echo:
				if get_viewport() != null:
					get_viewport().set_input_as_handled()
				# 优先 physical_keycode：整套绑定都写在物理键位上（与 Keybinds 一致），
				# 用 keycode 会把 AZERTY/QWERTZ 的物理键位映射错
				var kc: int = int(key.physical_keycode) if key.physical_keycode != 0 else int(key.keycode)
				_handle_capture_key(kc)
		return
	if event is InputEventKey:
		var k2 := event as InputEventKey
		if k2.pressed and not k2.echo and int(k2.keycode) == KEY_ESCAPE:
			if get_viewport() != null:
				get_viewport().set_input_as_handled()
			_close()


func _close() -> void:
	queue_free()


func _on_language_changed(_lang: String) -> void:
	_rebuild.call_deferred()


func _on_setting_changed(_key: String, _value: Variant) -> void:
	_refresh_controls()


func _on_bindings_changed() -> void:
	_refresh_rebind_buttons()


# ── 构建 ──────────────────────────────────────────────────────────

func _build_ui() -> void:
	_root = Control.new()
	_root.name = "SettingsRoot"
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	_mask = ColorRect.new()
	_mask.name = "Mask"
	_mask.color = Color(0.0, 0.0, 0.0, 0.55)
	_mask.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(_mask)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.08, 0.10, 0.97)
	sb.corner_radius_top_left = 8
	sb.corner_radius_top_right = 8
	sb.corner_radius_bottom_left = 8
	sb.corner_radius_bottom_right = 8
	_panel.add_theme_stylebox_override("panel", sb)
	_root.add_child(_panel)

	var margin := MarginContainer.new()
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 14)
	_panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(vbox)

	# 标题行
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	vbox.add_child(header)
	var title := Label.new()
	title.text = tr("设置")
	title.add_theme_font_size_override("font_size", 20)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	_close_btn = Button.new()
	_close_btn.text = tr("关闭")
	_close_btn.custom_minimum_size = Vector2(80, 30)
	_close_btn.focus_mode = Control.FOCUS_NONE
	_close_btn.pressed.connect(_close)
	header.add_child(_close_btn)

	_tabs = TabContainer.new()
	_tabs.name = "Tabs"
	_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(_tabs)

	_build_general_tab(_add_tab(_tabs, "通用"))
	_build_display_tab(_add_tab(_tabs, "显示"))
	_build_interface_tab(_add_tab(_tabs, "界面"))
	_build_match_tab(_add_tab(_tabs, "对局"))
	_build_online_tab(_add_tab(_tabs, "联机"))
	_build_debug_tab(_add_tab(_tabs, "调试"))
	_build_keybinds_tab(_add_tab(_tabs, "键位"))
	_build_about_tab(_add_tab(_tabs, "关于"))

	_status_label = Label.new()
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.add_theme_font_size_override("font_size", 12)
	_status_label.add_theme_color_override("font_color", Color(1.0, 0.82, 0.45))
	_status_label.custom_minimum_size = Vector2(0, 18)
	_status_label.text = ""
	vbox.add_child(_status_label)


func _rebuild() -> void:
	if not is_inside_tree():
		return
	_capturing_action = ""
	_rebind_buttons.clear()
	_check_controls.clear()
	_option_controls.clear()
	_relay_edit = null
	_ip_edit = null
	if _root != null and is_instance_valid(_root):
		_root.queue_free()
		_root = null
	_build_ui()
	_relayout()


func _relayout() -> void:
	if _root == null or not is_instance_valid(_root):
		return
	var vs := Vector2(1152, 648)
	var vp := get_viewport()
	if vp != null:
		vs = vp.get_visible_rect().size
	if vs.x < 100.0 or vs.y < 100.0:
		vs = Vector2(1152, 648)
	_root.position = Vector2.ZERO
	_root.size = vs
	if _mask != null:
		_mask.position = Vector2.ZERO
		_mask.size = vs
	if _panel != null:
		var w := minf(PANEL_MAX_W, maxf(320.0, vs.x - 40.0))
		var h := minf(PANEL_MAX_H, maxf(260.0, vs.y - 60.0))
		_panel.size = Vector2(w, h)
		_panel.position = Vector2((vs.x - w) * 0.5, (vs.y - h) * 0.5)


func _add_tab(tabs: TabContainer, title: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = tr(title)
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	scroll.add_child(box)
	return box


func _make_button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 30)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	return b


func _add_note(box: VBoxContainer, text: String) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.add_theme_color_override("font_color", Color(0.68, 0.72, 0.78))
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(lbl)
	return lbl


func _add_row(box: VBoxContainer, label_text: String, control: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var lbl := Label.new()
	lbl.text = tr(label_text)
	lbl.custom_minimum_size = Vector2(180, 0)
	row.add_child(lbl)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	box.add_child(row)


func _add_check(box: VBoxContainer, key: String, text: String, is_display: bool) -> CheckButton:
	var cb := CheckButton.new()
	cb.text = tr(text)
	cb.button_pressed = bool(Settings.get_value(key))
	cb.custom_minimum_size = Vector2(0, 30)
	cb.focus_mode = Control.FOCUS_NONE
	cb.toggled.connect(func(on: bool):
		Settings.set_value(key, on)
		if is_display:
			Settings.apply_display()
	)
	box.add_child(cb)
	_check_controls.append({"key": key, "node": cb})
	return cb


func _add_option(box: VBoxContainer, label_text: String, key: String, values: Array, labels: Array, is_display: bool, disabled := false) -> OptionButton:
	var ob := OptionButton.new()
	ob.custom_minimum_size = Vector2(200, 30)
	ob.focus_mode = Control.FOCUS_NONE
	ob.disabled = disabled
	for i in range(values.size()):
		ob.add_item(str(labels[i]), i)
	var cur = Settings.get_value(key)
	for i in range(values.size()):
		if _values_equal(values[i], cur):
			ob.select(i)
			break
	ob.item_selected.connect(func(idx: int):
		if idx >= 0 and idx < values.size():
			Settings.set_value(key, values[idx])
			if is_display:
				Settings.apply_display()
	)
	_add_row(box, label_text, ob)
	_option_controls.append({"key": key, "node": ob, "values": values})
	return ob


static func _values_equal(a: Variant, b: Variant) -> bool:
	if (a is float or a is int) and (b is float or b is int):
		return is_equal_approx(float(a), float(b))
	return a == b


# ── 通用 ──────────────────────────────────────────────────────────

func _build_general_tab(box: VBoxContainer) -> void:
	var lang_ob := OptionButton.new()
	lang_ob.custom_minimum_size = Vector2(220, 30)
	lang_ob.focus_mode = Control.FOCUS_NONE
	var langs: Array = I18n.get_languages()
	var cur_code := I18n.get_language()
	for i in range(langs.size()):
		var code := str(langs[i][0])
		lang_ob.add_item(str(langs[i][1]), i)
		if code == cur_code:
			lang_ob.select(i)
	lang_ob.item_selected.connect(func(idx: int):
		if idx >= 0 and idx < langs.size():
			I18n.set_language(str(langs[idx][0]))
	)
	_add_row(box, "语言", lang_ob)
	_add_note(box, tr("切换语言后，战斗与结算等场景将在下次进入时生效。"))


# ── 显示 ──────────────────────────────────────────────────────────

func _build_display_tab(box: VBoxContainer) -> void:
	var desktop := Settings.is_desktop_platform()
	if not desktop:
		_add_note(box, tr("当前平台不支持"))
	_add_check(box, "fullscreen", "全屏", true).disabled = not desktop
	var res_labels: Array = []
	for r in Settings.RESOLUTIONS:
		res_labels.append(r)
	_add_option(box, "分辨率", "resolution", Settings.RESOLUTIONS, res_labels, true, not desktop)
	_add_check(box, "vsync", "垂直同步", true).disabled = not desktop
	var fps_labels: Array = []
	for f in Settings.FPS_LIMITS:
		if int(f) == 0:
			fps_labels.append(tr("不限"))
		else:
			fps_labels.append(str(f))
	_add_option(box, "帧率上限", "fps_limit", Settings.FPS_LIMITS, fps_labels, true)
	_add_check(box, "always_on_top", "窗口置顶", true).disabled = not desktop
	_add_check(box, "show_fps", "显示 FPS", false)


# ── 界面 ──────────────────────────────────────────────────────────

func _build_interface_tab(box: VBoxContainer) -> void:
	_add_check(box, "show_beta_banner", "显示 Beta 横幅", false)
	_add_check(box, "show_key_hints", "显示快捷键提示", false)
	_add_check(box, "battle_animations", "战斗动画", false)


# ── 对局 ──────────────────────────────────────────────────────────

func _build_match_tab(box: VBoxContainer) -> void:
	# 显示顺序：慢(0.8) / 标准(0.45) / 快(0.2)
	_add_option(box, "AI 行动速度", "ai_speed", [0.8, 0.45, 0.2],
		[tr("慢"), tr("标准"), tr("快")], false)
	_add_check(box, "ai_debug_log", "AI 调试日志", false)


# ── 联机 ──────────────────────────────────────────────────────────

func _make_text_setting(box: VBoxContainer, label_text: String, key: String, apply_cb: Callable) -> LineEdit:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var lbl := Label.new()
	lbl.text = tr(label_text)
	lbl.custom_minimum_size = Vector2(180, 0)
	row.add_child(lbl)
	var edit := LineEdit.new()
	edit.text = str(Settings.get_value(key))
	edit.custom_minimum_size = Vector2(240, 30)
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(edit)
	var btn := Button.new()
	btn.text = tr("应用")
	btn.custom_minimum_size = Vector2(64, 30)
	btn.focus_mode = Control.FOCUS_NONE
	btn.pressed.connect(apply_cb)
	row.add_child(btn)
	box.add_child(row)
	return edit


func _build_online_tab(box: VBoxContainer) -> void:
	_relay_edit = _make_text_setting(box, "默认中继地址", "relay_url", _apply_relay_url)
	_ip_edit = _make_text_setting(box, "默认主机 IP", "last_host_ip", _apply_host_ip)


func _apply_relay_url() -> void:
	var v := _relay_edit.text.strip_edges() if _relay_edit != null else ""
	if v == "":
		_set_status(tr("中继地址不能为空"))
		return
	if not (v.begins_with("ws://") or v.begins_with("wss://")):
		_set_status(tr("中继地址必须以 ws:// 或 wss:// 开头"))
		return
	Settings.set_value("relay_url", v)
	if _relay_edit != null:
		_relay_edit.text = str(Settings.get_value("relay_url"))
	_set_status(tr("已保存"))


func _apply_host_ip() -> void:
	var v := _ip_edit.text.strip_edges() if _ip_edit != null else ""
	if v == "":
		_set_status(tr("主机 IP 不能为空"))
		return
	Settings.set_value("last_host_ip", v)
	if _ip_edit != null:
		_ip_edit.text = str(Settings.get_value("last_host_ip"))
	_set_status(tr("已保存"))


# ── 调试 ──────────────────────────────────────────────────────────

func _build_debug_tab(box: VBoxContainer) -> void:
	_add_check(box, "debug_button", "显示调试按钮", false)
	_add_note(box, tr("修改后需重启游戏生效。"))
	var dm = get_node_or_null("/root/DebugMenu")
	var enabled: bool = dm != null and bool(dm.is_enabled())
	_add_note(box, tr("调试菜单当前是否启用：%s") % (tr("是") if enabled else tr("否")))
	var version := str(ProjectSettings.get_setting("application/config/version", "0.1.0"))
	_add_note(box, tr("版本：%s") % version)


# ── 键位 ──────────────────────────────────────────────────────────

func _build_keybinds_tab(box: VBoxContainer) -> void:
	_add_note(box, tr("点击键位后按下新按键；Esc 取消。"))
	for act in Keybinds.ACTIONS:
		var action := str(act["action"])
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var lbl := Label.new()
		lbl.text = Keybinds.action_label(action)
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(lbl)
		var key_btn := Button.new()
		key_btn.text = _rebind_button_text(action)
		key_btn.custom_minimum_size = Vector2(160, 30)
		key_btn.focus_mode = Control.FOCUS_NONE
		key_btn.pressed.connect(_on_rebind_pressed.bind(action))
		row.add_child(key_btn)
		var reset_btn := Button.new()
		reset_btn.text = tr("重置")
		reset_btn.custom_minimum_size = Vector2(72, 30)
		reset_btn.focus_mode = Control.FOCUS_NONE
		reset_btn.pressed.connect(_on_reset_action_pressed.bind(action))
		row.add_child(reset_btn)
		box.add_child(row)
		_rebind_buttons[action] = key_btn
	var reset_all_btn := _make_button(tr("全部恢复默认"), _on_reset_all_pressed)
	reset_all_btn.custom_minimum_size = Vector2(0, 32)
	box.add_child(reset_all_btn)


func _rebind_button_text(action: String) -> String:
	if _capturing_action == action:
		return tr("请按键…")
	return Keybinds.key_text(action)


func _on_rebind_pressed(action: String) -> void:
	if _capturing_action == action:
		_capturing_action = ""
		_set_status("")
		_refresh_rebind_buttons()
		return
	_capturing_action = action
	_set_status(tr("按 Esc 取消"))
	_refresh_rebind_buttons()


func _handle_capture_key(keycode: int) -> void:
	var action := _capturing_action
	if keycode == KEY_ESCAPE:
		_capturing_action = ""
		_set_status(tr("已取消"))
		_refresh_rebind_buttons()
		return
	if not Keybinds.is_rebindable(keycode):
		_set_status(tr("该按键不能绑定，请按其他键"))
		return
	var conflict := Keybinds.find_conflict(action, keycode)
	Keybinds.set_keycode(action, keycode)
	_capturing_action = ""
	if conflict != "" and conflict != action:
		_set_status(tr("已与「%s」互换键位") % Keybinds.action_label(conflict))
	else:
		_set_status("")
	_refresh_rebind_buttons()


func _on_reset_action_pressed(action: String) -> void:
	Keybinds.reset_action(action)
	_set_status("")


func _on_reset_all_pressed() -> void:
	Keybinds.reset_all()
	_set_status(tr("已恢复默认设置"))


func _refresh_rebind_buttons() -> void:
	for action in _rebind_buttons:
		var btn = _rebind_buttons[action]
		if btn != null and is_instance_valid(btn):
			btn.text = _rebind_button_text(str(action))


# ── 关于 ──────────────────────────────────────────────────────────

func _build_about_tab(box: VBoxContainer) -> void:
	var version := str(ProjectSettings.get_setting("application/config/version", "0.1.0"))
	_add_note(box, tr("版本：%s") % version)
	_add_note(box, tr("Godot 版本：%s") % str(Engine.get_version_info().get("string", "?")))

	var open_btn := _make_button(tr("打开用户数据目录"), _on_open_user_dir)
	box.add_child(open_btn)

	var confirm_row := HBoxContainer.new()
	confirm_row.add_theme_constant_override("separation", 8)
	confirm_row.visible = false
	_confirm_defaults_row = confirm_row
	var confirm_label := Label.new()
	confirm_label.text = tr("确认恢复默认？")
	confirm_row.add_child(confirm_label)
	var yes_btn := _make_button(tr("确认"), _do_restore_defaults)
	yes_btn.custom_minimum_size = Vector2(72, 30)
	confirm_row.add_child(yes_btn)
	var no_btn := _make_button(tr("取消"), func(): confirm_row.visible = false)
	no_btn.custom_minimum_size = Vector2(72, 30)
	confirm_row.add_child(no_btn)
	box.add_child(confirm_row)

	var restore_btn := _make_button(tr("恢复默认设置"), func(): confirm_row.visible = true)
	box.add_child(restore_btn)

	var check_btn := _make_button(tr("检查更新"), _on_check_updates)
	box.add_child(check_btn)


func _on_check_updates() -> void:
	_set_status(tr("正在检查更新…"))
	if not UpdateChecker.update_available.is_connected(_on_update_found):
		UpdateChecker.update_available.connect(_on_update_found)
	if not UpdateChecker.up_to_date.is_connected(_on_update_none):
		UpdateChecker.up_to_date.connect(_on_update_none)
	if not UpdateChecker.check_failed.is_connected(_on_update_failed):
		UpdateChecker.check_failed.connect(_on_update_failed)
	if not UpdateChecker.check_now(true):
		_set_status(tr("正在检查更新…（已有检查在进行中）"))


func _disconnect_update_signals() -> void:
	if UpdateChecker.update_available.is_connected(_on_update_found):
		UpdateChecker.update_available.disconnect(_on_update_found)
	if UpdateChecker.up_to_date.is_connected(_on_update_none):
		UpdateChecker.up_to_date.disconnect(_on_update_none)
	if UpdateChecker.check_failed.is_connected(_on_update_failed):
		UpdateChecker.check_failed.disconnect(_on_update_failed)


func _on_update_found(info: Dictionary) -> void:
	_disconnect_update_signals()
	if not is_inside_tree():
		return
	var v := str(info.get("version", ""))
	_set_status(tr("发现新版本 v%s") % v)
	UpdatePanel.open(self, info)


func _on_update_none(current: String, _latest: String) -> void:
	_disconnect_update_signals()
	if not is_inside_tree():
		return
	_set_status(tr("已是最新版本（v%s）") % current)


func _on_update_failed(msg: String) -> void:
	_disconnect_update_signals()
	if not is_inside_tree():
		return
	_set_status(tr("检查更新失败：%s") % msg)


func _on_open_user_dir() -> void:
	var os_name := OS.get_name()
	if os_name == "Android" or os_name == "iOS" or os_name == "Web" or DisplayServer.get_name() == "headless":
		_set_status(tr("当前平台不支持"))
		return
	var dir := OS.get_user_data_dir()
	var err := OS.shell_open(dir)
	if err != OK:
		_set_status(tr("当前平台不支持"))
		return
	_set_status(tr("已打开用户数据目录：%s") % dir)


func _do_restore_defaults() -> void:
	Settings.reset_all()
	# reset_all 只改值与发 changed；显示类（全屏/分辨率/vsync/帧率上限/置顶）要显式应用到窗口
	Settings.apply_display()
	if _confirm_defaults_row != null and is_instance_valid(_confirm_defaults_row):
		_confirm_defaults_row.visible = false
	_refresh_controls()
	_set_status(tr("已恢复默认设置"))


# ── 刷新 ──────────────────────────────────────────────────────────

func _refresh_controls() -> void:
	for entry in _check_controls:
		var cb = entry["node"]
		if cb != null and is_instance_valid(cb):
			cb.set_pressed_no_signal(bool(Settings.get_value(str(entry["key"]))))
	for entry in _option_controls:
		var ob = entry["node"]
		if ob == null or not is_instance_valid(ob):
			continue
		var cur = Settings.get_value(str(entry["key"]))
		var values: Array = entry["values"]
		for i in range(values.size()):
			if _values_equal(values[i], cur):
				ob.select(i)
				break
	# 文本设置（联机页两个 LineEdit）也要跟值同步，否则「恢复默认」后输入框还留着旧值，
	# 再点「应用」就把旧值写回去了
	if _relay_edit != null and is_instance_valid(_relay_edit):
		_relay_edit.text = str(Settings.get_value("relay_url"))
	if _ip_edit != null and is_instance_valid(_ip_edit):
		_ip_edit.text = str(Settings.get_value("last_host_ip"))


func _set_status(text: String) -> void:
	if _status_label != null and is_instance_valid(_status_label):
		_status_label.text = text

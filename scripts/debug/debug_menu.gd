extends CanvasLayer

## 调试菜单（autoload DebugMenu）— 右上角按钮 + F3 切换面板，任意场景/任意 UI 之上。
## 开启策略：
##   - 调试构建（编辑器运行 / CI / headless）默认开启；release 导出默认关闭。
##   - 启动参数 --debug-menu 强制开启，--no-debug-menu 强制关闭（两者同时出现时关闭优先）。
##   - 关闭时：不创建任何 UI、不挂 Logger，完全无副作用。
## 在 beta release 里临时打开：把下方 DEBUG_IN_RELEASE 改成 true 重新导出即可。

const DEBUG_IN_RELEASE := false

const BUTTON_TEXT := "调试"
const BUTTON_SIZE := Vector2(72, 30)
## 按钮位置：贴右边、置于 HandManager 右上角按钮组（下一阶段/结束回合/取消部署，y 8..~112）之下，
## 避免盖住那三个按钮的点击区域（之前 y=26 直接压住「下一阶段」「结束回合」）。
const BUTTON_Y := 118.0
const PANEL_WIDTH := 430.0
const PANEL_HEIGHT := 580.0
const PANEL_TOP := 154.0
const MAX_HISTORY := 50
const REFRESH_INTERVAL := 0.5

var button: Button = null
var panel: PanelContainer = null

var _enabled := false
var _open := false
var _root: Control = null
var _log: DebugLog = null

var _state_label: Label = null
var _status: Label = null
var _cmd_input: LineEdit = null
var _cmd_output: Label = null
var _give_input: LineEdit = null
var _reveal_check: CheckButton = null

var _log_view: RichTextLabel = null
var _autoscroll_check: CheckBox = null
var _errors_only_check: CheckBox = null

var _timescale_label: Label = null

var _cmd_history: Array[String] = []
var _cmd_history_index := 0
var _refresh_accum := 0.0
var _log_view_lines := 0   # 日志视图当前已追加的行数（超过缓冲上限两倍就重建）


func _init() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	_enabled = _should_enable()
	if not _enabled:
		set_process(false)
		return
	_log = DebugLog.new()
	_log.max_entries = DebugLog.DEFAULT_MAX_ENTRIES
	_log.start()
	_log.entry_added.connect(_on_log_entry_added)
	_build_ui()
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(_relayout):
		vp.size_changed.connect(_relayout)
	_relayout()


func _exit_tree() -> void:
	if _log != null:
		_log.stop()


static func _has_arg(args: PackedStringArray, flag: String) -> bool:
	for a in args:
		if str(a) == flag:
			return true
	return false


func _should_enable() -> bool:
	var user_args := OS.get_cmdline_user_args()
	var all_args := OS.get_cmdline_args()
	if _has_arg(user_args, "--no-debug-menu") or _has_arg(all_args, "--no-debug-menu"):
		return false
	if _has_arg(user_args, "--debug-menu") or _has_arg(all_args, "--debug-menu"):
		return true
	var settings = get_node_or_null("/root/Settings")
	if settings != null and not bool(settings.get_value("debug_button")):
		return false
	return OS.is_debug_build() or DEBUG_IN_RELEASE


## ── 公开方法（测试 / 其他代码调用）──

func is_enabled() -> bool:
	return _enabled


func get_log() -> DebugLog:
	return _log


func toggle() -> void:
	if not _enabled:
		return
	set_open(not _open)


func set_open(open: bool) -> void:
	if not _enabled:
		return
	_open = open
	if panel != null:
		panel.visible = _open
	if _open:
		_refresh_state_label()
		_update_timescale_label()
		_rebuild_log_view()
		_sync_reveal_check()
		_relayout()
	else:
		# 关闭面板时释放输入框焦点：否则（隐藏的）命令框仍持有焦点，
		# HandManager 的输入框焦点保护会让战斗快捷键（Space/Enter/1-5）一直失效。
		_release_input_focus()


func _release_input_focus() -> void:
	for le in [_cmd_input, _give_input]:
		if le != null and is_instance_valid(le) and le.has_focus():
			le.release_focus()


func run_command(text: String) -> String:
	if not _enabled:
		return tr("调试菜单未启用（release 构建或 --no-debug-menu）")
	var trimmed := text.strip_edges()
	if trimmed == "" or trimmed.begins_with("#"):
		return ""
	var tm := _get_turn_manager()
	var result := DebugOps.run_command(tm, trimmed)
	_set_status(result)
	if _log != null:
		_log.add_event("cmd", trimmed)
		if result != "":
			_log.add_event("out", result)
	if _cmd_output != null:
		_cmd_output.text = tr("输出：") + (result if result != "" else tr("（空）"))
	if _open:
		_refresh_state_label()
		# 命令可能改了日志（logs clear）或迷雾勾选状态（reveal / 换场景），同步一次视图
		_rebuild_log_view()
		_sync_reveal_check()
	_update_timescale_label()
	return result


func _input(event: InputEvent) -> void:
	if not _enabled:
		return
	if event is InputEventKey and InputMap.has_action("debug_menu_toggle"):
		if event.is_action_pressed("debug_menu_toggle"):
			toggle()
			get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if not _enabled or not _open or panel == null or not panel.visible:
		return
	_refresh_accum += delta
	if _refresh_accum >= REFRESH_INTERVAL:
		_refresh_accum = 0.0
		_refresh_state_label()


## ── UI 构建（全部代码构建，不改 .tscn）──

func _build_ui() -> void:
	_root = Control.new()
	_root.name = "DebugRoot"
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	button = Button.new()
	button.name = "DebugButton"
	button.text = tr(BUTTON_TEXT)
	button.custom_minimum_size = BUTTON_SIZE
	button.size = BUTTON_SIZE
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.pressed.connect(_on_debug_button_pressed)
	_root.add_child(button)

	panel = PanelContainer.new()
	panel.name = "DebugPanel"
	panel.visible = false
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.clip_contents = true
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.07, 0.09, 0.94)
	panel.add_theme_stylebox_override("panel", sb)
	_root.add_child(panel)

	var margin := MarginContainer.new()
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 8)
	panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(vbox)

	var tabs := TabContainer.new()
	tabs.name = "Tabs"
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.custom_minimum_size = Vector2(0, 180)
	vbox.add_child(tabs)
	_build_status_tab(tabs)
	_build_game_tab(tabs)
	_build_log_tab(tabs)
	_build_system_tab(tabs)

	# ── 命令输入 ──
	var cmd_row := HBoxContainer.new()
	cmd_row.add_theme_constant_override("separation", 6)
	vbox.add_child(cmd_row)
	_cmd_input = LineEdit.new()
	_cmd_input.placeholder_text = tr("输入命令（help 查看帮助）")
	_cmd_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cmd_input.custom_minimum_size = Vector2(0, 30)
	_cmd_input.text_submitted.connect(_on_cmd_submitted)
	_cmd_input.gui_input.connect(_on_cmd_input_gui_input)
	cmd_row.add_child(_cmd_input)
	var run_btn := _make_button(tr("执行"), _on_run_button_pressed)
	run_btn.custom_minimum_size = Vector2(56, 30)
	cmd_row.add_child(run_btn)

	_cmd_output = Label.new()
	_cmd_output.text = tr("输出：—")
	_cmd_output.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_cmd_output.max_lines_visible = 4
	_cmd_output.add_theme_font_size_override("font_size", 11)
	_cmd_output.add_theme_color_override("font_color", Color(0.75, 0.85, 0.95))
	_cmd_output.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_child(_cmd_output)

	_status = Label.new()
	_status.text = tr("就绪")
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.max_lines_visible = 4
	_status.add_theme_font_size_override("font_size", 11)
	_status.add_theme_color_override("font_color", Color(1.0, 0.85, 0.5))
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_child(_status)


func _make_button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 30)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	return b


func _cmd_button(text: String, cmd: String) -> Button:
	return _make_button(text, func(): _on_action_pressed(cmd))


func _on_action_pressed(cmd: String) -> void:
	run_command(cmd)


func _new_scroll_tab(tabs: TabContainer, title: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = title
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 4)
	scroll.add_child(box)
	return box


func _new_plain_tab(tabs: TabContainer, title: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = title
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 4)
	tabs.add_child(box)
	return box


func _make_section(box: VBoxContainer, title: String) -> HFlowContainer:
	var lbl := Label.new()
	lbl.text = title
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.add_theme_color_override("font_color", Color(1.0, 0.78, 0.3))
	box.add_child(lbl)
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 4)
	flow.add_theme_constant_override("v_separation", 4)
	box.add_child(flow)
	return flow


## ── 状态分栏 ──

func _build_status_tab(tabs: TabContainer) -> void:
	var box := _new_scroll_tab(tabs, tr("状态"))
	_state_label = Label.new()
	_state_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_state_label.add_theme_font_size_override("font_size", 11)
	_state_label.add_theme_color_override("font_color", Color(0.85, 0.9, 0.95))
	_state_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_state_label.text = tr("（等待刷新…）")
	box.add_child(_state_label)
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 4)
	row.add_theme_constant_override("v_separation", 4)
	box.add_child(row)
	row.add_child(_make_button(tr("刷新"), func(): _refresh_state_label()))
	row.add_child(_make_button(tr("复制状态"), func(): _copy_status(false)))
	row.add_child(_make_button(tr("复制状态 JSON"), func(): _copy_status(true)))


func _copy_status(json_mode: bool) -> void:
	var st := _current_state()
	if st == null:
		_set_status(tr("错误：当前不在对局中"))
		return
	var txt := DebugOps.state_json(st) if json_mode else DebugOps.state_summary(st)
	if DisplayServer.get_name() == "headless":
		_set_status(tr("提示：headless 模式不支持剪贴板"))
		return
	DisplayServer.clipboard_set(txt)
	_set_status(tr("已复制%s到剪贴板") % (tr("状态 JSON") if json_mode else tr("状态")))
	if _log != null:
		_log.add_event("ui", tr("复制%s") % (tr("状态 JSON") if json_mode else tr("状态")))


## ── 对局分栏 ──

func _build_game_tab(tabs: TabContainer) -> void:
	var box := _new_scroll_tab(tabs, tr("对局"))

	var flow_res := _make_section(box, tr("资源"))
	for item in [
		["P1 +10 G", "addres G 10 p1"],
		["P1 +10 K", "addres K 10 p1"],
		["P1 +10 Z", "addres Z 10 p1"],
		["P2 +10 G", "addres G 10 p2"],
		["P2 +10 K", "addres K 10 p2"],
		["P2 +10 Z", "addres Z 10 p2"],
		[tr("双方资源 999"), "rich all"],
		[tr("资源清零"), "poor all"],
	]:
		flow_res.add_child(_cmd_button(str(item[0]), str(item[1])))

	var flow_turn := _make_section(box, tr("回合"))
	flow_turn.add_child(_cmd_button(tr("跳过阶段"), "skip"))
	flow_turn.add_child(_cmd_button(tr("强制结束回合"), "endturn"))
	flow_turn.add_child(_make_button(tr("回合+1"), func(): _action_turn_plus()))
	flow_turn.add_child(_make_button(tr("切换行动方"), func(): _action_switch_player()))
	flow_turn.add_child(_cmd_button(tr("阶段→purchase"), "phase purchase"))
	flow_turn.add_child(_cmd_button(tr("阶段→deploy"), "phase deploy"))
	flow_turn.add_child(_cmd_button(tr("阶段→action"), "phase action"))

	var flow_unit := _make_section(box, tr("单位"))
	flow_unit.add_child(_cmd_button(tr("治疗全部"), "heal all"))
	flow_unit.add_child(_make_button(tr("击杀敌方"), func(): _action_kill_enemy()))
	flow_unit.add_child(_cmd_button(tr("清空棋盘"), "clearboard"))
	flow_unit.add_child(_cmd_button(tr("全体 +2/+2"), "buff 2 2 all"))

	var flow_card := _make_section(box, tr("卡牌"))
	flow_card.add_child(_make_button(tr("给当前玩家随机卡"), func(): _action_give_random()))
	var give_row := HBoxContainer.new()
	give_row.add_theme_constant_override("separation", 4)
	box.add_child(give_row)
	_give_input = LineEdit.new()
	_give_input.placeholder_text = tr("card_id（给当前玩家）")
	_give_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_give_input.custom_minimum_size = Vector2(0, 30)
	_give_input.text_submitted.connect(func(_t): _action_give_input())
	give_row.add_child(_give_input)
	give_row.add_child(_make_button(tr("给卡"), func(): _action_give_input()))

	var flow_win := _make_section(box, tr("胜负"))
	flow_win.add_child(_cmd_button(tr("P1 胜"), "win 1"))
	flow_win.add_child(_cmd_button(tr("P2 胜"), "win 2"))
	flow_win.add_child(_cmd_button(tr("取消胜负"), "nowin"))

	var flow_fog := _make_section(box, tr("阶段/迷雾"))
	_reveal_check = CheckButton.new()
	_reveal_check.text = tr("迷雾全开")
	_reveal_check.focus_mode = Control.FOCUS_NONE
	_reveal_check.toggled.connect(func(on: bool): _on_action_pressed("reveal %s" % ("on" if on else "off")))
	flow_fog.add_child(_reveal_check)

	var flow_ai := _make_section(box, "AI")
	flow_ai.add_child(_cmd_button(tr("暂停"), "ai pause"))
	flow_ai.add_child(_cmd_button(tr("继续"), "ai resume"))
	for sp in [[tr("速度 0"), "ai speed 0"], [tr("速度 0.05"), "ai speed 0.05"], [tr("速度 0.2"), "ai speed 0.2"], [tr("速度 0.5"), "ai speed 0.5"]]:
		flow_ai.add_child(_cmd_button(str(sp[0]), str(sp[1])))
	flow_ai.add_child(_cmd_button(tr("AI 日志开"), "ai log on"))
	flow_ai.add_child(_cmd_button(tr("AI 日志关"), "ai log off"))
	flow_ai.add_child(_cmd_button(tr("难度 easy"), "ai diff easy"))
	flow_ai.add_child(_cmd_button(tr("难度 normal"), "ai diff normal"))
	flow_ai.add_child(_cmd_button(tr("难度 hard"), "ai diff hard"))


func _action_turn_plus() -> void:
	var st := _current_state()
	if st == null:
		_set_status(tr("错误：当前不在对局中"))
		return
	run_command("turn %d" % (st.turn + 1))


func _action_switch_player() -> void:
	var st := _current_state()
	if st == null:
		_set_status(tr("错误：当前不在对局中"))
		return
	run_command("player %d" % (2 if st.active_player_index == 0 else 1))


func _action_kill_enemy() -> void:
	var st := _current_state()
	if st == null:
		_set_status(tr("错误：当前不在对局中"))
		return
	var enemy := 1 - _viewer_idx(st)
	run_command("killall p%d" % (enemy + 1))


func _action_give_random() -> void:
	var st := _current_state()
	if st == null:
		_set_status(tr("错误：当前不在对局中"))
		return
	var ids: Array = CardDataLoader.cards.keys()
	if ids.is_empty():
		_set_status(tr("错误：卡牌数据为空"))
		return
	var cid := str(ids[randi() % ids.size()])
	run_command("give %s p%d" % [cid, st.active_player_index + 1])


func _action_give_input() -> void:
	var st := _current_state()
	if st == null:
		_set_status(tr("错误：当前不在对局中"))
		return
	var cid := _give_input.text.strip_edges() if _give_input != null else ""
	if cid == "":
		_set_status(tr("错误：请先输入 card_id"))
		return
	run_command("give %s p%d" % [cid, st.active_player_index + 1])


## ── 日志分栏 ──

func _build_log_tab(tabs: TabContainer) -> void:
	var box := _new_plain_tab(tabs, tr("日志"))
	var top := HFlowContainer.new()
	top.add_theme_constant_override("h_separation", 4)
	top.add_theme_constant_override("v_separation", 4)
	box.add_child(top)
	_autoscroll_check = CheckBox.new()
	_autoscroll_check.text = tr("自动滚动")
	_autoscroll_check.button_pressed = true
	_autoscroll_check.focus_mode = Control.FOCUS_NONE
	_autoscroll_check.toggled.connect(func(on: bool):
		if _log_view != null:
			_log_view.scroll_following = on
	)
	top.add_child(_autoscroll_check)
	_errors_only_check = CheckBox.new()
	_errors_only_check.text = tr("仅错误")
	_errors_only_check.button_pressed = false
	_errors_only_check.focus_mode = Control.FOCUS_NONE
	_errors_only_check.toggled.connect(func(_on: bool): _rebuild_log_view())
	top.add_child(_errors_only_check)
	top.add_child(_make_button(tr("清空"), func(): _action_clear_logs()))
	top.add_child(_make_button(tr("复制全部"), func(): _action_copy_logs()))
	top.add_child(_make_button(tr("导出"), func(): _action_export_logs()))

	_log_view = RichTextLabel.new()
	_log_view.bbcode_enabled = false
	_log_view.scroll_active = true
	_log_view.scroll_following = true
	_log_view.selection_enabled = true
	_log_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log_view.custom_minimum_size = Vector2(0, 120)
	_log_view.add_theme_font_size_override("normal_font_size", 11)
	box.add_child(_log_view)


func _append_log_line(entry: Dictionary) -> void:
	if _log_view == null:
		return
	var text := str(entry.get("text", ""))
	var is_err := bool(entry.get("error", false))
	var sev := str(entry.get("severity", "normal"))
	if _errors_only_check != null and _errors_only_check.button_pressed and not is_err:
		return
	var color := Color(0.9, 0.9, 0.9)
	if is_err or sev == "error":
		color = Color(1.0, 0.4, 0.4)
	elif sev == "warning":
		color = Color(1.0, 0.85, 0.35)
	elif sev == "event":
		color = Color(0.55, 0.85, 1.0)
	var line := "[%s] %s\n" % [str(entry.get("ts", "")), text]
	_log_view.push_color(color)
	_log_view.add_text(line)
	_log_view.pop()


func _rebuild_log_view() -> void:
	if _log_view == null or _log == null:
		return
	_log_view.clear()
	_log_view_lines = 0
	for e in _log.entries:
		_append_log_line(e)
	if _autoscroll_check != null and _autoscroll_check.button_pressed:
		_log_view.scroll_to_line(maxi(0, _log_view.get_line_count() - 1))


func _on_log_entry_added(entry: Dictionary) -> void:
	if not _enabled or not _open or _log_view == null:
		return
	_append_log_line(entry)
	_log_view_lines += 1
	# RichTextLabel 的文本只增不减，而 DebugLog 的 entries 是固定上限的环形缓冲；
	# 攒到缓冲上限两倍就整表重建，避免两边越差越多、面板文本无限增长。
	var cap := maxi(50, (_log.max_entries if _log != null else 500) * 2)
	if _log_view_lines > cap:
		_rebuild_log_view()


func _action_clear_logs() -> void:
	if _log != null:
		_log.clear()
		_log.add_event("ui", tr("清空日志"))
	_rebuild_log_view()
	_set_status(tr("日志已清空"))


func _action_copy_logs() -> void:
	var txt := _log.format_text(false) if _log != null else ""
	if DisplayServer.get_name() == "headless":
		_set_status(tr("提示：headless 模式不支持剪贴板"))
		return
	DisplayServer.clipboard_set(txt)
	_set_status(tr("已复制日志到剪贴板（%d 字符）") % txt.length())


func _action_export_logs() -> void:
	if _log == null:
		return
	var dir := "user://debug_logs"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var dt := Time.get_datetime_dict_from_system()
	var fname := "debug_%04d%02d%02d_%02d%02d%02d.log" % [
		int(dt.get("year", 0)), int(dt.get("month", 0)), int(dt.get("day", 0)),
		int(dt.get("hour", 0)), int(dt.get("minute", 0)), int(dt.get("second", 0)),
	]
	var path := dir + "/" + fname
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_set_status(tr("导出失败：无法写入 %s") % path)
		return
	f.store_string(_log.format_text(false))
	f.close()
	var abs_path := ProjectSettings.globalize_path(path)
	_set_status(tr("日志已导出：%s") % abs_path)
	_log.add_event("ui", tr("导出日志到 ") + abs_path)


## ── 系统分栏 ──

func _build_system_tab(tabs: TabContainer) -> void:
	var box := _new_scroll_tab(tabs, tr("系统"))

	var flow_ts := _make_section(box, tr("时间缩放"))
	_timescale_label = Label.new()
	_timescale_label.text = tr("当前：%sx") % str(Engine.time_scale)
	_timescale_label.add_theme_font_size_override("font_size", 11)
	_timescale_label.add_theme_color_override("font_color", Color(0.8, 0.9, 1.0))
	flow_ts.add_child(_timescale_label)
	for item in [
		["0.25x", "timescale 0.25"],
		["0.5x", "timescale 0.5"],
		["1x", "timescale 1"],
		["2x", "timescale 2"],
		["4x", "timescale 4"],
	]:
		flow_ts.add_child(_cmd_button(str(item[0]), str(item[1])))

	var flow_banner := _make_section(box, tr("Beta 横幅"))
	flow_banner.add_child(_cmd_button(tr("显示"), "banner on"))
	flow_banner.add_child(_cmd_button(tr("隐藏"), "banner off"))

	var flow_scene := _make_section(box, tr("场景跳转"))
	flow_scene.add_child(_cmd_button(tr("主菜单"), "scene menu"))
	flow_scene.add_child(_cmd_button(tr("战斗"), "scene battle"))
	flow_scene.add_child(_cmd_button(tr("卡组编辑"), "scene deck"))
	flow_scene.add_child(_cmd_button(tr("重新加载当前场景"), "reload"))

	var flow_misc := _make_section(box, tr("其他"))
	flow_misc.add_child(_cmd_button(tr("截图"), "shot"))
	flow_misc.add_child(_cmd_button(tr("复制日志"), "copy log"))
	flow_misc.add_child(_cmd_button(tr("检查更新"), "update"))
	flow_misc.add_child(_make_button(tr("打开用户数据目录"), func(): _action_open_user_dir()))
	flow_misc.add_child(_cmd_button(tr("退出游戏"), "quit"))

	var note := Label.new()
	note.text = tr("F3 切换面板；启动参数 --debug-menu / --no-debug-menu；命令输入 help 查看全部命令。")
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_font_size_override("font_size", 11)
	note.add_theme_color_override("font_color", Color(0.65, 0.7, 0.75))
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(note)


func _action_open_user_dir() -> void:
	var os_name := OS.get_name()
	if os_name == "Android" or os_name == "iOS" or os_name == "Web" or DisplayServer.get_name() == "headless":
		_set_status(tr("提示：当前平台不支持直接打开目录（%s）") % os_name)
		return
	var dir := OS.get_user_data_dir()
	var err := OS.shell_open(dir)
	if err != OK:
		_set_status(tr("打开用户数据目录失败（错误码 %d）：%s") % [err, dir])
		return
	_set_status(tr("已打开用户数据目录：%s") % dir)
	if _log != null:
		_log.add_event("ui", tr("打开用户数据目录"))


## ── 命令输入 / 历史 ──

func _on_cmd_submitted(text: String) -> void:
	_execute_input(text)


func _on_run_button_pressed() -> void:
	if _cmd_input != null:
		_execute_input(_cmd_input.text)


func _execute_input(text: String) -> void:
	var trimmed := text.strip_edges()
	if trimmed == "":
		return
	_add_history(trimmed)
	if _cmd_input != null:
		_cmd_input.text = ""
	run_command(trimmed)


func _add_history(text: String) -> void:
	if _cmd_history.is_empty() or _cmd_history[_cmd_history.size() - 1] != text:
		_cmd_history.append(text)
		if _cmd_history.size() > MAX_HISTORY:
			_cmd_history.pop_front()
	_cmd_history_index = _cmd_history.size()


func _on_cmd_input_gui_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	if key.keycode == KEY_ESCAPE:
		# Esc 离开命令框（释放焦点后战斗快捷键恢复）；不关面板
		if _cmd_input != null:
			_cmd_input.release_focus()
		_cmd_input.accept_event()
		return
	if key.keycode == KEY_UP:
		if _cmd_history.is_empty() or _cmd_input == null:
			return
		_cmd_history_index = maxi(0, _cmd_history_index - 1)
		_cmd_input.text = _cmd_history[_cmd_history_index]
		_cmd_input.caret_column = _cmd_input.text.length()
		_cmd_input.accept_event()
	elif key.keycode == KEY_DOWN:
		if _cmd_history.is_empty() or _cmd_input == null:
			return
		_cmd_history_index = mini(_cmd_history.size(), _cmd_history_index + 1)
		if _cmd_history_index >= _cmd_history.size():
			_cmd_input.text = ""
		else:
			_cmd_input.text = _cmd_history[_cmd_history_index]
		_cmd_input.caret_column = _cmd_input.text.length()
		_cmd_input.accept_event()


## ── 布局 ──

func _on_debug_button_pressed() -> void:
	toggle()


## 面板里的「迷雾全开」勾选框与真实 board.reveal_all 同步（命令 reveal on/off、换场景后回填）
func _sync_reveal_check() -> void:
	if _reveal_check == null:
		return
	var tree := get_tree()
	var scene := tree.current_scene if tree != null else null
	var b := scene as Board
	_reveal_check.set_pressed_no_signal(b != null and b.reveal_all)


func _relayout() -> void:
	if not _enabled or _root == null:
		return
	var vs := Vector2(1152, 648)
	var vp := get_viewport()
	if vp != null:
		vs = vp.get_visible_rect().size
	if vs.x < 100.0 or vs.y < 100.0:
		vs = Vector2(1152, 648)
	_root.position = Vector2.ZERO
	_root.size = vs
	if button != null:
		button.size = BUTTON_SIZE
		button.position = Vector2(maxf(0.0, vs.x - BUTTON_SIZE.x - 8.0), BUTTON_Y)
	if panel != null:
		var w := minf(PANEL_WIDTH, maxf(200.0, vs.x - 16.0))
		var h := minf(PANEL_HEIGHT, maxf(120.0, vs.y - PANEL_TOP - 8.0))
		panel.size = Vector2(w, h)
		panel.position = Vector2(maxf(0.0, vs.x - w - 8.0), PANEL_TOP)


## ── 状态收集 ──

func _set_status(text: String) -> void:
	if _status != null:
		_status.text = text


func _get_turn_manager() -> TurnManager:
	var gm := get_node_or_null("/root/GameManager")
	if gm == null:
		return null
	var tm_v = gm.get("turn_manager")
	if tm_v is TurnManager and is_instance_valid(tm_v):
		return tm_v as TurnManager
	return null


func _current_state() -> BattleState:
	var tm := _get_turn_manager()
	if tm == null:
		return null
	return tm.battle_state


func _viewer_idx(st: BattleState) -> int:
	var nm := get_node_or_null("/root/NetworkManager")
	if nm != null and bool(nm.get("is_network_game")):
		var lpi_v = nm.get("local_player_idx")
		return int(lpi_v) if lpi_v != null else 0
	var gm := get_node_or_null("/root/GameManager")
	if gm != null:
		var ai_v = gm.get("ai_player_idx")
		var ai_idx := int(ai_v) if ai_v != null else -1
		if ai_idx >= 0:
			return 1 - ai_idx
	return st.active_player_index


func _winner_text(winner: int) -> String:
	if winner == -1:
		return tr("无")
	return "P%d" % (winner + 1)


func _count_units(st: BattleState) -> int:
	var n := 0
	for layer in ["ground", "air"]:
		for r in range(st.board.rows):
			for c in range(st.board.cols):
				if st.board.get_unit(r, c, layer) != null:
					n += 1
	return n


func _game_info_text() -> String:
	var gm := get_node_or_null("/root/GameManager")
	if gm == null:
		return tr("GameManager: （缺失）")
	var mode_val = gm.get("game_mode")
	var mode_int := int(mode_val) if mode_val != null else -1
	var mode_name := str(mode_val)
	match mode_int:
		0:
			mode_name = "LOCAL"
		1:
			mode_name = "HOST"
		2:
			mode_name = "CLIENT"
	return tr("模式: %s  AI 玩家: %s  难度: %s") % [
		mode_name, str(gm.get("ai_player_idx")), str(gm.get("ai_difficulty"))
	]


func _network_info_text() -> String:
	var nm := get_node_or_null("/root/NetworkManager")
	if nm == null:
		return tr("NetworkManager: （缺失）")
	var mode_val = nm.get("mode")
	var mode_int := int(mode_val) if mode_val != null else -1
	var mode_names := ["IDLE", "HOSTING", "JOINING", "IN_GAME"]
	var mn: String = mode_names[mode_int] if mode_int >= 0 and mode_int < mode_names.size() else str(mode_val)
	var lpi_v = nm.get("local_player_idx")
	var lpi := int(lpi_v) if lpi_v != null else 0
	var room_v = nm.get("_relay_room")
	var room := str(room_v) if room_v != null else ""
	return tr("联网: %s  mode: %s  本地: P%d  对手离开: %s  房间: %s") % [
		str(nm.get("is_network_game")), mn, lpi + 1, str(nm.get("opponent_left")),
		room if room != "" else "—"
	]


func _find_ai_in(node: Node) -> Node:
	if node == null:
		return null
	if node is AIDirector:
		return node
	for child in node.get_children():
		var f := _find_ai_in(child)
		if f != null:
			return f
	return null


func _find_ai_node() -> Node:
	var tree := get_tree()
	if tree == null:
		return null
	var cur := _find_ai_in(tree.current_scene)
	if cur != null:
		return cur
	return _find_ai_in(tree.root)


func _ai_info_text() -> String:
	var ai := _find_ai_node()
	if ai == null:
		return tr("AIDirector: 未找到（非 AI 对局）")
	var paused := false
	if ai.has_method("is_paused"):
		paused = bool(ai.call("is_paused"))
	return tr("存在: %s  interval: %s  paused: %s  debug_log: %s  difficulty: %s") % [
		str(ai.name), str(ai.get("action_interval")), str(paused),
		str(ai.get("debug_log")), str(ai.get("difficulty"))
	]


func _update_timescale_label() -> void:
	if _timescale_label != null:
		_timescale_label.text = tr("当前：%sx") % str(Engine.time_scale)


func _refresh_state_label() -> void:
	if _state_label == null:
		return
	var lines: Array[String] = []
	var fps := Engine.get_frames_per_second()
	var frame_ms := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	lines.append(tr("== 引擎 =="))
	lines.append(tr("FPS: %d  帧时间: %.2f ms") % [int(fps), frame_ms])
	lines.append(tr("内存: %.1f MB（峰值 %.1f MB）") % [
		OS.get_static_memory_usage() / 1048576.0,
		OS.get_static_memory_peak_usage() / 1048576.0,
	])
	lines.append(tr("对象: %d  节点: %d  孤儿节点: %d") % [
		int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
	])
	lines.append("Godot: %s" % str(Engine.get_version_info().get("string", "?")))
	lines.append(tr("OS: %s  构建: %s") % [OS.get_name(), "debug" if OS.is_debug_build() else "release"])
	var adapter := str(RenderingServer.get_video_adapter_name())
	if adapter == "":
		adapter = tr("（不可用/headless）")
	var method := str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "?"))
	lines.append(tr("渲染器: %s  显卡: %s") % [method, adapter])
	var vs := Vector2.ZERO
	if get_viewport() != null:
		vs = get_viewport().get_visible_rect().size
	lines.append(tr("视口: %d x %d") % [int(vs.x), int(vs.y)])
	var tree := get_tree()
	var scene: Node = tree.current_scene if tree != null else null
	if scene != null:
		lines.append(tr("场景: %s (%s)") % [str(scene.name), str(scene.scene_file_path)])
	else:
		lines.append(tr("场景: （无）"))

	lines.append("")
	lines.append(tr("== 对局 =="))
	lines.append(_game_info_text())
	lines.append(_network_info_text())
	var st := _current_state()
	if st == null:
		lines.append(tr("局面: （当前不在对局中）"))
	else:
		lines.append(tr("回合: %d  阶段: %s  行动方: P%d  winner: %s") % [
			st.turn, st.phase, st.active_player_index + 1, _winner_text(st.winner)
		])
		lines.append(tr("指纹: %s") % GameLogic.state_fingerprint(st))
		for i in range(st.players.size()):
			var p = st.players[i]
			var res: Dictionary = p.resources
			lines.append(tr("P%d: G=%s K=%s Z=%s 手牌=%d 牌库=%d 弃牌=%d 购买区=%d") % [
				i + 1, str(res.get("G", 0)), str(res.get("K", 0)), str(res.get("Z", 0)),
				p.hand.size(), p.deck.size(), p.discard.size(), p.purchase_zone.size()
			])
		lines.append(tr("棋盘单位数: %d") % _count_units(st))
		lines.append(tr("战线 front_control: %s") % str(st.front_control))

	lines.append("")
	lines.append("== AI ==")
	lines.append(_ai_info_text())

	lines.append("")
	lines.append(tr("== 日志 =="))
	if _log != null:
		lines.append(tr("条数: %d  错误: %d  上限: %d") % [
			_log.entries.size(), _log.count_errors(), _log.max_entries
		])
	else:
		lines.append(tr("未启用"))

	_state_label.text = "\n".join(lines)
	_update_timescale_label()

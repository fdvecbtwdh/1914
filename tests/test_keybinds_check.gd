extends Node

## 键位系统回归 — Keybinds autoload / InputMap 默认与重绑 / 冲突互换 / 持久化 / HandManager + DebugMenu 接线
## Run: godot --headless --path . res://tests/test_keybinds_scene.tscn
## 退出码 0 = 全部通过
## 注意：InputMap 动作按 physical_keycode 绑定；push_input 的合成事件同时设置
## keycode 与 physical_keycode（真实键盘事件两者都会填）。

const TMP_CFG := "user://test_keybinds_tmp.cfg"

var _failures := 0
var _checks := 0


func _ready() -> void:
	await _run_all()
	_cleanup()
	print("\n========== KEYBINDS TEST SUMMARY ==========")
	print("Checks: %d, Failures: %d" % [_checks, _failures])
	if _failures == 0:
		print("ALL KEYBINDS TESTS PASSED")
	else:
		printerr("%d KEYBINDS TEST(S) FAILED" % _failures)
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
	var dm = get_node_or_null("/root/DebugMenu")
	if dm != null and dm.has_method("set_open"):
		dm.set_open(false)
	Keybinds.reset_all(false)
	Settings.config_path = Settings.CONFIG_PATH
	Settings.reset_all(false)
	_remove_tmp()


func _push_key(kc: int) -> void:
	var ev := InputEventKey.new()
	ev.keycode = kc
	ev.physical_keycode = kc
	ev.pressed = true
	get_viewport().push_input(ev)


func _make_deck() -> Array[String]:
	var d: Array[String] = []
	for i in range(12):
		d.append("infantry_01")
	return d


func _run_all() -> void:
	await get_tree().process_frame
	_remove_tmp()
	Settings.config_path = TMP_CFG
	_setup_bindings()
	_test_defaults()
	_test_action_labels()
	_test_set_and_signal()
	_test_conflict_swap()
	_test_rebindable()
	_test_key_text()
	_test_persistence()
	await _test_hand_manager()
	_test_debug_menu()


func _setup_bindings() -> void:
	Keybinds.reset_all(false)


func _test_defaults() -> void:
	print("[defaults]")
	var kb = get_node_or_null("/root/Keybinds")
	_check(kb != null, "Keybinds autoload exists under /root")
	if kb == null:
		return
	_check(Keybinds.ACTIONS.size() == 10, "10 actions defined (got %d)" % Keybinds.ACTIONS.size())
	var defaults := {
		"select_card_1": KEY_1,
		"select_card_2": KEY_2,
		"select_card_3": KEY_3,
		"select_card_4": KEY_4,
		"select_card_5": KEY_5,
		"next_phase": KEY_SPACE,
		"end_turn": KEY_ENTER,
		"cancel": KEY_ESCAPE,
		"toggle_fullscreen": KEY_F11,
		"debug_menu_toggle": KEY_F3,
	}
	for act in defaults:
		_check(InputMap.has_action(act), "InputMap has action '%s'" % act)
		_check(Keybinds.get_keycode(act) == int(defaults[act]),
			"default keycode %s == %d (got %d)" % [act, int(defaults[act]), Keybinds.get_keycode(act)])
	var et: Array[int] = Keybinds.get_keycodes("end_turn")
	_check(et.has(KEY_ENTER) and et.has(KEY_KP_ENTER), "end_turn has KEY_ENTER + KEY_KP_ENTER (%s)" % str(et))
	_check(InputMap.action_get_events("end_turn").size() == 2, "end_turn has 2 InputMap events")
	_check(Keybinds.get_keycodes("next_phase").size() == 1, "next_phase has 1 event")
	var evs := InputMap.action_get_events("next_phase")
	var key_ev := evs[0] as InputEventKey
	_check(key_ev != null and int(key_ev.physical_keycode) == KEY_SPACE, "binding uses physical_keycode = KEY_SPACE")


func _test_action_labels() -> void:
	print("[action labels]")
	_check(Keybinds.action_label("next_phase") == I18n.t("下一阶段"), "action_label(next_phase) translated")
	_check(Keybinds.action_label("select_card_1") == I18n.t("选择卡牌 1"), "action_label(select_card_1) translated")
	_check(Keybinds.action_label("no_such") == "no_such", "unknown action_label falls back to action name")


func _test_set_and_signal() -> void:
	print("[set_keycode + bindings_changed]")
	var emitted: Array = []
	var cb := func(): emitted.append(true)
	Keybinds.bindings_changed.connect(cb)
	var ok: bool = Keybinds.set_keycode("next_phase", KEY_N, false)
	_check(ok, "set_keycode(next_phase, N) returns true")
	_check(Keybinds.get_keycode("next_phase") == KEY_N, "get_keycode(next_phase) == KEY_N")
	var evs := InputMap.action_get_events("next_phase")
	_check(evs.size() == 1 and int((evs[0] as InputEventKey).physical_keycode) == KEY_N,
		"InputMap events replaced by KEY_N")
	_check(emitted.size() == 1, "bindings_changed emitted once")
	Keybinds.bindings_changed.disconnect(cb)
	Keybinds.reset_all(false)
	_check(Keybinds.get_keycode("next_phase") == KEY_SPACE, "reset_all restores next_phase = KEY_SPACE")


func _test_conflict_swap() -> void:
	print("[conflict swap]")
	_check(Keybinds.find_conflict("next_phase", KEY_ENTER) == "end_turn",
		"find_conflict(next_phase, ENTER) == end_turn")
	_check(Keybinds.find_conflict("next_phase", KEY_Y) == "", "find_conflict free key returns empty")
	Keybinds.set_keycode("next_phase", KEY_ENTER, false)
	_check(Keybinds.get_keycode("next_phase") == KEY_ENTER, "next_phase becomes KEY_ENTER")
	_check(Keybinds.get_keycode("end_turn") == KEY_SPACE,
		"end_turn swapped to old next_phase key KEY_SPACE (got %d)" % Keybinds.get_keycode("end_turn"))
	# 没有两个动作共用同一个键
	var seen := {}
	var dup := false
	for act in Keybinds.ACTIONS:
		var name := str(act["action"])
		for kc in Keybinds.get_keycodes(name):
			if seen.has(kc):
				dup = true
			seen[kc] = name
	_check(not dup, "no duplicate keycodes after swap")
	Keybinds.reset_all(false)
	_check(Keybinds.get_keycode("next_phase") == KEY_SPACE and Keybinds.get_keycode("end_turn") == KEY_ENTER,
		"reset_all restores after swap")
	_check(Keybinds.get_keycodes("end_turn").has(KEY_KP_ENTER), "reset_all restores end_turn KP_ENTER")


func _test_rebindable() -> void:
	print("[is_rebindable]")
	_check(Keybinds.is_rebindable(KEY_SHIFT) == false, "KEY_SHIFT not rebindable")
	_check(Keybinds.is_rebindable(KEY_CTRL) == false, "KEY_CTRL not rebindable")
	_check(Keybinds.is_rebindable(KEY_ALT) == false, "KEY_ALT not rebindable")
	_check(Keybinds.is_rebindable(KEY_META) == false, "KEY_META not rebindable")
	_check(Keybinds.is_rebindable(KEY_NONE) == false, "KEY_NONE not rebindable")
	_check(Keybinds.is_rebindable(KEY_N) == true, "KEY_N rebindable")
	_check(Keybinds.is_rebindable(KEY_F11) == true, "KEY_F11 rebindable")
	var ok: bool = Keybinds.set_keycode("next_phase", KEY_SHIFT, false)
	_check(ok == false and Keybinds.get_keycode("next_phase") == KEY_SPACE,
		"set_keycode with modifier rejected and binding unchanged")


func _test_key_text() -> void:
	print("[key_text]")
	_check(Keybinds.key_text("next_phase") == OS.get_keycode_string(KEY_SPACE),
		"key_text(next_phase) == OS.get_keycode_string(KEY_SPACE) (got '%s')" % Keybinds.key_text("next_phase"))
	_check(Keybinds.key_text("end_turn") == OS.get_keycode_string(KEY_ENTER),
		"key_text(end_turn) primary key text (got '%s')" % Keybinds.key_text("end_turn"))
	InputMap.action_erase_events("select_card_5")
	_check(Keybinds.key_text("select_card_5") == "—", "unbound action key_text returns —")
	Keybinds.reset_all(false)


func _test_persistence() -> void:
	print("[persistence]")
	_remove_tmp()
	var pre := ConfigFile.new()
	pre.set_value("i18n", "language", "zh_CN")
	pre.set_value("settings", "show_fps", false)
	pre.save(TMP_CFG)
	Settings.config_path = TMP_CFG
	Keybinds.reset_all(false)
	Keybinds.set_keycode("next_phase", KEY_N, true)
	var cfg := ConfigFile.new()
	_check(cfg.load(TMP_CFG) == OK, "temp config readable")
	_check(int(cfg.get_value("keys", "next_phase", 0)) == KEY_N, "[keys] next_phase saved as KEY_N")
	_check(str(cfg.get_value("i18n", "language", "")) == "zh_CN", "[i18n] preserved after Keybinds save")
	_check(cfg.has_section_key("settings", "show_fps"), "[settings] preserved after Keybinds save")
	Keybinds.reset_all(false)
	_check(Keybinds.get_keycode("next_phase") == KEY_SPACE, "reset_all(false) returns defaults in memory")
	Keybinds.reload()
	_check(Keybinds.get_keycode("next_phase") == KEY_N, "reload() reads saved KEY_N from config")
	var evs := InputMap.action_get_events("next_phase")
	_check(evs.size() == 1 and int((evs[0] as InputEventKey).physical_keycode) == KEY_N,
		"reload() updates InputMap events")
	Keybinds.reset_all(false)


func _test_hand_manager() -> void:
	print("[hand manager keybindings]")
	Keybinds.reset_all(false)
	Settings.reset_all(false)
	# 先改键位再建 HandManager，按钮文案会读取当前键位
	Keybinds.set_keycode("next_phase", KEY_N, false)
	var tm := TurnManager.new()
	add_child(tm)
	tm.start_game(_make_deck(), _make_deck(), "infantry_01", "infantry_01")
	var hand: HandManager = HandManager.new()
	add_child(hand)
	hand.setup(tm)
	var skip_count := [0]
	var end_count := [0]
	hand.skip_phase_pressed.connect(func(): skip_count[0] += 1)
	hand.end_turn_pressed.connect(func(): end_count[0] += 1)
	await get_tree().process_frame

	_push_key(KEY_N)
	_check(skip_count[0] == 1, "rebound KEY_N emits skip_phase_pressed")
	_push_key(KEY_SPACE)
	_check(skip_count[0] == 1, "old KEY_SPACE no longer emits skip_phase_pressed")
	_push_key(KEY_ENTER)
	_check(end_count[0] == 1, "KEY_ENTER still emits end_turn_pressed")
	# 按钮文案跟键位走（前缀 "下一阶段"/"结束回合" 保持兼容）
	var skip_btn: Button = null
	var end_btn: Button = null
	for child in hand.get_children():
		if child is Button and child.text.begins_with("下一阶段"):
			skip_btn = child
		elif child is Button and child.text.begins_with("结束回合"):
			end_btn = child
	_check(skip_btn != null and skip_btn.text.contains("N"), "skip button text shows rebound key (got '%s')" % (skip_btn.text if skip_btn else ""))
	_check(end_btn != null and end_btn.text.begins_with("结束回合"), "end button text keeps prefix")
	_check(hand._hint_label != null and hand._hint_label.visible, "hint label visible with show_key_hints=true")
	Settings.set_value("show_key_hints", false, false)
	hand._apply_hint_visibility()
	_check(not hand._hint_label.visible, "hint label hidden when show_key_hints=false")
	Settings.set_value("show_key_hints", true, false)
	hand._apply_hint_visibility()
	_check(hand._hint_label.visible, "hint label visible again")
	Keybinds.reset_all(false)
	hand.queue_free()
	tm.queue_free()
	await get_tree().process_frame


func _test_debug_menu() -> void:
	print("[debug menu toggle binding]")
	var dm = get_node_or_null("/root/DebugMenu")
	_check(dm != null and bool(dm.is_enabled()), "DebugMenu enabled")
	if dm == null:
		return
	dm.set_open(false)
	Keybinds.set_keycode("debug_menu_toggle", KEY_F9, false)
	_push_key(KEY_F9)
	_check(dm.panel != null and dm.panel.visible, "rebound F9 opens debug panel")
	_push_key(KEY_F3)
	_check(dm.panel.visible, "old F3 no longer toggles debug panel")
	_push_key(KEY_F9)
	_check(not dm.panel.visible, "F9 again closes debug panel")
	dm.set_open(false)
	Keybinds.reset_all(false)

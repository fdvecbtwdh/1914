extends Node

## 设置系统回归 — Settings autoload / 校验 / 持久化保留其它节 / apply_display headless / FPS 开关 / 设置面板
## Run: godot --headless --path . res://tests/test_settings_scene.tscn
## 退出码 0 = 全部通过

const TMP_CFG := "user://test_settings_tmp.cfg"

var _failures := 0
var _checks := 0


func _ready() -> void:
	await _run_all()
	_cleanup()
	print("\n========== SETTINGS TEST SUMMARY ==========")
	print("Checks: %d, Failures: %d" % [_checks, _failures])
	if _failures == 0:
		print("ALL SETTINGS TESTS PASSED")
	else:
		printerr("%d SETTINGS TEST(S) FAILED" % _failures)
	get_tree().quit(_failures)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("  PASS: " + msg)
	else:
		_failures += 1
		printerr("  FAIL: " + msg)


func _remove_tmp() -> void:
	var abs_path := ProjectSettings.globalize_path(TMP_CFG)
	if FileAccess.file_exists(TMP_CFG):
		DirAccess.remove_absolute(abs_path)


func _cleanup() -> void:
	Keybinds.reset_all(false)
	Settings.config_path = Settings.CONFIG_PATH
	Settings.reset_all(false)
	_remove_tmp()


func _run_all() -> void:
	await get_tree().process_frame
	_test_defaults()
	_test_get_set_and_signal()
	_test_invalid()
	_test_persistence_and_preserve_sections()
	_test_reset_all()
	_test_apply_display_headless()
	_test_show_fps_toggle()
	await _test_panel()


func _test_defaults() -> void:
	print("[defaults]")
	var s = get_node_or_null("/root/Settings")
	_check(s != null, "Settings autoload exists under /root")
	if s == null:
		return
	_check(Settings.config_path == Settings.CONFIG_PATH, "default config_path is user://settings.cfg")
	_check(Settings.SECTION == "settings", "config section is 'settings'")
	var expected := {
		"fullscreen": false,
		"resolution": "1152x648",
		"vsync": true,
		"fps_limit": 0,
		"always_on_top": false,
		"show_fps": false,
		"show_beta_banner": true,
		"show_key_hints": true,
		"battle_animations": true,
		"ai_speed": 0.45,
		"ai_debug_log": false,
		"relay_url": "ws://127.0.0.1:24566",
		"last_host_ip": "127.0.0.1",
		"debug_button": true,
	}
	for k in expected:
		_check(Settings.DEFAULTS.has(k), "DEFAULTS has key '%s'" % k)
	_check(Settings.DEFAULTS.size() == expected.size(), "DEFAULTS has %d keys (got %d)" % [expected.size(), Settings.DEFAULTS.size()])
	# 切到临时配置并用内存默认值
	_remove_tmp()
	Settings.config_path = TMP_CFG
	Settings.reset_all(false)
	for k in expected:
		var got = Settings.get_value(k)
		var want = expected[k]
		_check(Settings._values_equal(got, want), "default %s == %s (got %s)" % [k, str(want), str(got)])


func _test_get_set_and_signal() -> void:
	print("[set_value + changed signal]")
	var emitted: Array = []
	var cb := func(k: String, v: Variant): emitted.append([k, v])
	Settings.changed.connect(cb)
	Settings.set_value("vsync", false, false)
	_check(Settings.get_value("vsync") == false, "set_value(vsync, false) applied")
	_check(emitted.size() == 1 and emitted[0][0] == "vsync" and emitted[0][1] == false,
		"changed signal emitted with (vsync, false)")
	Settings.set_value("vsync", true, false)
	_check(Settings.get_value("vsync") == true, "set_value(vsync, true) applied")
	_check(emitted.size() == 2, "changed emitted again (%d)" % emitted.size())
	Settings.changed.disconnect(cb)


func _test_invalid() -> void:
	print("[invalid key / value]")
	var emitted: Array = []
	var cb := func(k: String, v: Variant): emitted.append([k, v])
	Settings.changed.connect(cb)
	var r1: bool = Settings.set_value("no_such_key", 123, false)
	_check(r1 == false, "set_value unknown key returns false")
	_check(emitted.is_empty(), "unknown key emits no changed")
	_check(Settings.get_value("no_such_key") == null, "get_value unknown key returns null")
	var r2: bool = Settings.set_value("fps_limit", 999, false)
	_check(r2 == false and int(Settings.get_value("fps_limit")) == 0, "invalid fps_limit ignored")
	var r3: bool = Settings.set_value("resolution", "bogus", false)
	_check(r3 == false and str(Settings.get_value("resolution")) == "1152x648", "invalid resolution ignored")
	var r4: bool = Settings.set_value("fullscreen", "yes", false)
	_check(r4 == false and bool(Settings.get_value("fullscreen")) == false, "non-bool fullscreen ignored")
	var r5: bool = Settings.set_value("relay_url", "http://bad", false)
	_check(r5 == false and str(Settings.get_value("relay_url")).begins_with("ws://"), "invalid relay_url ignored")
	var r6: bool = Settings.set_value("ai_speed", 0.5, false)
	_check(r6 == false and is_equal_approx(float(Settings.get_value("ai_speed")), 0.45), "invalid ai_speed ignored")
	var r7: bool = Settings.set_value("last_host_ip", "   ", false)
	_check(r7 == false, "empty last_host_ip ignored")
	_check(emitted.is_empty(), "invalid values emit no changed (%d)" % emitted.size())
	# 合法值仍可设置
	_check(Settings.set_value("fps_limit", 60, false) == true and int(Settings.get_value("fps_limit")) == 60, "valid fps_limit 60 accepted")
	_check(Settings.set_value("ai_speed", 0.2, false) == true and is_equal_approx(float(Settings.get_value("ai_speed")), 0.2), "valid ai_speed 0.2 accepted")
	_check(Settings.set_value("relay_url", "wss://example.com/ws", false) == true, "valid wss:// relay_url accepted")
	Settings.changed.disconnect(cb)
	Settings.reset_all(false)


func _test_persistence_and_preserve_sections() -> void:
	print("[save / load + preserve other sections]")
	_remove_tmp()
	# 预写 [i18n] 与 [keys] 节
	var pre := ConfigFile.new()
	pre.set_value("i18n", "language", "en")
	pre.set_value("keys", "next_phase", KEY_N)
	var err := pre.save(TMP_CFG)
	_check(err == OK, "prewrite temp config with i18n/keys sections")
	Settings.config_path = TMP_CFG
	Settings.reset_all(false)
	Settings.set_value("show_fps", true, true)
	Settings.set_value("ai_speed", 0.2, true)
	Settings.set_value("resolution", "1600x900", true)
	# 内存改回别的值（不写盘），再 load_settings 应读回磁盘值
	Settings.set_value("show_fps", false, false)
	Settings.set_value("ai_speed", 0.8, false)
	Settings.load_settings()
	_check(Settings.get_value("show_fps") == true, "load_settings restores saved show_fps=true")
	_check(is_equal_approx(float(Settings.get_value("ai_speed")), 0.2), "load_settings restores saved ai_speed=0.2")
	_check(str(Settings.get_value("resolution")) == "1600x900", "load_settings restores saved resolution")
	var cfg := ConfigFile.new()
	var load_err := cfg.load(TMP_CFG)
	_check(load_err == OK, "temp config readable")
	_check(str(cfg.get_value("i18n", "language", "")) == "en", "[i18n] section preserved after Settings save")
	_check(int(cfg.get_value("keys", "next_phase", 0)) == KEY_N, "[keys] section preserved after Settings save")
	_check(bool(cfg.get_value("settings", "show_fps", false)) == true, "[settings] show_fps saved")
	_check(is_equal_approx(float(cfg.get_value("settings", "ai_speed", 0.0)), 0.2), "[settings] ai_speed saved")
	Settings.reset_all(false)


func _test_reset_all() -> void:
	print("[reset_all]")
	Settings.config_path = TMP_CFG
	Settings.reset_all(false)
	Settings.set_value("vsync", false, false)
	Settings.set_value("show_key_hints", false, false)
	Settings.set_value("ai_speed", 0.8, false)
	Settings.set_value("fps_limit", 120, false)
	Settings.reset_all(false)
	_check(Settings.get_value("vsync") == true, "reset_all restores vsync")
	_check(Settings.get_value("show_key_hints") == true, "reset_all restores show_key_hints")
	_check(is_equal_approx(float(Settings.get_value("ai_speed")), 0.45), "reset_all restores ai_speed")
	_check(int(Settings.get_value("fps_limit")) == 0, "reset_all restores fps_limit")


func _test_apply_display_headless() -> void:
	print("[apply_display headless]")
	var prev_path := Settings.config_path
	Settings.config_path = TMP_CFG
	# headless 下应直接 return，不报错
	Settings.set_value("fullscreen", true, false)
	Settings.apply_display()
	Settings.set_value("fps_limit", 60, false)
	Settings.apply_display()
	Settings.reset_all(false)
	Settings.apply_display()
	Settings.config_path = prev_path
	_check(true, "apply_display() does not crash under headless")


func _test_show_fps_toggle() -> void:
	print("[show_fps toggle]")
	var layer = Settings._fps_layer
	_check(layer != null and layer is CanvasLayer, "FPS CanvasLayer exists")
	if layer == null:
		return
	_check(int(layer.layer) == 95, "FPS layer is 95 (got %d)" % int(layer.layer))
	Settings.set_value("show_fps", false, false)
	_check(not layer.visible, "FPS hidden when show_fps=false")
	Settings.set_value("show_fps", true, false)
	_check(layer.visible, "FPS shown immediately when show_fps=true")
	Settings.set_value("show_fps", false, false)
	_check(not layer.visible, "FPS hidden again when show_fps=false")


func _test_panel() -> void:
	print("[settings panel]")
	Settings.config_path = TMP_CFG
	Settings.reset_all(false)
	var panel = SettingsPanel.open(self)
	_check(panel != null, "SettingsPanel.open returns a panel")
	if panel == null:
		return
	_check(panel is SettingsPanel, "panel is SettingsPanel")
	_check(panel.is_inside_tree(), "panel is inside tree")
	_check(panel is CanvasLayer and int((panel as CanvasLayer).layer) == 60, "panel is CanvasLayer layer 60")
	var tabs = panel.find_child("Tabs", true, false)
	_check(tabs is TabContainer, "TabContainer exists in panel")
	if tabs is TabContainer:
		var tc := tabs as TabContainer
		_check(tc.get_tab_count() >= 7, "tab count >= 7 (got %d)" % tc.get_tab_count())
		var has_keybinds := false
		var titles: Array[String] = []
		for i in range(tc.get_tab_count()):
			var t := tc.get_tab_title(i)
			titles.append(t)
			if t == I18n.t("键位"):
				has_keybinds = true
		_check(has_keybinds, "has 键位 tab (titles=%s)" % str(titles))
		_check(titles.has(I18n.t("通用")) and titles.has(I18n.t("显示")) and titles.has(I18n.t("关于")),
			"has expected tab titles")
	# 键位页捕捉：Esc 取消捕捉（不关面板）；按 N 改绑 next_phase
	panel._on_rebind_pressed("next_phase")
	_check(panel._capturing_action == "next_phase", "clicking key button enters capture mode")
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.physical_keycode = KEY_ESCAPE
	esc.pressed = true
	get_viewport().push_input(esc)
	_check(panel._capturing_action == "" and is_instance_valid(panel),
		"Esc cancels capture without closing panel")
	panel._on_rebind_pressed("next_phase")
	var n_ev := InputEventKey.new()
	n_ev.keycode = KEY_N
	n_ev.physical_keycode = KEY_N
	n_ev.pressed = true
	get_viewport().push_input(n_ev)
	_check(Keybinds.get_keycode("next_phase") == KEY_N, "capturing N rebinds next_phase")
	_check(not panel.is_queued_for_deletion(), "panel stays open after rebind")
	# 非 QWERTY 布局：keycode 与 physical_keycode 不同时，绑定要以物理键位为准
	panel._on_rebind_pressed("next_phase")
	var alt_ev := InputEventKey.new()
	alt_ev.keycode = KEY_Q
	alt_ev.physical_keycode = KEY_A
	alt_ev.pressed = true
	get_viewport().push_input(alt_ev)
	_check(Keybinds.get_keycode("next_phase") == KEY_A,
		"capture binds physical_keycode when it differs from keycode (got %s)" % OS.get_keycode_string(Keybinds.get_keycode("next_phase")))
	# 恢复默认：值回默认 + 输入框同步 + 确认行收起
	Settings.set_value("relay_url", "wss://example.com:9000", false)
	panel._do_restore_defaults()
	_check(str(Settings.get_value("relay_url")) == "ws://127.0.0.1:24566", "_do_restore_defaults resets relay_url")
	_check(panel._relay_edit != null and panel._relay_edit.text == "ws://127.0.0.1:24566",
		"_do_restore_defaults refreshes the relay LineEdit")
	_check(panel._confirm_defaults_row != null and not panel._confirm_defaults_row.visible,
		"_do_restore_defaults hides the confirm row")
	Keybinds.reset_all(false)
	var close_btn = panel._close_btn
	_check(close_btn != null and close_btn is Button, "close button exists")
	if close_btn != null:
		(close_btn as Button).pressed.emit()
		_check(panel.is_queued_for_deletion() or not is_instance_valid(panel), "pressing close frees panel")
	await get_tree().process_frame
	_check(not is_instance_valid(panel), "panel freed after a frame")
	var again = SettingsPanel.open(self)
	_check(again != null and again.is_inside_tree(), "panel can be reopened after close")
	if again != null:
		again._close()
		await get_tree().process_frame
	_check(true, "panel test done")

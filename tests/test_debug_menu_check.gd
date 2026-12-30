extends Node

## 调试菜单回归 — autoload / 按钮与 F3 / DebugLog / DebugOps 全命令 / TurnManager.debug_apply_state / Board.reveal_all
## Run: godot --headless --path . res://tests/test_debug_menu_scene.tscn
## 退出码 0 = 全部通过

var _failures := 0
var _checks := 0


func _ready() -> void:
	await _run_all()
	print("\n========== DEBUG MENU TEST SUMMARY ==========")
	print("Checks: %d, Failures: %d" % [_checks, _failures])
	if _failures == 0:
		print("ALL DEBUG MENU TESTS PASSED")
	else:
		printerr("%d DEBUG MENU TEST(S) FAILED" % _failures)
	get_tree().quit(_failures)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("  PASS: " + msg)
	else:
		_failures += 1
		printerr("  FAIL: " + msg)


func _make_deck() -> Array[String]:
	var d: Array[String] = []
	for i in range(12):
		d.append("infantry_01")
	return d


func _run_all() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	await _test_debug_menu_ui()
	_test_debug_log()
	_test_debug_ops()
	_test_turn_manager_apply()
	_test_board_reveal()
	_test_misc_commands()
	await _test_hand_manager_focus_guard()


## ── 1. DebugMenu autoload / 按钮 / F3 ──

func _test_debug_menu_ui() -> void:
	print("[debug menu ui]")
	var dm = get_node_or_null("/root/DebugMenu")
	_check(dm != null, "DebugMenu autoload exists under /root")
	if dm == null:
		return
	_check(dm is CanvasLayer, "DebugMenu is CanvasLayer")
	_check(int(dm.layer) > 50, "DebugMenu layer > 50 (got %d)" % int(dm.layer))
	_check(dm.process_mode == Node.PROCESS_MODE_ALWAYS, "DebugMenu process_mode = ALWAYS")
	_check(dm.is_enabled() == true, "DebugMenu enabled in debug build")
	_check(dm.get_parent() == get_tree().root, "DebugMenu attached directly to root (survives scene changes)")
	var cur := get_tree().current_scene
	if cur != null:
		_check(not cur.is_ancestor_of(dm), "DebugMenu is not under current_scene")

	var btn: Button = dm.button
	_check(btn != null, "DebugMenu.button exists")
	if btn == null:
		return
	_check(btn.is_inside_tree() and btn.visible, "debug button inside tree and visible")
	_check(btn.mouse_filter != Control.MOUSE_FILTER_IGNORE, "debug button accepts mouse")
	_check(dm.panel != null and dm.panel.mouse_filter == Control.MOUSE_FILTER_STOP, "panel stops mouse within its rect")
	var root_ctl = dm._root
	_check(root_ctl is Control and (root_ctl as Control).mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"full-screen root ignores mouse (does not block game)")
	_check(dm.panel != null and not dm.panel.visible, "panel starts hidden")

	var vs := get_viewport().get_visible_rect().size
	_check(btn.position.x > vs.x / 2.0, "button in right half (x=%.1f, vp_w=%.1f)" % [btn.position.x, vs.x])
	_check(btn.position.x + btn.size.x >= vs.x - 16.0, "button right-aligned (right=%.1f, vp_w=%.1f)" % [btn.position.x + btn.size.x, vs.x])
	_check(btn.position.y > 24.0 and btn.position.y < 150.0, "button y below BetaBanner and near top (y=%.1f)" % btn.position.y)
	# 不能在 HandManager 右上角按钮组（y 8..~112，x 右对齐 150 宽）的点击区里
	_check(btn.position.y >= 112.0, "debug button sits below HandManager's top-right buttons (y=%.1f)" % btn.position.y)

	# 点按钮切换面板
	btn.pressed.emit()
	_check(dm.panel.visible, "pressing button opens panel")
	btn.pressed.emit()
	_check(not dm.panel.visible, "pressing button again closes panel")

	# F3 切换（走真实输入管线）
	# InputMap 动作按 physical_keycode 绑定；push_input 构造的合成事件需同时给
	# keycode 与 physical_keycode（真实键盘事件两者都会填）。
	var ev := InputEventKey.new()
	ev.keycode = KEY_F3
	ev.physical_keycode = KEY_F3
	ev.pressed = true
	get_viewport().push_input(ev)
	_check(dm.panel.visible, "F3 opens panel")
	var ev2 := InputEventKey.new()
	ev2.keycode = KEY_F3
	ev2.physical_keycode = KEY_F3
	ev2.pressed = true
	get_viewport().push_input(ev2)
	_check(not dm.panel.visible, "F3 again closes panel")

	# 打开时四个分栏都在
	dm.set_open(true)
	var tabs_node = dm.find_child("Tabs", true, false)
	_check(tabs_node is TabContainer and (tabs_node as TabContainer).get_tab_count() >= 4,
		"panel has >= 4 tabs (状态/对局/日志/系统)")
	dm.set_open(false)


## ── 2. DebugLog ──

func _test_debug_log() -> void:
	print("[debug log]")
	var dm = get_node_or_null("/root/DebugMenu")
	if dm == null:
		return
	var dl: DebugLog = dm.get_log()
	_check(dl != null, "DebugLog instance exists")
	if dl == null:
		return
	_check(dl.is_active(), "DebugLog logger is active (OS.add_logger)")

	dl.clear()
	var received: Array = []
	var cb := func(e: Dictionary): received.append(e)
	dl.entry_added.connect(cb)
	print("__probe__")
	printerr("__probe_err__")
	dl.entry_added.disconnect(cb)

	var has_probe := false
	var has_err := false
	for e in dl.entries:
		var t := str(e.get("text", ""))
		if t.contains("__probe__") and not bool(e.get("error", false)):
			has_probe = true
		if t.contains("__probe_err__") and bool(e.get("error", false)):
			has_err = true
	_check(has_probe, "print() captured as normal entry")
	_check(has_err, "printerr() captured as error entry")
	_check(received.size() >= 2, "entry_added signal emitted (%d)" % received.size())
	_check(dl.count_errors() >= 1, "count_errors() counts errors")

	dl.clear()
	_check(dl.entries.is_empty(), "clear() empties buffer")
	print("norm_marker_1914")
	printerr("err_marker_1914")
	var only_err := dl.format_text(true)
	var all_text := dl.format_text(false)
	_check(only_err.contains("err_marker_1914"), "format_text(true) includes error")
	_check(not only_err.contains("norm_marker_1914"), "format_text(true) excludes normal")
	_check(all_text.contains("norm_marker_1914") and all_text.contains("err_marker_1914"),
		"format_text(false) includes both")

	# 环形缓冲上限
	var old_max := dl.max_entries
	dl.max_entries = 3
	dl.clear()
	dl.add_event("t", "a")
	dl.add_event("t", "b")
	dl.add_event("t", "c")
	dl.add_event("t", "d")
	_check(dl.entries.size() == 3, "ring buffer respects max_entries (got %d)" % dl.entries.size())
	_check(not str(dl.entries[0].get("text", "")).ends_with("a"), "oldest entry evicted")
	dl.max_entries = old_max
	dl.clear()


## ── 3. DebugOps 命令 ──

func _test_debug_ops() -> void:
	print("[debug ops]")
	var tm := TurnManager.new()
	add_child(tm)
	tm.start_game(_make_deck(), _make_deck(), "infantry_01", "infantry_01")
	var st := tm.battle_state
	_check(st != null, "TurnManager started game for DebugOps tests")
	if st == null:
		return

	var action_count := [0]
	tm.action_applied.connect(func(_a): action_count[0] += 1)
	var game_over_winner := [-2]
	tm.game_over.connect(func(w): game_over_winner[0] = w)

	# 资源
	DebugOps.run_command(tm, "res G 321 p1")
	_check(int(tm.battle_state.players[0].resources["G"]) == 321, "res G 321 p1")
	DebugOps.run_command(tm, "addres G 10 p1")
	_check(int(tm.battle_state.players[0].resources["G"]) == 331, "addres G 10 p1")
	DebugOps.run_command(tm, "res K 7 p2")
	_check(int(tm.battle_state.players[1].resources["K"]) == 7, "res K 7 p2")
	var z1_before := int(tm.battle_state.players[0].resources["Z"])
	var z2_before := int(tm.battle_state.players[1].resources["Z"])
	DebugOps.run_command(tm, "addres Z 5 all")
	_check(int(tm.battle_state.players[0].resources["Z"]) == z1_before + 5
		and int(tm.battle_state.players[1].resources["Z"]) == z2_before + 5, "addres Z 5 all")
	DebugOps.run_command(tm, "rich all")
	_check(int(tm.battle_state.players[0].resources["G"]) == 999
		and int(tm.battle_state.players[1].resources["Z"]) == 999, "rich all sets 999")
	DebugOps.run_command(tm, "poor all")
	_check(int(tm.battle_state.players[0].resources["G"]) == 0
		and int(tm.battle_state.players[1].resources["K"]) == 0, "poor all zeroes resources")
	var rich_msg := DebugOps.run_command(tm, "rich")
	_check(rich_msg != "" and int(tm.battle_state.players[0].resources["G"]) == 999
		and int(tm.battle_state.players[1].resources["G"]) != 999, "rich defaults to active player (P1)")
	DebugOps.run_command(tm, "poor")

	# 回合/阶段/行动方
	DebugOps.run_command(tm, "turn 5")
	_check(tm.battle_state.turn == 5, "turn 5")
	DebugOps.run_command(tm, "phase deploy")
	_check(tm.battle_state.phase == "deploy", "phase deploy")
	var bad_phase := DebugOps.run_command(tm, "phase nonsense")
	_check(bad_phase.contains("错误"), "invalid phase rejected with Chinese error")
	var draw_phase := DebugOps.run_command(tm, "phase draw")
	_check(draw_phase.contains("错误") and tm.battle_state.phase != "draw",
		"phase draw rejected (transient phase would soft-lock the game)")
	DebugOps.run_command(tm, "player 2")
	_check(tm.battle_state.active_player_index == 1, "player 2 sets active index 1")
	DebugOps.run_command(tm, "player 1")
	_check(tm.battle_state.active_player_index == 0, "player 1 sets active index 0")

	# skip / endturn
	DebugOps.run_command(tm, "phase purchase")
	DebugOps.run_command(tm, "skip")
	_check(tm.battle_state.phase == "deploy", "skip purchase -> deploy")
	DebugOps.run_command(tm, "skip")
	_check(tm.battle_state.phase == "action", "skip deploy -> action")
	DebugOps.run_command(tm, "endturn")
	_check(tm.battle_state.active_player_index == 1 and tm.battle_state.phase == "purchase",
		"endturn switches to P2 and starts purchase phase")
	DebugOps.run_command(tm, "endturn")
	_check(tm.battle_state.active_player_index == 0 and tm.battle_state.turn == 6,
		"endturn after P2 increments turn to 6")

	# 胜负
	DebugOps.run_command(tm, "win 1")
	_check(tm.battle_state.winner == 0, "win 1 sets winner = 0")
	_check(game_over_winner[0] == 0, "win 1 emits game_over(0)")
	DebugOps.run_command(tm, "nowin")
	_check(tm.battle_state.winner == -1, "nowin clears winner")

	# 重复判定 / 结束后的 skip、endturn：不能再发 game_over（否则重复弹结算菜单 + 重复上传空录像）
	var over_count := [0]
	var count_cb := func(_w): over_count[0] += 1
	tm.game_over.connect(count_cb)
	DebugOps.run_command(tm, "win 1")
	_check(over_count[0] == 1, "win 1 emits game_over exactly once")
	var dup_win := DebugOps.run_command(tm, "win 2")
	_check(dup_win.contains("错误") and tm.battle_state.winner == 0 and over_count[0] == 1,
		"second win rejected, winner unchanged, no extra game_over")
	var skip_after_win := DebugOps.run_command(tm, "skip")
	var end_after_win := DebugOps.run_command(tm, "endturn")
	_check(skip_after_win.contains("错误") and end_after_win.contains("错误") and over_count[0] == 1,
		"skip/endturn after game over rejected, no extra game_over")
	DebugOps.run_command(tm, "nowin")
	_check(tm.battle_state.winner == -1, "nowin clears winner after win")
	tm.game_over.disconnect(count_cb)

	# 生成/移除
	var spawn_msg := DebugOps.run_command(tm, "spawn infantry_01 2 3 p1")
	var u23: BattleState.UnitData = tm.battle_state.board.get_unit(2, 3, "ground")
	_check(u23 != null and u23.card_id == "infantry_01" and u23.owner_index == 0,
		"spawn infantry_01 2 3 p1 placed on ground (%s)" % spawn_msg)
	_check(u23 != null and u23.attack == 3 and u23.defense == 4 and u23.max_defense == 4,
		"spawned unit stats initialized from card (3/4)")
	var air_msg := DebugOps.run_command(tm, "spawn fighter_01 1 1 p2")
	var air_u: BattleState.UnitData = tm.battle_state.board.get_unit(1, 1, "air")
	_check(air_u != null and air_u.card_id == "fighter_01" and air_u.owner_index == 1,
		"spawn air card lands on air layer automatically (%s)" % air_msg)
	_check(tm.battle_state.board.get_unit(1, 1, "ground") == null, "air spawn does not occupy ground layer")
	var auto_msg := DebugOps.run_command(tm, "spawn infantry_02")
	_check(not auto_msg.begins_with("错误"), "spawn without row/col auto-finds empty cell (%s)" % auto_msg)
	var bad_spawn1 := DebugOps.run_command(tm, "spawn no_such_card 0 0")
	var bad_spawn2 := DebugOps.run_command(tm, "spawn infantry_01 9 9")
	var bad_spawn3 := DebugOps.run_command(tm, "spawn iron_cross 0 0")
	var bad_spawn4 := DebugOps.run_command(tm, "spawn infantry_01 -1 3")
	_check(bad_spawn1.contains("错误"), "spawn missing card rejected")
	_check(bad_spawn2.contains("错误"), "spawn out-of-bounds rejected")
	_check(bad_spawn3.contains("错误"), "spawn non-unit card rejected")
	_check(bad_spawn4.contains("错误"), "spawn with -1 row rejected (not treated as auto-pick)")

	var kill_msg := DebugOps.run_command(tm, "kill 2 3")
	_check(tm.battle_state.board.get_unit(2, 3, "ground") == null and not kill_msg.begins_with("错误"),
		"kill 2 3 removes ground unit")
	DebugOps.run_command(tm, "kill 1 1 air")
	_check(tm.battle_state.board.get_unit(1, 1, "air") == null, "kill 1 1 air removes air unit")
	var kill_missing := DebugOps.run_command(tm, "kill 4 4")
	_check(kill_missing.contains("错误"), "kill empty cell returns error text")

	# killall 归属
	DebugOps.run_command(tm, "clearboard")
	DebugOps.run_command(tm, "spawn infantry_01 0 0 p1")
	DebugOps.run_command(tm, "spawn infantry_01 0 1 p2")
	DebugOps.run_command(tm, "killall p2")
	_check(tm.battle_state.board.get_unit(0, 0, "ground") != null
		and tm.battle_state.board.get_unit(0, 1, "ground") == null, "killall p2 removes only P2 units")
	DebugOps.run_command(tm, "killall")
	_check(tm.battle_state.board.get_unit(0, 0, "ground") == null, "killall defaults to active player")
	DebugOps.run_command(tm, "spawn infantry_01 0 0 p1")
	DebugOps.run_command(tm, "spawn infantry_01 4 4 p2")
	DebugOps.run_command(tm, "killall all")
	_check(tm.battle_state.board.get_unit(0, 0, "ground") == null
		and tm.battle_state.board.get_unit(4, 4, "ground") == null, "killall all clears both sides")

	# heal
	DebugOps.run_command(tm, "spawn infantry_01 0 0 p1")
	var hs: BattleState = tm.battle_state.duplicate(true)
	var hu: BattleState.UnitData = hs.board.get_unit(0, 0, "ground")
	hu.defense = 1
	hu.suppressed = true
	hu.has_acted = true
	hu.has_attacked = true
	hu.move_count = 1
	tm.debug_apply_state(hs, false)
	DebugOps.run_command(tm, "heal all")
	var hu2: BattleState.UnitData = tm.battle_state.board.get_unit(0, 0, "ground")
	_check(hu2 != null and hu2.defense == hu2.max_defense, "heal restores defense to max")
	_check(hu2 != null and not hu2.suppressed and not hu2.has_acted
		and not hu2.has_attacked and hu2.move_count == 0, "heal clears suppressed/acted/attacked/move_count")

	# buff
	DebugOps.run_command(tm, "buff 2 3 all")
	var bu: BattleState.UnitData = tm.battle_state.board.get_unit(0, 0, "ground")
	_check(bu != null and bu.attack == 5 and bu.defense == 7 and bu.max_defense == 7,
		"buff 2 3 changes attack/max_defense/defense (got %s/%s/%s)" % [
			str(bu.attack if bu != null else "?"), str(bu.defense if bu != null else "?"),
			str(bu.max_defense if bu != null else "?")])
	DebugOps.run_command(tm, "buff 0 -100 all")
	var bu2: BattleState.UnitData = tm.battle_state.board.get_unit(0, 0, "ground")
	_check(bu2 != null and bu2.defense >= 1 and bu2.max_defense >= 1, "buff defense lower bound is 1")

	# give
	var hand_before: int = tm.battle_state.players[0].hand.size()
	DebugOps.run_command(tm, "give fighter_02 p1")
	_check(tm.battle_state.players[0].hand.size() == hand_before + 1
		and tm.battle_state.players[0].hand.has("fighter_02"), "give fighter_02 p1 adds to hand")
	var deck_before: int = tm.battle_state.players[1].deck.size()
	DebugOps.run_command(tm, "give infantry_02 p2 deck")
	_check(tm.battle_state.players[1].deck.size() == deck_before + 1
		and tm.battle_state.players[1].deck.has("infantry_02"), "give infantry_02 p2 deck adds to deck")
	var bad_give := DebugOps.run_command(tm, "give not_a_card p1")
	_check(bad_give.contains("错误"), "give unknown card rejected")

	# clearboard
	DebugOps.run_command(tm, "clearboard")
	_check(tm.battle_state.board.get_unit(0, 0, "ground") == null, "clearboard removes units")

	# 文本查询
	var board_out := DebugOps.run_command(tm, "board")
	_check(board_out != "" and not board_out.begins_with("错误"), "board returns board text")
	var state_out := DebugOps.run_command(tm, "state")
	_check(state_out != "" and state_out.contains("状态指纹"), "state returns summary with fingerprint")
	var json_out := DebugOps.run_command(tm, "state json")
	_check(json_out.begins_with("{") and json_out.contains("\"turn\""), "state json returns JSON object")
	var fp_out := DebugOps.run_command(tm, "fp")
	_check(fp_out.contains(GameLogic.state_fingerprint(tm.battle_state)), "fp matches GameLogic.state_fingerprint")
	var units_out := DebugOps.run_command(tm, "units")
	_check(units_out != "" and not units_out.begins_with("错误"), "units returns unit list")

	# 未知/空/注释/非法参数
	_check(DebugOps.run_command(tm, "") == "", "empty command returns empty string")
	_check(DebugOps.run_command(tm, "# comment") == "", "comment command returns empty string")
	var unknown := DebugOps.run_command(tm, "frobnicate xyz")
	_check(unknown.contains("错误") and unknown.contains("help"), "unknown command returns Chinese error + help hint")
	var bad_res := DebugOps.run_command(tm, "res Q 10")
	_check(bad_res.contains("错误"), "invalid resource key rejected")
	var bad_num := DebugOps.run_command(tm, "res G abc")
	_check(bad_num.contains("错误"), "invalid resource number rejected")
	var bad_turn := DebugOps.run_command(tm, "turn 0")
	_check(bad_turn.contains("错误"), "turn 0 rejected")
	var bad_actor := DebugOps.run_command(tm, "addres G 1 zzz")
	_check(bad_actor.contains("错误"), "invalid actor rejected")
	var help_out := DebugOps.run_command(tm, "help")
	for kw in ["spawn", "endturn", "killall", "heal", "buff", "give", "reveal", "ai", "timescale", "banner", "scene", "reload", "shot", "logs", "copy", "quit", "help"]:
		if not help_out.contains(kw):
			_check(false, "help_text missing keyword: " + kw)
			break
	_check(help_out.contains("spawn") and help_out.contains("timescale") and help_out.contains("scene"),
		"help_text lists key commands")

	# 无对局容错
	var null_tm_msg := DebugOps.run_command(null, "res G 1")
	_check(null_tm_msg.contains("错误") and null_tm_msg.contains("不在对局"), "null TurnManager returns no-game error")
	var no_state_tm := TurnManager.new()
	add_child(no_state_tm)
	var nostate_msg := DebugOps.run_command(no_state_tm, "state")
	_check(nostate_msg.contains("不在对局"), "TurnManager without state returns no-game error")
	_check(DebugOps.board_text(null) != "" and DebugOps.state_summary(null) != "" and DebugOps.state_json(null) != "",
		"text helpers tolerate null state")
	no_state_tm.queue_free()

	# 所有调试命令都绝不应发 action_applied
	_check(action_count[0] == 0, "DebugOps never emits action_applied (count=%d)" % action_count[0])

	tm.queue_free()


## ── 4. TurnManager.debug_apply_state ──

func _test_turn_manager_apply() -> void:
	print("[turn manager debug_apply_state]")
	var tm := TurnManager.new()
	add_child(tm)
	tm.start_game(_make_deck(), _make_deck(), "infantry_01", "infantry_01")
	var changed := [0]
	var phase_changed := [0]
	var applied := [0]
	var over := [-2]
	tm.state_changed.connect(func(_s): changed[0] += 1)
	tm.phase_changed.connect(func(_p): phase_changed[0] += 1)
	tm.action_applied.connect(func(_a): applied[0] += 1)
	tm.game_over.connect(func(w): over[0] = w)

	var ns: BattleState = tm.battle_state.duplicate(true)
	ns.turn = 42
	ns.phase = "action"
	tm.debug_apply_state(ns)
	_check(tm.battle_state.turn == 42, "debug_apply_state replaces battle_state")
	_check(changed[0] == 1, "debug_apply_state emits state_changed")
	_check(phase_changed[0] == 1, "debug_apply_state emits phase_changed")
	_check(applied[0] == 0, "debug_apply_state does NOT emit action_applied")
	_check(over[0] == -2, "no game_over when winner == -1")

	var ws: BattleState = tm.battle_state.duplicate(true)
	ws.winner = 1
	tm.debug_apply_state(ws)
	_check(over[0] == 1, "debug_apply_state emits game_over when winner != -1")
	tm.debug_apply_state(ws, false)
	_check(applied[0] == 0, "action_applied still 0 after game_over emit")
	tm.queue_free()


## ── 5. Board.reveal_all ──

func _test_board_reveal() -> void:
	print("[board reveal_all]")
	var board = load("res://scenes/battle.tscn").instantiate()
	add_child(board)
	_check(board is Board, "battle.tscn root is Board")
	var tm := TurnManager.new()
	add_child(tm)
	board.setup(tm)
	tm.start_game(_make_deck(), _make_deck(), "infantry_01", "infantry_01")
	_check(board._fog_rects.size() == 25, "board has 25 fog rects")
	DebugOps.spawn_unit(tm, "infantry_01", 0, 0, 0)
	DebugOps.spawn_unit(tm, "infantry_01", 4, 4, 1)
	DebugOps.spawn_unit(tm, "fighter_01", 3, 3, 1)
	# 潜行机（fighter_02 带「潜行」）：P1 己方一台、P2 敌方一台（未揭示）
	DebugOps.spawn_unit(tm, "fighter_02", 1, 1, 0)
	DebugOps.spawn_unit(tm, "fighter_02", 2, 2, 1)

	var enemy_ground: CardDisplay = board._unit_displays.get(Vector3i(4, 4, 0))
	var enemy_air: CardDisplay = board._unit_displays.get(Vector3i(3, 3, 1))
	_check(enemy_ground != null, "enemy ground unit display rendered")
	_check(enemy_air != null and not enemy_air.visible, "fogged enemy air unit hidden before reveal_all")
	_check(not board._cell_visible(tm.battle_state, 4, 4), "cell (4,4) not visible before reveal_all")

	board.debug_set_reveal_all(true)
	_check(board.reveal_all == true, "reveal_all flag set")
	_check(not board.review_mode, "reveal_all does not modify review_mode")
	var all_fog_hidden := true
	for key in board._fog_rects:
		var rect: ColorRect = board._fog_rects[key]
		if rect.visible:
			all_fog_hidden = false
			break
	_check(all_fog_hidden, "all fog rects hidden when reveal_all")
	_check(enemy_air != null and enemy_air.visible, "fogged air unit shown when reveal_all")
	_check(enemy_ground != null and enemy_ground.visible and enemy_ground._fog_overlay == null,
		"enemy ground unit visible with fog overlay removed")
	_check(board._cell_visible(tm.battle_state, 4, 4), "_cell_visible true for any cell when reveal_all")

	# 潜行单位：迷雾全开时己方 / 敌方（未揭示）都必须显示（回归 P1-3）
	var own_stealth: CardDisplay = board._unit_displays.get(Vector3i(1, 1, 1))
	var enemy_stealth: CardDisplay = board._unit_displays.get(Vector3i(2, 2, 1))
	_check(own_stealth != null and enemy_stealth != null, "stealth displays rendered")
	_check(own_stealth != null and own_stealth.visible, "own stealth unit visible under reveal_all")
	_check(enemy_stealth != null and enemy_stealth.visible and enemy_stealth._fog_overlay == null,
		"enemy stealth unit revealed under reveal_all (no fog overlay)")

	board.debug_set_reveal_all(false)
	_check(own_stealth != null and own_stealth.visible, "own stealth unit stays visible after reveal_all off")
	_check(enemy_stealth != null and not enemy_stealth.visible,
		"enemy stealth unit hidden again after reveal_all off")
	_check(board.reveal_all == false, "reveal_all flag cleared")
	var any_fog_visible := false
	for key in board._fog_rects:
		var rect2: ColorRect = board._fog_rects[key]
		if rect2.visible:
			any_fog_visible = true
			break
	_check(any_fog_visible, "fog restored after reveal_all off")
	_check(not board._cell_visible(tm.battle_state, 4, 4), "cell (4,4) hidden again after reveal_all off")

	# 通过命令切换 reveal
	var r_on := DebugOps.run_command(tm, "reveal on")
	_check(r_on.contains("开") and board.reveal_all == true, "command reveal on toggles board")
	var r_off := DebugOps.run_command(tm, "reveal off")
	_check(r_off.contains("关") and board.reveal_all == false, "command reveal off toggles board")

	tm.queue_free()
	board.queue_free()


## ── 6. 其他命令 / AI / DebugMenu.run_command ──

func _test_misc_commands() -> void:
	print("[misc commands]")
	var dm = get_node_or_null("/root/DebugMenu")
	_check(dm != null, "DebugMenu available for run_command tests")
	if dm == null:
		return

	var help_res: String = dm.run_command("help")
	_check(help_res.contains("spawn") and help_res.contains("timescale"), "DebugMenu.run_command('help') works")
	var no_game_res: String = dm.run_command("res G 1")
	_check(no_game_res.contains("错误") or no_game_res.contains("不在对局"), "DebugMenu.run_command without game returns error")
	_check(dm.run_command("") == "", "DebugMenu.run_command empty returns empty")

	# 时间缩放
	Engine.time_scale = 1.0
	var ts_res := DebugOps.run_command(null, "timescale 2")
	_check(Engine.time_scale == 2.0 and ts_res.contains("2"), "timescale 2 sets Engine.time_scale")
	var ts_bad := DebugOps.run_command(null, "timescale 0")
	_check(ts_bad.contains("错误") and Engine.time_scale == 2.0, "timescale 0 rejected")
	DebugOps.run_command(null, "timescale 1")
	_check(Engine.time_scale == 1.0, "timescale reset to 1")

	# headless 容错：shot / copy
	var shot_res := DebugOps.run_command(null, "shot")
	_check(shot_res != "", "shot returns a message without crashing")
	if DisplayServer.get_name() == "headless":
		_check(shot_res.contains("headless") or shot_res.contains("不支持"), "shot gives clear headless hint")
	var copy_res := DebugOps.run_command(null, "copy state")
	_check(copy_res != "", "copy state without game returns a message")

	# banner on/off（当前场景根）
	var banner_on := DebugOps.run_command(null, "banner on")
	_check(not banner_on.contains("错误"), "banner on works (result: %s)" % banner_on)
	var banner_node := get_node_or_null("BetaBanner")
	_check(banner_node != null, "BetaBanner attached by command")
	var banner_off := DebugOps.run_command(null, "banner off")
	_check(not banner_off.contains("错误") and banner_node != null and not (banner_node as CanvasItem).visible,
		"banner off hides BetaBanner")

	# AI 控制
	var tm := TurnManager.new()
	add_child(tm)
	tm.start_game(_make_deck(), _make_deck(), "infantry_01", "infantry_01")
	var ai := AIDirector.new()
	ai.name = "AIDirector"
	add_child(ai)
	ai.setup(tm, 1, "normal")
	var ai_pause := DebugOps.run_command(tm, "ai pause")
	_check(ai.is_paused() == true and ai_pause.contains("暂停"), "ai pause pauses AIDirector")
	var ai_resume := DebugOps.run_command(tm, "ai resume")
	_check(ai.is_paused() == false and ai_resume.contains("继续"), "ai resume resumes AIDirector")
	DebugOps.run_command(tm, "ai speed 0.05")
	_check(is_equal_approx(ai.action_interval, 0.05), "ai speed 0.05 sets action_interval")
	DebugOps.run_command(tm, "ai log on")
	_check(ai.debug_log == true, "ai log on enables debug_log")
	DebugOps.run_command(tm, "ai log off")
	_check(ai.debug_log == false, "ai log off disables debug_log")
	var ai_diff := DebugOps.run_command(tm, "ai diff hard")
	_check(ai.difficulty == "hard" and ai_diff.contains("hard"), "ai diff hard sets difficulty")
	var ai_bad := DebugOps.run_command(tm, "ai diff impossible")
	_check(ai_bad.contains("错误") and ai.difficulty == "hard", "invalid ai difficulty rejected")
	ai.debug_set_difficulty("bogus")
	_check(ai.difficulty == "hard", "debug_set_difficulty ignores invalid value")
	ai.debug_set_paused(true)

	# logs 命令（通过 DebugMenu。）
	var logs_clear: String = dm.run_command("logs clear")
	_check(logs_clear.contains("日志已清空"), "logs clear works")
	var logs_all: String = dm.run_command("logs")
	_check(logs_all != "" and not logs_all.begins_with("错误"), "logs returns recent log text")
	var logs_err: String = dm.run_command("logs errors")
	_check(logs_err != "", "logs errors returns text")

	# copy log（headless 提示）
	var copy_log := DebugOps.run_command(tm, "copy log")
	_check(copy_log != "", "copy log returns a message")
	if DisplayServer.get_name() == "headless":
		_check(copy_log.contains("headless") or copy_log.contains("不支持"), "copy log gives clear headless hint")

	# 场景命令非法参数不崩
	var bad_scene := DebugOps.run_command(tm, "scene nowheresville")
	_check(bad_scene.contains("错误"), "scene unknown target rejected")
	# 先摘掉 AIDirector 再测「无 AI 控制器」分支（_find_ai 会搜索整棵树）
	remove_child(ai)
	var bad_ai := DebugOps.run_command(null, "ai pause")
	_check(bad_ai.contains("错误"), "ai command without AIDirector returns error")

	tm.queue_free()
	ai.queue_free()


## ── 7. HandManager 快捷键 vs 输入框焦点 ──
## 调试菜单的命令输入框 / 给卡输入框获得焦点时，按 Space / Enter / 数字键不能触发游戏快捷键
## （否则在命令框里打字 = 跳过阶段 / 结束回合 / 购买，联网对局还会把误操作发给对手）。

func _test_hand_manager_focus_guard() -> void:
	print("[hand manager focus guard]")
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

	# 1) 无输入框焦点：Space 正常触发跳过阶段
	# （InputMap 动作按 physical_keycode 绑定，合成事件同时设置 keycode + physical_keycode）
	var sp := InputEventKey.new()
	sp.keycode = KEY_SPACE
	sp.physical_keycode = KEY_SPACE
	sp.pressed = true
	get_viewport().push_input(sp)
	_check(skip_count[0] == 1, "Space triggers skip_phase when no LineEdit has focus")

	# 2) LineEdit 持有焦点（等价于调试菜单命令框）：Space / Enter 都应被忽略
	var le := LineEdit.new()
	add_child(le)
	le.grab_focus()
	await get_tree().process_frame
	_check(get_viewport().gui_get_focus_owner() == le, "LineEdit really owns focus")
	var sp2 := InputEventKey.new()
	sp2.keycode = KEY_SPACE
	sp2.physical_keycode = KEY_SPACE
	sp2.pressed = true
	get_viewport().push_input(sp2)
	var en := InputEventKey.new()
	en.keycode = KEY_ENTER
	en.physical_keycode = KEY_ENTER
	en.pressed = true
	get_viewport().push_input(en)
	_check(skip_count[0] == 1, "Space ignored while LineEdit focused")
	_check(end_count[0] == 0, "Enter ignored while LineEdit focused")

	# 3) 释放焦点后快捷键恢复（且测试里已按过 Space 不影响下面的用例）
	le.release_focus()
	_check(get_viewport().gui_get_focus_owner() != le, "LineEdit released focus")
	var sp3 := InputEventKey.new()
	sp3.keycode = KEY_SPACE
	sp3.physical_keycode = KEY_SPACE
	sp3.pressed = true
	get_viewport().push_input(sp3)
	_check(skip_count[0] == 2, "Space works again after LineEdit lost focus")

	le.queue_free()
	hand.queue_free()
	tm.queue_free()

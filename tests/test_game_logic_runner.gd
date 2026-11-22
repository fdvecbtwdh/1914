extends Node

## 临时验证脚本 — GameLogic 纯函数引擎
## 通过场景运行（autoload 先注册，GameLogic 内 CardDataLoader 引用才能解析）：
##   godot --headless --path . tests/test_game_logic_scene.tscn
## 退出码 0 = 全部通过

var _failures := 0
var _checks := 0


func _ready() -> void:
	_run_all()
	print("\n========== TEST SUMMARY ==========")
	print("Checks: %d, Failures: %d" % [_checks, _failures])
	if _failures == 0:
		print("ALL TESTS PASSED")
	else:
		printerr("%d TEST(S) FAILED" % _failures)
	get_tree().quit(_failures)


func _run_all() -> void:
	_test_init_game()
	_test_draw_card()
	_test_start_turn()
	_test_purchase_card()
	_test_deploy_unit()
	_test_move_unit()
	_test_attack_unit()
	_test_counter_attack()
	_test_artillery_no_counter()
	_test_end_turn()
	_test_action_metadata()
	_test_front_control()
	_test_front_victory()
	_test_visible_cells()


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("  PASS: " + msg)
	else:
		_failures += 1
		printerr("  FAIL: " + msg)


## 构造一个可预测的初始 state：全用 test_infantry_01，starter 相同
func _make_init_state() -> BattleState:
	var deck: Array[String] = []
	for i in range(9):
		deck.append("test_infantry_01")
	return GameLogic.init_game(deck, deck.duplicate(), "test_infantry_01", "test_infantry_01")


## 直接往棋盘放一个指定攻击/防御的单元（绕过部署规则，用于战斗测试）
func _place_unit(state: BattleState, owner: int, row: int, col: int, atk: int, def: int, card_id: String = "test_infantry_01") -> void:
	var u: BattleState.UnitData = BattleState.UnitData.new()
	u.card_id = card_id
	u.owner_index = owner
	u.attack = atk
	u.defense = def
	u.max_defense = def
	u.has_acted = false
	u.deployed_this_turn = false
	state.board.set_unit(row, col, u)


func _test_init_game() -> void:
	print("[init_game]")
	var st := _make_init_state()
	_check(st.players.size() == 2, "two players")
	_check(st.players[0].deck.size() == 6, "P1 deck has 6 after drawing 3")
	_check(st.players[1].deck.size() == 6, "P2 deck has 6 after drawing 3")
	_check(st.players[0].purchase_zone.size() == 4, "P1 purchase_zone has 4 (3 drawn + starter)")
	_check(st.players[1].purchase_zone.size() == 4, "P2 purchase_zone has 4 (3 drawn + starter)")
	_check(st.phase == "draw", "initial phase is draw")
	_check(st.turn == 1 and st.active_player_index == 0, "P1 starts turn 1")
	_check(st.winner == -1, "no winner yet")


func _test_draw_card() -> void:
	print("[draw_card]")
	var st := _make_init_state()
	var before := st.players[0].purchase_zone.size()
	var st2 := GameLogic.draw_card(st, 0)
	_check(st2.players[0].purchase_zone.size() == before + 1, "purchase_zone grows by 1")
	_check(st2.players[0].deck.size() == st.players[0].deck.size() - 1, "deck shrinks by 1")
	# 原 state 不可变
	_check(st.players[0].purchase_zone.size() == before, "original state unchanged")


func _test_start_turn() -> void:
	print("[start_turn]")
	var st := _make_init_state()
	var st2 := GameLogic.start_turn(st)
	var p := st2.players[0]
	_check(p.resources["G"] == 150, "G = 150 at turn start")
	_check(p.resources["K"] == 1, "K = turn number")
	_check(p.resources["Z"] == 1, "Z = turn number")
	_check(st2.phase == "purchase", "phase becomes purchase")
	_check(st2.players[0].purchase_zone.size() == st.players[0].purchase_zone.size() + 1, "draw 1 at start_turn")


func _test_purchase_card() -> void:
	print("[purchase_card]")
	var st := GameLogic.start_turn(_make_init_state())
	var pid := "test_infantry_01"
	_check(st.players[0].purchase_zone.has(pid), "card present in purchase_zone")
	# 成功购买
	var st2 := GameLogic.purchase_card(st, 0, pid)
	_check(st2.players[0].hand.has(pid), "card moved to hand")
	_check(st2.players[0].purchase_zone.size() == st.players[0].purchase_zone.size() - 1, "card removed from purchase_zone (count -1)")
	_check(st2.players[0].resources["G"] == 148, "G deducted by cost_g(2)")
	# 原 state 不可变
	_check(not st.players[0].hand.has(pid), "original state unchanged")
	# 买不起：G 设 0
	var st3 := GameLogic.start_turn(_make_init_state())
	st3.players[0].resources["G"] = 0
	var st3b := GameLogic.purchase_card(st3, 0, pid)
	_check(st3b == null, "cannot purchase with no G (returns null)")
	# 购买区没有的卡
	var st4 := GameLogic.purchase_card(st, 0, "not_exist")
	_check(st4 == null, "cannot purchase card not in zone (returns null)")


func _test_deploy_unit() -> void:
	print("[deploy_unit]")
	var st := GameLogic.start_turn(_make_init_state())
	var pid := "test_infantry_01"
	st = GameLogic.purchase_card(st, 0, pid)
	# Phase 3 响应规则：本回合购买的卡（无响应词条）当回合不能部署 — no-op
	var st_noop := GameLogic.deploy_unit(st, 0, pid, 0, 0)
	_check(st_noop == null, "same-turn deploy without response rejected (null)")
	_check(st.players[0].resources["Z"] == 1, "same-turn deploy without response spends no Z")
	_check(st.players[0].hand.has(pid), "same-turn deploy without response keeps card in hand")
	# Phase 3 响应词条：本回合购买的卡可立即部署
	var st_resp := GameLogic.start_turn(_make_init_state())
	st_resp.players[0].purchase_zone.append("infantry_03")
	st_resp = GameLogic.purchase_card(st_resp, 0, "infantry_03")
	var st_resp2 := GameLogic.deploy_unit(st_resp, 0, "infantry_03", 0, 0)
	_check(st_resp2 != null and st_resp2.board.get_unit(0, 0) != null, "response card deployable same turn")
	# 正常部署：模拟上一回合购买的卡
	st.players[0].hand_card_purchase_turn[pid] = st.turn - 1
	var st2 := GameLogic.deploy_unit(st, 0, pid, 0, 0)
	var unit := st2.board.get_unit(0, 0)
	_check(unit != null, "unit placed at (0,0)")
	if unit != null:
		_check(unit.card_id == pid and unit.owner_index == 0, "unit card_id/owner correct")
		_check(unit.attack == 2 and unit.defense == 3 and unit.max_defense == 3, "unit stats copied from CardData")
		_check(unit.deployed_this_turn, "deployed_this_turn set")
	_check(st2.players[0].resources["Z"] == 0, "Z deducted by cost_z(1)")
	_check(not st2.players[0].hand.has(pid), "card removed from hand")
	_check(st2.action_log.size() > st.action_log.size(), "deploy logged")
	# 非法部署：P1 行 2 不允许
	var st3 := GameLogic.deploy_unit(st, 0, pid, 2, 0)
	_check(st3 == null, "P1 cannot deploy at row 2 (returns null)")
	_check(st.players[0].resources["Z"] == 1, "no Z spent on illegal deploy")
	# 越界列保护
	var st4 := GameLogic.deploy_unit(st, 0, pid, 0, 99)
	_check(st4 == null, "out-of-bounds col deploy rejected (returns null)")
	_check(st.players[0].hand.has(pid), "hand preserved on out-of-bounds deploy")


func _test_move_unit() -> void:
	print("[move_unit]")
	var st := GameLogic.start_turn(_make_init_state())
	var pid := "test_infantry_01"
	st = GameLogic.purchase_card(st, 0, pid)
	st.players[0].hand_card_purchase_turn[pid] = st.turn - 1
	st = GameLogic.deploy_unit(st, 0, pid, 0, 0)
	# 部署回合不可移动（deployed_this_turn）——本用例验证的是移动规则本身，故模拟"已过一个回合"
	st.board.get_unit(0, 0).deployed_this_turn = false
	st.players[0].resources["Z"] = 1
	# 前进一格
	var st2 := GameLogic.move_unit(st, 0, 0, 0, 1, 0)
	var u := st2.board.get_unit(1, 0)
	_check(u != null and st2.board.get_unit(0, 0) == null, "unit moved to (1,0)")
	_check(u != null and u.has_acted, "unit marked has_acted")
	_check(st2.players[0].resources["Z"] == 0, "Z deducted by 1")
	# 后退一格（1.3）：直退合法（消耗全部行动、标记 retreated）；退到后排行外才被拒绝
	st2.players[0].resources["Z"] = 5
	_place_unit(st2, 0, 1, 1, 2, 3)
	var st3 := GameLogic.move_unit(st2, 0, 1, 1, 0, 1)
	var ret3: BattleState.UnitData = st3.board.get_unit(0, 1) if st3 != null else null
	_check(ret3 != null and ret3.retreated, "straight retreat is legal (1.3)")
	# 越界保护
	var st4 := GameLogic.move_unit(st2, 0, 1, 1, 99, 0)
	_check(st4 == null, "out-of-bounds move rejected (null)")
	# 已有行动单位不可再动
	var st5 := GameLogic.move_unit(st2, 0, 1, 0, 2, 0)
	_check(st5 == null, "acted unit cannot move again (null)")
	_check(st2.players[0].resources["Z"] == 5, "no Z spent on invalid moves")


func _test_attack_unit() -> void:
	print("[attack_unit]")
	var st := _make_init_state()
	st.players[0].resources["Z"] = 5
	_place_unit(st, 0, 0, 0, 3, 4)   # P1 步兵 (攻3防4)
	_place_unit(st, 1, 1, 0, 3, 4)   # P2 步兵 (攻3防4)，相邻
	var st2 := GameLogic.attack_unit(st, 0, 0, 0, 1, 0)
	var atk := st2.board.get_unit(0, 0)
	var def := st2.board.get_unit(1, 0)
	_check(def != null and def.defense == 1, "defender took 3 damage (4->1)")
	_check(atk != null and atk.defense == 1, "attacker counter-attacked (4->1)")
	_check(st2.players[0].resources["Z"] == 4, "Z deducted by 1")
	_check(st2.action_log.size() > st.action_log.size(), "attack logged")
	# 不能攻击友方
	var st3 := GameLogic.attack_unit(st, 0, 0, 0, 0, 0)
	_check(st3 == null, "cannot attack friendly (self) (returns null)")
	# 超出射程
	_place_unit(st, 1, 3, 0, 3, 4)
	var st4 := GameLogic.attack_unit(st, 0, 0, 0, 3, 0)
	_check(st4 == null, "out of range attack rejected (returns null)")


func _test_counter_attack() -> void:
	print("[counter_attack kill]")
	var st := _make_init_state()
	st.players[0].resources["Z"] = 5
	_place_unit(st, 0, 0, 0, 1, 1)   # 脆皮攻击者
	_place_unit(st, 1, 1, 0, 5, 10)  # 高攻高防防守者
	var st2 := GameLogic.attack_unit(st, 0, 0, 0, 1, 0)
	_check(st2.board.get_unit(0, 0) == null, "attacker destroyed by counter-attack")
	_check(st2.board.get_unit(1, 0) != null, "defender survives")


func _test_artillery_no_counter() -> void:
	print("[artillery no counter]")
	# 场景1：防守方存活，火炮免疫反击
	var st := _make_init_state()
	st.players[0].resources["Z"] = 5
	_place_unit(st, 0, 0, 0, 5, 2, "artillery_01")  # 火炮 突击 全局射程
	_place_unit(st, 1, 1, 0, 9, 8, "infantry_01")   # 高防步兵，抗住第一击
	var st2 := GameLogic.attack_unit(st, 0, 0, 0, 1, 0)
	var art := st2.board.get_unit(0, 0)
	_check(art != null and art.defense == 2, "artillery takes no counter damage (surviving defender)")
	_check(st2.board.get_unit(1, 0) != null, "defender survives on 3 def")
	# 场景2：火炮击杀低防步兵
	var stb := _make_init_state()
	stb.players[0].resources["Z"] = 5
	_place_unit(stb, 0, 2, 0, 5, 2, "artillery_01")
	_place_unit(stb, 1, 3, 0, 9, 3, "infantry_01")  # 全局射程可隔行打击
	var st2b := GameLogic.attack_unit(stb, 0, 2, 0, 3, 0)
	_check(st2b.board.get_unit(3, 0) == null, "artillery destroys infantry (5 atk vs 3 def)")
	_check(st2b.board.get_unit(2, 0) != null, "artillery survives")


func _test_end_turn() -> void:
	print("[end_turn]")
	var st := _make_init_state()
	GameLogic.start_turn(st)
	st.players[0].resources["K"] = 3
	st.players[0].resources["Z"] = 3
	var st2 := GameLogic.end_turn(st)
	_check(st2.players[0].resources["K"] == 0 and st2.players[0].resources["Z"] == 0, "K/Z cleared on end_turn")
	_check(st2.active_player_index == 1, "active player switches to P2")
	_check(st2.turn == 1, "turn stays 1 for P2")
	_check(st2.phase == "draw", "phase back to draw")
	# 一轮完整结束：P2 end → turn 2, P1 再动
	var st3 := GameLogic.end_turn(st2)
	_check(st3.active_player_index == 0 and st3.turn == 2, "turn 2 starts after both players act")


func _test_action_metadata() -> void:
	print("[action_metadata]")
	var st := _make_init_state()
	st.players[0].hand.assign(["test_infantry_01"])
	st.players[0].resources["Z"] = 5
	st.phase = "deploy"
	var st2 := GameLogic.deploy_unit(st, 0, "test_infantry_01", 0, 0)
	_check(st2 != null, "deploy ok")
	if st2 != null:
		var last: Dictionary = st2.action_log[-1]
		_check(last.get("type", "") == "deploy", "log entry is deploy")
		_check(last.get("turn", -1) == st2.turn and last.get("phase", "") == "deploy", "entry has turn/phase metadata")
		_check(last.get("player", -1) == 0, "entry has player")
	st2.phase = "action"
	# 1.3 部署回合不能移动：清除部署标记模拟次回合
	var moved_unit: BattleState.UnitData = st2.board.get_unit(0, 0)
	moved_unit.deployed_this_turn = false
	var st3 := GameLogic.move_unit(st2, 0, 0, 0, 1, 0)
	_check(st3 != null, "move ok")
	if st3 != null:
		var last2: Dictionary = st3.action_log[-1]
		_check(last2.get("phase", "") == "action" and last2.get("player", -1) == 0, "move entry metadata")


func _test_front_control() -> void:
	print("[front_control]")
	var st := _make_init_state()
	_check(st.front_control == [0, 0, 0, 0, 0], "initial front control all zero")
	# 空战线结算不变
	GameLogic._update_front_control(st)
	_check(st.front_control == [0, 0, 0, 0, 0], "empty rows unchanged")
	# 单步兵 +50（行 0）
	_place_unit(st, 0, 0, 0, 2, 3)
	GameLogic._update_front_control(st)
	_check(st.front_control[0] == 50, "one infantry = +50")
	# 坦克 +100（行 1）
	_place_unit(st, 0, 1, 0, 2, 3, "tank_01")
	GameLogic._update_front_control(st)
	_check(st.front_control[1] == 100, "one tank = +100")
	# 骑兵 25×2 = +50（行 2）
	_place_unit(st, 0, 2, 0, 2, 3, "cavalry_01")
	_place_unit(st, 0, 2, 1, 2, 3, "cavalry_01")
	GameLogic._update_front_control(st)
	_check(st.front_control[2] == 50, "two cavalry = +50")
	# 双方并存 → 僵持不变（行 3）
	_place_unit(st, 0, 3, 0, 2, 3)
	_place_unit(st, 1, 3, 1, 2, 3)
	GameLogic._update_front_control(st)
	_check(st.front_control[3] == 0, "both sides present -> unchanged")
	# P1 坦克 → -100（行 4）
	_place_unit(st, 1, 4, 0, 2, 3, "tank_01")
	GameLogic._update_front_control(st)
	_check(st.front_control[4] == -100, "enemy tank = -100")
	# 非占领兵种（火炮）不贡献
	_place_unit(st, 0, 3, 2, 2, 3, "artillery_01")
	GameLogic._update_front_control(st)
	_check(st.front_control[3] == 0, "artillery does not contribute")
	# 封顶 +100：行 0/2 再结算一轮（单位仍在）50 → 100
	GameLogic._update_front_control(st)
	_check(st.front_control[0] == 100 and st.front_control[2] == 100, "values clamp at +100")
	# 夺回：行 4 清掉 P1 坦克，P0 步兵进驻 → -100 + 50 = -50
	st.board.set_unit(4, 0, null)
	_place_unit(st, 0, 4, 1, 2, 3)
	GameLogic._update_front_control(st)
	_check(st.front_control[4] == -50, "recapture: -100 -> -50 with one infantry")
	# 已占领战线单位清空 → 保持
	st.board.set_unit(1, 0, null)
	GameLogic._update_front_control(st)
	_check(st.front_control[1] == 100, "occupied line holds when vacated")
	# 4 回合夺回节奏：+100 被敌方 1 步兵逐回合 -50
	var st2 := _make_init_state()
	st2.front_control[0] = 100
	_place_unit(st2, 1, 0, 0, 2, 3)
	GameLogic._update_front_control(st2)
	_check(st2.front_control[0] == 50, "turn 1: 100 -> 50")
	GameLogic._update_front_control(st2)
	_check(st2.front_control[0] == 0, "turn 2: 50 -> 0")
	GameLogic._update_front_control(st2)
	_check(st2.front_control[0] == -50, "turn 3: 0 -> -50")
	GameLogic._update_front_control(st2)
	_check(st2.front_control[0] == -100, "turn 4: -50 -> -100 (captured)")


func _test_front_victory() -> void:
	print("[front_victory]")
	var st := _make_init_state()
	_check(GameLogic.check_front_victory(st) == -1, "no victory at all zeros")
	st.front_control = [100, 100, 100, 100, 100]
	_check(GameLogic.check_front_victory(st) == 0, "P1 wins with 5 lines at +100")
	st.front_control = [-100, -100, -100, -100, -100]
	_check(GameLogic.check_front_victory(st) == 1, "P2 wins with 5 lines at -100")
	st.front_control = [100, 100, 100, 100, -100]
	_check(GameLogic.check_front_victory(st) == -1, "mixed extremes not a win")
	st.front_control = [100, 100, 100, 100, 99]
	_check(GameLogic.check_front_victory(st) == -1, "4 lines at 100 is not a win")


func _test_visible_cells() -> void:
	print("[visible_cells]")
	var st := _make_init_state()
	# 无己方单位 → 全图迷雾
	var vis := GameLogic.compute_visible_cells(st, 0)
	_check(vis.is_empty(), "empty board -> nothing visible")
	# P0 步兵在 (1,1)，视野 adjacent_4 → 自身 + 上下左右
	_place_unit(st, 0, 1, 1, 2, 3)
	vis = GameLogic.compute_visible_cells(st, 0)
	_check(vis.size() == 5, "infantry adjacent_4 sees self + 4 cells, got %d" % vis.size())
	_check(vis.has(Vector2i(1, 1)), "own cell always visible")
	_check(vis.has(Vector2i(0, 1)) and vis.has(Vector2i(2, 1)), "vertical vision")
	_check(vis.has(Vector2i(1, 0)) and vis.has(Vector2i(1, 2)), "horizontal vision")
	_check(not vis.has(Vector2i(0, 0)), "diagonal outside adjacent_4 vision")
	# P1 视角看不到 P0 单位的视野
	var vis_p2 := GameLogic.compute_visible_cells(st, 1)
	_check(vis_p2.is_empty(), "enemy viewer sees nothing")
	# 潜行只影响单位显示，不影响格子可见性判定
	_place_unit(st, 1, 3, 3, 2, 3)  # 敌方单位位置本身可被视野判定
	vis = GameLogic.compute_visible_cells(st, 0)
	_check(not vis.has(Vector2i(3, 3)), "distant enemy cell stays fogged")

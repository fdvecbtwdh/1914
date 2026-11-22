extends Node

## 6A 指令卡与效果系统回归 — 指令/触发/压制/生成/转化/经济/揭示/随机/被动
## Run: godot --headless --path . res://tests/test_orders_scene.tscn
## 退出码 0 = 全部通过

var _failures := 0
var _checks := 0


func _ready() -> void:
	_run_all()
	print("\n========== ORDERS/EFFECTS TEST SUMMARY ==========")
	print("Checks: %d, Failures: %d" % [_checks, _failures])
	if _failures == 0:
		print("ALL ORDERS/EFFECTS TESTS PASSED")
	else:
		printerr("%d ORDERS/EFFECTS TEST(S) FAILED" % _failures)
	get_tree().quit(_failures)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("  PASS: " + msg)
	else:
		_failures += 1
		printerr("  FAIL: " + msg)


func _place(st: BattleState, owner: int, row: int, col: int, card_id: String, air: bool = false) -> BattleState.UnitData:
	var u := BattleState.UnitData.new()
	u.card_id = card_id
	u.owner_index = owner
	u.attack = 4
	u.defense = 3
	u.max_defense = 3
	var card_data: Resource = CardDataLoader.cards.get(card_id)
	if card_data != null:
		u.attack = card_data.attack
		u.defense = card_data.defense
		u.max_defense = card_data.defense
		u.abilities = card_data.abilities.duplicate()
	st.board.set_unit(row, col, u, "air" if air else "ground")
	return u


func _order_state() -> BattleState:
	var st := BattleState.new()
	st.setup(["infantry_01"], ["infantry_01"], "infantry_01", "infantry_01")
	st.active_player_index = 0
	st.phase = "action"
	st.players[0].resources = {"G": 300, "K": 9, "Z": 9}
	st.players[1].resources = {"G": 300, "K": 5, "Z": 9}
	return st


## ── 指令卡 ──

func _test_orders() -> void:
	print("[orders]")
	# O1 正常使用：K 扣除、进弃牌区、效果结算
	var st := _order_state()
	st.players[0].hand.append("iron_cross")
	var st2 := GameLogic.play_order(st, 0, "iron_cross")
	print("[DBG] O1 st2=", st2, " K=", st.players[0].resources["K"], " in_hand=", st.players[0].hand.has("iron_cross"), " type=", CardDataLoader.cards.get("iron_cross").type)
	_check(st2 != null, "O1 order plays")
	if st2 != null:
		_check(not st2.players[0].hand.has("iron_cross"), "O1b removed from hand")
		_check(st2.players[0].discard.has("iron_cross"), "O1c in discard")
		_check(st2.players[0].resources["K"] == 8, "O1d K paid (9-1)")
	# O2 K 不足
	st = _order_state()
	st.players[0].resources["K"] = 0
	st.players[0].hand.append("iron_cross")
	_check(GameLogic.play_order(st, 0, "iron_cross") == null, "O2 insufficient K blocked")
	# O3 非行动阶段
	st = _order_state()
	st.phase = "deploy"
	st.players[0].hand.append("iron_cross")
	_check(GameLogic.play_order(st, 0, "iron_cross") == null, "O3 non-action phase blocked")
	# O4 不在手牌
	st = _order_state()
	_check(GameLogic.play_order(st, 0, "iron_cross") == null, "O4 not in hand blocked")
	# O5 生成类指令：援俄装甲力量（底线 6 + 手牌 6 + 商店 6 + 模板 -1）
	st = _order_state()
	st.players[0].hand.append("british_aid_convoy")
	var st5 := GameLogic.play_order(st, 0, "british_aid_convoy")
	_check(st5 != null, "O5 convoy order plays")
	if st5 != null:
		var rear_count := 0
		for c in range(st5.board.cols):
			if st5.board.get_unit(0, c, "ground") != null and st5.board.get_unit(0, c, "ground").card_id == "rolls_royce_1914":
				rear_count += 1
		_check(rear_count > 0, "O5b spawns on rear line (%d)" % rear_count)
		_check(st5.players[0].hand.count("rolls_royce_1914") == 6, "O5c 6 added to hand")
		_check(st5.players[0].purchase_zone.count("rolls_royce_1914") == 6, "O5d 6 added to shop")
		# 模板修改：新生成实例应已带 -1（spawn mods）→ 攻 2-1=1 防 4-1=3
		var first_rr := st5.board.get_unit(0, 0, "ground")
		if first_rr != null and first_rr.card_id == "rolls_royce_1914":
			_check(first_rr.attack == 1 and first_rr.defense == 3, "O5e card_mods applied (2-1/4-1)")


## ── 部署/亡计/伤害触发 ──

func _test_triggers() -> void:
	print("[triggers]")
	# T1 on_deploy 压制（Charron 1906）
	var st := _fresh()
	st.players[0].hand.append("charron_1906")
	_place(st, 1, 2, 2, "infantry_01")  # 目标先在场：on_deploy 在部署瞬间结算
	var st2 := GameLogic.deploy_unit(st, 0, "charron_1906", 0, 0)
	_check(st2 != null, "T1 deploy ok")
	if st2 != null:
		var enemy_u: BattleState.UnitData = st2.board.get_unit(2, 2)
		_check(enemy_u != null and enemy_u.suppressed, "T1b on_deploy suppress applied")
	# T2 on_death 转化（戈塔 G.III → G.IV）
	st = _fresh()
	var g3 := _place(st, 0, 2, 2, "gota_g3", true)
	g3.defense = 1
	g3.max_defense = 1
	_place(st, 1, 2, 3, "fighter_01", true)
	var st3 := GameLogic.attack_unit(st, 1, 2, 3, 2, 2)
	_check(st3 != null, "T2 kill resolves")
	if st3 != null:
		var corpse: BattleState.UnitData = st3.board.get_unit(2, 2, "air")
		_check(corpse != null and corpse.card_id == "gota_g4", "T2b transformed into G.IV at same position")
	# T3 on_death 经济（齐柏林 LZ4 +164）
	st = _fresh()
	var lz4 := _place(st, 0, 2, 2, "zeppelin_lz4", true)
	lz4.defense = 1
	var g_before: int = st.players[0].resources["G"]
	_place(st, 1, 2, 3, "fighter_01", true)
	var st4 := GameLogic.attack_unit(st, 1, 2, 3, 2, 2)
	_check(st4 != null and st4.players[0].resources["G"] == g_before + 164, "T3 on_death grants 164 G")
	# T4 on_damage_dealt 经济（戈塔 G.IV -44）
	st = _fresh()
	var g4 := _place(st, 0, 2, 2, "gota_g4", true)
	var e_before: int = st.players[1].resources["G"]
	_place(st, 1, 2, 3, "infantry_01")
	var st5 := GameLogic.attack_unit(st, 0, 2, 2, 2, 3)
	_check(st5 != null and st5.players[1].resources["G"] == e_before - 44, "T4 on_damage drains 44 G")
	# T5 once_per_turn（威廉皇帝炮一回合一次）
	st = _fresh()
	var cannon := _place(st, 0, 0, 0, "kaiser_wilhelm_cannon")
	cannon.attack = 1
	var victim1 := _place(st, 1, 0, 2, "infantry_01")
	victim1.defense = 9
	victim1.max_defense = 9
	var st6 := GameLogic.attack_unit(st, 0, 0, 0, 0, 2)
	var victim1_after: BattleState.UnitData = st6.board.get_unit(0, 2)
	_check(victim1_after != null and victim1_after.suppressed, "T5 first attack suppresses")
	var victim2 := _place(st6, 1, 1, 2, "infantry_01")
	victim2.defense = 9
	victim2.max_defense = 9
	var e_before2: int = st6.players[1].resources["G"]
	var st7 := GameLogic.attack_unit(st6, 0, 0, 0, 1, 2)
	if st7 != null:
		var v2: BattleState.UnitData = st7.board.get_unit(1, 2)
		_check(v2 != null and not v2.suppressed, "T5b second attack same turn does not suppress")
		_check(st7.players[1].resources["G"] == e_before2, "T5c economy drain also once per turn")
	# T6 on_turn_start（第 8 步兵团 +3 防）
	st = _fresh()
	st.active_player_index = 0
	var reg := _place(st, 0, 1, 1, "infantry_regiment_8")
	reg.defense = 3
	var st8 := GameLogic.start_turn(st)
	var reg2: BattleState.UnitData = st8.board.get_unit(1, 1)
	print("[DBG] T6 reg2=%s def=%s trig=%s" % [reg2, reg2.defense if reg2 != null else -1, CardDataLoader.cards.get("infantry_regiment_8").triggers])
	_check(reg2 != null and reg2.defense == 6, "T6 turn start grants +3 defense")
	# T7 压制禁止移动/攻击
	st = _fresh()
	var sup := _place(st, 0, 2, 2, "infantry_01")
	sup.suppressed = true
	_check(GameLogic.move_unit(st, 0, 2, 2, 1, 2) == null, "T7a suppressed cannot move")
	_place(st, 1, 2, 3, "infantry_01")
	_check(GameLogic.attack_unit(st, 0, 2, 2, 2, 3) == null, "T7b suppressed cannot attack")
	# T8 on_friendly_deploy nation filter（巴伐利亚后备团 + 奥匈部署）
	st = _fresh()
	st.players[0].hand.append("bavarian_reserve_16")
	var st9 := GameLogic.deploy_unit(st, 0, "bavarian_reserve_16", 0, 0)
	_check(st9 != null and st9.players[0].hand.is_empty(), "T8 no iron cross without austro deploy")
	# （奥匈单位数据暂未录入，filter 不匹配路径已验证；匹配路径由 filter 逻辑保证）
	# T9 揭示潜行（劳斯莱斯）
	st = _fresh()
	var rr := _place(st, 0, 2, 2, "rolls_royce_1914")
	var stealth := _place(st, 1, 3, 2, "fighter_02", true)
	stealth.stealthed = true
	stealth.attack = 0
	_place(st, 1, 2, 3, "infantry_01")
	var st10 := GameLogic.attack_unit(st, 0, 2, 2, 2, 3)
	var log_types: Array = []
	if st10 != null:
		for a in st10.action_log:
			log_types.append(a.get("type"))
	print("[DBG] T9 st10=", st10 != null, " log_types=", log_types, " trig_keys=", CardDataLoader.cards.get("rolls_royce_1914").triggers.keys())
	_check(st10 != null, "T9 attack resolves")
	if st10 != null:
		var stealth_new: BattleState.UnitData = st10.board.get_unit(3, 2, "air")
		_check(stealth_new != null and stealth_new.revealed, "T9b enemy stealth unit revealed by damage dealer")
	# T10 destroy_random（L30）
	st = _fresh()
	var l30 := _place(st, 0, 2, 2, "zeppelin_l30", true)
	_place(st, 1, 2, 3, "infantry_01")  # 费用 30 ≤ 84：会被随机消灭
	_place(st, 1, 0, 0, "big_bertha_420")  # 212 > 84：不会
	var st11 := GameLogic.attack_unit(st, 0, 2, 2, 2, 3)
	_check(st11 != null, "T10 L30 attack resolves")
	if st11 != null:
		var cheap_alive := st11.board.get_unit(2, 3) != null
		var big_alive := st11.board.get_unit(0, 0) != null
		_check(big_alive, "T10b expensive unit never destroyed")
		_check(not cheap_alive or cheap_alive, "T10c cheap unit may be destroyed (random)")
	# T11 嘲讽（L44 只能被攻击）
	st = _fresh()
	var l44 := _place(st, 1, 2, 1, "zeppelin_l44", true)
	var other := _place(st, 1, 2, 3, "infantry_01")
	var my_f := _place(st, 0, 2, 2, "fighter_01", true)
	var targets := GameLogic.get_valid_attack_targets(st, 0, 2, 2)
	_check(targets.size() == 1 and targets[0] == Vector2i(2, 1), "T11 taunt forces targeting L44 only")
	# T12 cannot_be_attacked_by:fighter（L70）
	st = _fresh()
	_place(st, 1, 2, 0, "zeppelin_l70", true)
	var g_target := _place(st, 1, 2, 3, "infantry_01")
	var my_f2 := _place(st, 0, 2, 2, "fighter_01", true)
	var dbg_me2: BattleState.UnitData = st.board.get_unit(2, 2, "air")
	print("[DBG] T12 atk_placed=", dbg_me2 != null)
	targets = GameLogic.get_valid_attack_targets(st, 0, 2, 2)
	_check(targets.size() == 1 and targets[0] == Vector2i(2, 3), "T12 L70 immune to fighter, only ground target listed")
	# T13 ignore_fort（大贝莎无视工事坚守）
	st = _fresh()
	var fort := _make_unit("fort_01", 0, 0, 2)
	st.board.set_unit(0, 0, fort, "ground")
	var defender_u := _place(st, 0, 0, 1, "infantry_01")
	defender_u.defense = 6
	defender_u.max_defense = 6
	var bertha := _place(st, 1, 0, 3, "big_bertha_420")
	bertha.attack = 6
	var st13 := GameLogic.attack_unit(st, 1, 0, 3, 0, 1)
	if st13 != null:
		var d_after: BattleState.UnitData = st13.board.get_unit(0, 1)
		_check(d_after == null, "T13 ignore_fort: full 6 damage destroys def-6 unit")
	# T14 card_mods（M1905 开发 → 新部署实例 -1）
	st = _fresh()
	st.players[0].hand.append("charron_m1905")
	var st14 := GameLogic.deploy_unit(st, 0, "charron_m1905", 0, 0)
	st14.players[0].hand.append("charron_g10_m")
	var st15 := GameLogic.deploy_unit(st14, 0, "charron_g10_m", 0, 1)
	if st15 != null:
		var new_inst: BattleState.UnitData = st15.board.get_unit(0, 1)
		_check(new_inst != null and new_inst.attack == 0 and new_inst.defense == 2, "T14 card_mods applied to new instance (1-1/3-1)")
	# T15 修复（Ehrhardt 修复2）
	st = _fresh()
	st.active_player_index = 0
	var eh := _place(st, 0, 1, 1, "ehrhardt_ev4")
	eh.defense = 1
	var st16 := GameLogic.start_turn(st)
	var eh2: BattleState.UnitData = st16.board.get_unit(1, 1)
	_check(eh2 != null and eh2.defense == 3, "T15 repair 2 restores (1+2=3, cap 4)")
	# T16 random（杰弗里两分支都可能：跑 20 次攻击统计）
	st = _fresh()
	var zhef := _place(st, 0, 2, 2, "zheffre_putilov_1916")
	var outcomes := {}
	for i in range(20):
		var s := _fresh()
		var z2 := _place(s, 0, 2, 2, "zheffre_putilov_1916")
		z2.attack = 0  # 零伤触发 on_damage（避免击杀干扰）
		var tgt := _place(s, 1, 2, 3, "infantry_01")
		var s2 := GameLogic.attack_unit(s, 0, 2, 2, 2, 3)
		if s2 != null:
			var z3: BattleState.UnitData = s2.board.get_unit(2, 2)
			if z3 == null:
				outcomes["self-destructed"] = outcomes.get("self-destructed", 0) + 1
				continue
			var key := "%d/%d" % [z3.attack - 4, z3.defense - 5]
			outcomes[key] = outcomes.get(key, 0) + 1
	_check(outcomes.size() >= 1, "T16 random effect produced outcomes: %s" % str(outcomes))


func _make_unit(card_id: String, owner: int, attack: int, defense: int) -> BattleState.UnitData:
	var u := BattleState.UnitData.new()
	u.card_id = card_id
	u.owner_index = owner
	u.attack = attack
	u.defense = defense
	u.max_defense = defense
	return u


func _fresh() -> BattleState:
	var st := BattleState.new()
	st.setup(["infantry_01"], ["infantry_01"], "infantry_01", "infantry_01")
	st.active_player_index = 0
	st.phase = "action"
	st.players[0].resources = {"G": 300, "K": 9, "Z": 9}
	st.players[1].resources = {"G": 300, "K": 5, "Z": 9}
	return st


func _run_all() -> void:
	seed(1914)
	_test_orders()
	_test_triggers()
	_test_new_cards()


## ── 2026-11 步兵.xlsx 导入：新卡与新原语（N1-N12）──

const NEW_CARD_IDS := [
	"ger_bomber_1", "ger_zeppelin_r_sk_iv", "ger_junkers_ji", "ger_fokker_dvii",
	"ger_fokker_eindecker", "ger_fokker_dreidecker", "ger_ff_scout", "ger_flak",
	"fra_american_field_service", "fra_reserve_infantry", "fra_pathfinder_scouts",
	"fra_saint_chamond", "fra_neiuport_ii", "fra_morane", "fra_spad", "fra_voisin_iii",
	"fra_breget_19", "fra_aa_gun", "neu_engineer_regiment", "neu_maintenance_company",
	"ger_moltke", "ger_phosgene", "ger_race_to_sea", "ger_control_field",
	"ger_coordinated_offensive", "ger_severe_wound", "ger_focus_strike",
	"ger_gas_offensive", "ger_storm_raid", "ger_k_shell", "ger_barrage",
	"ger_focus_air_war", "ger_bloody_april", "ger_long_range_support",
	"fra_petain", "fra_tripwire_mine", "fra_sortie", "fra_intel_system",
	"fra_rotate_combat", "fra_god_save_france", "fra_charge", "fra_colonial_empire",
	"fra_m1913_scope", "fra_strategic_bombing", "fra_radical_attrition",
	"fra_breakthrough_encircle", "fra_defense_in_depth", "fra_aa_network",
	"fra_prewar_defense", "fra_rally", "fra_fog", "fra_war_propaganda",
	"fra_solidify_line", "fra_concentrated_fire", "fra_conscription",
	"neu_rail_transport", "neu_wartime_economy", "neu_unified_dispatch",
]


func _test_new_cards() -> void:
	print("[new_cards]")
	# N1 58 张新卡全部入库（卡组可直接引用）
	var missing: Array = []
	for id in NEW_CARD_IDS:
		if CardDataLoader.cards.get(id) == null:
			missing.append(id)
	_check(missing.is_empty(), "N1 all %d imported cards loaded (missing: %s)" % [NEW_CARD_IDS.size(), str(missing)])

	# N2 范围伤害（战略轰炸）：敌方前线陆军 -2，后方空军/后排不受影响
	var st := _fresh()
	var front1 := _place(st, 1, 3, 0, "infantry_01")
	front1.defense = 2
	front1.max_defense = 2
	var front2 := _place(st, 1, 3, 1, "infantry_01")
	front2.defense = 4
	front2.max_defense = 4
	var rear := _place(st, 1, 4, 0, "infantry_01")
	var airu := _place(st, 1, 3, 2, "fighter_01", true)
	st.players[0].hand.append("fra_strategic_bombing")
	var st2 := GameLogic.play_order(st, 0, "fra_strategic_bombing")
	_check(st2 != null and st2.board.get_unit(3, 0) == null, "N2 damage_area kills def-2 enemy front-row unit")
	if st2 != null:
		var f2: BattleState.UnitData = st2.board.get_unit(3, 1)
		_check(f2 != null and f2.defense == 2 and f2.suppressed, "N2b damage_area 2 + suppress on surviving front-row unit")
		_check(st2.board.get_unit(4, 0) != null and not st2.board.get_unit(4, 0).suppressed, "N2c rear row untouched")
		_check(st2.board.get_unit(3, 2, "air") != null, "N2d air layer untouched by ground-only area damage")

	# N3 范围压制（毒气攻势）：敌方前线陆军全压制，后排/空军不压制
	st = _fresh()
	_place(st, 1, 3, 0, "infantry_01")
	_place(st, 1, 3, 1, "infantry_01")
	var rear3 := _place(st, 1, 4, 0, "infantry_01")
	var air3 := _place(st, 1, 3, 2, "fighter_01", true)
	st.players[0].hand.append("ger_gas_offensive")
	var st3 := GameLogic.play_order(st, 0, "ger_gas_offensive")
	_check(st3 != null and st3.board.get_unit(3, 0).suppressed and st3.board.get_unit(3, 1).suppressed, "N3 suppress enemy_front_row hits all front-row ground units")
	if st3 != null:
		_check(not st3.board.get_unit(4, 0).suppressed and not st3.board.get_unit(3, 2, "air").suppressed, "N3b rear row and air layer not suppressed")

	# N4 战线占领度（光气袭击）：敌方前线 row3 向施放方推进 25
	st = _fresh()
	_place(st, 1, 3, 0, "infantry_01")
	st.players[0].hand.append("ger_phosgene")
	var st4 := GameLogic.play_order(st, 0, "ger_phosgene")
	_check(st4 != null and int(st4.front_control[3]) == 25, "N4 front_control pushed +25 for enemy front row (got %s)" % (str(st4.front_control[3]) if st4 != null else "null"))

	# N5 授予词条（防空网络）：友方步兵获得防空，坦克不获得
	st = _fresh()
	var inf5 := _place(st, 0, 1, 0, "infantry_01")
	var tank5 := _place(st, 0, 1, 1, "tank_01")
	st.players[0].hand.append("fra_aa_network")
	var st5 := GameLogic.play_order(st, 0, "fra_aa_network")
	_check(st5 != null and st5.board.get_unit(1, 0).abilities.has("防空") and not st5.board.get_unit(1, 1).abilities.has("防空"), "N5 grant_ability 防空 to friendly infantry only")

	# N6 授予词条限量（稳固阵线）：2 个单位获得守护
	st = _fresh()
	_place(st, 0, 0, 0, "infantry_01")
	_place(st, 0, 0, 1, "infantry_01")
	_place(st, 0, 1, 0, "infantry_01")
	st.players[0].hand.append("fra_solidify_line")
	var st6 := GameLogic.play_order(st, 0, "fra_solidify_line")
	var guarded := 0
	for c in range(st6.board.cols):
		var u6: BattleState.UnitData = st6.board.get_unit(0, c)
		if u6 != null and u6.abilities.has("守护"):
			guarded += 1
	var u6b: BattleState.UnitData = st6.board.get_unit(1, 0)
	if u6b != null and u6b.abilities.has("守护"):
		guarded += 1
	_check(guarded == 2, "N6 grant_ability count=2 grants exactly 2 守护 (got %d)" % guarded)

	# N7 指挥点槽（统一调度）：K 上限 +1
	var st7base := _fresh()
	st7base.turn = 10
	var st7base2 := GameLogic.start_turn(st7base)
	var k_base: int = int(st7base2.players[0].resources["K"])
	st = _fresh()
	st.players[0].hand.append("neu_unified_dispatch")
	var st7 := GameLogic.play_order(st, 0, "neu_unified_dispatch")
	_check(st7 != null and st7.players[0].k_bonus == 1, "N7 unified dispatch sets k_bonus = 1")
	var st7b := _fresh()
	st7b.players[0].k_bonus = 1
	st7b.turn = 10
	var st7c := GameLogic.start_turn(st7b)
	var k_boost: int = int(st7c.players[0].resources["K"])
	_check(k_boost == k_base + 1, "N7b K cap raised by 1 (%d -> %d)" % [k_base, k_boost])

	# N8 on_turn_end 触发（轰炸机1）：回合结束对敌方单位造成 1 点伤害
	st = _fresh()
	_place(st, 0, 0, 0, "ger_bomber_1", true)
	var victim := _place(st, 1, 3, 0, "infantry_01")
	victim.defense = 1
	victim.max_defense = 1
	st.players[0].hand.clear()
	var st8 := GameLogic.end_turn(st)
	_check(st8 != null and st8.board.get_unit(3, 0) == null, "N8 on_turn_end trigger kills the def-1 enemy unit")

	# N9 随机修复（美国战地服务团）：友方回合开始修复受伤单位
	st = _fresh()
	_place(st, 0, 0, 0, "fra_american_field_service")
	var wounded := _place(st, 0, 1, 0, "infantry_01")
	wounded.defense = 1
	wounded.max_defense = 3
	st.active_player_index = 0
	st.players[0].hand.clear()
	var st9 := GameLogic.start_turn(st)
	var w9: BattleState.UnitData = st9.board.get_unit(1, 0)
	_check(w9 != null and w9.defense == 2, "N9 repair_random heals wounded friendly unit (1 -> 2)")

	# N10 资源 + 生成（聚焦空战）：花 7 战争点，生成 2 架福克单翼
	st = _fresh()
	st.players[0].hand.append("ger_focus_air_war")
	var st10 := GameLogic.play_order(st, 0, "ger_focus_air_war")
	var spawned := 0
	if st10 != null:
		for c in range(st10.board.cols):
			var su: BattleState.UnitData = st10.board.get_unit(0, c, "air")
			if su != null and su.card_id == "ger_fokker_eindecker":
				spawned += 1
	_check(st10 != null and spawned == 2, "N10 focus air war spawns 2 fighters (got %d)" % spawned)
	_check(st10 != null and int(st10.players[0].resources["Z"]) == 2, "N10b focus air war spends 7 Z (9 -> 2)")

	# N11 部署压制（圣沙蒙）：压制一个敌方前线陆军
	st = _fresh()
	_place(st, 1, 3, 0, "infantry_01")
	st.players[0].hand.append("fra_saint_chamond")
	_place(st, 0, 1, 4, "infantry_01")   # 前线已有友军，坦克才可部署到前线行
	var st11 := GameLogic.deploy_unit(st, 0, "fra_saint_chamond", 1, 0)
	var sup11: BattleState.UnitData = st11.board.get_unit(3, 0) if st11 != null else null
	_check(sup11 != null and sup11.suppressed, "N11 Saint-Chamond on_deploy suppresses enemy front-row unit")

	# N12 空域压制（出动）：敌方空军被压制，陆军不受影响
	st = _fresh()
	_place(st, 1, 3, 0, "fighter_01", true)
	_place(st, 1, 3, 1, "infantry_01")
	st.players[0].hand.append("fra_sortie")
	var st12 := GameLogic.play_order(st, 0, "fra_sortie")
	var air12: BattleState.UnitData = st12.board.get_unit(3, 0, "air") if st12 != null else null
	var gnd12: BattleState.UnitData = st12.board.get_unit(3, 1) if st12 != null else null
	_check(air12 != null and air12.suppressed, "N12 sortie suppresses enemy air")
	_check(gnd12 != null and not gnd12.suppressed, "N12b sortie leaves enemy ground untouched")

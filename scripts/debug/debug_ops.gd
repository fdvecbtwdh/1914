extends RefCounted
class_name DebugOps

## 调试操作集合 — 全部 static、纯逻辑、可在 headless 下测试，不依赖 UI。
## 所有改局面的操作：duplicate(true) 拷贝 BattleState → 修改 → tm.debug_apply_state(ns)。
## debug_apply_state 绝不发 action_applied，避免联网转发未知指令 / 污染录像。

const RES_KEYS: Array[String] = ["G", "K", "Z"]
## 注意：不含 "draw" —— 它是 end_turn 内部的瞬态阶段（紧接着 start_turn 会改掉），
## TurnManager 的 _phase_allows/_skip_phase 都没有 draw 分支，手动设成 draw 会把对局卡死。
const PHASES: Array[String] = ["purchase", "deploy", "action"]
const LAYERS: Array[String] = ["ground", "air"]
const MAX_RES := 999

const SCENE_PATHS := {
	"menu": "res://scenes/main_menu.tscn",
	"battle": "res://scenes/battle.tscn",
	"deck": "res://scenes/deck_editor.tscn",
}


static func _t(key: String) -> String:
	return String(TranslationServer.translate(key))


static func _no_game_msg() -> String:
	return _t("错误：当前不在对局中（没有可用的 BattleState）")


static func _state_of(tm: TurnManager) -> BattleState:
	if tm == null or not is_instance_valid(tm):
		return null
	return tm.battle_state


static func _apply(tm: TurnManager, ns: BattleState, emit_game_over: bool = false) -> void:
	if tm == null or not is_instance_valid(tm) or ns == null:
		return
	tm.debug_apply_state(ns, emit_game_over)


static func _valid_owner(owner: int) -> bool:
	return owner == -1 or owner == 0 or owner == 1


static func _parse_actor(tok: String) -> int:
	var t := tok.to_lower()
	if t == "p1" or t == "1":
		return 0
	if t == "p2" or t == "2":
		return 1
	if t == "all":
		return -1
	return -2


static func _actor_label(actor: int) -> String:
	if actor == -1:
		return _t("全部")
	if actor == 0:
		return "P1"
	if actor == 1:
		return "P2"
	return "?"


static func _winner_text(winner: int) -> String:
	if winner == -1:
		return _t("无")
	return "P%d" % (winner + 1)


static func _in_bounds(state: BattleState, row: int, col: int) -> bool:
	return row >= 0 and row < state.board.rows and col >= 0 and col < state.board.cols


static func _all_units(state: BattleState) -> Array:
	var out: Array = []
	if state == null:
		return out
	for layer in LAYERS:
		for r in range(state.board.rows):
			for c in range(state.board.cols):
				var u: BattleState.UnitData = state.board.get_unit(r, c, layer)
				if u != null:
					out.append({"row": r, "col": c, "layer": layer, "unit": u})
	return out


## ── 资源操作 ──

static func add_resources(tm: TurnManager, player: int, key: String, delta: int) -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	var k := key.to_upper()
	if not RES_KEYS.has(k):
		return _t("错误：资源类型必须是 G / K / Z，收到 '%s'") % key
	if player < 0 or player >= st.players.size():
		return _t("错误：玩家编号必须是 0 或 1")
	var ns: BattleState = st.duplicate(true)
	var before: int = int(ns.players[player].resources.get(k, 0))
	var after: int = maxi(0, before + delta)
	ns.players[player].resources[k] = after
	_apply(tm, ns, false)
	return "P%d %s: %d → %d" % [player + 1, k, before, after]


static func set_resources(tm: TurnManager, player: int, key: String, value: int) -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	var k := key.to_upper()
	if not RES_KEYS.has(k):
		return _t("错误：资源类型必须是 G / K / Z，收到 '%s'") % key
	if player < 0 or player >= st.players.size():
		return _t("错误：玩家编号必须是 0 或 1")
	var ns: BattleState = st.duplicate(true)
	var before: int = int(ns.players[player].resources.get(k, 0))
	var after: int = maxi(0, value)
	ns.players[player].resources[k] = after
	_apply(tm, ns, false)
	return "P%d %s: %d → %d" % [player + 1, k, before, after]


static func max_resources(tm: TurnManager, actor: int) -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	if not _valid_owner(actor):
		return _t("错误：范围必须是 -1（双方）/ 0（P1）/ 1（P2）")
	var ns: BattleState = st.duplicate(true)
	for i in range(ns.players.size()):
		if actor == -1 or actor == i:
			ns.players[i].resources["G"] = MAX_RES
			ns.players[i].resources["K"] = MAX_RES
			ns.players[i].resources["Z"] = MAX_RES
	_apply(tm, ns, false)
	return _t("已将 %s 的资源设为 %d（G/K/Z）") % [_actor_label(actor), MAX_RES]


static func zero_resources(tm: TurnManager, actor: int) -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	if not _valid_owner(actor):
		return _t("错误：范围必须是 -1（双方）/ 0（P1）/ 1（P2）")
	var ns: BattleState = st.duplicate(true)
	for i in range(ns.players.size()):
		if actor == -1 or actor == i:
			ns.players[i].resources["G"] = 0
			ns.players[i].resources["K"] = 0
			ns.players[i].resources["Z"] = 0
	_apply(tm, ns, false)
	return _t("已将 %s 的资源清零") % _actor_label(actor)


## ── 回合/阶段/胜负 ──

static func set_turn(tm: TurnManager, n: int) -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	if n < 1:
		return _t("错误：回合数必须 >= 1，收到 %d") % n
	var ns: BattleState = st.duplicate(true)
	var before := ns.turn
	ns.turn = n
	_apply(tm, ns, false)
	return _t("回合: %d → %d") % [before, n]


static func set_phase(tm: TurnManager, phase: String) -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	var p := phase.to_lower()
	if p == "draw":
		return _t("错误：draw 是回合切换的瞬态阶段，不能手动设置（用 purchase / deploy / action）")
	if not PHASES.has(p):
		return _t("错误：阶段必须是 purchase / deploy / action，收到 '%s'") % phase
	var ns: BattleState = st.duplicate(true)
	var before := ns.phase
	ns.phase = p
	_apply(tm, ns, false)
	return _t("阶段: %s → %s") % [before, p]


static func set_active_player(tm: TurnManager, idx: int) -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	if idx < 0 or idx > 1:
		return _t("错误：行动方编号必须是 0（P1）或 1（P2），收到 %d") % idx
	var ns: BattleState = st.duplicate(true)
	var before := ns.active_player_index
	ns.active_player_index = idx
	_apply(tm, ns, false)
	return _t("行动方: P%d → P%d") % [before + 1, idx + 1]


static func force_end_turn(tm: TurnManager) -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	if st.winner != -1:
		return _t("错误：对局已结束（winner = P%d），请先 nowin 再继续操作") % (st.winner + 1)
	var ns: BattleState = GameLogic.end_turn(st)
	if ns == null:
		return _t("错误：结束回合失败")
	if ns.winner == -1:
		ns = GameLogic.start_turn(ns)
		if ns == null:
			return _t("错误：开始新回合失败")
	tm.debug_apply_state(ns, ns.winner != -1)
	if ns.winner != -1:
		return _t("已结束回合：对局结束，胜者 P%d（第 %d 回合，阶段 %s）") % [ns.winner + 1, ns.turn, ns.phase]
	return _t("已结束回合：第 %d 回合，阶段 %s，行动方 P%d") % [ns.turn, ns.phase, ns.active_player_index + 1]


static func skip_phase(tm: TurnManager) -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	if st.winner != -1:
		return _t("错误：对局已结束（winner = P%d），请先 nowin 再继续操作") % (st.winner + 1)
	var ns: BattleState = tm._skip_phase(st)
	if ns == null:
		return _t("错误：跳过阶段失败")
	tm.debug_apply_state(ns, ns.winner != -1)
	if ns.winner != -1:
		return _t("已跳过阶段：对局结束，胜者 P%d") % (ns.winner + 1)
	return _t("已跳过阶段：阶段 %s，行动方 P%d，第 %d 回合") % [ns.phase, ns.active_player_index + 1, ns.turn]


static func force_win(tm: TurnManager, winner_idx: int) -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	if winner_idx < 0 or winner_idx > 1:
		return _t("错误：胜者必须是 0（P1）或 1（P2），收到 %d") % winner_idx
	if st.winner != -1:
		# 已判定过胜负：再判一次会重复 game_over（重复弹结算菜单 + 重复上传录像）
		return _t("错误：对局已判定 P%d 获胜，请先 nowin 再重新判定") % (st.winner + 1)
	var ns: BattleState = st.duplicate(true)
	ns.winner = winner_idx
	ns.phase = "game_over"
	tm.debug_apply_state(ns, true)
	return _t("已判定 P%d 获胜（已触发 game_over 结算）") % (winner_idx + 1)


static func cancel_win(tm: TurnManager) -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	var ns: BattleState = st.duplicate(true)
	ns.winner = -1
	if ns.phase == "game_over":
		ns.phase = "action"
	_apply(tm, ns, false)
	return _t("已取消胜负判定（winner = -1）")


## ── 单位操作 ──

static func spawn_unit(tm: TurnManager, card_id: String, row: int, col: int, owner_idx: int, layer := "") -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	var card_data: Resource = CardDataLoader.cards.get(card_id)
	if card_data == null:
		return _t("错误：卡牌不存在：%s") % card_id
	if card_data.type != "unit":
		return _t("错误：%s 不是单位卡（type=%s）") % [card_id, str(card_data.type)]
	if owner_idx < 0 or owner_idx > 1:
		return _t("错误：归属必须是 0（P1）或 1（P2），收到 %d") % owner_idx
	if not _in_bounds(st, row, col):
		return _t("错误：坐标越界 (%d,%d)，棋盘为 %dx%d") % [row, col, st.board.rows, st.board.cols]
	var lay := layer
	if lay == "":
		lay = "air" if GameLogic._is_air_unit(str(card_data.unit_class)) else "ground"
	if lay != "ground" and lay != "air":
		return _t("错误：图层必须是 ground 或 air，收到 '%s'") % layer
	var ns: BattleState = st.duplicate(true)
	if ns.board.get_unit(row, col, lay) != null:
		return _t("错误：(%d,%d) %s 层已有单位") % [row, col, lay]
	var unit := BattleState.UnitData.new()
	unit.card_id = card_id
	unit.owner_index = owner_idx
	unit.attack = GameEffects.template_atk(ns, card_id)
	unit.defense = GameEffects.template_def(ns, card_id)
	unit.max_defense = unit.defense
	unit.abilities = card_data.abilities.duplicate()
	GameLogic._init_unit_from_card(unit, card_data)
	ns.board.set_unit(row, col, unit, lay)
	GameLogic._refresh_guards(ns)
	_apply(tm, ns, false)
	return _t("已生成 %s（P%d %s）于 (%d,%d)：攻 %d / 防 %d") % [
		card_id, owner_idx + 1, _t("空域层") if lay == "air" else _t("地面层"), row, col, unit.attack, unit.defense
	]


static func remove_unit(tm: TurnManager, row: int, col: int, layer := "ground") -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	if not _in_bounds(st, row, col):
		return _t("错误：坐标越界 (%d,%d)") % [row, col]
	if layer != "ground" and layer != "air":
		return _t("错误：图层必须是 ground 或 air，收到 '%s'") % layer
	var ns: BattleState = st.duplicate(true)
	var u: BattleState.UnitData = ns.board.get_unit(row, col, layer)
	if u == null:
		return _t("错误：(%d,%d) %s 层没有单位") % [row, col, layer]
	var cid := u.card_id
	ns.board.set_unit(row, col, null, layer)
	GameLogic._refresh_guards(ns)
	_apply(tm, ns, false)
	return _t("已移除 (%d,%d) %s 层的 %s") % [row, col, layer, cid]


static func kill_all(tm: TurnManager, owner := -1) -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	if not _valid_owner(owner):
		return _t("错误：范围必须是 -1（双方）/ 0（P1）/ 1（P2）")
	var ns: BattleState = st.duplicate(true)
	var count := 0
	for info in _all_units(ns):
		var u: BattleState.UnitData = info["unit"]
		if owner == -1 or u.owner_index == owner:
			ns.board.set_unit(int(info["row"]), int(info["col"]), null, str(info["layer"]))
			count += 1
	if count > 0:
		GameLogic._refresh_guards(ns)
	_apply(tm, ns, false)
	return _t("已击杀 %d 个单位（范围：%s）") % [count, _actor_label(owner)]


static func heal_all(tm: TurnManager, owner := -1) -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	if not _valid_owner(owner):
		return _t("错误：范围必须是 -1（双方）/ 0（P1）/ 1（P2）")
	var ns: BattleState = st.duplicate(true)
	var count := 0
	for info in _all_units(ns):
		var u: BattleState.UnitData = info["unit"]
		if owner != -1 and u.owner_index != owner:
			continue
		u.defense = u.max_defense
		u.suppressed = false
		u.has_acted = false
		u.has_attacked = false
		u.move_count = 0
		count += 1
	_apply(tm, ns, false)
	return _t("已治疗 %d 个单位（范围：%s）：回满防御并清除压制/行动标记") % [count, _actor_label(owner)]


static func buff_all(tm: TurnManager, owner := -1, atk_delta := 0, def_delta := 0) -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	if not _valid_owner(owner):
		return _t("错误：范围必须是 -1（双方）/ 0（P1）/ 1（P2）")
	var ns: BattleState = st.duplicate(true)
	var count := 0
	for info in _all_units(ns):
		var u: BattleState.UnitData = info["unit"]
		if owner != -1 and u.owner_index != owner:
			continue
		u.attack = maxi(0, u.attack + atk_delta)
		var new_max := maxi(1, u.max_defense + def_delta)
		u.max_defense = new_max
		u.defense = clampi(u.defense + def_delta, 1, new_max)
		count += 1
	_apply(tm, ns, false)
	return _t("已强化 %d 个单位（范围：%s）：攻 %+d / 防 %+d（防御下限 1）") % [count, _actor_label(owner), atk_delta, def_delta]


static func give_card(tm: TurnManager, card_id: String, player_idx: int, to_deck := false) -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	var card_data: Resource = CardDataLoader.cards.get(card_id)
	if card_data == null:
		return _t("错误：卡牌不存在：%s") % card_id
	if player_idx < 0 or player_idx > 1:
		return _t("错误：玩家编号必须是 0 或 1")
	var ns: BattleState = st.duplicate(true)
	if to_deck:
		ns.players[player_idx].deck.append(card_id)
	else:
		ns.players[player_idx].hand.append(card_id)
	_apply(tm, ns, false)
	return _t("已给 P%d %s：%s") % [player_idx + 1, _t("牌库") if to_deck else _t("手牌"), card_id]


static func clear_board(tm: TurnManager) -> String:
	var st := _state_of(tm)
	if st == null:
		return _no_game_msg()
	var ns: BattleState = st.duplicate(true)
	var count := 0
	for info in _all_units(ns):
		ns.board.set_unit(int(info["row"]), int(info["col"]), null, str(info["layer"]))
		count += 1
	_apply(tm, ns, false)
	return _t("已清空棋盘（移除 %d 个单位）") % count


## ── 文本输出 ──

static func board_text(state: BattleState) -> String:
	if state == null:
		return _t("错误：无对局状态")
	var lines: Array[String] = []
	var header: Array[String] = []
	for c in range(state.board.cols):
		header.append("C%d" % c)
	lines.append("     " + " | ".join(header))
	for r in range(state.board.rows):
		var cells: Array[String] = []
		for c in range(state.board.cols):
			var parts: Array[String] = []
			for layer in LAYERS:
				var u: BattleState.UnitData = state.board.get_unit(r, c, layer)
				if u != null:
					parts.append("%s:%s%s(%d/%d)" % [
						"P%d" % (u.owner_index + 1), u.card_id,
						_t("空") if layer == "air" else _t("陆"), u.attack, u.defense
					])
			cells.append("+".join(parts) if not parts.is_empty() else "·")
		lines.append("R%d   %s" % [r, " | ".join(cells)])
	return "\n".join(lines)


static func units_text(state: BattleState) -> String:
	if state == null:
		return _t("错误：无对局状态")
	var units := _all_units(state)
	if units.is_empty():
		return _t("（棋盘上没有单位）")
	var lines: Array[String] = []
	lines.append(_t("行 列 层 归属 卡牌 攻/防 状态"))
	for info in units:
		var u: BattleState.UnitData = info["unit"]
		var tags: Array[String] = []
		if u.has_acted:
			tags.append(_t("已动"))
		if u.has_attacked:
			tags.append(_t("已攻"))
		if u.suppressed:
			tags.append(_t("压制"))
		if u.patrolling:
			tags.append(_t("巡逻"))
		if u.stealthed:
			tags.append(_t("潜行"))
			if u.revealed:
				tags.append(_t("已揭示"))
		if u.is_guarded:
			tags.append(_t("被守护"))
		if u.firm_level > 0:
			tags.append(_t("坚守%d") % u.firm_level)
		if u.supply_level > 0:
			tags.append(_t("补给%d") % u.supply_level)
		var status := " ".join(tags) if not tags.is_empty() else _t("正常")
		lines.append("%d %d %s P%d %s %d/%d %s" % [
			int(info["row"]), int(info["col"]), str(info["layer"]),
			u.owner_index + 1, u.card_id, u.attack, u.defense, status
		])
	return "\n".join(lines)


static func state_summary(state: BattleState) -> String:
	if state == null:
		return _t("错误：无对局状态")
	var lines: Array[String] = []
	lines.append(_t("回合 %d | 阶段 %s | 行动方 P%d | winner=%s") % [
		state.turn, state.phase, state.active_player_index + 1, _winner_text(state.winner)
	])
	for i in range(state.players.size()):
		var p = state.players[i]
		var res: Dictionary = p.resources
		lines.append(_t("P%d 资源 G=%s K=%s Z=%s | 手牌 %d 牌库 %d 弃牌 %d 购买区 %d") % [
			i + 1, str(res.get("G", 0)), str(res.get("K", 0)), str(res.get("Z", 0)),
			p.hand.size(), p.deck.size(), p.discard.size(), p.purchase_zone.size()
		])
	lines.append(_t("棋盘单位数：%d") % _all_units(state).size())
	lines.append(_t("战线占领度 front_control：%s") % str(state.front_control))
	lines.append(_t("状态指纹：%s") % GameLogic.state_fingerprint(state))
	return "\n".join(lines)


static func state_json(state: BattleState) -> String:
	if state == null:
		return "{\"error\": \"%s\"}" % _t("无对局状态")
	var players_arr: Array = []
	for i in range(state.players.size()):
		var p = state.players[i]
		players_arr.append({
			"index": i,
			"resources": p.resources.duplicate(true),
			"hand_count": p.hand.size(),
			"deck_count": p.deck.size(),
			"discard_count": p.discard.size(),
			"purchase_zone_count": p.purchase_zone.size(),
			"hand": p.hand.duplicate(),
			"purchase_zone": p.purchase_zone.duplicate(),
		})
	var units_arr: Array = []
	for info in _all_units(state):
		var u: BattleState.UnitData = info["unit"]
		units_arr.append({
			"row": int(info["row"]),
			"col": int(info["col"]),
			"layer": str(info["layer"]),
			"card_id": u.card_id,
			"owner": u.owner_index,
			"attack": u.attack,
			"defense": u.defense,
			"max_defense": u.max_defense,
			"has_acted": u.has_acted,
			"has_attacked": u.has_attacked,
			"move_count": u.move_count,
			"suppressed": u.suppressed,
			"patrolling": u.patrolling,
			"stealthed": u.stealthed,
			"revealed": u.revealed,
		})
	var data := {
		"turn": state.turn,
		"phase": state.phase,
		"active_player_index": state.active_player_index,
		"winner": state.winner,
		"fingerprint": GameLogic.state_fingerprint(state),
		"front_control": state.front_control.duplicate(),
		"players": players_arr,
		"unit_count": units_arr.size(),
		"units": units_arr,
	}
	return JSON.stringify(data, "  ")


## ── 命令解析入口（UI 和测试共用）──

static func run_command(tm: TurnManager, line: String) -> String:
	var trimmed := str(line).strip_edges()
	if trimmed == "" or trimmed.begins_with("#"):
		return ""
	var parts := _split(trimmed)
	if parts.is_empty():
		return ""
	var cmd := parts[0].to_lower()
	var st := _state_of(tm)
	match cmd:
		"help":
			return help_text()
		"state":
			if st == null:
				return _no_game_msg()
			if parts.size() > 1 and parts[1].to_lower() == "json":
				return state_json(st)
			return state_summary(st)
		"board":
			if st == null:
				return _no_game_msg()
			return board_text(st)
		"units":
			if st == null:
				return _no_game_msg()
			return units_text(st)
		"fp":
			if st == null:
				return _no_game_msg()
			return _t("状态指纹：%s") % GameLogic.state_fingerprint(st)
		"res":
			if st == null:
				return _no_game_msg()
			return _cmd_res(tm, st, parts, false)
		"addres":
			if st == null:
				return _no_game_msg()
			return _cmd_res(tm, st, parts, true)
		"rich":
			if st == null:
				return _no_game_msg()
			return _cmd_actor_simple(tm, st, parts, "rich")
		"poor":
			if st == null:
				return _no_game_msg()
			return _cmd_actor_simple(tm, st, parts, "poor")
		"turn":
			if st == null:
				return _no_game_msg()
			if parts.size() < 2 or not parts[1].is_valid_int():
				return _t("错误：用法 turn <n>（n 为正整数）")
			return set_turn(tm, parts[1].to_int())
		"phase":
			if st == null:
				return _no_game_msg()
			if parts.size() < 2:
				return _t("错误：用法 phase <purchase|deploy|action>")
			return set_phase(tm, parts[1])
		"player":
			if st == null:
				return _no_game_msg()
			if parts.size() < 2 or not parts[1].is_valid_int():
				return _t("错误：用法 player <1|2>")
			var pn := parts[1].to_int()
			if pn != 1 and pn != 2:
				return _t("错误：player 参数必须是 1 或 2，收到 %d") % pn
			return set_active_player(tm, pn - 1)
		"endturn":
			return force_end_turn(tm)
		"skip":
			return skip_phase(tm)
		"win":
			if st == null:
				return _no_game_msg()
			if parts.size() < 2 or not parts[1].is_valid_int():
				return _t("错误：用法 win <1|2>")
			var wn := parts[1].to_int()
			if wn != 1 and wn != 2:
				return _t("错误：win 参数必须是 1 或 2，收到 %d") % wn
			return force_win(tm, wn - 1)
		"nowin":
			return cancel_win(tm)
		"spawn":
			if st == null:
				return _no_game_msg()
			return _cmd_spawn(tm, st, parts)
		"kill":
			if st == null:
				return _no_game_msg()
			return _cmd_kill(tm, st, parts)
		"killall":
			if st == null:
				return _no_game_msg()
			return _cmd_actor_simple(tm, st, parts, "killall")
		"clearboard":
			return clear_board(tm)
		"heal":
			if st == null:
				return _no_game_msg()
			return _cmd_actor_simple(tm, st, parts, "heal")
		"buff":
			if st == null:
				return _no_game_msg()
			return _cmd_buff(tm, st, parts)
		"give":
			if st == null:
				return _no_game_msg()
			return _cmd_give(tm, st, parts)
		"reveal":
			return _cmd_reveal(parts)
		"ai":
			return _cmd_ai(parts)
		"timescale":
			return _cmd_timescale(parts)
		"banner":
			return _cmd_banner(parts)
		"scene":
			return _cmd_scene(parts)
		"reload":
			return _cmd_reload()
		"shot":
			return _cmd_shot()
		"logs":
			return _cmd_logs(parts)
		"copy":
			return _cmd_copy(st, parts)
		"update":
			return _cmd_update()
		"quit":
			return _cmd_quit()
		_:
			return _t("错误：未知命令 '%s'。输入 help 查看可用命令。") % parts[0]


static func _split(line: String) -> Array[String]:
	var cleaned := line.strip_edges().replace("\t", " ").replace("\r", " ")
	var raw := cleaned.split(" ", false)
	var out: Array[String] = []
	for s in raw:
		out.append(str(s))
	return out


static func _cmd_res(tm: TurnManager, st: BattleState, parts: Array[String], is_add: bool) -> String:
	if parts.size() < 3:
		return _t("错误：用法 %s <G|K|Z> <n> [p1|p2|all]") % ("addres" if is_add else "res")
	var k := parts[1].to_upper()
	if not RES_KEYS.has(k):
		return _t("错误：资源类型必须是 G / K / Z，收到 '%s'") % parts[1]
	if not parts[2].is_valid_int():
		return _t("错误：资源数值必须是整数，收到 '%s'") % parts[2]
	var n := parts[2].to_int()
	var actor := st.active_player_index
	if parts.size() > 3:
		actor = _parse_actor(parts[3])
		if actor == -2:
			return _t("错误：玩家参数应为 p1 / p2 / all，收到 '%s'") % parts[3]
	if actor == -1:
		var msgs: Array[String] = []
		for pi in range(2):
			if is_add:
				msgs.append(add_resources(tm, pi, k, n))
			else:
				msgs.append(set_resources(tm, pi, k, n))
		return "；".join(msgs)
	if is_add:
		return add_resources(tm, actor, k, n)
	return set_resources(tm, actor, k, n)


static func _cmd_actor_simple(tm: TurnManager, st: BattleState, parts: Array[String], kind: String) -> String:
	var actor := st.active_player_index
	if parts.size() > 1:
		actor = _parse_actor(parts[1])
		if actor == -2:
			return _t("错误：玩家参数应为 p1 / p2 / all，收到 '%s'") % parts[1]
	match kind:
		"rich":
			return max_resources(tm, actor)
		"poor":
			return zero_resources(tm, actor)
		"killall":
			return kill_all(tm, actor)
		"heal":
			return heal_all(tm, actor)
	return _t("错误：未知操作")


static func _cmd_spawn(tm: TurnManager, st: BattleState, parts: Array[String]) -> String:
	if parts.size() < 2:
		return _t("错误：用法 spawn <card_id> [row col] [p1|p2]")
	var card_id := parts[1]
	if CardDataLoader.cards.get(card_id) == null:
		card_id = card_id.to_lower()
	var card_data: Resource = CardDataLoader.cards.get(card_id)
	if card_data == null:
		return _t("错误：卡牌不存在：%s") % parts[1]
	if card_data.type != "unit":
		return _t("错误：%s 不是单位卡（type=%s）") % [card_id, str(card_data.type)]
	var owner_idx := st.active_player_index
	# 用 has_pos 区分「没给坐标」和「给了坐标但值是 -1」：不能拿 -1 当哨兵，
	# 否则 `spawn infantry_01 -1 3` 会被当成自动找空位
	var has_pos := false
	var row := -1
	var col := -1
	var i := 2
	while i < parts.size():
		var tok := parts[i]
		var low := tok.to_lower()
		if low == "p1" or low == "p2" or low == "all":
			var a := _parse_actor(low)
			if a == -1:
				return _t("错误：spawn 的归属只能是 p1 或 p2")
			owner_idx = a
			i += 1
			continue
		if not has_pos:
			if not tok.is_valid_int():
				return _t("错误：非法参数 '%s'。用法 spawn <card_id> [row col] [p1|p2]") % tok
			row = tok.to_int()
			i += 1
			if i >= parts.size() or not parts[i].is_valid_int():
				return _t("错误：spawn 需要同时给出 row 和 col")
			col = parts[i].to_int()
			has_pos = true
			i += 1
			continue
		return _t("错误：无法识别的参数 '%s'。用法 spawn <card_id> [row col] [p1|p2]") % tok
	if not has_pos:
		var lay := "air" if GameLogic._is_air_unit(str(card_data.unit_class)) else "ground"
		var found := false
		for r in range(st.board.rows):
			for c in range(st.board.cols):
				if st.board.get_unit(r, c, lay) == null:
					row = r
					col = c
					found = true
					break
			if found:
				break
		if not found:
			return _t("错误：%s 层没有空位") % (_t("空域") if lay == "air" else _t("地面"))
	return spawn_unit(tm, card_id, row, col, owner_idx)


static func _cmd_kill(tm: TurnManager, st: BattleState, parts: Array[String]) -> String:
	if parts.size() < 3 or not parts[1].is_valid_int() or not parts[2].is_valid_int():
		return _t("错误：用法 kill <row> <col> [ground|air]")
	var layer := "ground"
	if parts.size() > 3:
		layer = parts[3].to_lower()
		if layer != "ground" and layer != "air":
			return _t("错误：图层必须是 ground 或 air，收到 '%s'") % parts[3]
	return remove_unit(tm, parts[1].to_int(), parts[2].to_int(), layer)


static func _cmd_buff(tm: TurnManager, st: BattleState, parts: Array[String]) -> String:
	if parts.size() < 3 or not parts[1].is_valid_int() or not parts[2].is_valid_int():
		return _t("错误：用法 buff <atk> <def> [p1|p2|all]")
	var actor := st.active_player_index
	if parts.size() > 3:
		actor = _parse_actor(parts[3])
		if actor == -2:
			return _t("错误：玩家参数应为 p1 / p2 / all，收到 '%s'") % parts[3]
	return buff_all(tm, actor, parts[1].to_int(), parts[2].to_int())


static func _cmd_give(tm: TurnManager, st: BattleState, parts: Array[String]) -> String:
	if parts.size() < 2:
		return _t("错误：用法 give <card_id> [p1|p2] [deck]")
	var card_id := parts[1]
	if CardDataLoader.cards.get(card_id) == null:
		card_id = card_id.to_lower()
	var player_idx := st.active_player_index
	var to_deck := false
	for i in range(2, parts.size()):
		var low := parts[i].to_lower()
		if low == "p1" or low == "p2":
			player_idx = _parse_actor(low)
		elif low == "deck":
			to_deck = true
		elif low == "all":
			return _t("错误：give 的目标只能是 p1 或 p2")
		else:
			return _t("错误：无法识别的参数 '%s'。用法 give <card_id> [p1|p2] [deck]") % parts[i]
	return give_card(tm, card_id, player_idx, to_deck)


## ── 场景相关辅助（SceneTree / 节点查找，全部 null 容错）──

static func _get_tree() -> SceneTree:
	return Engine.get_main_loop() as SceneTree


static func _root_node(node_name: String) -> Node:
	var tree := _get_tree()
	if tree == null or tree.root == null:
		return null
	return tree.root.get_node_or_null(node_name)


## 切场景 / 退出前调用：联网对局先 leave() 复位（否则 is_network_game / ENet / 中继房间会残留，
## 回到菜单后再开本地局，视角和输入过滤都会错乱）。
static func _leave_network_if_any() -> void:
	var nm := _root_node("NetworkManager")
	if nm == null:
		return
	if bool(nm.get("is_network_game")) and nm.has_method("leave"):
		nm.call("leave")


## 通过 GameManager 的正规入口重开一局。战斗场景只能这样进：
## Board._ready() 不会创建 TurnManager / HandManager，裸 change_scene_to_file 只会得到空棋盘。
## 返回 "" 表示成功，否则是错误文案。
static func _enter_battle_via_game_manager() -> String:
	var gm := _root_node("GameManager")
	if gm == null:
		return _t("错误：找不到 GameManager，无法进入战斗场景")
	var ai_v = gm.get("ai_player_idx")
	var ai_idx := -1
	if ai_v != null:
		ai_idx = int(ai_v)
	if ai_idx >= 0 and gm.has_method("start_ai_game"):
		gm.call("start_ai_game", str(gm.get("ai_difficulty")))
	elif gm.has_method("start_local_game"):
		gm.call("start_local_game")
	else:
		return _t("错误：GameManager 缺少 start_local_game()")
	return ""


static func _find_board_in(node: Node) -> Board:
	if node == null:
		return null
	if node is Board:
		return node as Board
	for child in node.get_children():
		var found := _find_board_in(child)
		if found != null:
			return found
	return null


static func _find_board() -> Board:
	var tree := _get_tree()
	if tree == null:
		return null
	var b := _find_board_in(tree.current_scene)
	if b != null:
		return b
	return _find_board_in(tree.root)


static func _find_ai_in(node: Node) -> AIDirector:
	if node == null:
		return null
	if node is AIDirector:
		return node as AIDirector
	for child in node.get_children():
		var found := _find_ai_in(child)
		if found != null:
			return found
	return null


static func _find_ai() -> AIDirector:
	var tree := _get_tree()
	if tree == null:
		return null
	var ai := _find_ai_in(tree.current_scene)
	if ai != null:
		return ai
	return _find_ai_in(tree.root)


static func _get_debug_log() -> DebugLog:
	var tree := _get_tree()
	if tree == null:
		return null
	var node := tree.root.get_node_or_null("DebugMenu")
	if node == null:
		return null
	if node.has_method("get_log"):
		var lg = node.call("get_log")
		if lg is DebugLog:
			return lg as DebugLog
	return null


static func _parse_on_off(tok: String) -> int:
	var t := tok.to_lower()
	if t == "on" or t == "1" or t == "true" or t == "开":
		return 1
	if t == "off" or t == "0" or t == "false" or t == "关":
		return 0
	return -1


static func _cmd_reveal(parts: Array[String]) -> String:
	if parts.size() < 2:
		return _t("错误：用法 reveal <on|off>")
	var v := _parse_on_off(parts[1])
	if v == -1:
		return _t("错误：reveal 参数应为 on 或 off，收到 '%s'") % parts[1]
	var board := _find_board()
	if board == null:
		return _t("错误：未找到棋盘（Board），当前不在战斗场景")
	board.debug_set_reveal_all(v == 1)
	return _t("迷雾全开：%s") % (_t("开") if v == 1 else _t("关"))


static func _cmd_ai(parts: Array[String]) -> String:
	if parts.size() < 2:
		return _t("错误：用法 ai pause|resume|log <on|off>|speed <秒>|diff <easy|normal|hard>")
	var sub := parts[1].to_lower()
	var ai := _find_ai()
	if ai == null:
		return _t("错误：当前没有 AI 控制器（非 AI 对局）")
	match sub:
		"pause":
			ai.debug_set_paused(true)
			return _t("AI 已暂停")
		"resume":
			ai.debug_set_paused(false)
			return _t("AI 已继续")
		"log":
			if parts.size() < 3:
				return _t("错误：用法 ai log <on|off>")
			var v := _parse_on_off(parts[2])
			if v == -1:
				return _t("错误：ai log 参数应为 on 或 off，收到 '%s'") % parts[2]
			ai.debug_log = (v == 1)
			return _t("AI 调试日志：%s") % (_t("开") if v == 1 else _t("关"))
		"speed":
			if parts.size() < 3:
				return _t("错误：用法 ai speed <秒>")
			if not parts[2].is_valid_float():
				return _t("错误：ai speed 参数必须是数字，收到 '%s'") % parts[2]
			var sec := parts[2].to_float()
			if sec < 0.0:
				return _t("错误：ai speed 不能为负数")
			ai.action_interval = sec
			return _t("AI 行动间隔：%s 秒") % str(sec)
		"diff":
			if parts.size() < 3:
				return _t("错误：用法 ai diff <easy|normal|hard>")
			var d := parts[2].to_lower()
			if d != "easy" and d != "normal" and d != "hard":
				return _t("错误：AI 难度必须是 easy / normal / hard，收到 '%s'") % parts[2]
			ai.debug_set_difficulty(d)
			# 同步 GameManager 的难度记录：状态面板与 HandManager 的「AI 行动中」横幅读的是它
			var gm := _root_node("GameManager")
			if gm != null and gm.get("ai_difficulty") != null:
				gm.set("ai_difficulty", d)
			return _t("AI 难度：%s") % d
	return _t("错误：未知 ai 子命令 '%s'。用法 ai pause|resume|log <on|off>|speed <秒>|diff <easy|normal|hard>") % parts[1]


static func _cmd_timescale(parts: Array[String]) -> String:
	if parts.size() < 2 or not parts[1].is_valid_float():
		return _t("错误：用法 timescale <x>（正数，如 0.25 / 1 / 2）")
	var x := parts[1].to_float()
	if x <= 0.0 or x > 100.0:
		return _t("错误：时间缩放必须在 (0, 100] 范围内，收到 %s") % parts[1]
	Engine.time_scale = x
	return _t("时间缩放：%sx") % str(x)


static func _cmd_banner(parts: Array[String]) -> String:
	if parts.size() < 2:
		return _t("错误：用法 banner <on|off>")
	var v := _parse_on_off(parts[1])
	if v == -1:
		return _t("错误：banner 参数应为 on 或 off，收到 '%s'") % parts[1]
	var tree := _get_tree()
	var scene := tree.current_scene if tree != null else null
	if scene == null:
		return _t("错误：当前没有场景，无法操作 Beta 横幅")
	var node := scene.get_node_or_null("BetaBanner")
	if v == 1:
		if node == null:
			BetaBanner.attach(scene)
			node = scene.get_node_or_null("BetaBanner")
		if node == null:
			return _t("错误：无法挂载 Beta 横幅")
		if node is CanvasItem:
			(node as CanvasItem).visible = true
		return _t("Beta 横幅：显示")
	if node == null:
		return _t("当前场景没有 Beta 横幅")
	if node is CanvasItem:
		(node as CanvasItem).visible = false
	return _t("Beta 横幅：隐藏")


static func _cmd_scene(parts: Array[String]) -> String:
	if parts.size() < 2:
		return _t("错误：用法 scene <menu|battle|deck>")
	var key := parts[1].to_lower()
	if not SCENE_PATHS.has(key):
		return _t("错误：未知场景 '%s'。用法 scene <menu|battle|deck>") % parts[1]
	var path := str(SCENE_PATHS[key])
	if not ResourceLoader.exists(path):
		return _t("错误：场景文件不存在：%s") % path
	var tree := _get_tree()
	if tree == null:
		return _t("错误：无法获取场景树")
	_leave_network_if_any()
	if key == "battle":
		# 战斗场景走 GameManager 正规入口（建 TurnManager/HandManager 并开局）
		var enter_err := _enter_battle_via_game_manager()
		if enter_err != "":
			return enter_err
		return _t("正在进入战斗场景")
	var err := tree.change_scene_to_file(path)
	if err != OK:
		return _t("错误：切换场景失败（错误码 %d）：%s") % [err, path]
	return _t("正在切换场景：%s") % path


static func _cmd_reload() -> String:
	var tree := _get_tree()
	if tree == null:
		return _t("错误：无法获取场景树")
	var cur := tree.current_scene
	if cur is Board:
		# 战斗场景重载 = 重开一局（同样必须走 GameManager，否则变成空棋盘）
		_leave_network_if_any()
		var enter_err := _enter_battle_via_game_manager()
		if enter_err != "":
			return enter_err
		return _t("正在重新加载战斗场景")
	var err := tree.reload_current_scene()
	if err != OK:
		return _t("错误：重新加载当前场景失败（错误码 %d）") % err
	return _t("正在重新加载当前场景")


static func _cmd_shot() -> String:
	if DisplayServer.get_name() == "headless":
		return _t("提示：headless 模式不支持截图（已跳过）")
	var tree := _get_tree()
	if tree == null or tree.root == null:
		return _t("错误：无法获取主视口")
	var img := tree.root.get_texture().get_image()
	if img == null:
		return _t("错误：截图失败（无法获取图像）")
	var dir := "user://screenshots"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var file_name := "shot_%d.png" % int(Time.get_unix_time_from_system() * 1000.0)
	var path := dir + "/" + file_name
	var err := img.save_png(path)
	if err != OK:
		return _t("错误：保存截图失败（错误码 %d）：%s") % [err, path]
	return _t("截图已保存：%s") % ProjectSettings.globalize_path(path)


static func _cmd_logs(parts: Array[String]) -> String:
	var dl := _get_debug_log()
	if dl == null:
		return _t("错误：调试日志未启用（DebugMenu 未开启）")
	if parts.size() > 1:
		var sub := parts[1].to_lower()
		if sub == "clear":
			dl.clear()
			return _t("日志已清空")
		if sub == "errors":
			var txt := dl.recent_text(40, true)
			if txt == "":
				return _t("（没有错误日志）")
			return _t("错误日志（%d 条，最多显示最近 40 条）：\n%s") % [dl.count_errors(), txt]
		if sub != "":
			return _t("错误：用法 logs [clear|errors]")
	var body := dl.recent_text(40, false)
	if body == "":
		body = _t("（日志为空）")
	return _t("日志（共 %d 条，错误 %d 条，最多显示最近 40 条）：\n%s") % [dl.entries.size(), dl.count_errors(), body]


static func _cmd_copy(st: BattleState, parts: Array[String]) -> String:
	if parts.size() < 2:
		return _t("错误：用法 copy <state|log>")
	var kind := parts[1].to_lower()
	var content := ""
	if kind == "state":
		if st == null:
			return _no_game_msg()
		content = state_json(st)
	elif kind == "log":
		var dl := _get_debug_log()
		if dl == null:
			return _t("错误：调试日志未启用（DebugMenu 未开启）")
		content = dl.format_text(false)
		if content == "":
			content = _t("（日志为空）")
	else:
		return _t("错误：copy 参数应为 state 或 log，收到 '%s'") % parts[1]
	if DisplayServer.get_name() == "headless":
		return _t("提示：headless 模式不支持剪贴板（已跳过复制，%d 字符）") % content.length()
	DisplayServer.clipboard_set(content)
	return _t("已复制 %s 到剪贴板（%d 字符）") % [kind, content.length()]


static func _cmd_update() -> String:
	var uc := _root_node("UpdateChecker")
	if uc == null:
		return _t("错误：UpdateChecker 未启用")
	var started: bool = bool(uc.call("check_now", true))
	if not started:
		return _t("正在检查更新…（已有检查在进行中，请稍候）")
	return _t("正在检查更新…（结果见日志与主菜单提示）")


static func _cmd_quit() -> String:
	var tree := _get_tree()
	if tree == null:
		return _t("错误：无法获取场景树")
	var gm := _root_node("GameManager")
	if gm != null and gm.has_method("quit_game"):
		gm.call("quit_game")   # 内部会先 NetworkManager.leave() 再退出
		return _t("正在退出游戏…")
	_leave_network_if_any()
	tree.quit()
	return _t("正在退出游戏…")


## ── 帮助文本 ──

static func help_text() -> String:
	return String(TranslationServer.translate("""DebugOps 调试命令帮助（大小写不敏感；# 开头为注释；空行忽略）
统一规则：省略玩家参数时默认「当前行动方」；p1 = 玩家1，p2 = 玩家2，all = 双方。

状态/查询
  help                         显示本帮助
  state [json]                 打印局面摘要 / 完整 JSON
  board                        文本棋盘（5x5，含陆/空两层）
  units                        单位列表（行列、归属、卡 id、攻/防、状态）
  fp                           状态指纹（与联网同步同一算法）

资源（默认当前行动方）
  res <G|K|Z> <n> [p1|p2|all]      设置资源数值
  addres <G|K|Z> <n> [p1|p2|all]   增加资源（可负，最低 0）
  rich [p1|p2|all]                 资源设为 999（G/K/Z）
  poor [p1|p2|all]                 资源清零

回合/阶段/行动方
  turn <n>                     设置回合数（>= 1）
  phase <purchase|deploy|action>   设置阶段
  player <1|2>                 切换行动方
  skip                         跳过当前阶段（action 阶段等同结束回合）
  endturn                      强制结束回合（走 GameLogic.end_turn + start_turn）
  win <1|2>                    判定 P1/P2 获胜（触发 game_over 结算）
  nowin                        取消胜负判定（winner = -1）

单位（默认当前行动方）
  spawn <card_id> [row col] [p1|p2]   生成单位；省略行列自动找该层空位
  kill <row> <col> [ground|air]       移除指定格单位（默认 ground）
  killall [p1|p2|all]                 击杀指定范围全部单位（默认当前行动方）
  clearboard                          清空棋盘（双方、两层）
  heal [p1|p2|all]                    回满防御并清除压制/已行动/已攻击/移动计数
  buff <atk> <def> [p1|p2|all]        全体攻防增减（防御下限 1）

卡牌
  give <card_id> [p1|p2] [deck]   给玩家一张卡（默认当前行动方手牌；加 deck 进牌库）

场景/渲染/系统
  reveal <on|off>              迷雾全开/关闭（不改 review_mode）
  ai pause|resume              暂停/继续 AI 行动
  ai log <on|off>              AI 调试日志开关
  ai speed <秒>                AI 行动间隔（如 0 / 0.05 / 0.2 / 0.5）
  ai diff <easy|normal|hard>   AI 难度
  timescale <x>                时间缩放（如 0.25 / 0.5 / 1 / 2 / 4）
  banner <on|off>              Beta 横幅显示/隐藏
  scene <menu|battle|deck>     场景跳转（主菜单/战斗/卡组编辑）
  reload                       重新加载当前场景
  shot                         截图存 user://screenshots/shot_<ms>.png（headless 不可用）
  logs [clear|errors]          查看最近日志 / 清空 / 只看错误
  copy <state|log>             复制状态 JSON 或日志到剪贴板（headless 不可用）
  update                       立即检查更新（GitHub Releases）
  quit                         退出游戏"""))

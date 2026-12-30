extends Node

## 全局游戏管理 — 持有 TurnManager，三模式入口（本地/局域网房主/局域网客机）
## 联网同步模型见 docs/superpowers/specs/2026-09-12-phase4-networking-design.md
## 两端只交换「种子 + 指令字典 + 状态指纹」：本端指令经 TurnManager 接受后转发对端；
## 远端指令走同一条 submit_action 校验链。action_applied 的回环用 _applying_remote 抑制。

enum GameMode { LOCAL, HOST, CLIENT }

var game_mode: GameMode = GameMode.LOCAL
var turn_manager: TurnManager = null

## AI 对战（docs/ai-design.md）：ai_player_idx >= 0 表示当前对局有 AI（执该侧）
var ai_player_idx: int = -1
var ai_difficulty: String = "normal"

var _battle_ready := false       # 当前 battle 场景是否已接线
var _applying_remote := false    # 正在应用远端指令（抑制转发回环）
var _entering_battle := false    # 防抖：菜单快速连点时只进一次战斗场景

var _on_net_action_fn: Callable
var _on_net_start_fn: Callable
var _on_opponent_left_fn: Callable

# ── 对局录像（复盘）收集：开局快照 + 每步操作后的快照；结束/断线时上传服务器 ──
var _replay_initial: Dictionary = {}
var _replay_actions: Array = []
var _replay_snapshots: Array = []
var _replay_game_id: String = ""
## 结算只走一次：game_over 与「对手断线」都可能触发结算，且调试命令（win）也能触发 game_over
var _result_shown := false


func _ready() -> void:
	print("[GameManager] Initialized")
	# 场景树就绪后：若直接运行 battle.tscn（场景根是 Board）→ 自动本地开局；
	# 若运行主菜单 → 等待菜单选择
	call_deferred("_auto_enter")


func _auto_enter() -> void:
	# 命令行直入（双进程自动化测试/快速联机）：
	#   godot --path . -- --net=host | --net=join:IP | --auto（脚本代打）
	var args := OS.get_cmdline_user_args()
	var want_auto := "--auto" in args
	for arg in args:
		if arg == "--net=host":
			game_mode = GameMode.HOST
			if NetworkManager.host_game() != OK:
				game_mode = GameMode.LOCAL
			_enter_battle()
			if want_auto:
				_spawn_autopilot()
			return
		if arg.begins_with("--net=join:"):
			game_mode = GameMode.CLIENT
			start_join_game(arg.substr("--net=join:".length()))
			if want_auto:
				_spawn_autopilot()
			return
		if arg.begins_with("--relay=host:") or arg.begins_with("--relay=join:"):
			var relay_joining := arg.begins_with("--relay=join:")
			var room := arg.substr(("--relay=host:" if not relay_joining else "--relay=join:").length())
			var relay_url := "ws://127.0.0.1:24566"
			for a2 in args:
				if a2.begins_with("--relay-url="):
					relay_url = a2.substr("--relay-url=".length())
			game_mode = GameMode.HOST if not relay_joining else GameMode.CLIENT
			if relay_joining:
				NetworkManager.relay_join(relay_url, room)
			else:
				NetworkManager.relay_create(relay_url, room)
			_enter_battle()
			if want_auto:
				_spawn_autopilot()
			return

	var scene := get_tree().current_scene
	if scene == null:
		return
	if scene is Board:
		_setup_battle()
		if want_auto:
			_spawn_autopilot()


func _spawn_autopilot() -> void:
	var script := load("res://tests/net_autopilot.gd")
	if script == null:
		return
	var pilot: Node = script.new()
	pilot.name = "NetAutopilot"
	get_tree().root.add_child.call_deferred(pilot)


# ═══════════════ 模式入口（主菜单调用） ═══════════════

func start_local_game() -> void:
	ai_player_idx = -1
	game_mode = GameMode.LOCAL
	_enter_battle()


## 人机对战：玩家执 P1，AI 执 P2，走同一 submit_action 指令链
func start_ai_game(difficulty: String) -> void:
	ai_player_idx = 1
	ai_difficulty = difficulty
	game_mode = GameMode.LOCAL
	_enter_battle()


func start_host_game() -> void:
	ai_player_idx = -1
	game_mode = GameMode.HOST
	var err: Error = NetworkManager.host_game()
	if err != OK:
		game_mode = GameMode.LOCAL
		return
	_enter_battle()


func start_join_game(ip: String) -> void:
	game_mode = GameMode.CLIENT
	NetworkManager.join_game(ip)
	# 等连接建立（成功→进战斗场景；失败/超时→留在菜单）
	var connected := [false]
	var on_ok := func(): connected[0] = true
	NetworkManager.connected_ok.connect(on_ok)
	for i in range(120):
		if connected[0] or not NetworkManager.is_network_game:
			break
		await get_tree().create_timer(0.1).timeout
	NetworkManager.connected_ok.disconnect(on_ok)
	if connected[0]:
		_enter_battle()
	else:
		game_mode = GameMode.LOCAL


## 跨网中继：创建房间（房主/P1）
func start_host_relay(url: String, room: String) -> void:
	game_mode = GameMode.HOST
	NetworkManager.relay_create(url, room)
	_enter_battle()


## 跨网中继：加入房间（客机/P2）——等入房应答后进战斗
func start_join_relay(url: String, room: String) -> void:
	game_mode = GameMode.CLIENT
	NetworkManager.relay_join(url, room)
	var joined := [false]
	var on_joined := func(): joined[0] = true
	NetworkManager.relay_room_joined.connect(on_joined)
	for i in range(150):
		if joined[0] or not NetworkManager.is_network_game:
			break
		await get_tree().create_timer(0.1).timeout
	NetworkManager.relay_room_joined.disconnect(on_joined)
	if joined[0]:
		_enter_battle()
	else:
		game_mode = GameMode.LOCAL


func quit_game() -> void:
	NetworkManager.leave()
	get_tree().quit()


func _enter_battle() -> void:
	if _entering_battle:
		return  # 防抖：菜单快速连点/CLI 重复进入
	_entering_battle = true
	get_tree().change_scene_to_file("res://scenes/battle.tscn")
	await get_tree().process_frame
	await get_tree().process_frame
	_setup_battle()
	_entering_battle = false


# ═══════════════ 战斗场景接线 ═══════════════

func _setup_battle() -> void:
	if _battle_ready:
		return
	var scene := get_tree().current_scene
	if scene == null:
		printerr("[GameManager] No current scene!")
		return
	var board := scene as Board
	if board == null:
		printerr("[GameManager] Scene root is not a Board!")
		return

	BetaBanner.attach(scene)  # 顶部测试版本提示（全场景公共 UI）

	turn_manager = TurnManager.new()
	turn_manager.name = "TurnManager"
	scene.add_child(turn_manager)

	# 场景退出（回菜单/换场景）时复位生命周期并断开 autoload 上的闭包连接，
	# 否则残留连接会在下一局打到已释放对象（P0-1 修复）
	board.tree_exited.connect(_on_battle_scene_exited)

	board.setup(turn_manager)

	var hand := HandManager.new()
	hand.name = "HandManager"
	scene.add_child(hand)
	hand.setup(turn_manager)
	hand._board = board

	# ── 本端 UI → 过滤 → TurnManager ──
	hand.card_purchased.connect(func(card_id: String):
		_submit_local({"type": "purchase", "card_id": card_id})
	)
	board.slot_clicked.connect(func(row: int, col: int):
		var pending := hand.get_pending_deploy_card()
		if pending == "":
			return
		_submit_local({"type": "deploy", "card_id": pending, "row": row, "col": col})
		hand.cancel_deploy()
	)
	hand.end_turn_pressed.connect(func():
		_submit_local({"type": "end_turn"})
	)
	hand.order_played.connect(func(card_id: String):
		_submit_local({"type": "play_order", "card_id": card_id})
	)
	hand.skip_phase_pressed.connect(func():
		_submit_local({"type": "skip_phase"})
	)
	board.move_requested.connect(func(from_r: int, from_c: int, to_r: int, to_c: int):
		_submit_local({"type": "move", "from_row": from_r, "from_col": from_c, "to_row": to_r, "to_col": to_c})
	)
	board.attack_requested.connect(func(from_r: int, from_c: int, target_r: int, target_c: int):
		_submit_local({"type": "attack", "from_row": from_r, "from_col": from_c, "target_row": target_r, "target_col": target_c})
	)

	# ── 指令被接受后 → 收集录像快照 + 转发对端 + 状态指纹核对 ──
	turn_manager.action_applied.connect(func(action: Dictionary):
		_replay_actions.append(action.duplicate())
		_replay_snapshots.append(ReplayStore.make_snapshot(turn_manager.battle_state))
		if _applying_remote:
			return  # 远端指令不再回传
		if NetworkManager.is_network_game:
			NetworkManager.send_action(action)
			NetworkManager.send_check(GameLogic.state_fingerprint(turn_manager.battle_state))
	)

	# ── 远端指令 → TurnManager（同一条校验链；具名 Callable，场景退出可断开） ──
	_on_net_action_fn = func(action: Dictionary):
		_applying_remote = true
		turn_manager.submit_action(action)
		_applying_remote = false
	NetworkManager.action_received.connect(_on_net_action_fn)

	# ── 收到开局包（房主本地触发 / 客机网络触发，路径一致） ──
	_on_net_start_fn = _on_net_game_start
	NetworkManager.game_start_received.connect(_on_net_start_fn)

	turn_manager.game_over.connect(func(winner: int):
		print("[GameManager] Game Over! Winner: Player %d" % (winner + 1))
		_finish_replay_and_show_result(winner)
	)

	# ── 对手断开：对局异常结束，也上传录像并弹结算（服务器 2 小时后自动清理） ──
	_on_opponent_left_fn = func():
		if turn_manager != null and turn_manager.battle_state != null and turn_manager.battle_state.winner == -1:
			_finish_replay_and_show_result(-1)
	NetworkManager.opponent_disconnected.connect(_on_opponent_left_fn)

	_battle_ready = true

	# AI 对战：挂 AIDirector 驱动 P2
	if ai_player_idx >= 0:
		var director := AIDirector.new()
		director.name = "AIDirector"
		scene.add_child(director)
		director.setup(turn_manager, ai_player_idx, ai_difficulty, float(Settings.get_value("ai_speed")))
		director.debug_log = bool(Settings.get_value("ai_debug_log"))

	# ── 启动对局 ──（中继房主在对手入房前保持等待，绝不能误开本地局）
	if game_mode == GameMode.LOCAL:
		var deck := _load_deck("res://data/decks/player_default.json")
		if deck.is_empty():
			return
		var cards: Array[String] = []
		cards.assign(deck["cards"])
		turn_manager.start_game(cards.duplicate(), cards.duplicate(), deck["starter"], deck["starter"])
		_begin_replay_capture("local-%d" % int(Time.get_unix_time_from_system() * 1000.0))
		print("[GameManager] Local game started")
	else:
		NetworkManager.set_local_scene_ready()
		print("[GameManager] Battle scene ready, waiting for game start…")


func _on_net_game_start(payload: Dictionary) -> void:
	if turn_manager == null or not _battle_ready:
		return
	var p1_deck: Array[String] = []
	p1_deck.assign(payload.get("p1_deck", []))
	var p2_deck: Array[String] = []
	p2_deck.assign(payload.get("p2_deck", []))
	turn_manager.start_game(p1_deck, p2_deck,
		str(payload.get("p1_starter", "")), str(payload.get("p2_starter", "")))
	_begin_replay_capture(NetworkManager.replay_game_id())
	print("[GameManager] Network game started (local player = P%d)" % (NetworkManager.local_player_idx + 1))


# ═══════════════ 对局录像（复盘） ═══════════════

## 开局：拍初始快照（start_game 成功后调用）
func _begin_replay_capture(game_id: String) -> void:
	_replay_game_id = game_id
	_result_shown = false
	_replay_actions.clear()
	_replay_snapshots.clear()
	if turn_manager != null and turn_manager.battle_state != null:
		_replay_initial = ReplayStore.make_snapshot(turn_manager.battle_state)
	else:
		_replay_initial = {}


## 终局：组装录像 → 后台上传 → 弹结算菜单（winner = -1 表示对局中止）
func _finish_replay_and_show_result(winner: int) -> void:
	if turn_manager == null or turn_manager.battle_state == null:
		return
	if _result_shown:
		return  # 幂等：game_over / 对手断线 / 调试 win 多路触发时只弹一次结算、只上传一份录像
	_result_shown = true
	var game_id := _replay_game_id if _replay_game_id != "" else NetworkManager.replay_game_id()
	var mode := "local" if game_mode == GameMode.LOCAL else "net"
	var replay := ReplayStore.build_replay(game_id, mode, winner, _replay_initial, _replay_actions, _replay_snapshots)
	_replay_actions = []       # 防重复上传（断线+game_over 双触发）
	_replay_snapshots = []
	ReplayApi.upload(ReplayApi.base_from_ws(NetworkManager.relay_url()) if NetworkManager.relay_url() != "" else ReplayApi.DEFAULT_BASE_URL, replay)
	var named := game_mode == GameMode.LOCAL
	ResultMenu.show_result(get_tree().current_scene, replay, NetworkManager.local_player_idx if not named else 0, named, ReplayApi.DEFAULT_BASE_URL)


## 战斗场景退出：复位生命周期，断开挂在常驻 autoload 上的闭包（防打向已释放对象）
func _on_battle_scene_exited() -> void:
	_battle_ready = false
	_applying_remote = false
	_result_shown = false
	turn_manager = null
	if _on_net_action_fn != null and NetworkManager.action_received.is_connected(_on_net_action_fn):
		NetworkManager.action_received.disconnect(_on_net_action_fn)
	if _on_net_start_fn != null and NetworkManager.game_start_received.is_connected(_on_net_start_fn):
		NetworkManager.game_start_received.disconnect(_on_net_start_fn)
	if _on_opponent_left_fn != null and NetworkManager.opponent_disconnected.is_connected(_on_opponent_left_fn):
		NetworkManager.opponent_disconnected.disconnect(_on_opponent_left_fn)
	_on_net_action_fn = Callable()
	_on_net_start_fn = Callable()
	_on_opponent_left_fn = Callable()


## 本端输入统一入口：对局无效/结束/非本方回合时拒绝本端输入
func _submit_local(action: Dictionary) -> void:
	if turn_manager == null or turn_manager.battle_state == null:
		return
	var st := turn_manager.battle_state
	if NetworkManager.opponent_left:
		print("[GameManager] 对手已离开，本局无效")
		return
	if st.winner != -1:
		return  # 对局已结束
	if NetworkManager.is_network_game and st.active_player_index != NetworkManager.local_player_idx:
		print("[GameManager] 等待对手行动…")
		return
	turn_manager.submit_action(action)


func _load_deck(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		printerr("[GameManager] Cannot read deck: %s" % path)
		return {}
	var json_text := file.get_as_text()
	file.close()
	var json := JSON.new()
	if json.parse(json_text) != OK:
		printerr("[GameManager] JSON parse error in deck: %s" % path)
		return {}
	return json.get_data()

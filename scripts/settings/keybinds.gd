extends Node

## 可重绑定键位 autoload `Keybinds`（不要 class_name；autoload 名即 Keybinds）
## 基于 Godot InputMap 动作；默认值与旧硬编码行为一致。
## 持久化：user://settings.cfg 的 [keys] 节（action 名 -> int keycode），
## 路径跟 Settings.config_path 一致（保留 [i18n] / [settings] 等其它节）。
## 输入匹配一律基于 physical_keycode（物理键位）。

signal bindings_changed

const SECTION := "keys"

## 顺序即设置面板「键位」页与文档中的顺序
const ACTIONS: Array = [
	{"action": "select_card_1", "keys": [KEY_1], "label": "选择卡牌 1"},
	{"action": "select_card_2", "keys": [KEY_2], "label": "选择卡牌 2"},
	{"action": "select_card_3", "keys": [KEY_3], "label": "选择卡牌 3"},
	{"action": "select_card_4", "keys": [KEY_4], "label": "选择卡牌 4"},
	{"action": "select_card_5", "keys": [KEY_5], "label": "选择卡牌 5"},
	{"action": "next_phase", "keys": [KEY_SPACE], "label": "下一阶段"},
	{"action": "end_turn", "keys": [KEY_ENTER, KEY_KP_ENTER], "label": "结束回合"},
	{"action": "cancel", "keys": [KEY_ESCAPE], "label": "取消部署 / 取消选择"},
	{"action": "toggle_fullscreen", "keys": [KEY_F11], "label": "切换全屏"},
	{"action": "debug_menu_toggle", "keys": [KEY_F3], "label": "打开/关闭调试面板"},
]

const NON_REBINDABLE: Array[int] = [KEY_NONE, KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]


func _ready() -> void:
	_ensure_actions()
	# headless（测试 / CI）用默认键位：本机游戏里改过键位的话会污染测试
	if DisplayServer.get_name() == "headless":
		_apply_all_defaults()
		return
	reload()


static func action_label(action: String) -> String:
	for act in ACTIONS:
		if str(act["action"]) == action:
			return String(TranslationServer.translate(str(act["label"])))
	return action


# ── 公开 API ──────────────────────────────────────────────────────

func get_keycode(action: String) -> int:
	var codes := get_keycodes(action)
	if codes.is_empty():
		return KEY_NONE
	return codes[0]


func get_keycodes(action: String) -> Array[int]:
	var out: Array[int] = []
	if not InputMap.has_action(action):
		return out
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			var k := ev as InputEventKey
			var kc: int = int(k.physical_keycode) if k.physical_keycode != 0 else int(k.keycode)
			if kc != 0:
				out.append(kc)
	return out


## 把 action 的绑定替换为单个 keycode；与其它动作冲突时自动互换。
## 返回 true = 已应用，false = 非法动作 / 不可绑定键被忽略。
func set_keycode(action: String, keycode: int, save := true) -> bool:
	if not _is_known_action(action) or not is_rebindable(keycode):
		return false
	var old_main := get_keycode(action)
	var conflict := find_conflict(action, keycode)
	if conflict != "" and conflict != action:
		_apply_single_key(conflict, old_main)
	_apply_single_key(action, keycode)
	if save:
		_save_bindings()
	bindings_changed.emit()
	return true


func find_conflict(action: String, keycode: int) -> String:
	for act in ACTIONS:
		var other := str(act["action"])
		if other == action:
			continue
		if get_keycodes(other).has(keycode):
			return other
	return ""


func reset_action(action: String, save := true) -> void:
	if not _is_known_action(action):
		return
	_apply_default_keys(action)
	if save:
		_save_bindings()
	bindings_changed.emit()


func reset_all(save := true) -> void:
	for act in ACTIONS:
		_apply_default_keys(str(act["action"]))
	if save:
		_save_bindings()
	bindings_changed.emit()


func key_text(action: String) -> String:
	var kc := get_keycode(action)
	if kc == KEY_NONE:
		return "—"
	return OS.get_keycode_string(kc)


## 单修饰键（Shift/Ctrl/Alt/Meta 等）不接受作为绑定
func is_rebindable(keycode: int) -> bool:
	if keycode == KEY_NONE or keycode < 0:
		return false
	return not NON_REBINDABLE.has(keycode)


## 重新从配置读取 [keys]（缺失或非法值回退默认）；测试与外部重载用
func reload() -> void:
	_ensure_actions()
	_apply_all_defaults()
	var path := _config_path()
	var cfg := ConfigFile.new()
	if FileAccess.file_exists(path) and cfg.load(path) == OK:
		for act in ACTIONS:
			var action := str(act["action"])
			if cfg.has_section_key(SECTION, action):
				var raw = cfg.get_value(SECTION, action, 0)
				var kc := 0
				if raw is int:
					kc = int(raw)
				elif raw is float:
					kc = int(raw)
				if kc != KEY_NONE and is_rebindable(kc):
					_apply_single_key(action, kc)
	bindings_changed.emit()


# ── 内部 ──────────────────────────────────────────────────────────

func _config_path() -> String:
	var s = get_node_or_null("/root/Settings")
	if s != null:
		var p = s.get("config_path")
		if p != null:
			return str(p)
	return "user://settings.cfg"


func _is_known_action(action: String) -> bool:
	for act in ACTIONS:
		if str(act["action"]) == action:
			return true
	return false


func _default_keys(action: String) -> Array:
	for act in ACTIONS:
		if str(act["action"]) == action:
			return act["keys"]
	return []


func _make_key_event(keycode: int) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.physical_keycode = keycode
	ev.pressed = true
	return ev


func _ensure_actions() -> void:
	for act in ACTIONS:
		var action := str(act["action"])
		if not InputMap.has_action(action):
			InputMap.add_action(action)


func _apply_single_key(action: String, keycode: int) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	InputMap.action_erase_events(action)
	if keycode != KEY_NONE:
		InputMap.action_add_event(action, _make_key_event(keycode))


func _apply_default_keys(action: String) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	InputMap.action_erase_events(action)
	for k in _default_keys(action):
		InputMap.action_add_event(action, _make_key_event(int(k)))


func _apply_all_defaults() -> void:
	for act in ACTIONS:
		_apply_default_keys(str(act["action"]))


func _save_bindings() -> void:
	var path := _config_path()
	var cfg := ConfigFile.new()
	if FileAccess.file_exists(path):
		if cfg.load(path) != OK:
			# 文件损坏时不要用空 ConfigFile 覆盖，否则其它节全丢
			printerr("[Keybinds] cannot parse %s — bindings not saved" % path)
			return
	for act in ACTIONS:
		var action := str(act["action"])
		cfg.set_value(SECTION, action, get_keycode(action))
	var err := cfg.save(path)
	if err != OK:
		printerr("[Keybinds] failed to save key bindings (%d): %s" % [err, path])

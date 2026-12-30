extends Node

## 全局设置 autoload `Settings`（不要 class_name；autoload 名即 Settings）
## 持久化：user://settings.cfg 的 [settings] 节（保留 [i18n] / [keys] 等其它节）
## 显示类设置由 apply_display() 应用到 DisplayServer / Engine（headless 直接跳过）。

signal changed(key: String, value: Variant)

const CONFIG_PATH := "user://settings.cfg"
const SECTION := "settings"

## 测试可改成临时路径（Keybinds 也按 Settings.config_path 读写同一个文件）
var config_path: String = CONFIG_PATH

const RESOLUTIONS: Array[String] = ["1152x648", "1280x720", "1600x900", "1920x1080"]
const FPS_LIMITS: Array[int] = [0, 30, 60, 120, 144]
const AI_SPEEDS: Array[float] = [0.2, 0.45, 0.8]

const DEFAULTS := {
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

var _values: Dictionary = {}
## 用户是否保存过显示类偏好（[settings] 里有 fullscreen/resolution 等）。
## 全新安装时不要 apply_display()：否则会把 project.godot 的 window/size/mode=2（最大化）顶掉。
var _has_display_pref := false
var _fps_layer: CanvasLayer = null
var _fps_label: Label = null
var _fps_accum: float = 0.0


func _ready() -> void:
	_values = DEFAULTS.duplicate(true)
	# headless（测试 / CI）用默认值：本机游戏里改过的设置（语言/键位/动画开关/调试按钮…）
	# 否则会把本地测试套件带偏。持久化逻辑本身照常，测试里显式 load_settings() 即可。
	if DisplayServer.get_name() != "headless":
		_load_settings_internal()
	changed.connect(_on_setting_changed)
	if _has_display_pref:
		apply_display()
	_build_fps_overlay()
	_update_fps_visibility()


func _process(delta: float) -> void:
	if _fps_label == null or _fps_layer == null or not _fps_layer.visible:
		return
	_fps_accum += delta
	if _fps_accum >= 0.25:
		_fps_accum = 0.0
		_place_fps_label()
		_fps_label.text = tr("FPS: %d") % int(Engine.get_frames_per_second())


func _input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	if DisplayServer.get_name() == "headless" or not is_desktop_platform():
		return
	if not InputMap.has_action("toggle_fullscreen"):
		return
	if event.is_action_pressed("toggle_fullscreen") and not event.is_echo():
		var new_val: bool = not bool(get_value("fullscreen"))
		set_value("fullscreen", new_val)
		apply_display()
		get_viewport().set_input_as_handled()


static func is_desktop_platform() -> bool:
	var n := OS.get_name()
	return n == "Windows" or n == "macOS" or n == "Linux"


# ── 公开 API ──────────────────────────────────────────────────────

func get_value(key: String) -> Variant:
	if _values.has(key):
		return _values[key]
	return DEFAULTS.get(key)


## 非法 key / 非法值直接忽略并返回 false；合法则更新、发 changed、按需写盘
func set_value(key: String, value: Variant, save := true) -> bool:
	if not DEFAULTS.has(key):
		return false
	var v = _normalize_value(key, value)
	if v == null:
		return false
	_values[key] = v
	changed.emit(key, v)
	if save:
		_save()
	return true


func reset_all(save := true) -> void:
	var old := _values.duplicate(true)
	for key in DEFAULTS:
		_values[key] = DEFAULTS[key]
	for key in DEFAULTS:
		if not _values_equal(old.get(key), _values.get(key)):
			changed.emit(key, _values[key])
	if save:
		_save()


func load_settings() -> void:
	var old := _values.duplicate(true)
	_load_settings_internal()
	apply_display()
	_update_fps_visibility()
	for key in DEFAULTS:
		if not _values_equal(old.get(key), _values.get(key)):
			changed.emit(key, _values[key])


func apply_display() -> void:
	if DisplayServer.get_name() == "headless":
		return
	if not is_desktop_platform():
		# Android / iOS / Web 没有窗口模式/分辨率/置顶这些概念，设置页也把它们禁用了；
		# 只应用跨平台的帧率上限，别去动移动端的窗口/全屏状态
		Engine.max_fps = maxi(0, int(get_value("fps_limit")))
		return
	_has_display_pref = true
	var fullscreen: bool = bool(get_value("fullscreen"))
	if fullscreen:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		var res := str(get_value("resolution"))
		var parts := res.split("x")
		if parts.size() == 2:
			var w := int(parts[0])
			var h := int(parts[1])
			if w > 0 and h > 0:
				DisplayServer.window_set_size(Vector2i(w, h))
				if is_desktop_platform():
					var screen := DisplayServer.window_get_current_screen()
					var screen_pos := DisplayServer.screen_get_position(screen)
					var screen_size := DisplayServer.screen_get_size(screen)
					if screen_size.x > 0 and screen_size.y > 0:
						DisplayServer.window_set_position(screen_pos + (screen_size - Vector2i(w, h)) / 2)
	var vsync_on: bool = bool(get_value("vsync"))
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vsync_on else DisplayServer.VSYNC_DISABLED)
	var fps_limit: int = int(get_value("fps_limit"))
	Engine.max_fps = maxi(0, fps_limit)
	if is_desktop_platform():
		var on_top: bool = bool(get_value("always_on_top"))
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_ALWAYS_ON_TOP, on_top)


# ── 内部 ──────────────────────────────────────────────────────────

func _load_settings_internal() -> void:
	_values = DEFAULTS.duplicate(true)
	_has_display_pref = false
	var cfg := ConfigFile.new()
	if FileAccess.file_exists(config_path):
		if cfg.load(config_path) != OK:
			printerr("[Settings] cannot parse %s — using defaults" % config_path)
			return
		for key in DEFAULTS:
			if cfg.has_section_key(SECTION, key):
				var v = _normalize_value(key, cfg.get_value(SECTION, key))
				if v != null:
					_values[key] = v
		_has_display_pref = cfg.has_section_key(SECTION, "fullscreen")


func _save() -> void:
	var cfg := ConfigFile.new()
	if FileAccess.file_exists(config_path):
		if cfg.load(config_path) != OK:
			# 文件损坏时不要拿空 ConfigFile 去 save，那会把 [i18n]/[keys]/[update] 等节全清掉
			printerr("[Settings] cannot parse %s — refusing to overwrite" % config_path)
			return
	for key in DEFAULTS:
		cfg.set_value(SECTION, key, _values.get(key, DEFAULTS[key]))
	var err := cfg.save(config_path)
	if err != OK:
		printerr("[Settings] failed to save settings (%d): %s" % [err, config_path])
	else:
		_has_display_pref = true


func _normalize_value(key: String, value: Variant) -> Variant:
	if not DEFAULTS.has(key):
		return null
	var def = DEFAULTS[key]
	if def is bool:
		if value is bool:
			return value
		return null
	if key == "resolution":
		if value is String and RESOLUTIONS.has(value):
			return value
		return null
	if key == "fps_limit":
		var iv := -1
		if value is int:
			iv = value
		elif value is float and is_equal_approx(float(value), float(round(float(value)))):
			iv = int(value)
		else:
			return null
		if FPS_LIMITS.has(iv):
			return iv
		return null
	if key == "ai_speed":
		if value is int or value is float:
			var fv := float(value)
			for s in AI_SPEEDS:
				if is_equal_approx(fv, s):
					return s
		return null
	if key == "relay_url":
		if value is String:
			var s2: String = (value as String).strip_edges()
			if s2 != "" and (s2.begins_with("ws://") or s2.begins_with("wss://")):
				return s2
		return null
	if key == "last_host_ip":
		if value is String:
			var s3: String = (value as String).strip_edges()
			if s3 != "":
				return s3
		return null
	return null


static func _values_equal(a: Variant, b: Variant) -> bool:
	if (a is float or a is int) and (b is float or b is int):
		return is_equal_approx(float(a), float(b))
	return a == b


func _on_setting_changed(key: String, value: Variant) -> void:
	if key == "show_fps":
		_update_fps_visibility()
	elif key == "show_beta_banner":
		_apply_beta_banner_visibility(bool(value))


func _apply_beta_banner_visibility(show: bool) -> void:
	var tree := get_tree()
	if tree == null:
		return
	var scene := tree.current_scene
	if scene == null:
		return
	var node := scene.get_node_or_null("BetaBanner")
	if show:
		if node == null:
			BetaBanner.attach(scene)
			node = scene.get_node_or_null("BetaBanner")
		if node is CanvasItem:
			(node as CanvasItem).visible = true
	elif node is CanvasItem:
		(node as CanvasItem).visible = false


func _build_fps_overlay() -> void:
	_fps_layer = CanvasLayer.new()
	_fps_layer.name = "FpsOverlay"
	_fps_layer.layer = 95
	_fps_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_fps_layer)
	_fps_label = Label.new()
	_fps_label.name = "FpsLabel"
	_fps_label.add_theme_font_size_override("font_size", 11)
	_fps_label.add_theme_color_override("font_color", Color(0.8, 0.8, 0.8, 0.6))
	_fps_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fps_label.text = tr("FPS: %d") % 0
	_fps_layer.add_child(_fps_label)
	_fps_layer.visible = bool(get_value("show_fps"))
	_place_fps_label()


## 放左下角、操作提示行（y = vs.y - 38）上方，避免与战斗界面元素重叠
func _place_fps_label() -> void:
	if _fps_label == null:
		return
	var vs := Vector2(1152, 648)
	var vp := get_viewport()
	if vp != null:
		vs = vp.get_visible_rect().size
	_fps_label.position = Vector2(10.0, maxf(4.0, vs.y - 56.0))


func _update_fps_visibility() -> void:
	if _fps_layer == null or _fps_label == null:
		return
	var on: bool = bool(get_value("show_fps"))
	_fps_layer.visible = on
	if on:
		_fps_accum = 0.25
		_place_fps_label()
		_fps_label.text = tr("FPS: %d") % int(Engine.get_frames_per_second())

extends Node

## 国际化（i18n）autoload `I18n`
## 设计：msgid = 中文原文；en 翻译来自 data/i18n/ui_en.json（扁平字典）与
## data/i18n/cards_en.json（卡牌译文，msgid 带命名空间 "@card:<id>:<field>"）。
## 不使用 ProjectSettings 的 .translation 资源，运行时从 JSON 构建 Translation。
## 默认语言固定 zh_CN（不跟随 OS 语言，避免测试与 CI 不稳定）。

const LANGUAGES: Array[String] = ["zh_CN", "en"]
const DEFAULT_LANGUAGE := "zh_CN"
const CONFIG_PATH := "user://settings.cfg"
const CONFIG_SECTION := "i18n"
const CONFIG_KEY := "language"

const UI_TRANSLATION_PATH := "res://data/i18n/ui_en.json"
const CARDS_EN_PATH := "res://data/i18n/cards_en.json"
const CARD_DIRS: Array[String] = ["res://data/cards/units", "res://data/cards/orders"]
const CARD_FIELDS: Array[String] = ["name", "effect_text", "flavor_text"]

signal language_changed(lang: String)

var language: String = DEFAULT_LANGUAGE

## 卡牌原文（中文）：{card_id: {name, effect_text, flavor_text}}
var card_zh: Dictionary = {}
## 卡牌英文译文（cards_en.json）：{card_id: {name, effect_text?, flavor_text?}}
var card_en: Dictionary = {}


func _ready() -> void:
	_load_translations()
	var code := _determine_startup_language()
	_apply_language(code, false)


func _determine_startup_language() -> String:
	var from_args := _lang_from_args(OS.get_cmdline_user_args())
	if from_args == "":
		from_args = _lang_from_args(OS.get_cmdline_args())
	if from_args != "":
		return from_args
	# headless（测试 / CI）固定默认语言：本机游戏里存过 English 的话，
	# 否则跑测试会被用户配置带偏（测试里大量中文断言）
	if DisplayServer.get_name() == "headless":
		return DEFAULT_LANGUAGE
	var cfg := ConfigFile.new()
	if cfg.load(_config_path()) == OK:
		var saved := str(cfg.get_value(CONFIG_SECTION, CONFIG_KEY, ""))
		if saved != "":
			return saved
	return DEFAULT_LANGUAGE


## 与 Settings / Keybinds / UpdateChecker 共用同一个配置文件（测试可改 Settings.config_path）。
## 注意：_ready 时 Settings 可能还没 _ready，但它的 config_path 已经是默认值 CONFIG_PATH。
func _config_path() -> String:
	var s := get_node_or_null("/root/Settings")
	if s != null:
		var p = s.get("config_path")
		if p is String and str(p) != "":
			return str(p)
	return CONFIG_PATH


func _lang_from_args(args: PackedStringArray) -> String:
	for arg in args:
		var s := str(arg)
		if s.begins_with("--lang="):
			return s.substr("--lang=".length())
	return ""


func _load_translations() -> void:
	_load_card_sources()
	# zh_CN 需要一份恒等翻译：Godot 默认 fallback locale 是 en，
	# 若 zh_CN 没有任何翻译条目，查询会回退到 en 译文而不是原文。
	var zh := Translation.new()
	zh.locale = "zh_CN"
	var en := Translation.new()
	en.locale = "en"

	var ui := _read_json_dict(UI_TRANSLATION_PATH)
	for k in ui:
		var key := str(k)
		var val := str(ui[k])
		if key == "" or val == "":
			printerr("[I18n] invalid ui_en entry for key '%s'" % key)
			continue
		en.add_message(key, val)
		zh.add_message(key, key)

	card_en = _read_json_dict(CARDS_EN_PATH)
	for cid in card_en:
		var entry = card_en[cid]
		if not (entry is Dictionary):
			continue
		for field in CARD_FIELDS:
			if not (entry as Dictionary).has(field):
				continue
			var dst := str((entry as Dictionary).get(field, ""))
			if dst == "":
				continue
			var card_key := "@card:%s:%s" % [str(cid), field]
			en.add_message(card_key, dst)
			zh.add_message(card_key, card_key)

	TranslationServer.add_translation(zh)
	TranslationServer.add_translation(en)


func _load_card_sources() -> void:
	card_zh = {}
	for dir_path in CARD_DIRS:
		var dir := DirAccess.open(dir_path)
		if dir == null:
			printerr("[I18n] cannot open card directory: %s" % dir_path)
			continue
		dir.list_dir_begin()
		var fname := dir.get_next()
		while fname != "":
			if not dir.current_is_dir() and fname.ends_with(".json"):
				var data := _read_json_dict(dir_path + "/" + fname)
				var cid := str(data.get("id", ""))
				if cid != "":
					card_zh[cid] = {
						"name": str(data.get("name", "")),
						"effect_text": str(data.get("effect_text", "")),
						"flavor_text": str(data.get("flavor_text", "")),
					}
			fname = dir.get_next()
		dir.list_dir_end()


func _read_json_dict(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		printerr("[I18n] missing JSON file: %s" % path)
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		printerr("[I18n] cannot read JSON file: %s" % path)
		return {}
	var text := file.get_as_text()
	file.close()
	var parsed = JSON.parse_string(text)
	if parsed == null or not (parsed is Dictionary):
		printerr("[I18n] invalid JSON dictionary: %s" % path)
		return {}
	return parsed as Dictionary


func _apply_language(code: String, persist := true) -> void:
	var target := code
	if not LANGUAGES.has(target):
		printerr("[I18n] unsupported language '%s', falling back to %s" % [code, DEFAULT_LANGUAGE])
		target = DEFAULT_LANGUAGE
	TranslationServer.set_locale(target)
	language = target
	if persist:
		_save_language(target)
	language_changed.emit(target)


func _save_language(code: String) -> void:
	var path := _config_path()
	var cfg := ConfigFile.new()
	if FileAccess.file_exists(path):
		if cfg.load(path) != OK:
			# 文件损坏时不要用空 ConfigFile 覆盖，否则 [settings]/[keys]/[update] 全丢
			printerr("[I18n] cannot parse %s — language not saved" % path)
			return
	cfg.set_value(CONFIG_SECTION, CONFIG_KEY, code)
	var err := cfg.save(path)
	if err != OK:
		printerr("[I18n] failed to save settings (%d): %s" % [err, path])


## ── 公开 API（设置页 / 测试用）──

func set_language(code: String, persist: bool = true) -> void:
	_apply_language(code, persist)


func get_language() -> String:
	return language


## 返回 [[code, 显示名], ...]
func get_languages() -> Array:
	return [["zh_CN", "简体中文"], ["en", "English"]]


func language_name(code: String) -> String:
	match code:
		"zh_CN":
			return "简体中文"
		"en":
			return "English"
	return code


func is_en() -> bool:
	return language == "en"


## 翻译 key（msgid = 中文原文），args 非空时做 format
func t(key: String, args: Array = []) -> String:
	var s := String(TranslationServer.translate(key))
	if not args.is_empty():
		s = s % args
	return s


func reset_to_default(persist := false) -> void:
	_apply_language(DEFAULT_LANGUAGE, persist)


## ── 卡牌显示文本 ──

func card_name(card_id: String) -> String:
	return card_text(card_id, "name")


func card_effect(card_id: String) -> String:
	return card_text(card_id, "effect_text")


func card_flavor(card_id: String) -> String:
	return card_text(card_id, "flavor_text")


## field = "name" / "effect_text" / "flavor_text"
## 未知 card_id 返回 card_id；缺译回退中文原文；原文为空返回 ""
func card_text(card_id: String, field: String) -> String:
	var zh: Dictionary = card_zh.get(card_id, {})
	var en_entry: Dictionary = card_en.get(card_id, {})
	if zh.is_empty() and en_entry.is_empty():
		return card_id
	if language == "en":
		var key := "@card:%s:%s" % [card_id, field]
		var translated := String(TranslationServer.translate(key))
		if translated != "" and translated != key:
			return translated
		var en_val := str(en_entry.get(field, ""))
		if en_val != "":
			return en_val
	return str(zh.get(field, ""))

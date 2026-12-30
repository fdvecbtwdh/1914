extends Node

## i18n 基础设施回归 — I18n autoload / 翻译加载 / 卡牌译文 / ui_en.json / 语言切换与回退
## Run: godot --headless --path . res://tests/test_i18n_scene.tscn
## 退出码 0 = 全部通过

var _failures := 0
var _checks := 0


func _ready() -> void:
	_run_all()
	# 收尾兜底：绝不在用户设置里留下 en（也不写 settings.cfg）
	I18n.reset_to_default(false)
	print("\n========== I18N TEST SUMMARY ==========")
	print("Checks: %d, Failures: %d" % [_checks, _failures])
	if _failures == 0:
		print("ALL I18N TESTS PASSED")
	else:
		printerr("%d I18N TEST(S) FAILED" % _failures)
	get_tree().quit(_failures)


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("  PASS: " + msg)
	else:
		_failures += 1
		printerr("  FAIL: " + msg)


func _load_json(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var txt := f.get_as_text()
	f.close()
	return JSON.parse_string(txt)


func _run_all() -> void:
	_test_default()
	_test_switch_en()
	_test_cards()
	_test_data_files()
	_test_invalid_and_reset()


func _test_default() -> void:
	print("[default language]")
	_check(I18n != null, "I18n autoload exists")
	_check(I18n.get_language() == "zh_CN", "default language is zh_CN (got %s)" % I18n.get_language())
	_check(TranslationServer.get_locale() == "zh_CN", "TranslationServer locale is zh_CN (got %s)" % TranslationServer.get_locale())
	_check(I18n.DEFAULT_LANGUAGE == "zh_CN", "DEFAULT_LANGUAGE constant is zh_CN")
	_check(not I18n.is_en(), "is_en() is false in zh_CN")
	_check(I18n.language_name("zh_CN") == "简体中文", "language_name(zh_CN)")
	_check(I18n.language_name("en") == "English", "language_name(en)")
	var langs := I18n.get_languages()
	_check(langs.size() == 2 and langs[0][0] == "zh_CN" and langs[0][1] == "简体中文" and langs[1][0] == "en" and langs[1][1] == "English",
		"get_languages() returns [[zh_CN, 简体中文], [en, English]]")
	_check(tr("本地对战（同屏）") == "本地对战（同屏）", "tr() returns source Chinese in zh_CN")
	_check(I18n.t("玩家 %d 获胜！", [2]) == "玩家 2 获胜！", "I18n.t formatting works in zh_CN")
	_check(I18n._lang_from_args(PackedStringArray(["--lang=en"])) == "en", "--lang=en argument parsed")
	_check(I18n._lang_from_args(PackedStringArray(["--auto", "--lang=zh_CN"])) == "zh_CN", "--lang=zh_CN argument parsed")
	_check(I18n._lang_from_args(PackedStringArray(["--auto"])) == "", "missing --lang returns empty string")


func _test_switch_en() -> void:
	print("[switch to en]")
	var emitted: Array = []
	var cb := func(lang: String): emitted.append(lang)
	I18n.language_changed.connect(cb)

	I18n.set_language("en", false)
	_check(I18n.get_language() == "en", "language is en")
	_check(I18n.is_en(), "is_en() is true")
	_check(TranslationServer.get_locale() == "en", "TranslationServer locale is en")
	_check(emitted.size() == 1 and emitted[0] == "en", "language_changed emitted with 'en'")
	_check(tr("本地对战（同屏）") == "Local Battle (Hotseat)", "tr() returns English via tr() (got '%s')" % tr("本地对战（同屏）"))
	_check(I18n.t("玩家 %d 获胜！", [2]) == "Player 2 Wins!", "I18n.t with format args returns English (got '%s')" % I18n.t("玩家 %d 获胜！", [2]))
	_check(String(TranslationServer.translate("结束回合")) == "End Turn", "static-safe TranslationServer.translate works in en")
	_check(ReplayStore.describe_action({"type": "end_turn"}) == "End Turn", "ReplayStore.describe_action translated in en")
	_check(ReplayStore.describe_action({"type": "purchase", "card_id": "test_infantry_01"}) == "Purchase Test Infantry",
		"ReplayStore.describe_action uses English card name (got '%s')" % ReplayStore.describe_action({"type": "purchase", "card_id": "test_infantry_01"}))
	_check(String(TranslationServer.translate("不在手牌")) == "Not in hand", "GameLogic reason strings translated")
	_check(DebugOps.help_text().begins_with("DebugOps command help") and DebugOps.help_text().contains("Show this help"),
		"DebugOps.help_text() multiline translation active in en")
	_check(DebugOps.run_command(null, "res G 1").begins_with("Error:"), "DebugOps command return text translated in en")
	# 卡牌原字段保持中文（只翻译显示层）
	var inf: Resource = CardDataLoader.cards.get("infantry_01")
	_check(inf != null and str(inf.card_name) == "步兵", "card_data.card_name stays Chinese internally")

	I18n.language_changed.disconnect(cb)


func _test_cards() -> void:
	print("[cards]")
	I18n.set_language("zh_CN", false)
	_check(I18n.card_name("infantry_01") == "步兵", "zh card_name(infantry_01)")
	_check(I18n.card_flavor("infantry_01") == "堑壕中的士兵。", "zh card_flavor(infantry_01)")
	_check(I18n.card_effect("iron_cross") == "荣誉勋章（配套卡牌）。", "zh card_effect(iron_cross)")
	_check(I18n.card_effect("fra_morane") == "", "zh empty effect_text returns empty string")
	_check(I18n.card_text("infantry_01", "name") == "步兵", "card_text(name) in zh")

	I18n.set_language("en", false)
	_check(I18n.card_name("infantry_01") == "Infantry", "en card_name(infantry_01)")
	_check(I18n.card_flavor("infantry_01") == "Soldiers in the trenches.", "en card_flavor(infantry_01)")
	_check(I18n.card_effect("iron_cross") == "Medal of honor (companion card).", "en card_effect(iron_cross)")
	_check(I18n.card_effect("fra_morane") == "", "en empty effect_text returns empty string")
	_check(I18n.card_flavor("artillery_01") == "Long-range fire support.", "en card_flavor(artillery_01)")
	_check(I18n.card_name("no_such_card_xyz") == "no_such_card_xyz", "unknown card_name returns card_id")
	_check(I18n.card_effect("no_such_card_xyz") == "no_such_card_xyz", "unknown card_effect returns card_id")
	_check(I18n.card_text("no_such_card_xyz", "flavor_text") == "no_such_card_xyz", "unknown card_text returns card_id")
	_check(I18n.card_text("infantry_01", "name") == "Infantry", "card_text(name) in en")


func _test_data_files() -> void:
	print("[data files]")
	var cards_en = _load_json("res://data/i18n/cards_en.json")
	_check(cards_en is Dictionary, "cards_en.json is valid JSON object")
	if cards_en is Dictionary:
		var en_ids: Array = cards_en.keys()
		var zh_ids: Array = I18n.card_zh.keys()
		en_ids.sort()
		zh_ids.sort()
		_check(en_ids.size() == 107, "cards_en.json has 107 cards (got %d)" % en_ids.size())
		_check(en_ids == zh_ids, "cards_en.json ids match res://data/cards/** ids")
		_check(cards_en.has("infantry_01") and str(cards_en["infantry_01"].get("name", "")) == "Infantry", "cards_en infantry_01 name")
		_check(cards_en.has("fra_morane") and not cards_en["fra_morane"].has("effect_text"), "fra_morane has no effect_text key")

	var ui = _load_json("res://data/i18n/ui_en.json")
	_check(ui is Dictionary, "ui_en.json is valid JSON object")
	if ui is Dictionary:
		var empty_key := 0
		var empty_val := 0
		var non_str := 0
		for k in ui:
			if str(k) == "":
				empty_key += 1
			if not (ui[k] is String):
				non_str += 1
			elif str(ui[k]).strip_edges() == "":
				empty_val += 1
		_check(empty_key == 0, "ui_en.json has no empty keys")
		_check(empty_val == 0, "ui_en.json has no empty values")
		_check(non_str == 0, "ui_en.json values are all strings")
		_check(ui.size() > 0, "ui_en.json has entries (%d)" % ui.size())
		var samples := ["本地对战（同屏）", "结束回合", "玩家 %d 获胜！", "错误：卡牌不存在：%s", "第%d回合 · 开局"]
		for k in samples:
			_check(ui.has(k), "ui_en.json contains sample key '%s'" % k)
			if ui.has(k):
				_check(String(TranslationServer.translate(k)) == str(ui[k]),
					"en translation active for '%s' (got '%s')" % [k, String(TranslationServer.translate(k))])

		# 所有带占位符的 key：英文译文里的 %s/%d/%f… 序列必须与中文 key 一致，
		# 否则运行时 `tr("...") % args` 会报错或错位
		var mismatch := 0
		var bad_keys: Array[String] = []
		for k2 in ui:
			var a := _fmt_kinds(str(k2))
			var b := _fmt_kinds(str(ui[k2]))
			if a != b:
				mismatch += 1
				if bad_keys.size() < 5:
					bad_keys.append(str(k2))
		_check(mismatch == 0, "ui_en.json %-placeholder sequence matches Chinese key for every entry (mismatch=%d %s)" % [mismatch, str(bad_keys)])


## 提取格式化占位符的类型序列（忽略宽度/标志；%% 不算占位符）
func _fmt_kinds(s: String) -> Array[String]:
	var out: Array[String] = []
	var re := RegEx.new()
	re.compile("%%|%[-+0-9.]*[sdifoxX]")
	for m in re.search_all(s):
		var t := m.get_string()
		if t == "%%":
			continue
		out.append(t.substr(t.length() - 1))
	return out


func _test_invalid_and_reset() -> void:
	print("[invalid language and reset]")
	I18n.set_language("en", false)
	I18n.set_language("xx", false)
	_check(I18n.get_language() == "zh_CN", "invalid language falls back to zh_CN (got %s)" % I18n.get_language())
	_check(TranslationServer.get_locale() == "zh_CN", "locale falls back to zh_CN")
	_check(tr("本地对战（同屏）") == "本地对战（同屏）", "tr() returns Chinese after fallback")

	I18n.set_language("en", false)
	I18n.reset_to_default(false)
	_check(I18n.get_language() == "zh_CN", "reset_to_default returns to zh_CN")
	_check(tr("玩家 %d 获胜！") % 1 == "玩家 1 获胜！", "tr() Chinese formatting restored after reset")

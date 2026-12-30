extends CanvasLayer
class_name UpdatePanel

## 更新详情面板 — 发现新版本后「点击打开」显示更新说明（release notes）与下载/发布页入口。
## 由主菜单的「发现新版本」横幅、设置「关于」页的「检查更新」、调试菜单 `update` 后打开。
## 用法：UpdatePanel.open(host, info)   // info 结构见 UpdateChecker.parse_release_json

const MAX_W := 660.0
const MAX_H := 540.0
const NOTE_MAX_H := 240.0

var _info: Dictionary = {}
var _root: Control = null
var _panel: PanelContainer = null
var _status: Label = null


func _init() -> void:
	layer = 70


static func open(host: Node, info: Dictionary) -> UpdatePanel:
	if host == null:
		return null
	var tree := host.get_tree()
	if tree == null:
		return null
	var scene := tree.current_scene
	var parent: Node = scene if scene != null else tree.root
	# 已经有打开着的更新面板就复用它，避免叠两层（layer 70 全屏遮罩，Esc 只关最上面那层）
	for c in parent.get_children():
		if c is UpdatePanel:
			var existing := c as UpdatePanel
			if info != null and not info.is_empty():
				existing._info = info
				existing._rebuild()
			return existing
	var panel := UpdatePanel.new()
	panel.name = "UpdatePanel"
	panel._info = info if info != null else {}
	parent.add_child(panel)
	return panel


func _ready() -> void:
	_build_ui()
	_relayout()
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(_relayout):
		vp.size_changed.connect(_relayout)


func _input(event: InputEvent) -> void:
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and int(k.keycode) == KEY_ESCAPE:
			if get_viewport() != null:
				get_viewport().set_input_as_handled()
			_close()


func _close() -> void:
	queue_free()


# ── 构建 ──────────────────────────────────────────────────────────

func _build_ui() -> void:
	_root = Control.new()
	_root.name = "UpdateRoot"
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0, 0, 0, 0.72)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(dim)

	_panel = PanelContainer.new()
	_panel.name = "UpdatePanelBox"
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.08, 0.1, 0.98)
	sb.set_corner_radius_all(6)
	_panel.add_theme_stylebox_override("panel", sb)
	_root.add_child(_panel)

	var margin := MarginContainer.new()
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 18)
	_panel.add_child(margin)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(box)

	var version := str(_info.get("version", ""))
	var current := str(UpdateChecker.current_version())

	var title := Label.new()
	title.text = tr("发现新版本 v%s") % version if version != "" else tr("检查更新")
	title.add_theme_font_size_override("font_size", 20)
	box.add_child(title)

	var ver_line := Label.new()
	ver_line.text = tr("当前版本：v%s  →  最新版本：v%s") % [current, version if version != "" else current]
	ver_line.add_theme_font_size_override("font_size", 13)
	ver_line.add_theme_color_override("font_color", Color(0.75, 0.8, 0.85))
	box.add_child(ver_line)

	var pub := str(_info.get("published_at", ""))
	if pub != "":
		var pub_line := Label.new()
		pub_line.text = tr("发布时间：%s") % pub.substr(0, 10)
		pub_line.add_theme_font_size_override("font_size", 12)
		pub_line.add_theme_color_override("font_color", Color(0.6, 0.65, 0.7))
		box.add_child(pub_line)
	if bool(_info.get("from_fallback", false)):
		var fb_line := Label.new()
		fb_line.text = tr("（GitHub API 不可用，以下信息来自发布页跳转，可能没有完整更新说明）")
		fb_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		fb_line.add_theme_font_size_override("font_size", 11)
		fb_line.add_theme_color_override("font_color", Color(1.0, 0.8, 0.4))
		box.add_child(fb_line)

	# ── 更新说明（release notes 原文，可滚动）──
	var scroll := ScrollContainer.new()
	scroll.name = "NotesScroll"
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size = Vector2(0, 120)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	var notes := Label.new()
	notes.name = "NotesLabel"
	notes.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	notes.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	notes.add_theme_font_size_override("font_size", 13)
	var body := str(_info.get("body", "")).strip_edges()
	notes.text = body if body != "" else tr("（该发布没有更新说明，请打开发布页面查看）")
	scroll.add_child(notes)

	# ── 按钮行 ──
	var btn_row := HFlowContainer.new()
	btn_row.add_theme_constant_override("h_separation", 8)
	btn_row.add_theme_constant_override("v_separation", 6)
	box.add_child(btn_row)

	var download_url := str(UpdateChecker.asset_url_for_platform(_info))
	if download_url != "":
		var dl_text := tr("下载 Windows 版") if OS.get_name() == "Windows" else tr("下载 Android 版") if OS.get_name() == "Android" else tr("下载")
		btn_row.add_child(_make_button(dl_text, func(): _open_url(download_url)))
	btn_row.add_child(_make_button(tr("打开发布页面"), func(): _open_url(_open_page_url())))
	if version != "":
		btn_row.add_child(_make_button(tr("不再提示此版本"), _on_skip_pressed))
	btn_row.add_child(_make_button(tr("关闭"), _close))

	_status = Label.new()
	_status.name = "StatusLabel"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 11)
	_status.add_theme_color_override("font_color", Color(1.0, 0.85, 0.5))
	_status.text = ""
	box.add_child(_status)


func _make_button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 34)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	return b


func _rebuild() -> void:
	# 复用已有面板时重建内容（新的 _info）
	if _root != null and is_instance_valid(_root):
		_root.queue_free()
	_root = null
	_panel = null
	_status = null
	_build_ui()
	_relayout()


func _open_page_url() -> String:
	var u := str(_info.get("html_url", ""))
	if u.begins_with("http://") or u.begins_with("https://"):
		return u
	# html_url 缺失或不是 http(s)（比如异常响应）→ 用 tag 拼发布页地址
	var tag := str(_info.get("tag", ""))
	if tag != "":
		return UpdateChecker.RELEASES_PAGE_URL + "/tag/" + tag
	return UpdateChecker.RELEASES_PAGE_URL


func _open_url(url: String) -> void:
	if url == "":
		_set_status(tr("没有可用的链接"))
		return
	# 只允许 http(s)：url 来自 GitHub 响应，别把 file:// 之类的 scheme 交给系统 shell
	if not (url.begins_with("http://") or url.begins_with("https://")):
		_set_status(tr("没有可用的链接"))
		return
	if DisplayServer.get_name() == "headless":
		_set_status(tr("当前环境无法打开浏览器：%s") % url)
		return
	var err := OS.shell_open(url)
	if err != OK:
		_set_status(tr("打开链接失败（错误码 %d）：%s") % [err, url])
	else:
		_set_status(tr("已在浏览器中打开"))


func _on_skip_pressed() -> void:
	var v := str(_info.get("version", ""))
	if v != "":
		UpdateChecker.skip_version(v)
	_set_status(tr("已设置不再提示 v%s") % v)


func _set_status(text: String) -> void:
	if _status != null and is_instance_valid(_status):
		_status.text = text


# ── 布局 ──────────────────────────────────────────────────────────

func _relayout() -> void:
	if _root == null or _panel == null:
		return
	var vs := Vector2(1152, 648)
	var vp := get_viewport()
	if vp != null:
		vs = vp.get_visible_rect().size
	if vs.x < 100.0 or vs.y < 100.0:
		vs = Vector2(1152, 648)
	_root.position = Vector2.ZERO
	_root.size = vs
	var dim := _root.get_node_or_null("Dim")
	if dim is ColorRect:
		(dim as ColorRect).position = Vector2.ZERO
		(dim as ColorRect).size = vs
	var w := minf(MAX_W, maxf(280.0, vs.x - 32.0))
	var h := minf(MAX_H, maxf(220.0, vs.y - 32.0))
	_panel.size = Vector2(w, h)
	_panel.position = Vector2(maxf(0.0, (vs.x - w) / 2.0), maxf(0.0, (vs.y - h) / 2.0))

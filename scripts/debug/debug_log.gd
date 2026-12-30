extends Logger
class_name DebugLog

## 调试菜单日志收集器 — 环形缓冲收集所有引擎日志（print/printerr/错误/警告）
## 用法：DebugMenu 启动时 start()；关闭菜单时 stop() 完全卸下，无副作用。
## 注意：Logger 不是 Node，不直接进场景树；OS.add_logger 持有引用。

signal entry_added(entry: Dictionary)

const DEFAULT_MAX_ENTRIES := 500

var entries: Array[Dictionary] = []
var max_entries: int = DEFAULT_MAX_ENTRIES

var _active := false
var _reentrant := false


func start() -> void:
	if _active:
		return
	_active = true
	OS.add_logger(self)


func stop() -> void:
	if not _active:
		return
	_active = false
	OS.remove_logger(self)


func is_active() -> bool:
	return _active


## 注意：不要在 NOTIFICATION_PREDELETE 里调用 stop()——对象销毁阶段 GDScript 实例已失效，
## 调用自身方法会报 "base 'null instance'"。持有者（DebugMenu）在 _exit_tree() 里显式 stop()。
## 直接 new 了 DebugLog 的调用方也必须自己 stop()，否则 OS 里残留指向已释放对象的 logger。


## ── Logger 回调（引擎虚拟方法）──

func _log_message(message: String, error: bool) -> void:
	_handle(str(message), error, "error" if error else "normal")


func _log_error(function: String, file: String, line: int, code: String, rationale: String, editor_notify: bool, error_type: int, script_backtraces: Array) -> void:
	var text := str(rationale)
	if text == "":
		text = str(code)
	if text == "":
		text = "error %d" % error_type
	if file != "":
		text += " (%s:%d)" % [file, line]
	_handle(text, true, "error")


func _log_warning(function: String, file: String, line: int, code: String, rationale: String, editor_notify: bool) -> void:
	var text := str(rationale)
	if text == "":
		text = str(code)
	if text == "":
		text = "warning"
	if file != "":
		text += " (%s:%d)" % [file, line]
	_handle(text, false, "warning")


## ── 内部写入 ──

func _handle(raw: String, is_error: bool, severity: String) -> void:
	if _reentrant:
		return
	_reentrant = true
	var text := raw
	while text.ends_with("\n") or text.ends_with("\r"):
		text = text.substr(0, text.length() - 1)
	if text != "":
		for line_v in text.split("\n"):
			var line := str(line_v)
			if line.ends_with("\r"):
				line = line.substr(0, line.length() - 1)
			if line == "":
				continue
			_push_entry(line, is_error, severity)
	_reentrant = false


func _push_entry(text: String, is_error: bool, severity: String) -> void:
	var entry := {
		"ts": Time.get_time_string_from_system(),
		"error": is_error,
		"text": text,
		"severity": severity,
	}
	entries.append(entry)
	var limit: int = maxi(1, max_entries)
	while entries.size() > limit:
		entries.pop_front()
	entry_added.emit(entry)


## 调试菜单自己记录「执行的命令/操作」用，带 [DBG] 前缀
func add_event(category: String, text: String) -> void:
	if _reentrant:
		return
	if str(text) == "":
		return
	_push_entry("[DBG][%s] %s" % [category, str(text)], false, "event")


func clear() -> void:
	entries.clear()


func count_errors() -> int:
	var n := 0
	for e in entries:
		if bool(e.get("error", false)):
			n += 1
	return n


func get_recent(n: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if n <= 0:
		return out
	var start := maxi(0, entries.size() - n)
	for i in range(start, entries.size()):
		out.append(entries[i])
	return out


func format_text(errors_only := false) -> String:
	var out: Array[String] = []
	for e in entries:
		var is_err := bool(e.get("error", false))
		if errors_only and not is_err:
			continue
		var sev := str(e.get("severity", "normal"))
		var prefix := "[%s] " % str(e.get("ts", ""))
		if is_err or sev == "error":
			prefix += "[ERR] "
		elif sev == "warning":
			prefix += "[WARN] "
		out.append(prefix + str(e.get("text", "")))
	return "\n".join(out)


func recent_text(n: int, errors_only := false) -> String:
	var out: Array[String] = []
	for e in get_recent(n):
		var is_err := bool(e.get("error", false))
		if errors_only and not is_err:
			continue
		var sev := str(e.get("severity", "normal"))
		var prefix := "[%s] " % str(e.get("ts", ""))
		if is_err or sev == "error":
			prefix += "[ERR] "
		elif sev == "warning":
			prefix += "[WARN] "
		out.append(prefix + str(e.get("text", "")))
	return "\n".join(out)

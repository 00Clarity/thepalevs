extends Node

## Ring buffer for on-screen + optional console mirror. Toggle F3 / F4 / F5 from DebugOverlay.
## Headless: auto mirror_to_console + huge buffer + JSON export of full array on exit (user://).

const DEFAULT_MAX_ENTRIES: int = 500
const HEADLESS_MAX_ENTRIES: int = 2_000_000
const HEADLESS_EXPORT_NAME: String = "headless_sim_debug_log.json"

var max_entries: int = DEFAULT_MAX_ENTRIES
var entries: Array[Dictionary] = []
var enabled: bool = true
var mirror_to_console: bool = false
var _headless_mode: bool = false


func _ready() -> void:
	_headless_mode = _detect_headless()
	if _headless_mode:
		mirror_to_console = true
		max_entries = HEADLESS_MAX_ENTRIES
		print(
			"SimDebugLog: headless — mirror_to_console=true, buffer=%d, export on exit: user://%s"
			% [max_entries, HEADLESS_EXPORT_NAME]
		)


func _detect_headless() -> bool:
	if OS.has_feature("headless"):
		return true
	if DisplayServer.get_name() == "headless":
		return true
	for arg in OS.get_cmdline_args():
		if str(arg) == "--headless":
			return true
	return false


func _exit_tree() -> void:
	if not _headless_mode:
		return
	var path: String = "user://%s" % HEADLESS_EXPORT_NAME
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("SimDebugLog: could not write %s" % path)
		return
	var payload: Array = []
	for e in entries:
		payload.append(e)
	f.store_string(JSON.stringify(payload, "\t"))
	f.close()
	var abs_path: String = ProjectSettings.globalize_path(path)
	print("SimDebugLog: exported %d interaction events to %s" % [entries.size(), abs_path])


func event(sim_time: float, category: String, message: String) -> void:
	if not enabled:
		return
	entries.append({"t": sim_time, "cat": category, "msg": message})
	while entries.size() > max_entries:
		entries.pop_front()
	if mirror_to_console:
		print("[sim %.1f] [%s] %s" % [sim_time, category, message])


func clear_entries() -> void:
	entries.clear()


func get_entries() -> Array:
	return entries


func category_color(cat: String) -> Color:
	match cat:
		"faction":
			return Color(0.45, 0.95, 1.0, 1.0)
		"color":
			return Color(1.0, 0.55, 0.95, 1.0)
		"combat":
			return Color(1.0, 0.35, 0.35, 1.0)
		"gather", "eat":
			return Color(0.45, 0.95, 0.45, 1.0)
		"build":
			return Color(1.0, 0.65, 0.2, 1.0)
		"social":
			return Color(0.55, 0.75, 1.0, 1.0)
		"death":
			return Color(0.65, 0.65, 0.7, 1.0)
		"birth":
			return Color(1.0, 0.92, 0.35, 1.0)
		"wall":
			return Color(0.85, 0.55, 0.35, 1.0)
		"territory":
			return Color(0.45, 0.95, 0.75, 1.0)
		"profession":
			return Color(0.75, 0.55, 1.0, 1.0)
		"hunt":
			return Color(0.55, 0.85, 0.35, 1.0)
		"craft":
			return Color(1.0, 0.78, 0.4, 1.0)
		"bandit":
			return Color(0.55, 0.2, 0.2, 1.0)
		"sprint1":
			return Color(0.95, 0.85, 0.4, 1.0)
		_:
			return Color(0.9, 0.9, 0.95, 1.0)

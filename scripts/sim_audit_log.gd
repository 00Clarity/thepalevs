extends Node

## Append-only JSON Lines audit: `user://audit_logs/run_<unix>.jsonl`
## Does not use SimDebugLog or the debug pane; optional tiers via WorldManager.audit_log_level.

enum Level { OFF = 0, MIRROR = 1, RELATIONSHIPS = 2, FULL = 3 }

var level: int = Level.OFF
var _file: FileAccess = null
var _session_relpath: String = ""
var _world: Node = null


func begin_session(world: Node, audit_level: int) -> void:
	close_session()
	level = clampi(audit_level, Level.OFF, Level.FULL)
	_world = world
	if level == Level.OFF:
		return
	var dir_rel := "user://audit_logs"
	var dir_abs := ProjectSettings.globalize_path(dir_rel)
	if not DirAccess.dir_exists_absolute(dir_abs):
		var err := DirAccess.make_dir_recursive_absolute(dir_abs)
		if err != OK:
			push_warning("AuditLog: make_dir_recursive_absolute %s returned %d" % [dir_abs, err])
	var stamp := int(Time.get_unix_time_from_system())
	_session_relpath = "%s/run_%d.jsonl" % [dir_rel, stamp]
	_file = FileAccess.open(_session_relpath, FileAccess.WRITE)
	if _file == null:
		push_error("AuditLog: could not open %s" % _session_relpath)
		level = Level.OFF
		return
	var abs_path := ProjectSettings.globalize_path(_session_relpath)
	print("AuditLog: session level=%d file=%s" % [level, abs_path])
	_emit(
		{
			"kind": "session_start",
			"t": _sim_t(),
			"level": level,
			"path": abs_path,
		}
	)


func close_session() -> void:
	if _file != null:
		_emit({"kind": "session_end", "t": _sim_t()})
		_file.close()
		_file = null
	_session_relpath = ""
	_world = null


func _exit_tree() -> void:
	close_session()


func _sim_t() -> float:
	if _world != null and _world.has_method("get_sim_time"):
		return float(_world.call("get_sim_time"))
	return 0.0


func _emit(d: Dictionary) -> void:
	if _file == null:
		return
	if not d.has("t"):
		d["t"] = _sim_t()
	_file.store_line(JSON.stringify(d))


func mirror_interaction(category: String, message: String) -> void:
	if level < Level.MIRROR or _file == null:
		return
	_emit({"kind": "interaction", "cat": category, "msg": message})


func log_affection(
	agent_id: int,
	agent_name: String,
	other_id: int,
	delta: float,
	prev: float,
	new_val: float,
	source: String = ""
) -> void:
	if level < Level.RELATIONSHIPS or _file == null:
		return
	_emit(
		{
			"kind": "affection",
			"agent_id": agent_id,
			"agent": agent_name,
			"other_id": other_id,
			"delta": delta,
			"from": prev,
			"to": new_val,
			"src": source,
		}
	)


func log_reputation(
	agent_id: int,
	agent_name: String,
	target_id: int,
	delta: float,
	prev: float,
	new_val: float,
	source: String = ""
) -> void:
	if level < Level.RELATIONSHIPS or _file == null:
		return
	_emit(
		{
			"kind": "reputation",
			"agent_id": agent_id,
			"agent": agent_name,
			"target_id": target_id,
			"delta": delta,
			"from": prev,
			"to": new_val,
			"src": source,
		}
	)


func log_memory(agent_id: int, agent_name: String, description: String) -> void:
	if level < Level.RELATIONSHIPS or _file == null:
		return
	_emit({"kind": "memory", "agent_id": agent_id, "agent": agent_name, "msg": description})


func log_action_change(
	agent_id: int,
	agent_name: String,
	from_action: String,
	from_target: int,
	to_action: String,
	to_target: int
) -> void:
	if level < Level.FULL or _file == null:
		return
	_emit(
		{
			"kind": "action_change",
			"agent_id": agent_id,
			"agent": agent_name,
			"from_action": from_action,
			"from_target": from_target,
			"to_action": to_action,
			"to_target": to_target,
		}
	)


func log_state_tick(
	agent_id: int,
	agent_name: String,
	hunger: float,
	rest: float,
	social: float,
	health: float,
	carrying: String,
	faction_id: int,
	hunger_critical_time: float,
	action: String,
	target_id: int,
	pos: Vector3,
	gather_speed_mult: float = 1.0
) -> void:
	if level < Level.FULL or _file == null:
		return
	_emit(
		{
			"kind": "state_tick",
			"agent_id": agent_id,
			"agent": agent_name,
			"hunger": hunger,
			"rest": rest,
			"social": social,
			"health": health,
			"carrying": carrying,
			"faction_id": faction_id,
			"hunger_critical_time": hunger_critical_time,
			"action": action,
			"target_id": target_id,
			"pos": {"x": pos.x, "y": pos.y, "z": pos.z},
			"gather_speed_mult": gather_speed_mult,
		}
	)


func log_combat_melee(attacker_id: int, victim_id: int, damage: float, victim_hp_after: float) -> void:
	if level < Level.FULL or _file == null:
		return
	_emit(
		{
			"kind": "combat_melee",
			"attacker_id": attacker_id,
			"victim_id": victim_id,
			"damage": damage,
			"victim_hp_after": victim_hp_after,
		}
	)


func log_wall_damage(attacker_id: int, wall_id: int, damage: float) -> void:
	if level < Level.FULL or _file == null:
		return
	_emit({"kind": "wall_damage", "attacker_id": attacker_id, "wall_id": wall_id, "damage": damage})


func log_custom_full(kind: String, fields: Dictionary = {}) -> void:
	if level < Level.FULL or _file == null:
		return
	var d := fields.duplicate()
	d["kind"] = kind
	_emit(d)

class_name WorldManager
extends Node3D

## Central authority for the world. Manages agents, resources, build sites.
## Implements the interface UtilityAI queries.

@export var agent_count: int = 10
@export var food_source_count: int = 12
@export var wood_source_count: int = 6
@export var spawn_radius: float = 30.0
@export var resource_respawn_time: float = 30.0
@export var wood_per_shelter: int = 8
@export var debug_log_interactions: bool = true
## JSON Lines audit file under user://audit_logs/ (no HUD). Mirror = same lines as interaction log; Relationships = + affection/reputation/memory; Full = + action changes, 1 Hz state ticks, combat/wall damage.
@export_enum("Off", "Mirror", "Relationships", "Full") var audit_log_level: int = 0

# Prefab placeholders - set these in the inspector
@export var agent_scene: PackedScene
@export var food_source_scene: PackedScene
@export var wood_source_scene: PackedScene
@export var build_site_scene: PackedScene
@export var wall_segment_scene: PackedScene
@export var wall_gate_scene: PackedScene

var agents: Dictionary = {}          # id -> AgentData
var bodies: Dictionary = {}        # id -> AgentBody node
var resources: Dictionary = {}       # id -> resource dict
var build_sites: Dictionary = {}    # id -> build_site dict
## wall_id -> { "id", "faction_id", "node": Node, "is_gate": bool }
var walls: Dictionary = {}
var next_id: int = 1

var _nav_region: NavigationRegion3D = null
var _nav_rebake_pending: bool = false

## Sim-time seconds; gossip witness pairs "witness_attacker_victim" to dedupe memory.
var _witness_memory_keys: Dictionary = {}
const WITNESS_MEMORY_KEYS_MAX: int = 500

## Faction tint (mutual affection > threshold, transitive). Recomputed every 3s.
## faction_id is min(living member id) in the clique (gameplay). Visual color is keyed by member-set signature + Jaccard continuity, not faction_id.
var _faction_colors: Dictionary = {} # agent_id -> Color (rebuilt each recompute)
## Sorted member-id signature string -> Color; continuity via Jaccard >= 0.5 with previous keys.
var _faction_color_by_member_signature: Dictionary = {}
var _faction_tick: float = 0.0
const FACTION_RECOMPUTE_INTERVAL: float = 3.0

var _reproduction_tick: float = 0.0
const REPRODUCTION_INTERVAL: float = 2.0

var _diag_tick: float = 0.0
const DIAG_INTERVAL: float = 5.0
var _sim_time_total: float = 0.0
const MUTUAL_FACTION_THRESHOLD: float = 30.0

## Tuned for short runs (user spec)
const REPRO_MIN_AGE: float = 15.0
const REPRO_COOLDOWN: float = 30.0
const REPRO_MUTUAL_AFFECTION: float = 70.0
const POPULATION_CAP: int = 40
## Hunger at or below this counts as starving; after STARVATION_TIME_LIMIT consecutive sim seconds, death.
const STARVATION_HUNGER_THRESHOLD: float = 15.0
const STARVATION_TIME_LIMIT: float = 42.0
const MELEE_STRIKE_INTERVAL: float = 0.5
## Gossip: reputation bleeds into affection each faction tick. Negative spreads faster than positive.
const GOSSIP_BLEED_NEGATIVE: float = 0.4
const GOSSIP_BLEED_POSITIVE: float = 0.15
const FACTION_WALL_BUILD_COOLDOWN: float = 30.0
## Cross-faction directed affection drifts 1% toward 0 each faction tick (same-faction pairs unchanged).
const CROSS_FACTION_AFFECTION_DECAY_FACTOR: float = 0.99

## Cross-faction posture from collective mean affection between all living pairs (faction A × faction B).
## Attack / siege only when average <= INTER_FACTION_HOSTILE_MAX; above INTER_FACTION_FINE_MIN they are "fine";
## above INTER_FACTION_COOPERATE_MIN they get cooperation bonuses in utility AI.
## At or below INTER_FACTION_BLOOD_FEUD_MAX, factions actively hunt each other (longer detect range + attack score).
const INTER_FACTION_HOSTILE_MAX: float = -30.0
const INTER_FACTION_BLOOD_FEUD_MAX: float = -90.0
const INTER_FACTION_FINE_MIN: float = 25.0
const INTER_FACTION_COOPERATE_MIN: float = 75.0
const ATTACK_TARGET_DETECT_RANGE_NORMAL: float = 15.0
const ATTACK_TARGET_DETECT_RANGE_BLOOD_FEUD: float = 55.0

var combat_attacks_total: int = 0
var deaths_combat_total: int = 0
var deaths_natural_total: int = 0
var shelters_completed: int = 0
var births_total: int = 0
var walls_built_total: int = 0
var walls_destroyed_total: int = 0
var leader_changes_total: int = 0
## Peak count of simultaneous faction territories (centroids) for diagnostics / final metrics.
var territories_peak: int = 0
var _final_metrics_printed: bool = false

# Per 5s diagnostic interval deltas (reset after print)
var births_interval: int = 0
var natural_deaths_interval: int = 0
var walls_destroyed_interval: int = 0
var leader_changes_interval: int = 0

## faction_id -> { "centroid": Vector3, "radius": float }
var _territory_centroids: Dictionary = {}
## faction_id -> leader agent id
var _faction_leaders: Dictionary = {}
var _faction_leaders_prev: Dictionary = {}
## faction_id -> last sim time walls were built for that faction
var _faction_wall_last_build: Dictionary = {}
## All agent names ever used (unique names)
var _used_agent_names: Dictionary = {}

const FACTION_LONER_COLOR := Color(0.82, 0.82, 0.86)
const FACTION_HSV_S: float = 1.0
const FACTION_HSV_V: float = 0.85
const FACTION_HUE_MIN_SEP: float = 0.08
const FACTION_HUE_MAX_ATTEMPTS: int = 10

const NAME_POOL: Array = [
	"Bram", "Mira", "Cael", "Esra", "Joren", "Lyse", "Toma", "Veda",
	"Rook", "Pell", "Sora", "Kell", "Nim", "Aro", "Wen", "Dex"
]


func _ready() -> void:
	_nav_region = get_parent().get_node_or_null("NavigationRegion3D") as NavigationRegion3D
	if _nav_region != null:
		await _nav_region.bake_finished
		await get_tree().physics_frame
	else:
		await get_tree().physics_frame
	spawn_resources()
	spawn_agents()
	_recompute_factions()
	_compute_territory_centroids()
	_update_faction_leaders()
	_faction_leaders_prev = _faction_leaders.duplicate()
	var eff_audit: int = audit_log_level
	for arg in OS.get_cmdline_args():
		match str(arg):
			"--audit-off":
				eff_audit = SimAuditLog.Level.OFF
			"--audit-mirror":
				eff_audit = SimAuditLog.Level.MIRROR
			"--audit-relationships":
				eff_audit = SimAuditLog.Level.RELATIONSHIPS
			"--audit-full":
				eff_audit = SimAuditLog.Level.FULL
	SimAuditLog.begin_session(self, eff_audit)
	set_process(true)


func _process(delta: float) -> void:
	_sim_time_total += delta
	_faction_tick += delta
	if _faction_tick >= FACTION_RECOMPUTE_INTERVAL:
		_faction_tick = 0.0
		_recompute_factions()
		_compute_territory_centroids()
		_update_faction_leaders()
		_count_leader_changes_since_last()
		_apply_gossip_bleed()
		_apply_cross_faction_affection_decay()
		_try_build_walls_all_factions()
	_reproduction_tick += delta
	if _reproduction_tick >= REPRODUCTION_INTERVAL:
		_reproduction_tick = 0.0
		_tick_reproduction()
	_diag_tick += delta
	if _diag_tick >= DIAG_INTERVAL:
		_diag_tick = 0.0
		_print_sim_diagnostic()
	if _nav_rebake_pending:
		_nav_rebake_pending = false
		if _nav_region != null and _nav_region.has_method("request_rebake"):
			_nav_region.request_rebake()


func request_navigation_rebake() -> void:
	_nav_rebake_pending = true


func count_alive_agents() -> int:
	var n: int = 0
	for a in agents.values():
		if a.is_alive:
			n += 1
	return n


func get_sim_time() -> float:
	return _sim_time_total


func log_debug_event(category: String, msg: String) -> void:
	if SimAuditLog.level >= SimAuditLog.Level.MIRROR:
		SimAuditLog.mirror_interaction(category, msg)
	if not debug_log_interactions:
		return
	if not is_inside_tree():
		return
	var log: Node = get_tree().root.get_node_or_null("SimDebugLog")
	if log != null and log.has_method("event"):
		log.call("event", _sim_time_total, category, msg)


func _faction_color_hex(c: Color) -> String:
	return c.to_html(false)


func get_faction_leader_id(faction_id: int) -> int:
	if faction_id < 0:
		return -1
	return _faction_leaders.get(faction_id, -1) as int


func is_agent_leader(agent_id: int) -> bool:
	var ad: AgentData = agents.get(agent_id)
	if ad == null or not ad.is_alive or ad.faction_id < 0:
		return false
	return get_faction_leader_id(ad.faction_id) == agent_id


func get_territory_for_faction(faction_id: int) -> Variant:
	return _territory_centroids.get(faction_id, null)


func get_inter_faction_relationship_avg(faction_a: int, faction_b: int) -> float:
	if faction_a < 0 or faction_b < 0 or faction_a == faction_b:
		return 0.0
	var members_a: Array[AgentData] = []
	var members_b: Array[AgentData] = []
	for a in agents.values():
		if not a.is_alive:
			continue
		if a.faction_id == faction_a:
			members_a.append(a)
		elif a.faction_id == faction_b:
			members_b.append(a)
	if members_a.is_empty() or members_b.is_empty():
		return 0.0
	var sum_pairs: float = 0.0
	var n_pairs: int = 0
	for x in members_a:
		for y in members_b:
			var pair_avg: float = (x.get_affection(y.id) + y.get_affection(x.id)) * 0.5
			sum_pairs += pair_avg
			n_pairs += 1
	return sum_pairs / float(n_pairs)


func can_factions_fight_each_other(faction_a: int, faction_b: int) -> bool:
	if faction_a < 0 or faction_b < 0 or faction_a == faction_b:
		return false
	return get_inter_faction_relationship_avg(faction_a, faction_b) <= INTER_FACTION_HOSTILE_MAX


func should_factions_seek_kill_each_other(faction_a: int, faction_b: int) -> bool:
	if faction_a < 0 or faction_b < 0 or faction_a == faction_b:
		return false
	return get_inter_faction_relationship_avg(faction_a, faction_b) <= INTER_FACTION_BLOOD_FEUD_MAX


func get_inter_faction_blood_feud_attack_bonus(faction_a: int, faction_b: int) -> float:
	if not should_factions_seek_kill_each_other(faction_a, faction_b):
		return 0.0
	return 95.0


func get_inter_faction_social_cooperation_bonus(agent: AgentData, other_agent_id: int) -> float:
	var other: AgentData = get_agent_data(other_agent_id)
	if other == null or agent.faction_id < 0 or other.faction_id < 0:
		return 0.0
	if agent.faction_id == other.faction_id:
		return 0.0
	var avg: float = get_inter_faction_relationship_avg(agent.faction_id, other.faction_id)
	if avg > INTER_FACTION_COOPERATE_MIN:
		return 45.0
	if avg > INTER_FACTION_FINE_MIN:
		return 12.0
	return 0.0


func get_inter_faction_build_cooperation_bonus(agent: AgentData, site_id: int) -> float:
	if not build_sites.has(site_id) or agent.faction_id < 0:
		return 0.0
	var s: Dictionary = build_sites[site_id]
	var best_avg: float = -INF
	for cid in s.contributors:
		if cid == agent.id:
			continue
		if not agents.has(cid):
			continue
		var o: AgentData = agents[cid] as AgentData
		if not o.is_alive or o.faction_id < 0 or o.faction_id == agent.faction_id:
			continue
		var av: float = get_inter_faction_relationship_avg(agent.faction_id, o.faction_id)
		best_avg = maxf(best_avg, av)
	if best_avg <= INTER_FACTION_HOSTILE_MAX:
		return 0.0
	if best_avg > INTER_FACTION_COOPERATE_MIN:
		return 35.0
	if best_avg > INTER_FACTION_FINE_MIN:
		return 10.0
	return 0.0


func get_home_rest_bonus_factor(agent: AgentData) -> float:
	if agent.home_site_id < 0 or not build_sites.has(agent.home_site_id):
		return 1.0
	var s: Dictionary = build_sites[agent.home_site_id]
	if not s.get("complete", false):
		return 1.0
	var p: Vector3 = s.position as Vector3
	if agent.position.distance_to(p) <= 15.0:
		return 2.0
	return 1.0


func get_leader_action_mimic_bonus(agent: AgentData) -> Dictionary:
	## Returns { "action": String, "bonus": float } for follower coordination.
	if agent.faction_id < 0:
		return {"action": "", "bonus": 0.0}
	var lid: int = get_faction_leader_id(agent.faction_id)
	if lid < 0 or lid == agent.id:
		return {"action": "", "bonus": 0.0}
	var leader: AgentData = get_agent_data(lid)
	if leader == null:
		return {"action": "", "bonus": 0.0}
	if agent.position.distance_to(leader.position) > 30.0:
		return {"action": "", "bonus": 0.0}
	return {"action": leader.current_action, "bonus": 15.0}


func find_nearest_enemy_wall(from_id: int, from_pos: Vector3, max_range: float = 15.0) -> int:
	var self_d: AgentData = agents.get(from_id)
	if self_d == null or not self_d.is_alive or self_d.faction_id < 0:
		return -1
	var max_sq: float = max_range * max_range
	var best_d: float = INF
	var best_id: int = -1
	for wid in walls.keys():
		var w: Dictionary = walls[wid]
		var wf: int = int(w["faction_id"])
		if wf == self_d.faction_id:
			continue
		if not can_factions_fight_each_other(self_d.faction_id, wf):
			continue
		var node: Node3D = w["node"] as Node3D
		if node == null or not is_instance_valid(node):
			continue
		var wp: Vector3 = node.global_position
		var d: float = from_pos.distance_squared_to(wp)
		if d <= max_sq and d < best_d:
			best_d = d
			best_id = int(w["id"])
	return best_id


func get_wall_position(wall_id: int) -> Variant:
	if not walls.has(wall_id):
		return null
	var entry: Dictionary = walls[wall_id]
	var node: Node3D = entry["node"] as Node3D
	if node == null or not is_instance_valid(node):
		return null
	return node.global_position


func is_wall_id(wall_id: int) -> bool:
	return walls.has(wall_id)


func on_wall_destroyed_with_attacker(wall_id: int, attacker_agent_id: int) -> void:
	var wall_pos: Vector3 = Vector3.ZERO
	if walls.has(wall_id):
		var node: Node3D = walls[wall_id]["node"] as Node3D
		if node != null and is_instance_valid(node):
			wall_pos = node.global_position
		walls.erase(wall_id)
	walls_destroyed_interval += 1
	walls_destroyed_total += 1
	var an: String = ""
	if attacker_agent_id >= 0 and agents.has(attacker_agent_id):
		var ad: AgentData = agents[attacker_agent_id]
		if ad.is_alive:
			an = ad.agent_name
	log_debug_event("wall", "wall %d destroyed by %s" % [wall_id, an if an != "" else "?"])
	if attacker_agent_id >= 0 and agents.has(attacker_agent_id):
		var att: AgentData = agents[attacker_agent_id]
		if att.is_alive and att.faction_id >= 0:
			var af: int = att.faction_id
			for a in agents.values():
				if not a.is_alive or a.faction_id != af:
					continue
				if a.position.distance_to(wall_pos) <= 20.0:
					a.record_memory("Destroyed enemy wall")
	request_navigation_rebake()


func on_wall_destroyed(wall_id: int) -> void:
	on_wall_destroyed_with_attacker(wall_id, -1)


func _compute_territory_centroids() -> void:
	_territory_centroids.clear()
	## Keyed by **current** faction_id of living agents with a completed home only
	## (avoids stale owner_faction roots after union-find shifts).
	var by_f: Dictionary = {}
	for a in agents.values():
		if not a.is_alive or a.faction_id < 0:
			continue
		if a.home_site_id < 0 or not build_sites.has(a.home_site_id):
			continue
		var st: Dictionary = build_sites[a.home_site_id]
		if not st.get("complete", false):
			continue
		var fid: int = a.faction_id
		if not by_f.has(fid):
			by_f[fid] = {}
		(by_f[fid] as Dictionary)[a.home_site_id] = st.position as Vector3
	for fid in by_f.keys():
		var pos_map: Dictionary = by_f[fid]
		if pos_map.is_empty():
			continue
		var positions: Array[Vector3] = []
		for p in pos_map.values():
			positions.append(p as Vector3)
		var centroid: Vector3 = Vector3.ZERO
		for p in positions:
			centroid += p
		centroid /= float(positions.size())
		var radius: float = 0.0
		for p in positions:
			radius = maxf(radius, centroid.distance_to(p))
		if positions.size() == 1:
			radius = maxf(radius, 20.0)
		_territory_centroids[fid] = {"centroid": centroid, "radius": radius}
	territories_peak = maxi(territories_peak, _territory_centroids.size())


func _update_faction_leaders() -> void:
	_faction_leaders_prev = _faction_leaders.duplicate()
	_faction_leaders.clear()
	var members_by_f: Dictionary = {}
	for a in agents.values():
		if not a.is_alive or a.faction_id < 0:
			continue
		var fid: int = a.faction_id
		if not members_by_f.has(fid):
			members_by_f[fid] = []
		(members_by_f[fid] as Array).append(a)
	for fid in members_by_f.keys():
		var members: Array = members_by_f[fid]
		if members.size() < 2:
			continue
		var best_id: int = -1
		var best_sum: float = -INF
		for mvar in members:
			var mid: AgentData = mvar as AgentData
			var inc: float = 0.0
			for ovar in members:
				var other: AgentData = ovar as AgentData
				if other.id == mid.id:
					continue
				inc += other.get_affection(mid.id)
			if inc > best_sum:
				best_sum = inc
				best_id = mid.id
		if best_id >= 0:
			_faction_leaders[fid] = best_id


func _count_leader_changes_since_last() -> void:
	var all_f: Dictionary = {}
	for k in _faction_leaders.keys():
		all_f[k] = true
	for k in _faction_leaders_prev.keys():
		all_f[k] = true
	var n_changes: int = 0
	for k in all_f.keys():
		var fid: int = int(k)
		var cur: int = int(_faction_leaders.get(fid, -1))
		var prev: int = int(_faction_leaders_prev.get(fid, -1))
		if cur != prev:
			n_changes += 1
	leader_changes_interval += n_changes
	leader_changes_total += n_changes


func _apply_gossip_bleed() -> void:
	for a in agents.values():
		if not a.is_alive:
			continue
		for tid in a.reputation.keys():
			var oid: int = int(tid)
			if not agents.has(oid):
				continue
			var rep: float = float(a.reputation[tid])
			if absf(rep) < 0.001:
				continue
			var frac: float = GOSSIP_BLEED_NEGATIVE if rep < 0.0 else GOSSIP_BLEED_POSITIVE
			a.modify_affection(oid, rep * frac)


func _apply_cross_faction_affection_decay() -> void:
	for a in agents.values():
		if not a.is_alive:
			continue
		for tid in a.relationships.keys():
			var oid: int = int(tid)
			if not agents.has(oid):
				continue
			var b: AgentData = agents[oid]
			if not b.is_alive:
				continue
			if a.faction_id >= 0 and b.faction_id >= 0 and a.faction_id == b.faction_id:
				continue
			var v: float = float(a.relationships[tid])
			if absf(v) < 0.0001:
				continue
			var v_before: float = v
			v *= CROSS_FACTION_AFFECTION_DECAY_FACTOR
			if absf(v) < 0.01:
				v = 0.0
			a.relationships[tid] = v
			if SimAuditLog.level >= SimAuditLog.Level.RELATIONSHIPS and absf(v - v_before) > 1e-6:
				SimAuditLog.log_affection(a.id, a.agent_name, oid, v - v_before, v_before, v, "cross_faction_decay")


func _try_build_walls_all_factions() -> void:
	if wall_segment_scene == null or wall_gate_scene == null or _nav_region == null:
		return
	var tried: Dictionary = {}
	for a in agents.values():
		if not a.is_alive or a.faction_id < 0:
			continue
		var fid: int = a.faction_id
		if tried.has(fid):
			continue
		tried[fid] = true
		var cnt: int = 0
		for b in agents.values():
			if b.is_alive and b.faction_id == fid:
				cnt += 1
		if cnt < 3:
			continue
		var has_home: bool = false
		for c in agents.values():
			if not c.is_alive or c.faction_id != fid:
				continue
			if c.home_site_id >= 0 and build_sites.has(c.home_site_id):
				var st: Dictionary = build_sites[c.home_site_id]
				if st.get("complete", false):
					has_home = true
					break
		if not has_home:
			continue
		var last_t: float = float(_faction_wall_last_build.get(fid, -9999.0))
		if _sim_time_total - last_t < FACTION_WALL_BUILD_COOLDOWN:
			continue
		if not _territory_centroids.has(fid):
			continue
		_build_wall_ring_for_faction(fid)
		_faction_wall_last_build[fid] = _sim_time_total


func _build_wall_ring_for_faction(fid: int) -> void:
	var t: Variant = _territory_centroids.get(fid, null)
	if t == null:
		return
	var centroid: Vector3 = t["centroid"] as Vector3
	var tr: float = float(t["radius"])
	var ring_r: float = tr + 3.0
	var gate_axis: Vector3 = Vector3(0, 0, 1)
	var best_d: float = INF
	for ok in _territory_centroids.keys():
		if int(ok) == fid:
			continue
		var ot: Dictionary = _territory_centroids[ok] as Dictionary
		var oc: Vector3 = ot["centroid"] as Vector3
		var d: float = centroid.distance_to(oc)
		if d < best_d:
			best_d = d
			gate_axis = oc - centroid
	if gate_axis.length_squared() < 0.0001:
		gate_axis = Vector3(0, 0, 1)
	else:
		gate_axis.y = 0.0
		gate_axis = gate_axis.normalized()
	var base_ang: float = atan2(gate_axis.x, gate_axis.z)
	var segments: int = 8
	for i in range(segments):
		var ang: float = base_ang + TAU * float(i) / float(segments)
		var dir: Vector3 = Vector3(sin(ang), 0.0, cos(ang))
		var is_gate_slot: bool = i == 0 or i == 4
		var pos: Vector3 = centroid + dir * ring_r
		pos.y = 0.0
		var yaw: float = atan2(dir.x, dir.z)
		if is_gate_slot:
			_spawn_wall_entity(wall_gate_scene, pos, yaw, fid, true)
		else:
			_spawn_wall_entity(wall_segment_scene, pos, yaw, fid, false)


func _spawn_wall_entity(scene: PackedScene, pos: Vector3, yaw: float, fid: int, is_gate: bool) -> void:
	var wid: int = next_id
	next_id += 1
	var root: Node3D = scene.instantiate() as Node3D
	_nav_region.add_child(root)
	root.global_position = pos
	root.rotation.y = yaw
	var bw: Node = root
	if bw.has_method("take_damage"):
		bw.set("wall_id", wid)
		bw.set("faction_id", fid)
		bw.set("world", self)
	walls[wid] = {"id": wid, "faction_id": fid, "node": root, "is_gate": is_gate}
	walls_built_total += 1
	request_navigation_rebake()


func _tick_reproduction() -> void:
	if count_alive_agents() >= POPULATION_CAP:
		return
	var by_f: Dictionary = {}
	for a in agents.values():
		if not a.is_alive or a.faction_id < 0:
			continue
		if not by_f.has(a.faction_id):
			by_f[a.faction_id] = []
		(by_f[a.faction_id] as Array).append(a)
	for fid in by_f.keys():
		var members: Array = by_f[fid]
		for i in range(members.size()):
			for j in range(i + 1, members.size()):
				var p1: AgentData = members[i] as AgentData
				var p2: AgentData = members[j] as AgentData
				if _can_reproduce_pair(p1, p2):
					_spawn_child_from_parents(p1, p2)
					return


func _can_reproduce_pair(p1: AgentData, p2: AgentData) -> bool:
	if p1.get_affection(p2.id) <= REPRO_MUTUAL_AFFECTION:
		return false
	if p2.get_affection(p1.id) <= REPRO_MUTUAL_AFFECTION:
		return false
	if p1.age <= REPRO_MIN_AGE or p2.age <= REPRO_MIN_AGE:
		return false
	if _sim_time_total - p1.last_reproduction_time < REPRO_COOLDOWN:
		return false
	if _sim_time_total - p2.last_reproduction_time < REPRO_COOLDOWN:
		return false
	return true


func _blend_trait(a: float, b: float) -> float:
	return clampf((a + b) * 0.5 + randf_range(-0.1, 0.1), 0.0, 1.0)


func _unique_agent_name() -> String:
	for base in NAME_POOL:
		if not _used_agent_names.has(base):
			_used_agent_names[base] = true
			return base
	for i in range(100000):
		var base2: String = NAME_POOL[randi() % NAME_POOL.size()]
		var candidate: String = base2 + "-" + str(i)
		if not _used_agent_names.has(candidate):
			_used_agent_names[candidate] = true
			return candidate
	return "Spawn-" + str(next_id)


func _spawn_child_from_parents(p1: AgentData, p2: AgentData) -> void:
	var id: int = next_id
	next_id += 1
	var child_name: String = _unique_agent_name()
	var data: AgentData = AgentData.new()
	data.id = id
	data.agent_name = child_name
	data.sociability = _blend_trait(p1.sociability, p2.sociability)
	data.industriousness = _blend_trait(p1.industriousness, p2.industriousness)
	data.aggression = _blend_trait(p1.aggression, p2.aggression)
	data.caution = _blend_trait(p1.caution, p2.caution)
	data.position = (p1.position + p2.position) * 0.5
	data.position.y = 0.5
	data.faction_id = p1.faction_id
	data.age = 0.0
	data.max_age = randf_range(180.0, 240.0)
	data.max_health = 100.0
	data.health = data.max_health
	data.hunger = 100.0
	data.rest = 100.0
	data.social = 100.0
	data.relationships = {}
	data.reputation = {}
	data.last_reproduction_time = -10000.0
	data.home_site_id = -1
	agents[id] = data
	var body: AgentBody = agent_scene.instantiate() as AgentBody
	add_child(body)
	body.initialize(data, self)
	body.name = "Agent_" + child_name
	bodies[id] = body
	p1.modify_affection(p2.id, 10.0)
	p2.modify_affection(p1.id, 10.0)
	p1.last_reproduction_time = _sim_time_total
	p2.last_reproduction_time = _sim_time_total
	p1.record_memory("Had a child with " + p2.agent_name)
	p2.record_memory("Had a child with " + p1.agent_name)
	births_total += 1
	births_interval += 1
	log_debug_event("birth", "Child %s (parents %s + %s) faction_id=%d" % [child_name, p1.agent_name, p2.agent_name, data.faction_id])


func _register_attack_witnesses(attacker_id: int, victim_id: int) -> void:
	var att: AgentData = agents.get(attacker_id)
	var vic: AgentData = agents.get(victim_id)
	if att == null or vic == null or not att.is_alive or not vic.is_alive:
		return
	for a in agents.values():
		if not a.is_alive or a.id == attacker_id:
			continue
		if a.position.distance_to(att.position) > 20.0:
			continue
		a.modify_reputation(attacker_id, -5.0)
		var key: String = str(a.id) + "_" + str(attacker_id) + "_" + str(victim_id)
		if not _witness_memory_keys.has(key):
			_witness_memory_keys[key] = true
			a.record_memory("Witnessed " + att.agent_name + " attack " + vic.agent_name)
			_witness_memory_keys_trim_if_needed()


func _witness_memory_keys_trim_if_needed() -> void:
	if _witness_memory_keys.size() <= WITNESS_MEMORY_KEYS_MAX:
		return
	var keys: Array = _witness_memory_keys.keys()
	var n: int = keys.size()
	var drop: int = n / 2
	for i in range(drop):
		_witness_memory_keys.erase(keys[i])


func _cleanup_stale_agent_refs(removed_id: int) -> void:
	for a in agents.values():
		if a.relationships.has(removed_id):
			a.relationships.erase(removed_id)
		if a.reputation.has(removed_id):
			a.reputation.erase(removed_id)


func _territory_violation_on_attack(attacker: AgentData, victim: AgentData) -> void:
	if victim.faction_id < 0:
		return
	if attacker.faction_id >= 0 and not can_factions_fight_each_other(attacker.faction_id, victim.faction_id):
		return
	var tv: Variant = _territory_centroids.get(victim.faction_id, null)
	if tv == null:
		return
	var centroid: Vector3 = tv["centroid"] as Vector3
	var radius: float = float(tv["radius"])
	if attacker.position.distance_to(centroid) > radius:
		return
	var vf: int = victim.faction_id
	log_debug_event("territory", "%s hit %s inside faction %d territory" % [attacker.agent_name, victim.agent_name, vf])
	var rally: Array[AgentData] = []
	for a in agents.values():
		if not a.is_alive or a.faction_id != vf:
			continue
		if a.position.distance_to(attacker.position) <= 30.0:
			rally.append(a)
	for i in range(rally.size()):
		for j in range(i + 1, rally.size()):
			var ra: AgentData = rally[i]
			var rb: AgentData = rally[j]
			ra.modify_affection(rb.id, 20.0)
			rb.modify_affection(ra.id, 20.0)
	for a in rally:
		a.record_memory("Territory violated by " + attacker.agent_name)


func _natural_death_neighbor_memories(victim: AgentData, cause: String = "old_age") -> void:
	if victim.faction_id < 0:
		return
	var vf: int = victim.faction_id
	var suffix: String = " died of starvation" if cause == "starvation" else " died of old age"
	for a in agents.values():
		if not a.is_alive or a.faction_id != vf:
			continue
		if a.id == victim.id:
			continue
		if a.position.distance_to(victim.position) <= 20.0:
			a.record_memory(victim.agent_name + suffix)


func apply_wall_attack(attacker_id: int, wall_id: int) -> void:
	var att: AgentData = agents.get(attacker_id)
	if att == null or not att.is_alive:
		return
	if not walls.has(wall_id):
		return
	var wentry: Dictionary = walls[wall_id]
	var wf: int = int(wentry["faction_id"])
	if wf == att.faction_id:
		return
	if att.faction_id >= 0 and not can_factions_fight_each_other(att.faction_id, wf):
		return
	if _sim_time_total - att.last_melee_strike_sim_time < MELEE_STRIKE_INTERVAL:
		return
	att.last_melee_strike_sim_time = _sim_time_total
	combat_attacks_total += 1
	log_debug_event("wall", "%s hits wall %d (enemy faction %d)" % [att.agent_name, wall_id, wf])
	var root: Node = wentry["node"] as Node
	if root != null and root.has_method("take_damage"):
		root.call("take_damage", 28.0, attacker_id)
		if SimAuditLog.level >= SimAuditLog.Level.FULL:
			SimAuditLog.log_wall_damage(attacker_id, wall_id, 28.0)


func _print_sim_diagnostic() -> void:
	var t_wall: float = Time.get_ticks_msec() / 1000.0
	print(
		"========== SIM DIAGNOSTIC (sim_time=%.2fs wall_clock=%.1fs frames=%d) =========="
		% [_sim_time_total, t_wall, Engine.get_process_frames()]
	)
	var alive_n: int = 0
	for a in agents.values():
		if a.is_alive:
			alive_n += 1
	print("[agents] data_entries=%d alive=%d" % [agents.size(), alive_n])
	var action_counts: Dictionary = {
		"wander": 0, "gather": 0, "eat": 0, "rest": 0, "socialize": 0, "build": 0, "attack": 0,
		"attack_wall": 0, "_other": 0
	}
	for a in agents.values():
		if not a.is_alive:
			continue
		var act: String = a.current_action
		if action_counts.has(act):
			action_counts[act] = action_counts[act] + 1
		else:
			action_counts["_other"] = action_counts["_other"] + 1
	print(
		"[actions] wander=%d gather=%d eat=%d rest=%d socialize=%d build=%d attack=%d attack_wall=%d other=%d"
		% [
			action_counts["wander"], action_counts["gather"], action_counts["eat"],
			action_counts["rest"], action_counts["socialize"], action_counts["build"],
			action_counts["attack"], action_counts["attack_wall"], action_counts["_other"]
		]
	)
	print(
		"[combat] melee_hits=%d deaths_combat=%d deaths_natural=%d shelters_completed=%d"
		% [combat_attacks_total, deaths_combat_total, deaths_natural_total, shelters_completed]
	)
	var elderly_n: int = 0
	for a in agents.values():
		if a.is_alive and a.age > a.max_age * 0.7:
			elderly_n += 1
	var rep_entries: int = 0
	for a in agents.values():
		if a.is_alive:
			rep_entries += a.reputation.size()
	var terr_sum: float = 0.0
	var terr_f: int = 0
	for k in _territory_centroids.keys():
		terr_f += 1
		terr_sum += float((_territory_centroids[k] as Dictionary)["radius"])
	var leaders_n: int = _faction_leaders.size()
	print(
		"[reproduction] births_this_interval=%d total_births=%d population=%d"
		% [births_interval, births_total, alive_n]
	)
	print(
		"[aging] elderly_count=%d natural_deaths_this_interval=%d total_natural_deaths=%d"
		% [elderly_n, natural_deaths_interval, deaths_natural_total]
	)
	print(
		"[territory] factions_with_territory=%d total_radius_sum=%.1f"
		% [terr_f, terr_sum]
	)
	print(
		"[walls] total_walls=%d destroyed_this_interval=%d total_destroyed=%d"
		% [walls.size(), walls_destroyed_interval, walls_destroyed_total]
	)
	print("[gossip] reputation_entries_total=%d" % rep_entries)
	print(
		"[leaders] factions_with_leader=%d leader_changes_this_interval=%d"
		% [leaders_n, leader_changes_interval]
	)
	var faction_cliques: int = 0
	var largest_faction: int = 0
	var seen_f: Dictionary = {}
	for a in agents.values():
		if not a.is_alive or a.faction_id < 0:
			continue
		if seen_f.has(a.faction_id):
			continue
		seen_f[a.faction_id] = true
		var sz: int = 0
		for b in agents.values():
			if b.is_alive and b.faction_id == a.faction_id:
				sz += 1
		if sz >= 2:
			faction_cliques += 1
			largest_faction = maxi(largest_faction, sz)
	print("[factions] cliques(size>=2)=%d largest_member_count=%d" % [faction_cliques, largest_faction])
	var directed_edges: int = 0
	var max_affection: float = 0.0
	for a in agents.values():
		if not a.is_alive:
			continue
		for other_id in a.relationships:
			directed_edges += 1
			max_affection = maxf(max_affection, a.relationships[other_id])
	print("[relationships] directed_edges=%d max_affection=%.2f" % [directed_edges, max_affection])
	var res_avail: int = 0
	var res_depleted: int = 0
	for r in resources.values():
		if r.available:
			res_avail += 1
		else:
			res_depleted += 1
	print(
		"[resources] available=%d depleted=%d total=%d"
		% [res_avail, res_depleted, resources.size()]
	)
	print("[build_sites] count=%d" % build_sites.size())
	for site_id in build_sites.keys():
		var s: Dictionary = build_sites[site_id]
		var contrib_names: PackedStringArray = PackedStringArray()
		for cid in s.contributors:
			if agents.has(cid):
				contrib_names.append((agents[cid] as AgentData).agent_name)
			else:
				contrib_names.append("#" + str(cid))
		print(
			"  site id=%d wood=%d/%d complete=%s contributors=%s"
			% [
				site_id, s.wood_contributed, s.wood_needed, str(s.complete),
				", ".join(contrib_names)
			]
		)
	var crit_parts: PackedStringArray = PackedStringArray()
	const EPS: float = 0.0001
	for a in agents.values():
		if not a.is_alive:
			continue
		var pegged: PackedStringArray = PackedStringArray()
		if a.hunger <= EPS:
			pegged.append("hunger")
		if a.rest <= EPS:
			pegged.append("rest")
		if a.social <= EPS:
			pegged.append("social")
		if pegged.size() > 0:
			crit_parts.append("%s[%s]" % [a.agent_name, ", ".join(pegged)])
	print("[critical_needs] %s" % (", ".join(crit_parts) if crit_parts.size() > 0 else "none"))
	print("========== END DIAGNOSTIC ==========")
	births_interval = 0
	natural_deaths_interval = 0
	walls_destroyed_interval = 0
	leader_changes_interval = 0


func _faction_find(parent: Dictionary, x: int) -> int:
	if parent[x] != x:
		parent[x] = _faction_find(parent, parent[x])
	return parent[x]


func _faction_union(parent: Dictionary, a: int, b: int) -> void:
	var ra: int = _faction_find(parent, a)
	var rb: int = _faction_find(parent, b)
	if ra != rb:
		parent[rb] = ra


func _hue_circular_distance(a: float, b: float) -> float:
	var d: float = absf(a - b)
	return minf(d, 1.0 - d)


func _member_ids_to_signature(member_ids: Array) -> String:
	var parts: PackedStringArray = []
	for x in member_ids:
		parts.append(str(int(x)))
	return ",".join(parts)


func _jaccard_from_signatures(sig_a: String, sig_b: String) -> float:
	var set_a: Dictionary = {}
	var set_b: Dictionary = {}
	for s in sig_a.split(","):
		if s.is_empty():
			continue
		set_a[int(s)] = true
	for s in sig_b.split(","):
		if s.is_empty():
			continue
		set_b[int(s)] = true
	var inter: int = 0
	for k in set_a.keys():
		if set_b.has(k):
			inter += 1
	var uni: int = set_a.size() + set_b.size() - inter
	if uni == 0:
		return 0.0
	return float(inter) / float(uni)


func _existing_cluster_hues() -> Array[float]:
	var out: Array[float] = []
	for c in _faction_color_by_member_signature.values():
		var col: Color = c as Color
		out.append(col.h)
	return out


func _pick_new_cluster_hue() -> float:
	var taken: Array[float] = _existing_cluster_hues()
	for _attempt in FACTION_HUE_MAX_ATTEMPTS:
		var h: float = randf()
		var ok: bool = true
		for th: float in taken:
			if _hue_circular_distance(h, th) < FACTION_HUE_MIN_SEP:
				ok = false
				break
		if ok:
			return h
	return randf()


func _generate_new_cluster_color() -> Color:
	var h: float = _pick_new_cluster_hue()
	return Color.from_hsv(h, FACTION_HSV_S, FACTION_HSV_V, 1.0)


func _recompute_factions() -> void:
	var prev_faction: Dictionary = {}
	var prev_color: Dictionary = {}
	for id in agents.keys():
		var ad0: AgentData = agents[id]
		if ad0.is_alive:
			prev_faction[id] = ad0.faction_id
			prev_color[id] = _faction_colors.get(id, FACTION_LONER_COLOR)
	_faction_colors.clear()
	var ids: Array = []
	for id in agents.keys():
		var ad: AgentData = agents[id]
		if ad.is_alive:
			ids.append(id)
	if ids.is_empty():
		_faction_color_by_member_signature.clear()
		return
	var parent: Dictionary = {}
	for id in ids:
		parent[id] = id
	var n: int = ids.size()
	for i in range(n):
		for j in range(i + 1, n):
			var id_a: int = ids[i]
			var id_b: int = ids[j]
			var da: AgentData = agents[id_a]
			var db: AgentData = agents[id_b]
			if da.get_affection(id_b) > MUTUAL_FACTION_THRESHOLD and db.get_affection(id_a) > MUTUAL_FACTION_THRESHOLD:
				_faction_union(parent, id_a, id_b)
	var groups: Dictionary = {}
	for id in ids:
		var r: int = _faction_find(parent, id)
		if not groups.has(r):
			groups[r] = []
		groups[r].append(id)
	var roots: Array = groups.keys()
	roots.sort()
	var cluster_list: Array = []
	for root in roots:
		var members: Array = groups[root]
		if members.size() < 2:
			for mid in members:
				_faction_colors[mid] = FACTION_LONER_COLOR
				agents[mid].faction_id = -1
			continue
		var member_ids: Array = []
		for mid in members:
			member_ids.append(int(mid))
		member_ids.sort()
		cluster_list.append(member_ids)
	cluster_list.sort_custom(func(a, b): return int(a[0]) < int(b[0]))
	var active_signatures: Dictionary = {}
	for member_ids in cluster_list:
		var fid: int = int(member_ids[0])
		var sig_new: String = _member_ids_to_signature(member_ids)
		var best_key: String = ""
		var best_j: float = -1.0
		var keys_scan: Array = _faction_color_by_member_signature.keys()
		for old_key in keys_scan:
			if not _faction_color_by_member_signature.has(old_key):
				continue
			var j: float = _jaccard_from_signatures(sig_new, str(old_key))
			if j >= 0.5 and j > best_j:
				best_j = j
				best_key = str(old_key)
		var c: Color
		var match_lbl: String
		if best_key != "":
			c = _faction_color_by_member_signature[best_key] as Color
			_faction_color_by_member_signature.erase(best_key)
			match_lbl = "jaccard≥0.5 from [%s] (j=%.2f)" % [best_key, best_j]
		else:
			c = _generate_new_cluster_color()
			match_lbl = "new_color"
		_faction_color_by_member_signature[sig_new] = c
		active_signatures[sig_new] = true
		log_debug_event(
			"faction",
			"clique fid=%d members=%s color=%s %s" % [fid, str(member_ids), _faction_color_hex(c), match_lbl]
		)
		for mid in member_ids:
			_faction_colors[mid] = c
			agents[mid].faction_id = fid
	for k in _faction_color_by_member_signature.keys().duplicate():
		if not active_signatures.has(str(k)):
			_faction_color_by_member_signature.erase(k)
	for id2 in agents.keys():
		var ad2: AgentData = agents[id2]
		if not ad2.is_alive:
			continue
		var pf2: int = int(prev_faction.get(id2, -1))
		var nf2: int = ad2.faction_id
		var pc2: Color = prev_color.get(id2, FACTION_LONER_COLOR)
		var nc2: Color = get_faction_color(id2)
		if pf2 != nf2 or _faction_color_hex(pc2) != _faction_color_hex(nc2):
			log_debug_event("color", "%s: faction %s→%s %s→%s" % [ad2.agent_name, str(pf2), str(nf2), _faction_color_hex(pc2), _faction_color_hex(nc2)])


func get_faction_color(agent_id: int) -> Color:
	return _faction_colors.get(agent_id, FACTION_LONER_COLOR)


func get_faction_assignment_color_for_overlay(faction_id: int) -> Color:
	if faction_id < 0:
		var c0: Color = FACTION_LONER_COLOR
		return Color(c0.r, c0.g, c0.b, 0.4)
	for a in agents.values():
		var ad: AgentData = a as AgentData
		if ad.is_alive and ad.faction_id == faction_id:
			var c: Color = get_faction_color(ad.id)
			return Color(c.r, c.g, c.b, 0.4)
	return Color(FACTION_LONER_COLOR.r, FACTION_LONER_COLOR.g, FACTION_LONER_COLOR.b, 0.4)


func get_territory_overlay_rings() -> Array:
	## Each entry: { "centroid": Vector3, "radius": float, "color": Color }
	var out: Array = []
	for k in _territory_centroids.keys():
		var fid: int = int(k)
		var alive_members: int = 0
		for a in agents.values():
			if a.is_alive and a.faction_id == fid:
				alive_members += 1
		if alive_members < 2:
			continue
		var t: Dictionary = _territory_centroids[k] as Dictionary
		out.append(
			{
				"centroid": t["centroid"] as Vector3,
				"radius": float(t["radius"]),
				"color": get_faction_assignment_color_for_overlay(fid)
			}
		)
	return out


func spawn_agents() -> void:
	var used_names: Array = []
	for i in range(agent_count):
		var id: int = next_id
		next_id += 1

		var agent_name: String = NAME_POOL[randi() % NAME_POOL.size()]
		while agent_name in used_names:
			agent_name = NAME_POOL[randi() % NAME_POOL.size()]
		used_names.append(agent_name)

		var data: AgentData = AgentData.new()
		data.id = id
		data.agent_name = agent_name
		data.sociability = randf()
		data.industriousness = randf()
		data.aggression = randf()
		data.caution = randf()
		data.max_age = randf_range(180.0, 240.0)
		data.max_health = 100.0
		data.health = 100.0
		data.position = random_position()
		_used_agent_names[agent_name] = true
		agents[id] = data

		var body: AgentBody = agent_scene.instantiate() as AgentBody
		add_child(body)
		body.initialize(data, self)
		body.name = "Agent_" + agent_name
		bodies[id] = body


func spawn_resources() -> void:
	for i in range(food_source_count):
		var id: int = next_id
		next_id += 1
		var pos: Vector3 = random_position()
		var node: Node3D = food_source_scene.instantiate()
		add_child(node)
		node.global_position = pos
		node.name = "Food_" + str(id)
		resources[id] = {
			"id": id, "type": "food", "position": pos,
			"node": node, "available": true
		}

	for i in range(wood_source_count):
		var id: int = next_id
		next_id += 1
		var pos: Vector3 = random_position()
		var node: Node3D = wood_source_scene.instantiate()
		add_child(node)
		node.global_position = pos
		node.name = "Wood_" + str(id)
		resources[id] = {
			"id": id, "type": "wood", "position": pos,
			"node": node, "available": true
		}


func random_position() -> Vector3:
	return Vector3(
		randf_range(-spawn_radius, spawn_radius),
		0.5,
		randf_range(-spawn_radius, spawn_radius)
	)


# ===== Query interface used by UtilityAI =====

func find_nearest_food_source(from: Vector3) -> int:
	return find_nearest_resource(from, "food")


func find_nearest_wood_source(from: Vector3) -> int:
	return find_nearest_resource(from, "wood")


func find_nearest_resource(from: Vector3, type: String) -> int:
	var best_dist: float = INF
	var best_id: int = -1
	for r in resources.values():
		if not r.available or r.type != type:
			continue
		var d: float = from.distance_squared_to(r.position)
		if d < best_dist:
			best_dist = d
			best_id = r.id
	return best_id


func find_nearest_agent(exclude_id: int, from: Vector3) -> int:
	var best_dist: float = INF
	var best_id: int = -1
	for a in agents.values():
		if not a.is_alive or a.id == exclude_id:
			continue
		var d: float = from.distance_squared_to(a.position)
		if d < best_dist:
			best_dist = d
			best_id = a.id
	return best_id


func find_nearest_attack_target(from_id: int, from_pos: Vector3, max_range: float = ATTACK_TARGET_DETECT_RANGE_NORMAL) -> int:
	var self_d: AgentData = agents.get(from_id)
	if self_d == null or not self_d.is_alive or self_d.faction_id < 0:
		return -1
	var best_dist: float = INF
	var best_id: int = -1
	for a in agents.values():
		if not a.is_alive or a.id == from_id:
			continue
		if a.faction_id < 0 or a.faction_id == self_d.faction_id:
			continue
		if not can_factions_fight_each_other(self_d.faction_id, a.faction_id):
			continue
		var eff_range: float = max_range
		if should_factions_seek_kill_each_other(self_d.faction_id, a.faction_id):
			eff_range = maxf(max_range, ATTACK_TARGET_DETECT_RANGE_BLOOD_FEUD)
		var max_sq: float = eff_range * eff_range
		var d: float = from_pos.distance_squared_to(a.position)
		if d <= max_sq and d < best_dist:
			best_dist = d
			best_id = a.id
	return best_id


func find_build_site_for_agent(agent_id: int) -> int:
	# Prefer a site this agent contributed to
	for s in build_sites.values():
		if not s.complete and agent_id in s.contributors:
			return s.id
	# Otherwise nearest incomplete
	if not agents.has(agent_id):
		return -1
	var agent: AgentData = agents[agent_id]
	var best_dist: float = INF
	var best_id: int = -1
	for s in build_sites.values():
		if s.complete:
			continue
		var d: float = agent.position.distance_squared_to(s.position)
		if d < best_dist:
			best_dist = d
			best_id = s.id
	# If none exist and agent has a friend (rate-limited), create one
	if best_id < 0 and should_start_build_site(agent):
		best_id = create_build_site(agent)
	return best_id


func should_start_build_site(agent: AgentData) -> bool:
	var t_sec: float = Time.get_ticks_msec() / 1000.0
	if agent.last_build_site_attempt > 0.0 and t_sec - agent.last_build_site_attempt < 10.0:
		return false
	for v in agent.relationships.values():
		if v > 20.0:
			agent.last_build_site_attempt = t_sec
			return true
	return false


func has_nearby_incomplete_build_site(from: Vector3, max_dist: float) -> bool:
	var max_sq: float = max_dist * max_dist
	for s in build_sites.values():
		if s.complete:
			continue
		if from.distance_squared_to(s.position) <= max_sq:
			return true
	return false


func create_build_site(agent: AgentData) -> int:
	var id: int = next_id
	next_id += 1
	var pos: Vector3 = agent.position + Vector3(
		randf_range(-3.0, 3.0), 0, randf_range(-3.0, 3.0)
	)
	var node: Node3D = build_site_scene.instantiate()
	add_child(node)
	node.global_position = pos
	node.name = "BuildSite_" + str(id)
	build_sites[id] = {
		"id": id, "position": pos, "node": node,
		"wood_needed": wood_per_shelter, "wood_contributed": 0,
		"complete": false, "contributors": [], "owner_faction_id": -1
	}
	if node.has_method("set_opacity"):
		node.set_opacity(0.25)
	agent.record_memory("Started building shelter")
	return id


func wood_needed_at_build_site(agent_id: int) -> bool:
	for s in build_sites.values():
		if not s.complete and agent_id in s.contributors and s.wood_contributed < s.wood_needed:
			return true
	return false


# ===== Interactions =====

func harvest_resource(resource_id: int) -> String:
	if not resources.has(resource_id):
		return "none"
	var r = resources[resource_id]
	if not r.available:
		return "none"
	r.available = false
	if r.node != null:
		r.node.visible = false
	respawn_resource_after_delay(r)
	return r.type


func respawn_resource_after_delay(r: Dictionary) -> void:
	await get_tree().create_timer(resource_respawn_time).timeout
	r.available = true
	if r.node != null:
		r.node.visible = true


func contribute_wood_to_build_site(site_id: int, agent_id: int) -> void:
	if not build_sites.has(site_id):
		return
	var s = build_sites[site_id]
	if s.complete:
		return
	s.wood_contributed += 1
	if not agent_id in s.contributors:
		s.contributors.append(agent_id)
	var contrib_agent: AgentData = agents.get(agent_id)
	if contrib_agent != null:
		log_debug_event("build", "%s contributed wood (%d/%d) site=%d" % [contrib_agent.agent_name, s.wood_contributed, s.wood_needed, site_id])
	var node_bs: Node = s.node
	if node_bs != null and node_bs.has_method("set_opacity"):
		var frac: float = clampf(float(s.wood_contributed) / float(s.wood_needed), 0.0, 1.0)
		node_bs.set_opacity(lerpf(0.25, 0.95, frac))
	if s.wood_contributed >= s.wood_needed:
		s.complete = true
		shelters_completed += 1
		var names := PackedStringArray()
		var owner_f: int = -1
		for c_id in s.contributors:
			if agents.has(c_id):
				var cd: AgentData = agents[c_id] as AgentData
				names.append(cd.agent_name)
				if owner_f < 0 and cd.faction_id >= 0:
					owner_f = cd.faction_id
		s["owner_faction_id"] = owner_f
		print("Shelter ", s.id, " completed by ", ", ".join(names))
		log_debug_event("build", "Shelter complete site=%d: %s" % [site_id, ", ".join(names)])
		for c_id in s.contributors:
			if agents.has(c_id):
				(agents[c_id] as AgentData).home_site_id = s.id
		if node_bs != null and node_bs.has_method("mark_complete"):
			node_bs.mark_complete()


func get_build_site_contributors(site_id: int) -> Array:
	if build_sites.has(site_id):
		return build_sites[site_id].contributors
	return []


func get_resource_position(id: int):
	if resources.has(id):
		return resources[id].position
	return null


func get_agent_position(id: int):
	if agents.has(id):
		var ad: AgentData = agents[id]
		if ad.is_alive:
			return ad.position
	return null


func get_build_site_position(id: int):
	if build_sites.has(id):
		return build_sites[id].position
	return null


func get_agent_data(id: int) -> AgentData:
	if agents.has(id):
		var ad: AgentData = agents[id]
		if ad.is_alive:
			return ad
	return null


func apply_melee_attack(attacker_id: int, victim_id: int) -> void:
	var att: AgentData = agents.get(attacker_id)
	var vic: AgentData = agents.get(victim_id)
	if att == null or vic == null or not att.is_alive or not vic.is_alive:
		return
	if (
		att.faction_id >= 0
		and vic.faction_id >= 0
		and att.faction_id != vic.faction_id
		and not can_factions_fight_each_other(att.faction_id, vic.faction_id)
	):
		return
	if _sim_time_total - att.last_melee_strike_sim_time < MELEE_STRIKE_INTERVAL:
		return
	att.last_melee_strike_sim_time = _sim_time_total
	const DMG: float = 28.0
	vic.health -= DMG
	if SimAuditLog.level >= SimAuditLog.Level.FULL:
		SimAuditLog.log_combat_melee(attacker_id, victim_id, DMG, vic.health)
	combat_attacks_total += 1
	_register_attack_witnesses(attacker_id, victim_id)
	_territory_violation_on_attack(att, vic)
	att.modify_affection(victim_id, -15.0)
	vic.modify_affection(attacker_id, -25.0)
	att.record_memory("Attacked " + vic.agent_name)
	vic.record_memory("Attack from " + att.agent_name)
	log_debug_event("combat", "%s melee %s (%.0f HP)" % [att.agent_name, vic.agent_name, vic.health])
	if vic.health <= 0.0:
		vic.health = 0.0
		start_agent_death(victim_id, false)


func _leader_fallen_memories(dead_leader_id: int, faction_id: int) -> void:
	var d: AgentData = agents.get(dead_leader_id)
	if d == null:
		return
	var pos: Vector3 = d.position
	var n: String = d.agent_name
	for a in agents.values():
		if not a.is_alive or a.id == dead_leader_id or a.faction_id != faction_id:
			continue
		if a.position.distance_to(pos) <= 30.0:
			a.record_memory("Leader " + n + " has fallen")


func start_agent_death(agent_id: int, natural_death: bool, natural_cause: String = "old_age") -> void:
	var d: AgentData = agents.get(agent_id)
	if d == null or not d.is_alive:
		return
	if natural_death:
		log_debug_event("death", "%s died (%s)" % [d.agent_name, natural_cause])
	else:
		log_debug_event("death", "%s died (combat)" % d.agent_name)
	if natural_death:
		_natural_death_neighbor_memories(d, natural_cause)
	var fid: int = d.faction_id
	if fid >= 0 and get_faction_leader_id(fid) == agent_id:
		_leader_fallen_memories(agent_id, fid)
	d.is_alive = false
	var body: AgentBody = bodies.get(agent_id)
	bodies.erase(agent_id)
	if natural_death:
		deaths_natural_total += 1
		natural_deaths_interval += 1
	else:
		deaths_combat_total += 1
	_schedule_agent_data_removal(agent_id, 10.0)
	if body != null:
		body.play_death_visual()


func _schedule_agent_data_removal(agent_id: int, delay_sec: float) -> void:
	var tw: SceneTreeTimer = get_tree().create_timer(delay_sec)
	tw.timeout.connect(
		func () -> void:
			if agents.has(agent_id):
				agents.erase(agent_id)
				_cleanup_stale_agent_refs(agent_id)
			_faction_colors.erase(agent_id)
	)


func _exit_tree() -> void:
	if _final_metrics_printed:
		return
	_final_metrics_printed = true
	_compute_territory_centroids()
	var alive_n: int = 0
	var max_aff: float = 0.0
	var distinct_factions: Dictionary = {}
	var rep_total: int = 0
	for a in agents.values():
		if a.is_alive:
			alive_n += 1
			if a.faction_id >= 0:
				distinct_factions[a.faction_id] = true
		for v in a.relationships.values():
			max_aff = maxf(max_aff, v)
		rep_total += a.reputation.size()
	var witness_n: int = _witness_memory_keys.size()
	var valid_ids: Dictionary = {}
	for aid in agents.keys():
		valid_ids[aid] = true
	var orphan_rel: int = 0
	var orphan_rep: int = 0
	for a in agents.values():
		for oid in a.relationships.keys():
			if not valid_ids.has(oid):
				orphan_rel += 1
		for oid in a.reputation.keys():
			if not valid_ids.has(oid):
				orphan_rep += 1
	print("[cleanup_verify] witness_keys=%d (cap=%d) orphan_relationship_refs=%d orphan_reputation_refs=%d" % [witness_n, WITNESS_MEMORY_KEYS_MAX, orphan_rel, orphan_rep])
	print("========== FINAL METRICS (sim_time=%.2fs frames=%d) ==========" % [_sim_time_total, Engine.get_process_frames()])
	print("alive_agents=%d data_entries=%d distinct_factions_active=%d" % [alive_n, agents.size(), distinct_factions.size()])
	print("total_births=%d deaths_combat=%d deaths_natural=%d" % [births_total, deaths_combat_total, deaths_natural_total])
	print("walls_built_total=%d walls_destroyed_total=%d walls_remaining=%d" % [walls_built_total, walls_destroyed_total, walls.size()])
	print("shelters_completed=%d territories_established=%d leader_changes_total=%d" % [shelters_completed, territories_peak, leader_changes_total])
	print("combat_melee_hits=%d max_affection=%.2f reputation_entries_total=%d" % [combat_attacks_total, max_aff, rep_total])
	print("========== END FINAL METRICS ==========")

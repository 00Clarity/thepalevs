class_name WorldManager
extends Node3D

const _BanditPersonality = preload("res://scripts/bandit.gd")

## Central authority for the world. Manages agents, resources, build sites.
## Implements the interface UtilityAI queries.

@export var agent_count: int = 16
@export var food_source_count: int = 20
@export var wood_source_count: int = 10
@export var spawn_radius: float = 45.0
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
@export var animal_deer_scene: PackedScene
@export var bandit_spawn_position: Vector3 = Vector3(28.0, 0.5, 28.0)
@export var bandit_count: int = 0

var agents: Dictionary = {}          # id -> AgentData
var bodies: Dictionary = {}        # id -> AgentBody node
var resources: Dictionary = {}       # id -> resource dict
var build_sites: Dictionary = {}    # id -> build_site dict
## wall_id -> { "id", "faction_id", "node": Node, "is_gate": bool }
var walls: Dictionary = {}
var next_id: int = 1
## Sprint 1: bandits use faction_id == BANDIT_FACTION_ID; excluded from union-find cliques.
var _bandit_agent_ids: Dictionary = {}
## animal_id -> { "id", "zone_idx", "health", "max_health", "food_yield", "node", "position" }
var _animals: Dictionary = {}
var next_animal_id: int = 500000
## faction_id (civilizational) -> { "tools": int, "weapons": int, "clothing": int }
## Per-agent craft progress when action == craft
var _craft_progress: Dictionary = {}
var _wild_zone_positions: Array[Vector3] = []
## Wall-clock throttle for should_start_workshop_for_crafter (per agent id).
var _workshop_start_cooldown_wall_sec: Dictionary = {}
## Sim-time throttle for [sprint1] workshop_prioritized log (per faction).
var _workshop_prioritized_log_sim_by_faction: Dictionary = {}
## First completed storehouse per civilizational faction (town center).
var _faction_town_center_site_id: Dictionary = {}
## Mean member position when faction first forms; used for merge resistance until town center exists.
var _faction_origin_position: Dictionary = {}
## { aggression, industriousness, sociability, caution } in [0,1]; born at formation, blended on merge.
var _faction_archetype: Dictionary = {}
## Sim time when faction identity was first recorded (birth or merge into this fid).
var _faction_formed_sim_time: Dictionary = {}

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
## Canonical pair key "lo:hi" -> true; hysteresis for mutual faction edges (see _recompute_factions).
var _faction_mutual_bonds: Dictionary = {}
var _faction_tick: float = 0.0
const FACTION_RECOMPUTE_INTERVAL: float = 3.0

var _reproduction_tick: float = 0.0
const REPRODUCTION_INTERVAL: float = 2.0

var _diag_tick: float = 0.0
const DIAG_INTERVAL: float = 5.0
var _sim_time_total: float = 0.0
const MUTUAL_FACTION_THRESHOLD: float = 30.0
## Hysteresis: mutual edges stay until both directions fall below this (prevents flicker near 30).
const MUTUAL_FACTION_BREAK_THRESHOLD: float = 20.0
## Distant settlements (both have completed town centers & centers > this apart) need stronger bonds to merge.
const MERGE_RESIST_TOWN_CENTER_DISTANCE: float = 40.0
## Cluster-of-origin anchors (until town center); rougher than TC distance.
const MERGE_RESIST_ORIGIN_DISTANCE: float = 35.0
const MERGE_RESIST_ARCHETYPE_DISTANCE: float = 1.2
const MERGE_RESIST_AFFECTION_THRESHOLD: float = 60.0

## Tuned for short runs (user spec)
const REPRO_MIN_AGE: float = 15.0
const REPRO_COOLDOWN: float = 30.0
const REPRO_MUTUAL_AFFECTION: float = 70.0
## Newborns get mutual affection with parents and factionmates so _recompute_factions keeps them in the clique (was loner with empty relationships).
const CHILD_FACTION_ALLEGIANCE_START: float = 50.0
const POPULATION_CAP: int = 40
## Hunger at or below this counts as starving; after STARVATION_TIME_LIMIT consecutive sim seconds, death.
const STARVATION_HUNGER_THRESHOLD: float = 15.0
const STARVATION_TIME_LIMIT: float = 42.0
const MELEE_STRIKE_INTERVAL: float = 0.5
## Utility AI action commitment (sim seconds) for hunt/build/craft/deposit/withdraw.
const ACTION_COMMITMENT_DURATION_SEC: float = 5.0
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

## Sprint 1 diagnostics (printed in SIM DIAGNOSTIC)
var sprint_animals_killed: int = 0
var sprint_tools_crafted: int = 0
var sprint_weapons_crafted: int = 0
var sprint_clothing_crafted: int = 0
var sprint_bandits_killed: int = 0
var sprint_civilians_killed_by_bandits: int = 0
var _sprint_profession_mid_printed: bool = false
var sprint_commitment_overrides: int = 0
var sprint_faction_born: int = 0
var sprint_merge_resisted_geographic: int = 0
var sprint_merge_resisted_cultural: int = 0
var sprint_merge_resisted_both: int = 0

## Sprint 1 faction goals: faction_id -> Array of goal Dictionary (see _faction_goals_tick).
var _faction_goals: Dictionary = {}
var _next_faction_goal_id: int = 1
## Cumulative lifecycle counters for verification logs / final metrics.
var sprint_goals_proposed: int = 0
var sprint_goals_assigned: int = 0
var sprint_goals_completed: int = 0
var sprint_goals_abandoned: int = 0
var sprint_goals_transferred: int = 0
var sprint_goals_proposed_by_kind: Dictionary = {}
var sprint_goals_transferred_by_kind: Dictionary = {}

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

## Design doc §2: hostile external groups (bandits = -2).
const BANDIT_FACTION_ID: int = -2
const HOSTILE_FACTION_MIN_ID: int = -99
const WORKSHOP_WOOD_REQUIRED: int = 12
const STOREHOUSE_WOOD_REQUIRED: int = 4
const FACTION_MIN_MEMBERS_FOR_STOREHOUSE: int = 3
const STOREHOUSE_DEPOSIT_RANGE: float = 15.0
const STOREHOUSE_WITHDRAW_RANGE: float = 12.0
const WALL_RING_WOOD_FROM_STORE: int = 6
const CRAFT_ACTION_DURATION: float = 5.0
const ANIMAL_DEER_HEALTH: float = 30.0
const ANIMAL_DEER_FLEE_RADIUS: float = 10.0
const ANIMAL_DEER_FOOD_YIELD: float = 40.0
const ANIMALS_PER_ZONE: int = 2
const WILD_ZONE_COUNT: int = 4

const GOAL_TTL_BUILD: float = 120.0
const GOAL_TTL_PRODUCE: float = 90.0
const GOAL_BONUS_GENERAL: float = 100.0
const GOAL_BONUS_PRODUCE_CRAFT: float = 150.0


func _ready() -> void:
	_nav_region = get_parent().get_node_or_null("NavigationRegion3D") as NavigationRegion3D
	if _nav_region != null:
		await _nav_region.bake_finished
		await get_tree().physics_frame
	else:
		await get_tree().physics_frame
	_init_wild_zones()
	spawn_resources()
	spawn_agents()
	_assign_all_spawn_professions()
	_print_profession_distribution("start")
	spawn_bandits()
	spawn_animals_initial()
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
		_faction_goals_tick_proposal_and_ttl()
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


## Half-width of the playable XZ square (matches civilian spawn clamp).
func get_play_area_xz_half_extent() -> float:
	return spawn_radius * 0.95


func clamp_position_xz_to_play_area(pos: Vector3) -> Vector3:
	var lim: float = get_play_area_xz_half_extent()
	return Vector3(clampf(pos.x, -lim, lim), pos.y, clampf(pos.z, -lim, lim))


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


func is_hostile_external_faction(fid: int) -> bool:
	return fid <= BANDIT_FACTION_ID and fid >= HOSTILE_FACTION_MIN_ID


func is_civilizational_faction(fid: int) -> bool:
	return fid > 0


func is_bandit_agent_id(agent_id: int) -> bool:
	return _bandit_agent_ids.has(agent_id)


func is_bandit_agent(agent: AgentData) -> bool:
	return agent != null and agent.faction_id == BANDIT_FACTION_ID


func can_factions_fight_each_other(faction_a: int, faction_b: int) -> bool:
	if faction_a == faction_b:
		return false
	if is_hostile_external_faction(faction_a) and is_civilizational_faction(faction_b):
		return true
	if is_hostile_external_faction(faction_b) and is_civilizational_faction(faction_a):
		return true
	if faction_a < 0 or faction_b < 0:
		return false
	return get_inter_faction_relationship_avg(faction_a, faction_b) <= INTER_FACTION_HOSTILE_MAX


func should_factions_seek_kill_each_other(faction_a: int, faction_b: int) -> bool:
	if faction_a == faction_b:
		return false
	if is_hostile_external_faction(faction_a) or is_hostile_external_faction(faction_b):
		return false
	if faction_a < 0 or faction_b < 0:
		return false
	return get_inter_faction_relationship_avg(faction_a, faction_b) <= INTER_FACTION_BLOOD_FEUD_MAX


func attack_pair_allowed(attacker: AgentData, victim: AgentData) -> bool:
	if attacker == null or victim == null or not attacker.is_alive or not victim.is_alive:
		return false
	if attacker.id == victim.id:
		return false
	if attacker.faction_id == victim.faction_id:
		return false
	var af: int = attacker.faction_id
	var vf: int = victim.faction_id
	if is_hostile_external_faction(af) and is_civilizational_faction(vf):
		return true
	if is_hostile_external_faction(vf) and is_civilizational_faction(af):
		return true
	if is_civilizational_faction(af) and is_civilizational_faction(vf):
		return can_factions_fight_each_other(af, vf)
	return false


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
	if self_d == null or not self_d.is_alive:
		return -1
	if self_d.faction_id == -1:
		return -1
	if self_d.faction_id < 0 and not is_hostile_external_faction(self_d.faction_id):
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
	var fids_to_compute: Dictionary = {}
	for fk in by_f.keys():
		fids_to_compute[int(fk)] = true
	for a2 in agents.values():
		if not a2.is_alive or a2.faction_id < 0:
			continue
		if _faction_town_center_site_id.has(a2.faction_id):
			fids_to_compute[a2.faction_id] = true
	for fid in fids_to_compute.keys():
		var fid_i: int = int(fid)
		var tc_id: int = int(_faction_town_center_site_id.get(fid_i, -1))
		if tc_id >= 0 and build_sites.has(tc_id):
			var tc_site: Dictionary = build_sites[tc_id]
			if bool(tc_site.get("complete", false)):
				var anchor: Vector3 = tc_site.position as Vector3
				var max_d: float = 0.0
				var n_mem: int = 0
				for am in agents.values():
					if not am.is_alive or am.faction_id != fid_i:
						continue
					n_mem += 1
					max_d = maxf(max_d, anchor.distance_to(am.position))
				if n_mem == 0:
					continue
				var radius_tc: float = maxf(max_d, 20.0)
				radius_tc = maxf(radius_tc, 12.0 + sqrt(float(n_mem)) * 5.0)
				_territory_centroids[fid_i] = {"centroid": anchor, "radius": radius_tc}
				continue
		if not by_f.has(fid_i):
			continue
		var pos_map: Dictionary = by_f[fid_i]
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
		_territory_centroids[fid_i] = {"centroid": centroid, "radius": radius}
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
		if not a.is_alive or is_bandit_agent(a):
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
			if is_hostile_external_faction(a.faction_id) or is_hostile_external_faction(b.faction_id):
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
		var tcent: Variant = _territory_centroids.get(fid, null)
		var cpos: Vector3 = Vector3.ZERO
		if tcent != null:
			cpos = (tcent as Dictionary)["centroid"] as Vector3
		if get_faction_store_total(fid, "wood") >= WALL_RING_WOOD_FROM_STORE:
			_consume_faction_store_resource(fid, "wood", WALL_RING_WOOD_FROM_STORE, cpos)
			log_debug_event("sprint1", "walls_from_store fid=%d wood=%d" % [fid, WALL_RING_WOOD_FROM_STORE])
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


func _seed_child_faction_allegiance(child: AgentData, p1: AgentData, p2: AgentData) -> void:
	var cid: int = child.id
	var fid: int = p1.faction_id
	if fid < 0:
		return
	child.relationships[p1.id] = CHILD_FACTION_ALLEGIANCE_START
	child.relationships[p2.id] = CHILD_FACTION_ALLEGIANCE_START
	p1.relationships[cid] = CHILD_FACTION_ALLEGIANCE_START
	p2.relationships[cid] = CHILD_FACTION_ALLEGIANCE_START
	for a in agents.values():
		var ad: AgentData = a as AgentData
		if ad.id == cid or not ad.is_alive or ad.faction_id != fid:
			continue
		if ad.id == p1.id or ad.id == p2.id:
			continue
		child.relationships[ad.id] = CHILD_FACTION_ALLEGIANCE_START
		ad.relationships[cid] = CHILD_FACTION_ALLEGIANCE_START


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
	assign_profession_for_child(data, p1, p2)
	agents[id] = data
	_seed_child_faction_allegiance(data, p1, p2)
	log_debug_event("profession", "child %s -> %s" % [child_name, data.profession])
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
		"attack_wall": 0, "hunt": 0, "deposit": 0, "withdraw": 0, "craft": 0, "_other": 0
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
		"[actions] wander=%d gather=%d eat=%d rest=%d socialize=%d build=%d attack=%d attack_wall=%d hunt=%d deposit=%d withdraw=%d craft=%d other=%d"
		% [
			action_counts["wander"], action_counts["gather"], action_counts["eat"],
			action_counts["rest"], action_counts["socialize"], action_counts["build"],
			action_counts["attack"], action_counts["attack_wall"], action_counts["hunt"],
			action_counts["deposit"], action_counts["withdraw"], action_counts["craft"],
			action_counts["_other"]
		]
	)
	var hunt_animal_ids: Dictionary = {}
	var committed_n: int = 0
	for a2 in agents.values():
		if not a2.is_alive:
			continue
		if a2.current_action == "hunt" and a2.current_target_id >= 0:
			hunt_animal_ids[a2.current_target_id] = true
		if a2.current_action_commitment_remaining > 0.0:
			committed_n += 1
	print(
		"[hunt_commitment] hunt_agents=%d distinct_hunt_animal_targets=%d agents_in_commitment=%d commitment_overrides_total=%d"
		% [action_counts["hunt"], hunt_animal_ids.size(), committed_n, sprint_commitment_overrides]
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
			"  site id=%d kind=%s wood=%d/%d complete=%s contributors=%s"
			% [
				site_id, str(s.get("site_kind", "shelter")), s.wood_contributed, s.wood_needed,
				str(s.complete), 				", ".join(contrib_names)
			]
		)
	var store_agg: Dictionary = {}
	for s2 in build_sites.values():
		if not s2.complete or str(s2.get("site_kind", "shelter")) != "storehouse":
			continue
		var of2: int = int(s2.get("owner_faction_id", -1))
		if of2 < 0:
			continue
		if not store_agg.has(of2):
			store_agg[of2] = {"food": 0, "wood": 0, "tools": 0, "weapons": 0, "clothing": 0}
		var inv2: Dictionary = s2.get("store_inv", {}) as Dictionary
		var bucket: Dictionary = store_agg[of2] as Dictionary
		for ik in ["food", "wood", "tools", "weapons", "clothing"]:
			bucket[ik] = int(bucket.get(ik, 0)) + int(inv2.get(ik, 0))
	for fk in store_agg.keys():
		var b: Dictionary = store_agg[fk] as Dictionary
		var tc: int = int(_faction_town_center_site_id.get(int(fk), -1))
		print(
			"[storehouse_agg] fid=%d town_center_site=%d food=%d wood=%d tools=%d weapons=%d clothing=%d"
			% [
				int(fk), tc, int(b.get("food", 0)), int(b.get("wood", 0)), int(b.get("tools", 0)),
				int(b.get("weapons", 0)), int(b.get("clothing", 0))
			]
		)
	if store_agg.is_empty():
		print("[storehouse_agg] none")
	var goal_status_hist: Dictionary = {}
	var goal_fid_parts: PackedStringArray = PackedStringArray()
	for gfid in _faction_goals.keys():
		var arrg: Array = _faction_goals_array(int(gfid))
		if arrg.is_empty():
			continue
		var active_n: int = 0
		for gg in arrg:
			var ggd: Dictionary = gg as Dictionary
			var stg: String = str(ggd.get("status", "?"))
			goal_status_hist[stg] = int(goal_status_hist.get(stg, 0)) + 1
			if stg == "active":
				active_n += 1
		if active_n > 0:
			var kinds: PackedStringArray = PackedStringArray()
			for gg2 in arrg:
				var g2: Dictionary = gg2 as Dictionary
				if str(g2.get("status", "")) == "active":
					kinds.append(str(g2.get("kind", "?")))
			goal_fid_parts.append("fid=%d[%s]" % [int(gfid), ",".join(kinds)])
	var ghist_str: String = ""
	var gsk: Array = goal_status_hist.keys()
	gsk.sort()
	for gk in gsk:
		ghist_str += "%s=%d " % [str(gk), int(goal_status_hist[gk])]
	print("[goals] %s| active_by_faction: %s" % [ghist_str.strip_edges(), ", ".join(goal_fid_parts) if goal_fid_parts.size() > 0 else "none"])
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
	if _sim_time_total >= 300.0 and not _sprint_profession_mid_printed:
		_sprint_profession_mid_printed = true
		_print_profession_distribution("after_300s")
	var hunt_per_min: float = float(sprint_animals_killed) / maxf(_sim_time_total / 60.0, 0.01)
	print(
		"[sprint1] animals_killed=%d hunt_per_min~%.2f tools=%d weapons=%d clothing=%d bandits_killed=%d civs_by_bandits=%d"
		% [
			sprint_animals_killed, hunt_per_min, sprint_tools_crafted, sprint_weapons_crafted,
			sprint_clothing_crafted, sprint_bandits_killed, sprint_civilians_killed_by_bandits
		]
	)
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


func _faction_pair_key(id_a: int, id_b: int) -> String:
	var lo: int = id_a if id_a < id_b else id_b
	var hi: int = id_b if id_a < id_b else id_a
	return "%d:%d" % [lo, hi]


func _faction_merge_pair_faction_key(fa: int, fb: int) -> String:
	var lo: int = fa if fa < fb else fb
	var hi: int = fb if fa < fb else fa
	return "%d:%d" % [lo, hi]


func _faction_geographic_anchor_position(faction_id: int) -> Variant:
	if faction_id < 0:
		return null
	var tca: int = int(_faction_town_center_site_id.get(faction_id, -1))
	if tca >= 0 and build_sites.has(tca):
		var sa: Dictionary = build_sites[tca]
		if bool(sa.get("complete", false)):
			return sa.get("position", Vector3.ZERO) as Vector3
	if _faction_origin_position.has(faction_id):
		return _faction_origin_position[faction_id] as Vector3
	return null


func _faction_archetype_distance(fa: int, fb: int) -> float:
	if fa < 0 or fb < 0 or fa == fb:
		return 0.0
	if not _faction_archetype.has(fa) or not _faction_archetype.has(fb):
		return 0.0
	var a: Dictionary = _faction_archetype[fa] as Dictionary
	var b: Dictionary = _faction_archetype[fb] as Dictionary
	var keys: PackedStringArray = PackedStringArray(["aggression", "industriousness", "sociability", "caution"])
	var sumd: float = 0.0
	for k in keys:
		sumd += absf(float(a.get(k, 0.5)) - float(b.get(k, 0.5)))
	return sumd


## TC distance >40 (both completed) or hybrid anchor distance >35 (otherwise); cultural if archetype L1 > 1.2.
func _merge_resistance_details(da: AgentData, db: AgentData) -> Dictionary:
	var fa: int = da.faction_id
	var fb: int = db.faction_id
	if fa < 0 or fb < 0 or fa == fb:
		return {"high": false, "reason": ""}
	var geo: bool = false
	var cultural: bool = false
	var tca: int = int(_faction_town_center_site_id.get(fa, -1))
	var tcb: int = int(_faction_town_center_site_id.get(fb, -1))
	var both_tc: bool = false
	if tca >= 0 and tcb >= 0 and build_sites.has(tca) and build_sites.has(tcb):
		var sa: Dictionary = build_sites[tca]
		var sb: Dictionary = build_sites[tcb]
		if bool(sa.get("complete", false)) and bool(sb.get("complete", false)):
			both_tc = true
			var pa_tc: Vector3 = sa.get("position", Vector3.ZERO) as Vector3
			var pb_tc: Vector3 = sb.get("position", Vector3.ZERO) as Vector3
			if pa_tc.distance_to(pb_tc) > MERGE_RESIST_TOWN_CENTER_DISTANCE:
				geo = true
	if not both_tc:
		var pa: Variant = _faction_geographic_anchor_position(fa)
		var pb: Variant = _faction_geographic_anchor_position(fb)
		if pa != null and pb != null:
			if (pa as Vector3).distance_to(pb as Vector3) > MERGE_RESIST_ORIGIN_DISTANCE:
				geo = true
	var adist: float = _faction_archetype_distance(fa, fb)
	if adist > MERGE_RESIST_ARCHETYPE_DISTANCE:
		cultural = true
	if not geo and not cultural:
		return {"high": false, "reason": ""}
	var rsn: String = "both" if (geo and cultural) else ("geographic" if geo else "cultural")
	return {"high": true, "reason": rsn}


func _resolve_new_faction_from_site_contributors(site_id: int) -> int:
	if site_id < 0 or not build_sites.has(site_id):
		return -1
	var scontrib: Variant = build_sites[site_id].get("contributors", [])
	if scontrib is Array:
		for c_id in scontrib as Array:
			if agents.has(c_id):
				var cd: AgentData = agents[c_id] as AgentData
				if cd.is_alive and cd.faction_id >= 0:
					return cd.faction_id
	return -1


## After union-find, faction_id is min(member); town-center keys may still use pre-merge fids — re-key from site contributors.
func _migrate_town_center_faction_keys_after_recompute() -> void:
	var stale_fids: Array = []
	for fk in _faction_town_center_site_id.keys():
		var fki: int = int(fk)
		var alive_here: bool = false
		for ag in agents.values():
			if ag.is_alive and ag.faction_id == fki:
				alive_here = true
				break
		if not alive_here:
			stale_fids.append(fki)
	for old_f in stale_fids:
		var site_id: int = int(_faction_town_center_site_id.get(old_f, -1))
		_faction_town_center_site_id.erase(old_f)
		if site_id < 0 or not build_sites.has(site_id):
			continue
		var new_f: int = _resolve_new_faction_from_site_contributors(site_id)
		if new_f < 0:
			continue
		if not _faction_town_center_site_id.has(new_f):
			_faction_town_center_site_id[new_f] = site_id
		else:
			var ex: int = int(_faction_town_center_site_id[new_f])
			if site_id < ex:
				_faction_town_center_site_id[new_f] = site_id
		_transfer_faction_identity_if_missing(old_f, new_f)


func _transfer_faction_identity_if_missing(old_f: int, new_f: int) -> void:
	if old_f < 0 or new_f < 0 or old_f == new_f:
		return
	if _faction_origin_position.has(old_f) and not _faction_origin_position.has(new_f):
		_faction_origin_position[new_f] = _faction_origin_position[old_f]
	if _faction_archetype.has(old_f) and not _faction_archetype.has(new_f):
		_faction_archetype[new_f] = _faction_archetype[old_f]
	if _faction_formed_sim_time.has(old_f):
		var t_old: float = float(_faction_formed_sim_time[old_f])
		if not _faction_formed_sim_time.has(new_f):
			_faction_formed_sim_time[new_f] = t_old
		else:
			_faction_formed_sim_time[new_f] = minf(float(_faction_formed_sim_time[new_f]), t_old)
	_faction_origin_position.erase(old_f)
	_faction_archetype.erase(old_f)
	_faction_formed_sim_time.erase(old_f)


func _prune_faction_identity_stale_keys() -> void:
	var alive_f: Dictionary = {}
	for ag in agents.values():
		var ad: AgentData = ag as AgentData
		if ad.is_alive and ad.faction_id >= 0 and not _bandit_agent_ids.has(ad.id):
			alive_f[ad.faction_id] = true
	for fk in _faction_origin_position.keys().duplicate():
		if not alive_f.has(int(fk)):
			_faction_origin_position.erase(fk)
	for fk2 in _faction_archetype.keys().duplicate():
		if not alive_f.has(int(fk2)):
			_faction_archetype.erase(fk2)
	for fk3 in _faction_formed_sim_time.keys().duplicate():
		if not alive_f.has(int(fk3)):
			_faction_formed_sim_time.erase(fk3)


func _recompute_factions() -> void:
	var merge_resist_logged: Dictionary = {}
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
		if not ad.is_alive:
			continue
		if _bandit_agent_ids.has(id):
			continue
		ids.append(id)
	if ids.is_empty():
		_faction_mutual_bonds.clear()
		_faction_color_by_member_signature.clear()
		return
	var id_set: Dictionary = {}
	for id in ids:
		id_set[id] = true
	for pk in _faction_mutual_bonds.keys().duplicate():
		var parts: PackedStringArray = String(pk).split(":")
		if parts.size() != 2:
			_faction_mutual_bonds.erase(pk)
			continue
		var id_lo: int = int(parts[0])
		var id_hi: int = int(parts[1])
		if not id_set.has(id_lo) or not id_set.has(id_hi):
			_faction_mutual_bonds.erase(pk)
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
			var ab: float = da.get_affection(id_b)
			var ba: float = db.get_affection(id_a)
			var pkey: String = _faction_pair_key(id_a, id_b)
			var was_bonded: bool = _faction_mutual_bonds.has(pkey)
			var add_edge: bool = false
			if was_bonded:
				if ab < MUTUAL_FACTION_BREAK_THRESHOLD and ba < MUTUAL_FACTION_BREAK_THRESHOLD:
					_faction_mutual_bonds.erase(pkey)
				else:
					add_edge = true
			else:
				var form_thresh: float = MUTUAL_FACTION_THRESHOLD
				var mr: Dictionary = _merge_resistance_details(da, db)
				if bool(mr.get("high", false)):
					form_thresh = MERGE_RESIST_AFFECTION_THRESHOLD
					if ab > MUTUAL_FACTION_THRESHOLD and ba > MUTUAL_FACTION_THRESHOLD:
						if ab <= form_thresh or ba <= form_thresh:
							var fkey: String = _faction_merge_pair_faction_key(da.faction_id, db.faction_id)
							if not merge_resist_logged.has(fkey):
								merge_resist_logged[fkey] = true
								var rsn: String = str(mr.get("reason", "unknown"))
								match rsn:
									"both":
										sprint_merge_resisted_both += 1
									"geographic":
										sprint_merge_resisted_geographic += 1
									"cultural":
										sprint_merge_resisted_cultural += 1
									_:
										pass
								var mr_msg: String = (
									"merge_resisted pair=%s reason=%s need_affection>%.0f ab=%.1f ba=%.1f"
									% [fkey, rsn, form_thresh, ab, ba]
								)
								print("[sprint1] %s" % mr_msg)
								log_debug_event("sprint1", mr_msg)
				if ab > form_thresh and ba > form_thresh:
					_faction_mutual_bonds[pkey] = true
					add_edge = true
			if add_edge:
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
		var src_counts: Dictionary = {}
		for mid2 in member_ids:
			var pfp: int = int(prev_faction.get(mid2, -1))
			if pfp >= 0:
				src_counts[pfp] = int(src_counts.get(pfp, 0)) + 1
		var is_merge_cluster: bool = false
		if not src_counts.is_empty():
			if src_counts.size() > 1:
				is_merge_cluster = true
			else:
				var only_k: int = -1
				for sk in src_counts:
					only_k = int(sk)
					break
				is_merge_cluster = only_k != fid
		var is_birth_cluster: bool = src_counts.is_empty()
		if is_birth_cluster:
			sprint_faction_born += 1
			var sum_p: Vector3 = Vector3.ZERO
			for mid_b in member_ids:
				sum_p += (agents[mid_b] as AgentData).position
			var nb: float = float(member_ids.size())
			_faction_origin_position[fid] = sum_p / nb
			var ta: float = 0.0
			var ti: float = 0.0
			var ts: float = 0.0
			var tcv: float = 0.0
			for mid_b2 in member_ids:
				var gb: AgentData = agents[mid_b2] as AgentData
				ta += gb.aggression
				ti += gb.industriousness
				ts += gb.sociability
				tcv += gb.caution
			_faction_archetype[fid] = {
				"aggression": ta / nb,
				"industriousness": ti / nb,
				"sociability": ts / nb,
				"caution": tcv / nb,
			}
			_faction_formed_sim_time[fid] = _sim_time_total
			var ar_b: Dictionary = _faction_archetype[fid] as Dictionary
			var born_msg: String = (
				"faction_born fid=%d archetype=[%.3f,%.3f,%.3f,%.3f] members=%d"
				% [fid, float(ar_b["aggression"]), float(ar_b["industriousness"]), float(ar_b["sociability"]), float(ar_b["caution"]), member_ids.size()]
			)
			print("[sprint1] %s" % born_msg)
			log_debug_event("sprint1", born_msg)
		elif is_merge_cluster:
			var tw: float = 0.0
			var wa: float = 0.0
			var wi: float = 0.0
			var ws: float = 0.0
			var wc_m: float = 0.0
			for src_fid in src_counts.keys():
				var cnt: float = float(src_counts[src_fid])
				tw += cnt
				if _faction_archetype.has(src_fid):
					var od: Dictionary = _faction_archetype[src_fid] as Dictionary
					wa += float(od.get("aggression", 0.5)) * cnt
					wi += float(od.get("industriousness", 0.5)) * cnt
					ws += float(od.get("sociability", 0.5)) * cnt
					wc_m += float(od.get("caution", 0.5)) * cnt
				else:
					var sa_loc: float = 0.0
					var si_loc: float = 0.0
					var ss_loc: float = 0.0
					var sc_loc: float = 0.0
					var nloc: int = 0
					for mid_m in member_ids:
						if int(prev_faction.get(mid_m, -1)) != int(src_fid):
							continue
						var gm: AgentData = agents[mid_m] as AgentData
						sa_loc += gm.aggression
						si_loc += gm.industriousness
						ss_loc += gm.sociability
						sc_loc += gm.caution
						nloc += 1
					var denom: float = maxf(1.0, float(nloc))
					wa += (sa_loc / denom) * cnt
					wi += (si_loc / denom) * cnt
					ws += (ss_loc / denom) * cnt
					wc_m += (sc_loc / denom) * cnt
			if tw > 0.0:
				_faction_archetype[fid] = {
					"aggression": wa / tw,
					"industriousness": wi / tw,
					"sociability": ws / tw,
					"caution": wc_m / tw,
				}
			var wo: Vector3 = Vector3.ZERO
			var wsum: float = 0.0
			for src_fid2 in src_counts.keys():
				var cnt2: float = float(src_counts[src_fid2])
				var op: Vector3
				if _faction_origin_position.has(src_fid2):
					op = _faction_origin_position[src_fid2] as Vector3
				else:
					var sm: Vector3 = Vector3.ZERO
					var nc2: int = 0
					for mid_o in member_ids:
						if int(prev_faction.get(mid_o, -1)) != int(src_fid2):
							continue
						sm += (agents[mid_o] as AgentData).position
						nc2 += 1
					op = sm / maxf(1.0, float(nc2))
				wo += op * cnt2
				wsum += cnt2
			if wsum > 0.0:
				_faction_origin_position[fid] = wo / wsum
			var formed_min: float = _sim_time_total
			for src_fid3 in src_counts.keys():
				if _faction_formed_sim_time.has(src_fid3):
					formed_min = minf(formed_min, float(_faction_formed_sim_time[src_fid3]))
			_faction_formed_sim_time[fid] = formed_min
			for src_fid4 in src_counts.keys():
				var sfi: int = int(src_fid4)
				if sfi == fid:
					continue
				_faction_origin_position.erase(sfi)
				_faction_archetype.erase(sfi)
				_faction_formed_sim_time.erase(sfi)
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
	for bid in _bandit_agent_ids.keys():
		if not agents.has(bid):
			continue
		var bd: AgentData = agents[bid]
		if bd.is_alive:
			bd.faction_id = BANDIT_FACTION_ID
			_faction_colors[bid] = Color(0.38, 0.18, 0.14)
	_migrate_town_center_faction_keys_after_recompute()
	_prune_faction_identity_stale_keys()
	_faction_goals_validate_churn_after_recompute()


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
	var cluster_spread: float = spawn_radius * 0.2
	var cluster_centers: Array[Vector3] = [
		Vector3(spawn_radius * 0.48, 0.5, spawn_radius * 0.38),
		Vector3(-spawn_radius * 0.46, 0.5, spawn_radius * 0.36),
		Vector3(0.0, 0.5, -spawn_radius * 0.52),
	]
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
		var ci: int = i % 3
		var center: Vector3 = cluster_centers[ci]
		data.position = center + Vector3(
			randf_range(-cluster_spread, cluster_spread),
			0.0,
			randf_range(-cluster_spread, cluster_spread)
		)
		data.position.y = 0.5
		var lim: float = spawn_radius * 0.95
		data.position.x = clampf(data.position.x, -lim, lim)
		data.position.z = clampf(data.position.z, -lim, lim)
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


func _init_wild_zones() -> void:
	_wild_zone_positions.clear()
	var r: float = spawn_radius * 0.82
	_wild_zone_positions.append(Vector3(r, 0.5, r))
	_wild_zone_positions.append(Vector3(-r, 0.5, r * 0.7))
	_wild_zone_positions.append(Vector3(r * 0.65, 0.5, -r))
	_wild_zone_positions.append(Vector3(-r * 0.55, 0.5, -r * 0.75))


func _profession_scores_from_personality(data: AgentData) -> Dictionary:
	## Tuned so hunter wins high-aggression / low-caution niches (vs warrior = high aggression + caution)
	## and crafter competes with woodcutter via sociability + industriousness blend.
	var ind: float = data.industriousness
	var soc: float = data.sociability
	var agg: float = data.aggression
	var cau: float = data.caution
	return {
		"forager": cau * 1.1 + (1.0 - agg) * 0.24,
		"woodcutter": ind * 1.22,
		"builder": ind * 0.66 + cau * 0.54,
		"hunter": agg * 1.05 + (1.0 - cau) * 0.58,
		"crafter": ind * 1.0 + soc * 0.54,
		"warrior": agg * 1.18 + cau * 0.2,
		"leader": soc * 1.12,
	}


func _pick_best_profession_from_scores(scores: Dictionary) -> String:
	var best: String = "forager"
	var best_v: float = -1.0
	for k in scores.keys():
		var v: float = float(scores[k])
		if v > best_v:
			best_v = v
			best = str(k)
	return best


func assign_profession_for_new_agent(data: AgentData) -> void:
	var scores: Dictionary = _profession_scores_from_personality(data)
	data.profession = _pick_best_profession_from_scores(scores)


func assign_profession_for_child(data: AgentData, p1: AgentData, p2: AgentData) -> void:
	var scores: Dictionary = _profession_scores_from_personality(data)
	for k in scores.keys():
		var bonus: float = 0.0
		if str(k) == p1.profession:
			bonus += 0.24
		if str(k) == p2.profession:
			bonus += 0.24
		scores[k] = float(scores[k]) + bonus
	data.profession = _pick_best_profession_from_scores(scores)


func _assign_all_spawn_professions() -> void:
	for a in agents.values():
		assign_profession_for_new_agent(a)
		log_debug_event("profession", "%s -> %s" % [a.agent_name, a.profession])


func _print_profession_distribution(label: String) -> void:
	var hist: Dictionary = {}
	for a in agents.values():
		if not a.is_alive:
			continue
		if is_bandit_agent(a):
			continue
		var pk: String = a.profession
		hist[pk] = int(hist.get(pk, 0)) + 1
	var keys: Array = hist.keys()
	keys.sort()
	var parts: PackedStringArray = PackedStringArray()
	for k in keys:
		parts.append("%s=%d" % [str(k), int(hist[k])])
	print("[sprint1/profession_%s] %s" % [label, ", ".join(parts)])


func spawn_bandits() -> void:
	if bandit_count <= 0:
		return
	for i in range(bandit_count):
		var id: int = next_id
		next_id += 1
		var bn: String = "Bandit%d" % i
		var data: AgentData = AgentData.new()
		data.id = id
		data.agent_name = bn
		_BanditPersonality.apply_personality_template(data)
		data.profession = "warrior"
		data.max_age = randf_range(200.0, 280.0)
		data.max_health = 100.0
		data.health = data.max_health
		data.position = bandit_spawn_position + Vector3(randf_range(-2.5, 2.5), 0.0, randf_range(-2.5, 2.5))
		data.position.y = 0.5
		data.position = clamp_position_xz_to_play_area(data.position)
		data.faction_id = BANDIT_FACTION_ID
		_used_agent_names[bn] = true
		agents[id] = data
		_bandit_agent_ids[id] = true
		var body: AgentBody = agent_scene.instantiate() as AgentBody
		add_child(body)
		body.initialize(data, self)
		body.name = "Bandit_" + bn
		bodies[id] = body
	log_debug_event("bandit", "spawned %d bandits at %s" % [bandit_count, str(bandit_spawn_position)])


func spawn_animals_initial() -> void:
	if animal_deer_scene == null:
		return
	for zi in range(mini(WILD_ZONE_COUNT, _wild_zone_positions.size())):
		for _j in range(ANIMALS_PER_ZONE):
			_spawn_deer_at_zone(zi)


func _spawn_deer_at_zone(zone_idx: int) -> void:
	if animal_deer_scene == null or zone_idx < 0 or zone_idx >= _wild_zone_positions.size():
		return
	var aid: int = next_animal_id
	next_animal_id += 1
	var base: Vector3 = _wild_zone_positions[zone_idx]
	var pos: Vector3 = base + Vector3(randf_range(-5.0, 5.0), 0.5, randf_range(-5.0, 5.0))
	pos = clamp_position_xz_to_play_area(pos)
	var node: Node = animal_deer_scene.instantiate()
	add_child(node)
	if node is Node3D:
		(node as Node3D).global_position = pos
	if node.has_method("setup_wm"):
		node.call("setup_wm", self, aid)
	_animals[aid] = {
		"id": aid,
		"zone_idx": zone_idx,
		"health": ANIMAL_DEER_HEALTH,
		"max_health": ANIMAL_DEER_HEALTH,
		"food_yield": ANIMAL_DEER_FOOD_YIELD,
		"node": node,
		"position": pos,
		"reserved_by_agent_id": -1,
	}


func get_min_alive_agent_dist_sq_to(pos: Vector3) -> float:
	var best: float = INF
	for a in agents.values():
		if not a.is_alive:
			continue
		var d: float = pos.distance_squared_to(a.position)
		if d < best:
			best = d
	return best


func get_nearest_alive_agent_position_to(pos: Vector3) -> Vector3:
	var best_d: float = INF
	var best_p: Vector3 = pos
	for a in agents.values():
		if not a.is_alive:
			continue
		var d: float = pos.distance_squared_to(a.position)
		if d < best_d:
			best_d = d
			best_p = a.position
	return best_p


func is_animal_alive(animal_id: int) -> bool:
	if not _animals.has(animal_id):
		return false
	return float(_animals[animal_id].health) > 0.0


func update_animal_position(animal_id: int, pos: Vector3) -> void:
	if _animals.has(animal_id):
		_animals[animal_id].position = pos


func damage_animal(animal_id: int, amount: float, attacker_agent_id: int) -> void:
	if not _animals.has(animal_id):
		return
	var e: Dictionary = _animals[animal_id]
	e.health = float(e.health) - amount
	log_debug_event("hunt", "animal %d hit by %d dmg=%.1f hp=%.1f" % [animal_id, attacker_agent_id, amount, e.health])
	if float(e.health) <= 0.0:
		_finish_animal_kill(animal_id, attacker_agent_id)


func _finish_animal_kill(animal_id: int, killer_id: int) -> void:
	if not _animals.has(animal_id):
		return
	var e: Dictionary = _animals[animal_id]
	var zi: int = int(e.zone_idx)
	var node: Node = e.node as Node
	_animals.erase(animal_id)
	sprint_animals_killed += 1
	if agents.has(killer_id):
		var k: AgentData = agents[killer_id]
		if k.is_alive and k.carrying == "none":
			k.carrying = "food_rich"
	log_debug_event("hunt", "animal %d killed by agent %d -> food_rich" % [animal_id, killer_id])
	if node != null and is_instance_valid(node):
		node.queue_free()
	var tw: SceneTreeTimer = get_tree().create_timer(42.0)
	tw.timeout.connect(func () -> void: _spawn_deer_at_zone(zi))


func _animal_hunt_reservation_available(e: Dictionary, hunter_agent_id: int) -> bool:
	var rid: int = int(e.get("reserved_by_agent_id", -1))
	if rid < 0:
		return true
	if rid == hunter_agent_id:
		return true
	var holder: AgentData = agents.get(rid) as AgentData
	if holder == null or not holder.is_alive:
		return true
	return false


func find_nearest_huntable_animal(from_pos: Vector3, max_range: float, hunter_agent_id: int = -1) -> int:
	var best_d: float = INF
	var best_id: int = -1
	var max_sq: float = max_range * max_range
	for aid in _animals.keys():
		var e: Dictionary = _animals[aid]
		if float(e.health) <= 0.0:
			continue
		if hunter_agent_id >= 0 and not _animal_hunt_reservation_available(e, hunter_agent_id):
			continue
		var p: Vector3 = e.position as Vector3
		var d: float = from_pos.distance_squared_to(p)
		if d <= max_sq and d < best_d:
			best_d = d
			best_id = int(aid)
	return best_id


func clear_hunt_reservation_for_agent(agent_id: int) -> void:
	for aid in _animals.keys():
		var e: Dictionary = _animals[aid]
		if int(e.get("reserved_by_agent_id", -1)) == agent_id:
			e["reserved_by_agent_id"] = -1


func reserve_hunt_target(animal_id: int, agent_id: int) -> void:
	clear_hunt_reservation_for_agent(agent_id)
	if not _animals.has(animal_id):
		return
	var e: Dictionary = _animals[animal_id]
	e["reserved_by_agent_id"] = agent_id


func log_commitment_override(agent_name: String, agent_id: int, reason: String) -> void:
	sprint_commitment_overrides += 1
	var msg: String = "commitment_override agent=%s id=%d reason=%s" % [agent_name, agent_id, reason]
	log_debug_event("sprint1", msg)


func is_agent_commitment_target_valid(agent: AgentData) -> bool:
	if agent == null:
		return false
	var act: String = agent.current_action
	var tid: int = agent.current_target_id
	match act:
		"hunt":
			return is_animal_alive(tid)
		"build":
			if not build_sites.has(tid):
				return false
			var sb = build_sites[tid]
			return not sb.complete
		"craft":
			if not build_sites.has(tid):
				return false
			var sc = build_sites[tid]
			return str(sc.site_kind) == "workshop" and sc.complete
		"deposit":
			return build_sites.has(tid)
		"withdraw":
			if not build_sites.has(tid):
				return false
			var sw = build_sites[tid]
			return str(sw.site_kind) == "storehouse" and sw.complete
		_:
			return true


func get_animal_position(animal_id: int) -> Variant:
	if not _animals.has(animal_id):
		return null
	return _animals[animal_id].position


func get_faction_mean_hunger(fid: int) -> float:
	if fid < 0:
		return 55.0
	var sum: float = 0.0
	var n: int = 0
	for a in agents.values():
		if a.is_alive and a.faction_id == fid:
			sum += a.hunger
			n += 1
	if n == 0:
		return 55.0
	return sum / float(n)


func get_faction_weapon_stock(fid: int) -> int:
	if fid < 0:
		return 0
	return get_faction_store_total(fid, "weapons")


func get_gather_speed_multiplier(agent: AgentData) -> float:
	if agent.faction_id < 0:
		return 1.0
	if get_faction_store_total(agent.faction_id, "tools") > 0:
		return 1.3
	return 1.0


func get_need_decay_multiplier_for_agent(agent: AgentData) -> float:
	if agent.faction_id < 0:
		return 1.0
	if get_faction_store_total(agent.faction_id, "clothing") > 0:
		return 0.8
	return 1.0


func _build_site_matches_faction(s: Dictionary, fid: int) -> bool:
	if fid < 0:
		return false
	if int(s.get("owner_faction_id", -1)) == fid:
		return true
	if int(s.get("starter_faction_id", -1)) == fid:
		return true
	for c_id in s.contributors:
		if agents.has(c_id) and (agents[c_id] as AgentData).faction_id == fid:
			return true
	return false


func _empty_store_inv() -> Dictionary:
	return {"food": 0, "wood": 0, "tools": 0, "weapons": 0, "clothing": 0}


func _empty_store_reserved() -> Dictionary:
	return {"food": 0, "wood": 0, "tools": 0, "weapons": 0, "clothing": 0}


func _ensure_site_store_reserved(s: Dictionary) -> void:
	if not s.has("store_reserved") or not (s.get("store_reserved") is Dictionary):
		s["store_reserved"] = _empty_store_reserved()


func _storehouse_unreserved_amount(s: Dictionary, key: String) -> int:
	if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
		return 0
	var inv: Dictionary = s.get("store_inv", {}) as Dictionary
	var have: int = int(inv.get(key, 0))
	_ensure_site_store_reserved(s)
	var res: Dictionary = s.get("store_reserved", {}) as Dictionary
	var rsv: int = int(res.get(key, 0))
	return maxi(0, have - rsv)


func get_faction_store_unreserved_total(fid: int, key: String) -> int:
	if fid < 0:
		return 0
	var sum: int = 0
	for s in build_sites.values():
		if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
			continue
		if not _build_site_matches_faction(s, fid):
			continue
		sum += _storehouse_unreserved_amount(s, key)
	return sum


func count_living_faction_members(fid: int) -> int:
	var n: int = 0
	for a in agents.values():
		if a.is_alive and a.faction_id == fid:
			n += 1
	return n


func faction_has_completed_storehouse(fid: int) -> bool:
	if fid < 0:
		return false
	for s in build_sites.values():
		if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
			continue
		if _build_site_matches_faction(s, fid):
			return true
	return false


func faction_has_incomplete_storehouse(fid: int) -> bool:
	if fid < 0:
		return false
	for s in build_sites.values():
		if s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
			continue
		if _build_site_matches_faction(s, fid):
			return true
	return false


func should_start_storehouse(agent: AgentData) -> bool:
	if is_bandit_agent(agent) or agent.faction_id < 0:
		return false
	if count_living_faction_members(agent.faction_id) < FACTION_MIN_MEMBERS_FOR_STOREHOUSE:
		return false
	if faction_has_completed_storehouse(agent.faction_id) or faction_has_incomplete_storehouse(agent.faction_id):
		return false
	return true


func get_faction_store_total(fid: int, key: String) -> int:
	if fid < 0:
		return 0
	var sum: int = 0
	for s in build_sites.values():
		if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
			continue
		if not _build_site_matches_faction(s, fid):
			continue
		var inv: Dictionary = s.get("store_inv", {}) as Dictionary
		sum += int(inv.get(key, 0))
	return sum


func _add_faction_store_resource(fid: int, key: String, amount: int) -> void:
	if fid < 0 or amount <= 0:
		return
	var tc_id: int = int(_faction_town_center_site_id.get(fid, -1))
	var target: Dictionary = {}
	if tc_id >= 0 and build_sites.has(tc_id):
		target = build_sites[tc_id]
	else:
		for s in build_sites.values():
			if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
				continue
			if not _build_site_matches_faction(s, fid):
				continue
			target = s
			break
	if target.is_empty():
		return
	var inv: Dictionary = (target.get("store_inv", _empty_store_inv()) as Dictionary).duplicate()
	inv[key] = int(inv.get(key, 0)) + amount
	target["store_inv"] = inv


func _consume_faction_store_resource(fid: int, key: String, amount: int, near_pos: Vector3) -> bool:
	if fid < 0 or amount <= 0:
		return false
	if get_faction_store_total(fid, key) < amount:
		return false
	var remaining: int = amount
	var entries: Array = []
	for s in build_sites.values():
		if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
			continue
		if not _build_site_matches_faction(s, fid):
			continue
		var inv: Dictionary = s.get("store_inv", {}) as Dictionary
		var have: int = int(inv.get(key, 0))
		if have <= 0:
			continue
		entries.append({"s": s, "d": near_pos.distance_squared_to(s.position as Vector3)})
		entries.sort_custom(
			func(a, b) -> bool: return float((a as Dictionary).d) < float((b as Dictionary).d)
		)
	for e in entries:
		var s: Dictionary = e.s as Dictionary
		var inv: Dictionary = (s.get("store_inv", _empty_store_inv()) as Dictionary).duplicate()
		var have: int = int(inv.get(key, 0))
		var take: int = mini(have, remaining)
		inv[key] = have - take
		s["store_inv"] = inv
		remaining -= take
		if remaining <= 0:
			return true
	return false


func find_nearest_completed_storehouse_for_deposit(agent: AgentData, from_pos: Vector3, max_dist: float) -> int:
	if agent.faction_id < 0:
		return -1
	var best_d: float = INF
	var best_id: int = -1
	var max_sq: float = max_dist * max_dist
	for s in build_sites.values():
		if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
			continue
		if not _build_site_matches_faction(s, agent.faction_id):
			continue
		var d: float = from_pos.distance_squared_to(s.position)
		if d <= max_sq and d < best_d:
			best_d = d
			best_id = int(s.id)
	return best_id


func find_nearest_storehouse_with_stock(agent: AgentData, from_pos: Vector3, key: String, max_dist: float) -> int:
	if agent.faction_id < 0:
		return -1
	var best_d: float = INF
	var best_id: int = -1
	var max_sq: float = max_dist * max_dist
	for s in build_sites.values():
		if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
			continue
		if not _build_site_matches_faction(s, agent.faction_id):
			continue
		if _storehouse_unreserved_amount(s, key) <= 0:
			continue
		var d: float = from_pos.distance_squared_to(s.position)
		if d <= max_sq and d < best_d:
			best_d = d
			best_id = int(s.id)
	return best_id


func is_completed_storehouse_site(site_id: int) -> bool:
	if not build_sites.has(site_id):
		return false
	var s: Dictionary = build_sites[site_id]
	return s.complete and str(s.get("site_kind", "shelter")) == "storehouse"


func try_deposit_to_storehouse(agent_id: int, site_id: int) -> bool:
	var ag: AgentData = agents.get(agent_id)
	if ag == null or not ag.is_alive or is_bandit_agent(ag) or ag.faction_id < 0:
		return false
	if not is_completed_storehouse_site(site_id):
		return false
	var s: Dictionary = build_sites[site_id]
	if not _build_site_matches_faction(s, ag.faction_id):
		return false
	if ag.position.distance_to(s.position) > STOREHOUSE_DEPOSIT_RANGE:
		return false
	if ag.carrying == "none":
		return false
	var inv: Dictionary = (s.get("store_inv", _empty_store_inv()) as Dictionary).duplicate()
	var k: String = "food"
	var add: int = 1
	if ag.carrying == "wood":
		k = "wood"
	elif ag.carrying == "food" or ag.carrying == "food_rich":
		k = "food"
	else:
		return false
	inv[k] = int(inv.get(k, 0)) + add
	s["store_inv"] = inv
	ag.carrying = "none"
	log_debug_event("sprint1", "deposit %s -> storehouse %d %s+%d" % [ag.agent_name, site_id, k, add])
	return true


func try_withdraw_from_storehouse(agent_id: int, site_id: int, kind: String) -> bool:
	var ag: AgentData = agents.get(agent_id)
	if ag == null or not ag.is_alive or is_bandit_agent(ag) or ag.faction_id < 0:
		return false
	if ag.carrying != "none":
		return false
	if not is_completed_storehouse_site(site_id):
		return false
	var s: Dictionary = build_sites[site_id]
	if not _build_site_matches_faction(s, ag.faction_id):
		return false
	if ag.position.distance_to(s.position) > STOREHOUSE_WITHDRAW_RANGE:
		return false
	if kind != "food" and kind != "wood":
		return false
	if _storehouse_unreserved_amount(s, kind) <= 0:
		return false
	var inv: Dictionary = (s.get("store_inv", _empty_store_inv()) as Dictionary).duplicate()
	if int(inv.get(kind, 0)) <= 0:
		return false
	inv[kind] = int(inv.get(kind, 0)) - 1
	s["store_inv"] = inv
	ag.carrying = "food" if kind == "food" else "wood"
	log_debug_event("sprint1", "withdraw %s <- storehouse %d %s" % [ag.agent_name, site_id, kind])
	return true


func has_incomplete_workshop_for_faction(fid: int) -> bool:
	if fid < 0:
		return false
	for s in build_sites.values():
		if str(s.get("site_kind", "shelter")) != "workshop":
			continue
		if s.complete:
			continue
		if _build_site_matches_faction(s, fid):
			return true
	return false


func crafter_is_near_faction_workshop(agent: AgentData, radius: float = 8.0) -> bool:
	if agent.faction_id < 0:
		return false
	var rsq: float = radius * radius
	for s in build_sites.values():
		if str(s.get("site_kind", "shelter")) != "workshop":
			continue
		if not _build_site_matches_faction(s, agent.faction_id):
			continue
		if agent.position.distance_squared_to(s.position) <= rsq:
			return true
	return false


func find_incomplete_workshop_for_wood_within(agent: AgentData, max_dist: float = 30.0) -> int:
	if agent.faction_id < 0:
		return -1
	var best_d: float = INF
	var best_id: int = -1
	var max_sq: float = max_dist * max_dist
	for s in build_sites.values():
		if s.complete:
			continue
		if str(s.get("site_kind", "shelter")) != "workshop":
			continue
		if not _agent_can_contribute_to_build_site(agent, s):
			continue
		var d: float = agent.position.distance_squared_to(s.position)
		if d <= max_sq and d < best_d:
			best_d = d
			best_id = int(s.id)
	return best_id


func faction_needs_workshop_wood_supply(fid: int) -> bool:
	if fid < 0 or not has_incomplete_workshop_for_faction(fid):
		return false
	for a in agents.values():
		if a.is_alive and a.faction_id == fid and a.profession == "crafter":
			return true
	return false


func maybe_log_workshop_prioritized(agent: AgentData, site_id: int) -> void:
	var fid: int = agent.faction_id
	if fid < 0:
		return
	var last: float = float(_workshop_prioritized_log_sim_by_faction.get(fid, -1e9))
	if _sim_time_total - last < 10.0:
		return
	_workshop_prioritized_log_sim_by_faction[fid] = _sim_time_total
	print("[sprint1] workshop_prioritized agent=%s site=%d" % [agent.agent_name, site_id])
	log_debug_event("sprint1", "workshop_prioritized %s site=%d" % [agent.agent_name, site_id])


func should_start_workshop_for_crafter(agent: AgentData) -> bool:
	if is_bandit_agent(agent) or agent.profession != "crafter" or agent.faction_id < 0:
		return false
	if has_incomplete_workshop_for_faction(agent.faction_id):
		return false
	if crafter_is_near_faction_workshop(agent, 8.0):
		return false
	var has_light_bond: bool = false
	for v in agent.relationships.values():
		if float(v) > 15.0:
			has_light_bond = true
			break
	if not has_light_bond:
		return false
	var t_sec: float = Time.get_ticks_msec() / 1000.0
	var last_w: float = float(_workshop_start_cooldown_wall_sec.get(agent.id, -1e9))
	if t_sec - last_w < 20.0:
		return false
	_workshop_start_cooldown_wall_sec[agent.id] = t_sec
	print("[sprint1] workshop_triggered agent=%s faction=%d" % [agent.agent_name, agent.faction_id])
	log_debug_event("sprint1", "workshop_triggered %s faction=%d" % [agent.agent_name, agent.faction_id])
	return true


func workshop_has_craftable_recipe(site_id: int) -> bool:
	return _pick_craft_recipe_for_site(site_id) != ""


func find_nearest_completed_workshop_for_faction(agent: AgentData, from_pos: Vector3, max_dist: float = 45.0) -> int:
	if agent.faction_id < 0:
		return -1
	var best_d: float = INF
	var best_id: int = -1
	var max_sq: float = max_dist * max_dist
	for s in build_sites.values():
		if str(s.get("site_kind", "shelter")) != "workshop" or not s.complete:
			continue
		if int(s.get("owner_faction_id", -1)) != agent.faction_id:
			continue
		var d: float = from_pos.distance_squared_to(s.position)
		if d <= max_sq and d < best_d:
			best_d = d
			best_id = int(s.id)
	return best_id


## Nearest completed faction workshop within `max_dist` where _pick_craft_recipe_for_site != "".
func find_nearest_craft_ready_workshop_within(
	agent: AgentData, from_pos: Vector3, max_dist: float
) -> int:
	if agent.faction_id < 0:
		return -1
	var best_d: float = INF
	var best_id: int = -1
	var max_sq: float = max_dist * max_dist
	for s in build_sites.values():
		if str(s.get("site_kind", "shelter")) != "workshop" or not s.complete:
			continue
		if int(s.get("owner_faction_id", -1)) != agent.faction_id:
			continue
		var d: float = from_pos.distance_squared_to(s.position)
		if d > max_sq:
			continue
		if not workshop_has_craftable_recipe(int(s.id)):
			continue
		if d < best_d:
			best_d = d
			best_id = int(s.id)
	return best_id


func try_deposit_stash_at_workshop(agent_id: int, site_id: int) -> bool:
	var ag: AgentData = agents.get(agent_id)
	if ag == null or not ag.is_alive or is_bandit_agent(ag):
		return false
	if not build_sites.has(site_id):
		return false
	var s: Dictionary = build_sites[site_id]
	if str(s.get("site_kind", "shelter")) != "workshop" or not s.complete:
		return false
	if int(s.get("owner_faction_id", -1)) != ag.faction_id:
		return false
	if ag.position.distance_to(s.position) > 5.0:
		return false
	if ag.carrying == "wood":
		ag.carrying = "none"
		s.stash_wood = int(s.get("stash_wood", 0)) + 1
		log_debug_event("craft", "%s deposited wood workshop=%d stash_wood=%d" % [ag.agent_name, site_id, s.stash_wood])
		return true
	if ag.carrying == "food" or ag.carrying == "food_rich":
		ag.carrying = "none"
		s.stash_food = int(s.get("stash_food", 0)) + 1
		log_debug_event("craft", "%s deposited food workshop=%d" % [ag.agent_name, site_id])
		return true
	return false


func _consume_workshop_stash_wood(s: Dictionary, amount: int) -> int:
	if amount <= 0:
		return 0
	var have: int = int(s.get("stash_wood", 0))
	var take: int = mini(have, amount)
	if take > 0:
		s["stash_wood"] = have - take
	return take


func _consume_workshop_stash_food(s: Dictionary, amount: int) -> int:
	if amount <= 0:
		return 0
	var have: int = int(s.get("stash_food", 0))
	var take: int = mini(have, amount)
	if take > 0:
		s["stash_food"] = have - take
	return take


func _pick_craft_recipe_for_site(site_id: int) -> String:
	if not build_sites.has(site_id):
		return ""
	var s: Dictionary = build_sites[site_id]
	if str(s.get("site_kind", "shelter")) != "workshop" or not s.complete:
		return ""
	var fid: int = int(s.get("owner_faction_id", -1))
	if fid < 0:
		return ""
	var stash_w: int = int(s.get("stash_wood", 0))
	var stash_f: int = int(s.get("stash_food", 0))
	var w: int = stash_w + get_faction_store_total(fid, "wood")
	var f: int = stash_f + get_faction_store_total(fid, "food")
	var tools: int = get_faction_store_total(fid, "tools")
	if f >= 1 and tools >= 1:
		return "clothing"
	if w >= 2 and tools >= 1:
		return "weapon"
	if w >= 2:
		return "tool"
	return ""


func _consume_craft_and_grant(site_id: int, kind: String) -> void:
	if not build_sites.has(site_id):
		return
	var s: Dictionary = build_sites[site_id]
	var fid: int = int(s.get("owner_faction_id", -1))
	if fid < 0:
		return
	var near: Vector3 = s.position as Vector3
	if kind == "tool":
		var tw: int = 2 - _consume_workshop_stash_wood(s, 2)
		if tw > 0:
			_consume_faction_store_resource(fid, "wood", tw, near)
		_add_faction_store_resource(fid, "tools", 1)
	elif kind == "weapon":
		var ww: int = 2 - _consume_workshop_stash_wood(s, 2)
		if ww > 0:
			_consume_faction_store_resource(fid, "wood", ww, near)
		_consume_faction_store_resource(fid, "tools", 1, near)
		_add_faction_store_resource(fid, "weapons", 1)
	elif kind == "clothing":
		var cf: int = 1 - _consume_workshop_stash_food(s, 1)
		if cf > 0:
			_consume_faction_store_resource(fid, "food", cf, near)
		_consume_faction_store_resource(fid, "tools", 1, near)
		_add_faction_store_resource(fid, "clothing", 1)


func _release_reservation_entries(entries: Array) -> void:
	for e in entries:
		var ed: Dictionary = e as Dictionary
		var sid: int = int(ed.get("site_id", -1))
		if sid < 0 or not build_sites.has(sid):
			continue
		var s: Dictionary = build_sites[sid]
		_ensure_site_store_reserved(s)
		var res: Dictionary = (s.get("store_reserved", _empty_store_reserved()) as Dictionary).duplicate()
		for rk in ed.keys():
			if str(rk) == "site_id":
				continue
			var k: String = str(rk)
			var amt: int = int(ed.get(k, 0))
			if amt <= 0:
				continue
			res[k] = maxi(0, int(res.get(k, 0)) - amt)
		s["store_reserved"] = res


func _try_reserve_faction_materials(fid: int, requirements: Dictionary) -> Array:
	var rem: Dictionary = {}
	for rk in requirements.keys():
		var kk: String = str(rk)
		rem[kk] = int(requirements[kk])
	var sites: Array = []
	for s in build_sites.values():
		if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
			continue
		if not _build_site_matches_faction(s, fid):
			continue
		sites.append(s)
	if sites.is_empty():
		return []
	var tc_id: int = int(_faction_town_center_site_id.get(fid, -1))
	sites.sort_custom(
		func(a, b) -> bool:
			var aid: int = int((a as Dictionary).id)
			var bid: int = int((b as Dictionary).id)
			var apref: int = 0 if aid == tc_id else 1
			var bpref: int = 0 if bid == tc_id else 1
			if apref != bpref:
				return apref < bpref
			return aid < bid
	)
	var entries: Array = []
	for rk2 in rem.keys():
		var key: String = str(rk2)
		var need_left: int = int(rem.get(key, 0))
		if need_left <= 0:
			continue
		for svar in sites:
			if need_left <= 0:
				break
			var s2: Dictionary = svar as Dictionary
			var avail: int = _storehouse_unreserved_amount(s2, key)
			if avail <= 0:
				continue
			var take: int = mini(need_left, avail)
			_ensure_site_store_reserved(s2)
			var res2: Dictionary = (s2.get("store_reserved", _empty_store_reserved()) as Dictionary).duplicate()
			res2[key] = int(res2.get(key, 0)) + take
			s2["store_reserved"] = res2
			var found_chunk: bool = false
			for ex in entries:
				var xd: Dictionary = ex as Dictionary
				if int(xd.get("site_id", -1)) == int(s2.id):
					xd[key] = int(xd.get(key, 0)) + take
					found_chunk = true
					break
			if not found_chunk:
				var nd: Dictionary = {"site_id": int(s2.id), key: take}
				entries.append(nd)
			need_left -= take
		if need_left > 0:
			_release_reservation_entries(entries)
			return []
	return entries


func _faction_goals_array(fid: int) -> Array:
	if not _faction_goals.has(fid):
		_faction_goals[fid] = []
	return _faction_goals[fid] as Array


func _faction_has_active_goal_kind(fid: int, kind: String) -> bool:
	for g in _faction_goals_array(fid):
		var gd: Dictionary = g as Dictionary
		if str(gd.get("kind", "")) != kind:
			continue
		var st: String = str(gd.get("status", ""))
		if st == "active" or st == "blocked":
			return true
	return false


func _remove_goal_by_id(fid: int, goal_id: int) -> void:
	var arr: Array = _faction_goals_array(fid)
	for i in range(arr.size() - 1, -1, -1):
		var gd: Dictionary = arr[i] as Dictionary
		if int(gd.get("id", -1)) == goal_id:
			arr.remove_at(i)
			break


func _transfer_goal_to_faction(from_fid: int, goal: Dictionary, to_fid: int) -> void:
	if from_fid == to_fid:
		return
	var gid: int = int(goal.get("id", -1))
	_remove_goal_by_id(from_fid, gid)
	goal["faction_id"] = to_fid
	_append_goal(to_fid, goal)
	sprint_goals_transferred += 1
	var k: String = str(goal.get("kind", "?"))
	sprint_goals_transferred_by_kind[k] = int(sprint_goals_transferred_by_kind.get(k, 0)) + 1
	print("[sprint1] goal_transferred_faction_merge goal_id=%d from_fid=%d to_fid=%d kind=%s" % [gid, from_fid, to_fid, k])
	log_debug_event(
		"sprint1",
		"goal_transferred_faction_merge goal_id=%d from_fid=%d to_fid=%d kind=%s" % [gid, from_fid, to_fid, k]
	)


func _abandon_goal(fid: int, goal: Dictionary, log_key: String) -> void:
	var gid: int = int(goal.get("id", -1))
	_release_reservation_entries(goal.get("reserved_entries", []) as Array)
	goal["status"] = "abandoned"
	sprint_goals_abandoned += 1
	var k: String = str(goal.get("kind", "?"))
	print("[sprint1] %s goal_id=%d fid=%d kind=%s" % [log_key, gid, fid, k])
	log_debug_event("sprint1", "%s goal_id=%d fid=%d kind=%s" % [log_key, gid, fid, k])
	_remove_goal_by_id(fid, gid)


func _complete_goal(fid: int, goal: Dictionary) -> void:
	var gid: int = int(goal.get("id", -1))
	_release_reservation_entries(goal.get("reserved_entries", []) as Array)
	goal["status"] = "completed"
	sprint_goals_completed += 1
	var k: String = str(goal.get("kind", "?"))
	print("[sprint1] goal_completed goal_id=%d fid=%d kind=%s" % [gid, fid, k])
	log_debug_event("sprint1", "goal_completed goal_id=%d fid=%d kind=%s" % [gid, fid, k])
	_remove_goal_by_id(fid, gid)


func _log_goal_proposed(fid: int, goal: Dictionary) -> void:
	var k: String = str(goal.get("kind", "?"))
	sprint_goals_proposed += 1
	sprint_goals_proposed_by_kind[k] = int(sprint_goals_proposed_by_kind.get(k, 0)) + 1
	var gid: int = int(goal.get("id", -1))
	print("[sprint1] goal_proposed goal_id=%d fid=%d kind=%s" % [gid, fid, k])
	log_debug_event("sprint1", "goal_proposed goal_id=%d fid=%d kind=%s" % [gid, fid, k])


func _log_goal_assigned(fid: int, goal: Dictionary, agent_id: int) -> void:
	sprint_goals_assigned += 1
	var ag: AgentData = agents.get(agent_id) as AgentData
	var an: String = ag.agent_name if ag != null else str(agent_id)
	var gid: int = int(goal.get("id", -1))
	var k: String = str(goal.get("kind", "?"))
	print("[sprint1] goal_assigned goal_id=%d fid=%d kind=%s agent=%s" % [gid, fid, k, an])
	log_debug_event("sprint1", "goal_assigned goal_id=%d fid=%d kind=%s agent=%s" % [gid, fid, k, an])


func count_living_profession_in_faction(fid: int, profession: String) -> int:
	var n: int = 0
	for a in agents.values():
		if a.is_alive and a.faction_id == fid and a.profession == profession:
			n += 1
	return n


func _pick_assignee_for_build_goal(fid: int) -> int:
	var order: Array = ["builder", "woodcutter", "leader", "crafter", "forager", "hunter", "warrior"]
	for prof in order:
		for a in agents.values():
			if not a.is_alive or a.faction_id != fid or is_bandit_agent(a):
				continue
			if a.profession == prof:
				return a.id
	for a2 in agents.values():
		if a2.is_alive and a2.faction_id == fid and not is_bandit_agent(a2):
			return a2.id
	return -1


func _pick_crafter_for_faction(fid: int) -> int:
	var best: int = -1
	for a in agents.values():
		if not a.is_alive or a.faction_id != fid or a.profession != "crafter":
			continue
		if best < 0 or a.id < best:
			best = a.id
	return best


func _first_completed_workshop_site_id(fid: int) -> int:
	var best_id: int = -1
	for s in build_sites.values():
		if str(s.get("site_kind", "shelter")) != "workshop" or not s.complete:
			continue
		if int(s.get("owner_faction_id", -1)) != fid:
			continue
		var sid: int = int(s.id)
		if best_id < 0 or sid < best_id:
			best_id = sid
	return best_id


func _append_goal(fid: int, goal: Dictionary) -> void:
	_faction_goals_array(fid).append(goal)


func _faction_goals_validate_churn_after_recompute() -> void:
	var fids: Array = _faction_goals.keys()
	for fid in fids:
		var fid_i: int = int(fid)
		if not _faction_goals.has(fid_i):
			continue
		var pass1: Array = _faction_goals_array(fid_i).duplicate()
		for g2 in pass1:
			var gd: Dictionary = g2 as Dictionary
			var st: String = str(gd.get("status", ""))
			if st != "active" and st != "blocked":
				continue
			var aid: int = int(gd.get("assigned_agent_id", -1))
			if aid < 0:
				continue
			var ag: AgentData = agents.get(aid) as AgentData
			if ag == null or not ag.is_alive:
				_abandon_goal(fid_i, gd, "goal_abandoned_faction_churn")
				continue
			var nf: int = ag.faction_id
			if nf < 0:
				_abandon_goal(fid_i, gd, "goal_abandoned_faction_churn")
				continue
			if nf != fid_i:
				_transfer_goal_to_faction(fid_i, gd, nf)
		if count_living_faction_members(fid_i) <= 0:
			for g_rem in _faction_goals_array(fid_i).duplicate():
				var gd2: Dictionary = g_rem as Dictionary
				var st2: String = str(gd2.get("status", ""))
				if st2 != "active" and st2 != "blocked":
					continue
				var aid2: int = int(gd2.get("assigned_agent_id", -1))
				var ag2: AgentData = agents.get(aid2) as AgentData
				if ag2 != null and ag2.is_alive and ag2.faction_id >= 0:
					_transfer_goal_to_faction(fid_i, gd2, ag2.faction_id)
				else:
					_abandon_goal(fid_i, gd2, "goal_abandoned_empty_faction")
			_faction_goals.erase(fid_i)


func _faction_goals_tick_ttl() -> void:
	for fid in _faction_goals.keys():
		var fid_i: int = int(fid)
		var arr: Array = _faction_goals_array(fid_i).duplicate()
		for g in arr:
			var gd: Dictionary = g as Dictionary
			var st: String = str(gd.get("status", ""))
			if st != "active" and st != "blocked":
				continue
			var t0: float = float(gd.get("created_sim_time", 0.0))
			var ttl: float = float(gd.get("ttl_seconds", 60.0))
			if _sim_time_total - t0 > ttl:
				_abandon_goal(fid_i, gd, "goal_abandoned_ttl")


func _maybe_propose_faction_goals(fid: int, leader_id: int) -> void:
	if not is_civilizational_faction(fid) or leader_id < 0:
		return
	var leader: AgentData = agents.get(leader_id) as AgentData
	if leader == null or not leader.is_alive or leader.faction_id != fid:
		return
	if not faction_has_completed_storehouse(fid) and not faction_has_incomplete_storehouse(fid):
		if not _faction_has_active_goal_kind(fid, "build_storehouse"):
			var site_sh: int = create_build_site(leader, "storehouse")
			var gsh: Dictionary = {
				"id": _next_faction_goal_id,
				"kind": "build_storehouse",
				"target_count": 1,
				"current_count": 0,
				"assigned_agent_id": -1,
				"reserved_resources": {},
				"status": "blocked",
				"created_sim_time": _sim_time_total,
				"ttl_seconds": GOAL_TTL_BUILD,
				"target_site_id": site_sh,
				"target_workshop_id": -1,
				"reserved_entries": [],
			}
			_next_faction_goal_id += 1
			var assign_sh: int = _pick_assignee_for_build_goal(fid)
			gsh["assigned_agent_id"] = assign_sh
			gsh["status"] = "active" if assign_sh >= 0 else "blocked"
			_append_goal(fid, gsh)
			_log_goal_proposed(fid, gsh)
			if assign_sh >= 0:
				_log_goal_assigned(fid, gsh, assign_sh)
	var has_complete_ws: bool = false
	for sx in build_sites.values():
		if (
			str(sx.get("site_kind", "shelter")) == "workshop"
			and sx.complete
			and int(sx.get("owner_faction_id", -1)) == fid
		):
			has_complete_ws = true
			break
	if (
		count_living_profession_in_faction(fid, "crafter") > 0
		and not has_complete_ws
		and not has_incomplete_workshop_for_faction(fid)
		and not _faction_has_active_goal_kind(fid, "build_workshop")
	):
		var site_ws: int = create_build_site(leader, "workshop")
		var gws: Dictionary = {
			"id": _next_faction_goal_id,
			"kind": "build_workshop",
			"target_count": 1,
			"current_count": 0,
			"assigned_agent_id": -1,
			"reserved_resources": {},
			"status": "blocked",
			"created_sim_time": _sim_time_total,
			"ttl_seconds": GOAL_TTL_BUILD,
			"target_site_id": site_ws,
			"target_workshop_id": -1,
			"reserved_entries": [],
		}
		_next_faction_goal_id += 1
		var assign_ws: int = _pick_assignee_for_build_goal(fid)
		gws["assigned_agent_id"] = assign_ws
		gws["status"] = "active" if assign_ws >= 0 else "blocked"
		_append_goal(fid, gws)
		_log_goal_proposed(fid, gws)
		if assign_ws >= 0:
			_log_goal_assigned(fid, gws, assign_ws)
	var ws_id: int = _first_completed_workshop_site_id(fid)
	if ws_id >= 0 and count_living_profession_in_faction(fid, "crafter") > 0:
		if get_faction_store_total(fid, "tools") < 2 and not _faction_has_active_goal_kind(fid, "produce_tools"):
			var crafter_t: int = _pick_crafter_for_faction(fid)
			if crafter_t >= 0:
				var req_t: Dictionary = {"wood": 2}
				var ent_t: Array = _try_reserve_faction_materials(fid, req_t)
				if not ent_t.is_empty():
					var gt: Dictionary = {
						"id": _next_faction_goal_id,
						"kind": "produce_tools",
						"target_count": 1,
						"current_count": 0,
						"assigned_agent_id": crafter_t,
						"reserved_resources": req_t.duplicate(),
						"status": "active",
						"created_sim_time": _sim_time_total,
						"ttl_seconds": GOAL_TTL_PRODUCE,
						"target_site_id": -1,
						"target_workshop_id": ws_id,
						"reserved_entries": ent_t,
					}
					_next_faction_goal_id += 1
					_append_goal(fid, gt)
					_log_goal_proposed(fid, gt)
					_log_goal_assigned(fid, gt, crafter_t)
	var warr_n: int = count_living_profession_in_faction(fid, "warrior")
	if (
		ws_id >= 0
		and warr_n > 0
		and get_faction_store_total(fid, "weapons") < warr_n
		and not _faction_has_active_goal_kind(fid, "produce_weapons")
		and get_faction_store_total(fid, "tools") >= 1
	):
		var crafter_w: int = _pick_crafter_for_faction(fid)
		if crafter_w >= 0:
			var req_w: Dictionary = {"wood": 2, "tools": 1}
			var ent_w: Array = _try_reserve_faction_materials(fid, req_w)
			if not ent_w.is_empty():
				var gw: Dictionary = {
					"id": _next_faction_goal_id,
					"kind": "produce_weapons",
					"target_count": 1,
					"current_count": 0,
					"assigned_agent_id": crafter_w,
					"reserved_resources": req_w.duplicate(),
					"status": "active",
					"created_sim_time": _sim_time_total,
					"ttl_seconds": GOAL_TTL_PRODUCE,
					"target_site_id": -1,
					"target_workshop_id": ws_id,
					"reserved_entries": ent_w,
				}
				_next_faction_goal_id += 1
				_append_goal(fid, gw)
				_log_goal_proposed(fid, gw)
				_log_goal_assigned(fid, gw, crafter_w)
	var mem_n: int = count_living_faction_members(fid)
	var clothing_cap: int = maxi(1, mem_n / 3)
	if (
		ws_id >= 0
		and count_living_profession_in_faction(fid, "crafter") > 0
		and get_faction_store_total(fid, "clothing") < clothing_cap
		and not _faction_has_active_goal_kind(fid, "produce_clothing")
		and get_faction_store_total(fid, "tools") >= 1
		and get_faction_store_total(fid, "food") >= 1
	):
		var crafter_c: int = _pick_crafter_for_faction(fid)
		if crafter_c >= 0:
			var req_c: Dictionary = {"food": 1, "tools": 1}
			var ent_c: Array = _try_reserve_faction_materials(fid, req_c)
			if not ent_c.is_empty():
				var gc: Dictionary = {
					"id": _next_faction_goal_id,
					"kind": "produce_clothing",
					"target_count": 1,
					"current_count": 0,
					"assigned_agent_id": crafter_c,
					"reserved_resources": req_c.duplicate(),
					"status": "active",
					"created_sim_time": _sim_time_total,
					"ttl_seconds": GOAL_TTL_PRODUCE,
					"target_site_id": -1,
					"target_workshop_id": ws_id,
					"reserved_entries": ent_c,
				}
				_next_faction_goal_id += 1
				_append_goal(fid, gc)
				_log_goal_proposed(fid, gc)
				_log_goal_assigned(fid, gc, crafter_c)


func _faction_goals_tick_proposal_and_ttl() -> void:
	_faction_goals_tick_ttl()
	var seen: Dictionary = {}
	for a in agents.values():
		if not a.is_alive or is_bandit_agent(a) or a.faction_id < 0:
			continue
		var fid: int = a.faction_id
		if seen.has(fid):
			continue
		seen[fid] = true
		var lid: int = get_faction_leader_id(fid)
		_maybe_propose_faction_goals(fid, lid)


func get_assigned_goal_for_agent(agent_id: int) -> Dictionary:
	for fid in _faction_goals.keys():
		for g in _faction_goals_array(int(fid)):
			var gd: Dictionary = g as Dictionary
			if int(gd.get("assigned_agent_id", -2)) != agent_id:
				continue
			var st: String = str(gd.get("status", ""))
			if st == "active":
				return gd
	return {}


func get_goal_utility_bonus(agent: AgentData, action: String, target_id: int, withdraw_kind: String) -> float:
	if agent == null or not agent.is_alive:
		return 0.0
	var g: Dictionary = get_assigned_goal_for_agent(agent.id)
	if g.is_empty():
		return 0.0
	var kind: String = str(g.get("kind", ""))
	var bonus: float = GOAL_BONUS_GENERAL
	if kind == "build_storehouse" or kind == "build_workshop":
		if action == "build" and target_id == int(g.get("target_site_id", -2)):
			return bonus
		if action == "gather" and agent.carrying == "none":
			return bonus
		if action == "withdraw" and withdraw_kind == "wood":
			return bonus
		return 0.0
	var tws: int = int(g.get("target_workshop_id", -1))
	if kind == "produce_tools":
		if action == "craft" and target_id == tws:
			return GOAL_BONUS_PRODUCE_CRAFT
		if action == "withdraw" and withdraw_kind == "wood":
			return bonus
		if action == "gather" and agent.carrying == "none":
			return bonus
		if action == "deposit" and target_id == tws and (agent.carrying == "wood" or agent.carrying == "food"):
			return bonus
		return 0.0
	if kind == "produce_weapons":
		if action == "craft" and target_id == tws:
			return GOAL_BONUS_PRODUCE_CRAFT
		if action == "withdraw" and (withdraw_kind == "wood" or withdraw_kind == "food"):
			return bonus
		if action == "gather" and agent.carrying == "none":
			return bonus
		if action == "deposit" and target_id == tws:
			return bonus
		return 0.0
	if kind == "produce_clothing":
		if action == "craft" and target_id == tws:
			return GOAL_BONUS_PRODUCE_CRAFT
		if action == "withdraw":
			return bonus
		if action == "gather" and agent.carrying == "none":
			return bonus
		if action == "deposit" and target_id == tws:
			return bonus
		return 0.0
	return 0.0


func _on_craft_completed_for_goals(agent_id: int, site_id: int, recipe_kind: String) -> void:
	var ag: AgentData = agents.get(agent_id) as AgentData
	if ag == null:
		return
	var fid: int = ag.faction_id
	if fid < 0:
		return
	var want: String = ""
	match recipe_kind:
		"tool":
			want = "produce_tools"
		"weapon":
			want = "produce_weapons"
		"clothing":
			want = "produce_clothing"
		_:
			return
	for g in _faction_goals_array(fid):
		var gd: Dictionary = g as Dictionary
		if str(gd.get("status", "")) != "active":
			continue
		if int(gd.get("assigned_agent_id", -1)) != agent_id:
			continue
		if str(gd.get("kind", "")) != want:
			continue
		if int(gd.get("target_workshop_id", -2)) != site_id:
			continue
		_release_reservation_entries(gd.get("reserved_entries", []) as Array)
		gd["reserved_entries"] = []
		gd["current_count"] = int(gd.get("current_count", 0)) + 1
		if int(gd["current_count"]) >= int(gd.get("target_count", 1)):
			_complete_goal(fid, gd)
		return


func _on_build_site_completed_for_goals(site_id: int, site_kind: String) -> void:
	var s: Dictionary = build_sites.get(site_id, {}) as Dictionary
	var owner_f: int = int(s.get("owner_faction_id", -1))
	if owner_f < 0:
		return
	var want: String = ""
	if site_kind == "storehouse":
		want = "build_storehouse"
	elif site_kind == "workshop":
		want = "build_workshop"
	else:
		return
	for g in _faction_goals_array(owner_f):
		var gd: Dictionary = g as Dictionary
		if str(gd.get("status", "")) != "active":
			continue
		if str(gd.get("kind", "")) != want:
			continue
		if int(gd.get("target_site_id", -2)) != site_id:
			continue
		gd["current_count"] = int(gd.get("current_count", 0)) + 1
		if int(gd["current_count"]) >= int(gd.get("target_count", 1)):
			_complete_goal(owner_f, gd)
		return


func advance_craft(agent_id: int, site_id: int, delta: float) -> void:
	var agent: AgentData = agents.get(agent_id)
	if agent == null or not agent.is_alive or is_bandit_agent(agent) or agent.profession != "crafter":
		_craft_progress.erase(agent_id)
		return
	if not build_sites.has(site_id):
		_craft_progress.erase(agent_id)
		return
	var s: Dictionary = build_sites[site_id]
	if str(s.get("site_kind", "shelter")) != "workshop" or not s.complete:
		_craft_progress.erase(agent_id)
		return
	if agent.position.distance_to(s.position) > 5.0:
		_craft_progress.erase(agent_id)
		return
	if not _craft_progress.has(agent_id):
		var k0: String = _pick_craft_recipe_for_site(site_id)
		if k0 == "":
			return
		_craft_progress[agent_id] = {"site": site_id, "kind": k0, "t": 0.0}
	var pr: Dictionary = _craft_progress[agent_id]
	if int(pr.site) != site_id:
		_craft_progress.erase(agent_id)
		return
	pr.t = float(pr.t) + delta
	if float(pr.t) < CRAFT_ACTION_DURATION:
		return
	var k: String = str(pr.kind)
	_consume_craft_and_grant(site_id, k)
	_on_craft_completed_for_goals(agent_id, site_id, k)
	if k == "tool":
		sprint_tools_crafted += 1
	elif k == "weapon":
		sprint_weapons_crafted += 1
	elif k == "clothing":
		sprint_clothing_crafted += 1
	log_debug_event("craft", "%s finished %s at workshop %d" % [agent.agent_name, k, site_id])
	_craft_progress.erase(agent_id)


func apply_melee_to_animal(attacker_id: int, animal_id: int) -> void:
	var att: AgentData = agents.get(attacker_id)
	if att == null or not att.is_alive:
		return
	if _sim_time_total - att.last_melee_strike_sim_time < MELEE_STRIKE_INTERVAL:
		return
	var dmg: float = 28.0
	if att.profession == "warrior" and get_faction_weapon_stock(att.faction_id) > 0:
		dmg *= 1.5
	att.last_melee_strike_sim_time = _sim_time_total
	combat_attacks_total += 1
	damage_animal(animal_id, dmg, attacker_id)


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
	if self_d == null or not self_d.is_alive or self_d.faction_id == -1:
		return -1
	var best_dist: float = INF
	var best_id: int = -1
	for a in agents.values():
		if not a.is_alive or a.id == from_id:
			continue
		if not attack_pair_allowed(self_d, a):
			continue
		var eff_range: float = max_range
		if (
			is_civilizational_faction(self_d.faction_id)
			and is_civilizational_faction(a.faction_id)
			and should_factions_seek_kill_each_other(self_d.faction_id, a.faction_id)
		):
			eff_range = maxf(max_range, ATTACK_TARGET_DETECT_RANGE_BLOOD_FEUD)
		var max_sq: float = eff_range * eff_range
		var d: float = from_pos.distance_squared_to(a.position)
		if d <= max_sq and d < best_dist:
			best_dist = d
			best_id = a.id
	return best_id


func _agent_can_contribute_to_build_site(agent: AgentData, s: Dictionary) -> bool:
	if agent.id in s.contributors:
		return true
	if agent.faction_id >= 0 and _build_site_matches_faction(s, agent.faction_id):
		return true
	return false


func find_build_site_for_agent(agent_id: int) -> int:
	# Prefer a site this agent contributed to
	for s in build_sites.values():
		if not s.complete and agent_id in s.contributors:
			return s.id
	# Otherwise nearest incomplete site this agent may help (same faction / starter, not random enemies')
	if not agents.has(agent_id):
		return -1
	var agent: AgentData = agents[agent_id]
	var best_dist: float = INF
	var best_id: int = -1
	for s in build_sites.values():
		if s.complete:
			continue
		if not _agent_can_contribute_to_build_site(agent, s):
			continue
		var d: float = agent.position.distance_squared_to(s.position)
		if d < best_dist:
			best_dist = d
			best_id = s.id
	# If none exist and agent has a friend (rate-limited), create workshop or shelter
	if best_id < 0 and should_start_storehouse(agent):
		best_id = create_build_site(agent, "storehouse")
	if best_id < 0 and should_start_workshop_for_crafter(agent):
		best_id = create_build_site(agent, "workshop")
	if best_id < 0 and should_start_build_site(agent):
		best_id = create_build_site(agent, "shelter")
	return best_id


func should_start_build_site(agent: AgentData) -> bool:
	if is_bandit_agent(agent):
		return false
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


func create_build_site(agent: AgentData, site_kind: String = "shelter") -> int:
	var id: int = next_id
	next_id += 1
	var pos: Vector3 = agent.position + Vector3(
		randf_range(-3.0, 3.0), 0, randf_range(-3.0, 3.0)
	)
	var node: Node3D = build_site_scene.instantiate()
	add_child(node)
	node.global_position = pos
	node.name = "BuildSite_" + str(id)
	var wneed: int = wood_per_shelter
	if site_kind == "workshop":
		wneed = WORKSHOP_WOOD_REQUIRED
	elif site_kind == "storehouse":
		wneed = STOREHOUSE_WOOD_REQUIRED
	var starter_f: int = agent.faction_id if agent.faction_id >= 0 else -1
	build_sites[id] = {
		"id": id, "position": pos, "node": node,
		"wood_needed": wneed, "wood_contributed": 0,
		"complete": false, "contributors": [], "owner_faction_id": -1,
		"starter_faction_id": starter_f,
		"site_kind": site_kind, "stash_wood": 0, "stash_food": 0
	}
	if node.has_method("set_opacity"):
		node.set_opacity(0.25)
	var label: String = site_kind if site_kind == "workshop" or site_kind == "storehouse" else "shelter"
	agent.record_memory("Started building " + label)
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
	var contrib_agent: AgentData = agents.get(agent_id)
	if contrib_agent == null:
		return
	if contrib_agent.carrying == "wood":
		contrib_agent.carrying = "none"
	elif contrib_agent.position.distance_to(s.position) <= 8.0 and _consume_faction_store_resource(
		contrib_agent.faction_id, "wood", 1, contrib_agent.position
	):
		pass
	else:
		return
	s.wood_contributed += 1
	if not agent_id in s.contributors:
		s.contributors.append(agent_id)
	log_debug_event("build", "%s contributed wood (%d/%d) site=%d" % [contrib_agent.agent_name, s.wood_contributed, s.wood_needed, site_id])
	var node_bs: Node = s.node
	if node_bs != null and node_bs.has_method("set_opacity"):
		var frac: float = clampf(float(s.wood_contributed) / float(s.wood_needed), 0.0, 1.0)
		node_bs.set_opacity(lerpf(0.25, 0.95, frac))
	if s.wood_contributed >= s.wood_needed:
		s.complete = true
		var names := PackedStringArray()
		var owner_f: int = -1
		for c_id in s.contributors:
			if agents.has(c_id):
				var cd: AgentData = agents[c_id] as AgentData
				names.append(cd.agent_name)
				if owner_f < 0 and cd.faction_id >= 0:
					owner_f = cd.faction_id
		s["owner_faction_id"] = owner_f
		var sk: String = str(s.get("site_kind", "shelter"))
		if sk == "workshop":
			log_debug_event("build", "Workshop complete site=%d: %s" % [site_id, ", ".join(names)])
			if node_bs != null and node_bs.has_method("mark_complete"):
				node_bs.mark_complete()
			_on_build_site_completed_for_goals(site_id, sk)
		elif sk == "storehouse":
			s["store_inv"] = {"food": 4, "wood": 4, "tools": 0, "weapons": 0, "clothing": 0}
			s["store_reserved"] = _empty_store_reserved()
			print("[sprint1] storehouse_bootstrap site=%d fid=%d food=4 wood=4" % [site_id, owner_f])
			if owner_f >= 0:
				if not _faction_town_center_site_id.has(owner_f):
					_faction_town_center_site_id[owner_f] = site_id
					s["is_town_center"] = true
				else:
					s["is_town_center"] = false
			log_debug_event("build", "Storehouse complete site=%d fid=%d: %s" % [site_id, owner_f, ", ".join(names)])
			if node_bs != null and node_bs.has_method("mark_complete"):
				node_bs.mark_complete()
			_on_build_site_completed_for_goals(site_id, sk)
		else:
			shelters_completed += 1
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
	if not attack_pair_allowed(att, vic):
		return
	if _sim_time_total - att.last_melee_strike_sim_time < MELEE_STRIKE_INTERVAL:
		return
	att.last_melee_strike_sim_time = _sim_time_total
	var dmg: float = 28.0
	if att.profession == "warrior" and get_faction_weapon_stock(att.faction_id) > 0:
		dmg *= 1.5
	vic.health -= dmg
	vic.commitment_interrupt_attack = true
	if SimAuditLog.level >= SimAuditLog.Level.FULL:
		SimAuditLog.log_combat_melee(attacker_id, victim_id, dmg, vic.health)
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
		if is_bandit_agent(vic):
			sprint_bandits_killed += 1
		elif is_bandit_agent(att) and is_civilizational_faction(vic.faction_id):
			sprint_civilians_killed_by_bandits += 1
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
	clear_hunt_reservation_for_agent(agent_id)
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
	var factions_with_town_centers_alive: int = 0
	for wk in _faction_town_center_site_id.keys():
		var wfid: int = int(wk)
		var tsid: int = int(_faction_town_center_site_id[wk])
		if not build_sites.has(tsid) or not bool(build_sites[tsid].get("complete", false)):
			continue
		var has_alive_m: bool = false
		for ax in agents.values():
			if ax.is_alive and ax.faction_id == wfid:
				has_alive_m = true
				break
		if has_alive_m:
			factions_with_town_centers_alive += 1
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
	print(
		"alive_agents=%d data_entries=%d distinct_factions_active=%d factions_with_town_centers_alive=%d"
		% [alive_n, agents.size(), distinct_factions.size(), factions_with_town_centers_alive]
	)
	print("total_births=%d deaths_combat=%d deaths_natural=%d" % [births_total, deaths_combat_total, deaths_natural_total])
	print("walls_built_total=%d walls_destroyed_total=%d walls_remaining=%d" % [walls_built_total, walls_destroyed_total, walls.size()])
	print("shelters_completed=%d territories_established=%d leader_changes_total=%d" % [shelters_completed, territories_peak, leader_changes_total])
	print("combat_melee_hits=%d max_affection=%.2f reputation_entries_total=%d" % [combat_attacks_total, max_aff, rep_total])
	var gk_parts: PackedStringArray = PackedStringArray()
	var gk_keys: Array = sprint_goals_proposed_by_kind.keys()
	gk_keys.sort()
	for gkk in gk_keys:
		gk_parts.append("%s=%d" % [str(gkk), int(sprint_goals_proposed_by_kind[gkk])])
	var gtk_parts: PackedStringArray = PackedStringArray()
	var gtk_keys: Array = sprint_goals_transferred_by_kind.keys()
	gtk_keys.sort()
	for gtkk in gtk_keys:
		gtk_parts.append("%s=%d" % [str(gtkk), int(sprint_goals_transferred_by_kind[gtkk])])
	print(
		"goals_lifecycle proposed=%d assigned=%d completed=%d abandoned=%d transferred=%d by_kind[%s] transferred_by_kind[%s]"
		% [
			sprint_goals_proposed, sprint_goals_assigned, sprint_goals_completed, sprint_goals_abandoned,
			sprint_goals_transferred,
			", ".join(gk_parts) if gk_parts.size() > 0 else "",
			", ".join(gtk_parts) if gtk_parts.size() > 0 else ""
		]
	)
	var workshops_completed_n: int = 0
	var storehouses_completed_n: int = 0
	for s_fin in build_sites.values():
		if not s_fin.complete:
			continue
		var sk2: String = str(s_fin.site_kind)
		if sk2 == "workshop":
			workshops_completed_n += 1
		elif sk2 == "storehouse":
			storehouses_completed_n += 1
	print(
		"commitment_overrides_total=%d shelters_completed=%d workshops_completed=%d storehouses_completed=%d goals_completed=%d"
		% [
			sprint_commitment_overrides, shelters_completed, workshops_completed_n, storehouses_completed_n,
			sprint_goals_completed
		]
	)
	var by_formed: Array = []
	for ffk in distinct_factions.keys():
		var ffi: int = int(ffk)
		var ft: float = float(_faction_formed_sim_time.get(ffi, _sim_time_total))
		by_formed.append({"fid": ffi, "formed": ft})
	by_formed.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return float(x["formed"]) < float(y["formed"]))
	var ntop: int = mini(5, by_formed.size())
	var arch_parts: PackedStringArray = PackedStringArray()
	for ii in range(ntop):
		for jj in range(ii + 1, ntop):
			var fia: int = int(by_formed[ii]["fid"])
			var fjb: int = int(by_formed[jj]["fid"])
			var darc: float = _faction_archetype_distance(fia, fjb)
			arch_parts.append("%d-%d:%.2f" % [fia, fjb, darc])
	print(
		"sprint_faction_born_events=%d merge_resisted geo=%d cultural=%d both=%d archetype_dist_oldest_factions[%s]"
		% [
			sprint_faction_born,
			sprint_merge_resisted_geographic,
			sprint_merge_resisted_cultural,
			sprint_merge_resisted_both,
			", ".join(arch_parts) if arch_parts.size() > 0 else ""
		]
	)
	print("========== END FINAL METRICS ==========")

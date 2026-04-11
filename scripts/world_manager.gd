class_name WorldManager
extends Node3D

const _BanditPersonality = preload("res://scripts/bandit.gd")
const _WorldManagerSocialScr = preload("res://scripts/world_manager_social.gd")
const _WorldManagerEconomyScr = preload("res://scripts/world_manager_economy.gd")
const _WorldManagerCombatScr = preload("res://scripts/world_manager_combat.gd")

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
## Per faction tick: subtract (scale × L1 archetype distance) on each civil cross-faction directed edge.
const CROSS_FACTION_ARCHETYPE_DRIFT_SCALE: float = 0.3

## Cross-faction posture from collective mean affection between all living pairs (faction A × faction B).
## Attack / siege only when average <= INTER_FACTION_HOSTILE_MAX; above INTER_FACTION_FINE_MIN they are "fine";
## Build scoring still uses INTER_FACTION_COOPERATE_MIN (social cooperation bonus removed — cross-faction socialize is weaker by design).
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

var _mod_social: Node
var _mod_economy: Node
var _mod_combat: Node



func _ready() -> void:
	_nav_region = get_parent().get_node_or_null("NavigationRegion3D") as NavigationRegion3D
	if _nav_region != null:
		await _nav_region.bake_finished
		await get_tree().physics_frame
	else:
		await get_tree().physics_frame
	var scr_s: GDScript = _WorldManagerSocialScr as GDScript
	_mod_social = scr_s.new()
	_mod_social.name = "WorldManagerSocial"
	_mod_social.setup(self)
	add_child(_mod_social)
	var scr_e: GDScript = _WorldManagerEconomyScr as GDScript
	_mod_economy = scr_e.new()
	_mod_economy.name = "WorldManagerEconomy"
	_mod_economy.setup(self)
	add_child(_mod_economy)
	var scr_c: GDScript = _WorldManagerCombatScr as GDScript
	_mod_combat = scr_c.new()
	_mod_combat.name = "WorldManagerCombat"
	_mod_combat.setup(self)
	add_child(_mod_combat)
	_init_wild_zones()
	spawn_resources()
	spawn_agents()
	_assign_all_spawn_professions()
	_print_profession_distribution("start")
	spawn_bandits()
	spawn_animals_initial()
	_mod_social._recompute_factions()
	_mod_social._compute_territory_centroids()
	_mod_social._update_faction_leaders()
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
		_mod_social._recompute_factions()
		_mod_social._compute_territory_centroids()
		_mod_social._update_faction_leaders()
		_mod_social._count_leader_changes_since_last()
		_mod_economy._faction_goals_tick_proposal_and_ttl()
		_mod_social._apply_gossip_bleed()
		_mod_social._apply_cross_faction_affection_decay()
		_mod_social._apply_cross_faction_archetype_affection_drift()
		_mod_combat._try_build_walls_all_factions()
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


func _cleanup_stale_agent_refs(removed_id: int) -> void:
	for a in agents.values():
		if a.relationships.has(removed_id):
			a.relationships.erase(removed_id)
		if a.reputation.has(removed_id):
			a.reputation.erase(removed_id)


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
		var arrg: Array = _mod_economy._faction_goals_array(int(gfid))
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
			"node": node, "available": true, "reserved_by_agent_id": -1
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
			"node": node, "available": true, "reserved_by_agent_id": -1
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


func get_agent_position(id: int):
	if agents.has(id):
		var ad: AgentData = agents[id]
		if ad.is_alive:
			return ad.position
	return null


func get_agent_data(id: int) -> AgentData:
	if agents.has(id):
		var ad: AgentData = agents[id]
		if ad.is_alive:
			return ad
	return null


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
	_mod_combat.clear_hunt_reservation_for_agent(agent_id)
	_mod_economy.clear_resource_reservation_for_agent(agent_id)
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
	_mod_social._compute_territory_centroids()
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
	var cf_edge_n: int = 0
	var cf_sum: float = 0.0
	var cf_min: float = INF
	var cf_max: float = -INF
	var cf_neg_n: int = 0
	for acf in agents.values():
		if not acf.is_alive or not is_civilizational_faction(acf.faction_id) or is_bandit_agent(acf):
			continue
		for ctid in acf.relationships.keys():
			var coid: int = int(ctid)
			if not agents.has(coid):
				continue
			var bc: AgentData = agents[coid]
			if not bc.is_alive or not is_civilizational_faction(bc.faction_id) or is_bandit_agent(bc):
				continue
			if acf.faction_id == bc.faction_id:
				continue
			var cv: float = float(acf.relationships[ctid])
			cf_edge_n += 1
			cf_sum += cv
			cf_min = minf(cf_min, cv)
			cf_max = maxf(cf_max, cv)
			if cv < 0.0:
				cf_neg_n += 1
	var cf_mean: float = cf_sum / float(cf_edge_n) if cf_edge_n > 0 else 0.0
	if cf_min == INF:
		cf_min = 0.0
	if cf_max == -INF:
		cf_max = 0.0
	print(
		"cross_faction_affection_directed_edges=%d mean=%.2f min=%.2f max=%.2f negative_edges=%d"
		% [cf_edge_n, cf_mean, cf_min, cf_max, cf_neg_n]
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
			var darc: float = _mod_social._faction_archetype_distance(fia, fjb)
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

func _faction_color_hex(c: Color) -> String:
	return _mod_social._faction_color_hex(c)
func get_faction_leader_id(faction_id: int) -> int:
	return _mod_social.get_faction_leader_id(faction_id)
func is_agent_leader(agent_id: int) -> bool:
	return _mod_social.is_agent_leader(agent_id)
func get_territory_for_faction(faction_id: int) -> Variant:
	return _mod_social.get_territory_for_faction(faction_id)
func get_inter_faction_relationship_avg(faction_a: int, faction_b: int) -> float:
	return _mod_social.get_inter_faction_relationship_avg(faction_a, faction_b)
func is_hostile_external_faction(fid: int) -> bool:
	return _mod_social.is_hostile_external_faction(fid)
func is_civilizational_faction(fid: int) -> bool:
	return _mod_social.is_civilizational_faction(fid)
func is_bandit_agent_id(agent_id: int) -> bool:
	return _mod_social.is_bandit_agent_id(agent_id)
func is_bandit_agent(agent: AgentData) -> bool:
	return _mod_social.is_bandit_agent(agent)
func can_factions_fight_each_other(faction_a: int, faction_b: int) -> bool:
	return _mod_social.can_factions_fight_each_other(faction_a, faction_b)
func should_factions_seek_kill_each_other(faction_a: int, faction_b: int) -> bool:
	return _mod_social.should_factions_seek_kill_each_other(faction_a, faction_b)
func attack_pair_allowed(attacker: AgentData, victim: AgentData) -> bool:
	return _mod_social.attack_pair_allowed(attacker, victim)
func get_inter_faction_blood_feud_attack_bonus(faction_a: int, faction_b: int) -> float:
	return _mod_social.get_inter_faction_blood_feud_attack_bonus(faction_a, faction_b)
func get_inter_faction_social_cooperation_bonus(_agent: AgentData, _other_agent_id: int) -> float:
	return _mod_social.get_inter_faction_social_cooperation_bonus(_agent, _other_agent_id)
func get_inter_faction_build_cooperation_bonus(agent: AgentData, site_id: int) -> float:
	return _mod_social.get_inter_faction_build_cooperation_bonus(agent, site_id)
func get_home_rest_bonus_factor(agent: AgentData) -> float:
	return _mod_economy.get_home_rest_bonus_factor(agent)
func get_leader_action_mimic_bonus(agent: AgentData) -> Dictionary:
	return _mod_social.get_leader_action_mimic_bonus(agent)
func find_nearest_enemy_wall(from_id: int, from_pos: Vector3, max_range: float = 15.0) -> int:
	return _mod_combat.find_nearest_enemy_wall(from_id, from_pos, max_range)
func get_wall_position(wall_id: int) -> Variant:
	return _mod_combat.get_wall_position(wall_id)
func is_wall_id(wall_id: int) -> bool:
	return _mod_combat.is_wall_id(wall_id)
func on_wall_destroyed_with_attacker(wall_id: int, attacker_agent_id: int) -> void:
	_mod_combat.on_wall_destroyed_with_attacker(wall_id, attacker_agent_id)
func on_wall_destroyed(wall_id: int) -> void:
	_mod_combat.on_wall_destroyed(wall_id)
func _compute_territory_centroids() -> void:
	_mod_social._compute_territory_centroids()
func _update_faction_leaders() -> void:
	_mod_social._update_faction_leaders()
func _count_leader_changes_since_last() -> void:
	_mod_social._count_leader_changes_since_last()
func _apply_gossip_bleed() -> void:
	_mod_social._apply_gossip_bleed()
func _apply_cross_faction_affection_decay() -> void:
	_mod_social._apply_cross_faction_affection_decay()
func _apply_cross_faction_archetype_affection_drift() -> void:
	_mod_social._apply_cross_faction_archetype_affection_drift()
func _try_build_walls_all_factions() -> void:
	_mod_combat._try_build_walls_all_factions()
func _build_wall_ring_for_faction(fid: int) -> void:
	_mod_combat._build_wall_ring_for_faction(fid)
func _spawn_wall_entity(scene: PackedScene, pos: Vector3, yaw: float, fid: int, is_gate: bool) -> void:
	_mod_combat._spawn_wall_entity(scene, pos, yaw, fid, is_gate)
func _register_attack_witnesses(attacker_id: int, victim_id: int) -> void:
	_mod_combat._register_attack_witnesses(attacker_id, victim_id)
func _witness_memory_keys_trim_if_needed() -> void:
	_mod_combat._witness_memory_keys_trim_if_needed()
func _territory_violation_on_attack(attacker: AgentData, victim: AgentData) -> void:
	_mod_combat._territory_violation_on_attack(attacker, victim)
func apply_wall_attack(attacker_id: int, wall_id: int) -> void:
	_mod_combat.apply_wall_attack(attacker_id, wall_id)
func _faction_find(parent: Dictionary, x: int) -> int:
	return _mod_social._faction_find(parent, x)
func _faction_union(parent: Dictionary, a: int, b: int) -> void:
	_mod_social._faction_union(parent, a, b)
func _hue_circular_distance(a: float, b: float) -> float:
	return _mod_social._hue_circular_distance(a, b)
func _member_ids_to_signature(member_ids: Array) -> String:
	return _mod_social._member_ids_to_signature(member_ids)
func _jaccard_from_signatures(sig_a: String, sig_b: String) -> float:
	return _mod_social._jaccard_from_signatures(sig_a, sig_b)
func _existing_cluster_hues() -> Array[float]:
	return _mod_social._existing_cluster_hues()
func _pick_new_cluster_hue() -> float:
	return _mod_social._pick_new_cluster_hue()
func _generate_new_cluster_color() -> Color:
	return _mod_social._generate_new_cluster_color()
func _faction_pair_key(id_a: int, id_b: int) -> String:
	return _mod_social._faction_pair_key(id_a, id_b)
func _faction_merge_pair_faction_key(fa: int, fb: int) -> String:
	return _mod_social._faction_merge_pair_faction_key(fa, fb)
func _faction_geographic_anchor_position(faction_id: int) -> Variant:
	return _mod_social._faction_geographic_anchor_position(faction_id)
func _faction_archetype_distance(fa: int, fb: int) -> float:
	return _mod_social._faction_archetype_distance(fa, fb)
func _merge_resistance_details(da: AgentData, db: AgentData) -> Dictionary:
	return _mod_social._merge_resistance_details(da, db)
func _resolve_new_faction_from_site_contributors(site_id: int) -> int:
	return _mod_social._resolve_new_faction_from_site_contributors(site_id)
func _migrate_town_center_faction_keys_after_recompute() -> void:
	_mod_social._migrate_town_center_faction_keys_after_recompute()
func _transfer_faction_identity_if_missing(old_f: int, new_f: int) -> void:
	_mod_social._transfer_faction_identity_if_missing(old_f, new_f)
func _prune_faction_identity_stale_keys() -> void:
	_mod_social._prune_faction_identity_stale_keys()
func _recompute_factions() -> void:
	_mod_social._recompute_factions()
func get_faction_color(agent_id: int) -> Color:
	return _mod_social.get_faction_color(agent_id)
func get_faction_assignment_color_for_overlay(faction_id: int) -> Color:
	return _mod_social.get_faction_assignment_color_for_overlay(faction_id)
func get_territory_overlay_rings() -> Array:
	return _mod_social.get_territory_overlay_rings()
func is_animal_alive(animal_id: int) -> bool:
	return _mod_combat.is_animal_alive(animal_id)
func update_animal_position(animal_id: int, pos: Vector3) -> void:
	_mod_combat.update_animal_position(animal_id, pos)
func damage_animal(animal_id: int, amount: float, attacker_agent_id: int) -> void:
	_mod_combat.damage_animal(animal_id, amount, attacker_agent_id)
func _finish_animal_kill(animal_id: int, killer_id: int) -> void:
	_mod_combat._finish_animal_kill(animal_id, killer_id)
func _animal_hunt_reservation_available(e: Dictionary, hunter_agent_id: int) -> bool:
	return _mod_combat._animal_hunt_reservation_available(e, hunter_agent_id)
func find_nearest_huntable_animal(from_pos: Vector3, max_range: float, hunter_agent_id: int = -1) -> int:
	return _mod_combat.find_nearest_huntable_animal(from_pos, max_range, hunter_agent_id)
func clear_hunt_reservation_for_agent(agent_id: int) -> void:
	_mod_combat.clear_hunt_reservation_for_agent(agent_id)
func reserve_hunt_target(animal_id: int, agent_id: int) -> void:
	_mod_combat.reserve_hunt_target(animal_id, agent_id)
func log_commitment_override(agent_name: String, agent_id: int, reason: String) -> void:
	_mod_combat.log_commitment_override(agent_name, agent_id, reason)
func is_agent_commitment_target_valid(agent: AgentData) -> bool:
	return _mod_combat.is_agent_commitment_target_valid(agent)
func get_animal_position(animal_id: int) -> Variant:
	return _mod_combat.get_animal_position(animal_id)
func get_faction_mean_hunger(fid: int) -> float:
	return _mod_economy.get_faction_mean_hunger(fid)
func get_faction_weapon_stock(fid: int) -> int:
	return _mod_economy.get_faction_weapon_stock(fid)
func get_gather_speed_multiplier(agent: AgentData) -> float:
	return _mod_economy.get_gather_speed_multiplier(agent)
func get_need_decay_multiplier_for_agent(agent: AgentData) -> float:
	return _mod_economy.get_need_decay_multiplier_for_agent(agent)
func _build_site_matches_faction(s: Dictionary, fid: int) -> bool:
	return _mod_economy._build_site_matches_faction(s, fid)
func _empty_store_inv() -> Dictionary:
	return _mod_economy._empty_store_inv()
func _empty_store_reserved() -> Dictionary:
	return _mod_economy._empty_store_reserved()
func _ensure_site_store_reserved(s: Dictionary) -> void:
	_mod_economy._ensure_site_store_reserved(s)
func _storehouse_unreserved_amount(s: Dictionary, key: String) -> int:
	return _mod_economy._storehouse_unreserved_amount(s, key)
func get_faction_store_unreserved_total(fid: int, key: String) -> int:
	return _mod_economy.get_faction_store_unreserved_total(fid, key)
func count_living_faction_members(fid: int) -> int:
	return _mod_economy.count_living_faction_members(fid)
func faction_has_completed_storehouse(fid: int) -> bool:
	return _mod_economy.faction_has_completed_storehouse(fid)
func faction_has_incomplete_storehouse(fid: int) -> bool:
	return _mod_economy.faction_has_incomplete_storehouse(fid)
func should_start_storehouse(agent: AgentData) -> bool:
	return _mod_economy.should_start_storehouse(agent)
func get_faction_store_total(fid: int, key: String) -> int:
	return _mod_economy.get_faction_store_total(fid, key)
func _add_faction_store_resource(fid: int, key: String, amount: int) -> void:
	_mod_economy._add_faction_store_resource(fid, key, amount)
func _consume_faction_store_resource(fid: int, key: String, amount: int, near_pos: Vector3) -> bool:
	return _mod_economy._consume_faction_store_resource(fid, key, amount, near_pos)
func find_nearest_completed_storehouse_for_deposit(agent: AgentData, from_pos: Vector3, max_dist: float) -> int:
	return _mod_economy.find_nearest_completed_storehouse_for_deposit(agent, from_pos, max_dist)
func find_nearest_storehouse_with_stock(agent: AgentData, from_pos: Vector3, key: String, max_dist: float) -> int:
	return _mod_economy.find_nearest_storehouse_with_stock(agent, from_pos, key, max_dist)
func is_completed_storehouse_site(site_id: int) -> bool:
	return _mod_economy.is_completed_storehouse_site(site_id)
func try_deposit_to_storehouse(agent_id: int, site_id: int) -> bool:
	return _mod_economy.try_deposit_to_storehouse(agent_id, site_id)
func try_withdraw_from_storehouse(agent_id: int, site_id: int, kind: String) -> bool:
	return _mod_economy.try_withdraw_from_storehouse(agent_id, site_id, kind)
func has_incomplete_workshop_for_faction(fid: int) -> bool:
	return _mod_economy.has_incomplete_workshop_for_faction(fid)
func crafter_is_near_faction_workshop(agent: AgentData, radius: float = 8.0) -> bool:
	return _mod_economy.crafter_is_near_faction_workshop(agent, radius)
func find_incomplete_workshop_for_wood_within(agent: AgentData, max_dist: float = 30.0) -> int:
	return _mod_economy.find_incomplete_workshop_for_wood_within(agent, max_dist)
func faction_needs_workshop_wood_supply(fid: int) -> bool:
	return _mod_economy.faction_needs_workshop_wood_supply(fid)
func maybe_log_workshop_prioritized(agent: AgentData, site_id: int) -> void:
	_mod_economy.maybe_log_workshop_prioritized(agent, site_id)
func should_start_workshop_for_crafter(agent: AgentData) -> bool:
	return _mod_economy.should_start_workshop_for_crafter(agent)
func workshop_has_craftable_recipe(site_id: int) -> bool:
	return _mod_economy.workshop_has_craftable_recipe(site_id)
func find_nearest_completed_workshop_for_faction(agent: AgentData, from_pos: Vector3, max_dist: float = 45.0) -> int:
	return _mod_economy.find_nearest_completed_workshop_for_faction(agent, from_pos, max_dist)
func find_nearest_craft_ready_workshop_within(
	agent: AgentData, from_pos: Vector3, max_dist: float
) -> int:
	return _mod_economy.find_nearest_craft_ready_workshop_within(agent, from_pos, max_dist)
func try_deposit_stash_at_workshop(agent_id: int, site_id: int) -> bool:
	return _mod_economy.try_deposit_stash_at_workshop(agent_id, site_id)
func _consume_workshop_stash_wood(s: Dictionary, amount: int) -> int:
	return _mod_economy._consume_workshop_stash_wood(s, amount)
func _consume_workshop_stash_food(s: Dictionary, amount: int) -> int:
	return _mod_economy._consume_workshop_stash_food(s, amount)
func _pick_craft_recipe_for_site(site_id: int) -> String:
	return _mod_economy._pick_craft_recipe_for_site(site_id)
func _consume_craft_and_grant(site_id: int, kind: String) -> void:
	_mod_economy._consume_craft_and_grant(site_id, kind)
func _release_reservation_entries(entries: Array) -> void:
	_mod_economy._release_reservation_entries(entries)
func _try_reserve_faction_materials(fid: int, requirements: Dictionary) -> Array:
	return _mod_economy._try_reserve_faction_materials(fid, requirements)
func _faction_goals_array(fid: int) -> Array:
	return _mod_economy._faction_goals_array(fid)
func _faction_has_active_goal_kind(fid: int, kind: String) -> bool:
	return _mod_economy._faction_has_active_goal_kind(fid, kind)
func _remove_goal_by_id(fid: int, goal_id: int) -> void:
	_mod_economy._remove_goal_by_id(fid, goal_id)
func _transfer_goal_to_faction(from_fid: int, goal: Dictionary, to_fid: int) -> void:
	_mod_economy._transfer_goal_to_faction(from_fid, goal, to_fid)
func _abandon_goal(fid: int, goal: Dictionary, log_key: String) -> void:
	_mod_economy._abandon_goal(fid, goal, log_key)
func _complete_goal(fid: int, goal: Dictionary) -> void:
	_mod_economy._complete_goal(fid, goal)
func _log_goal_proposed(fid: int, goal: Dictionary) -> void:
	_mod_economy._log_goal_proposed(fid, goal)
func _log_goal_assigned(fid: int, goal: Dictionary, agent_id: int) -> void:
	_mod_economy._log_goal_assigned(fid, goal, agent_id)
func count_living_profession_in_faction(fid: int, profession: String) -> int:
	return _mod_economy.count_living_profession_in_faction(fid, profession)
func _pick_assignee_for_build_goal(fid: int) -> int:
	return _mod_economy._pick_assignee_for_build_goal(fid)
func _pick_crafter_for_faction(fid: int) -> int:
	return _mod_economy._pick_crafter_for_faction(fid)
func _first_completed_workshop_site_id(fid: int) -> int:
	return _mod_economy._first_completed_workshop_site_id(fid)
func _append_goal(fid: int, goal: Dictionary) -> void:
	_mod_economy._append_goal(fid, goal)
func _faction_goals_validate_churn_after_recompute() -> void:
	_mod_economy._faction_goals_validate_churn_after_recompute()
func _faction_goals_tick_ttl() -> void:
	_mod_economy._faction_goals_tick_ttl()
func _maybe_propose_faction_goals(fid: int, leader_id: int) -> void:
	_mod_economy._maybe_propose_faction_goals(fid, leader_id)
func _faction_goals_tick_proposal_and_ttl() -> void:
	_mod_economy._faction_goals_tick_proposal_and_ttl()
func get_assigned_goal_for_agent(agent_id: int) -> Dictionary:
	return _mod_economy.get_assigned_goal_for_agent(agent_id)
func get_goal_utility_bonus(agent: AgentData, action: String, target_id: int, withdraw_kind: String) -> float:
	return _mod_economy.get_goal_utility_bonus(agent, action, target_id, withdraw_kind)
func _on_craft_completed_for_goals(agent_id: int, site_id: int, recipe_kind: String) -> void:
	_mod_economy._on_craft_completed_for_goals(agent_id, site_id, recipe_kind)
func _on_build_site_completed_for_goals(site_id: int, site_kind: String) -> void:
	_mod_economy._on_build_site_completed_for_goals(site_id, site_kind)
func advance_craft(agent_id: int, site_id: int, delta: float) -> void:
	_mod_economy.advance_craft(agent_id, site_id, delta)
func apply_melee_to_animal(attacker_id: int, animal_id: int) -> void:
	_mod_combat.apply_melee_to_animal(attacker_id, animal_id)
func find_nearest_food_source(from: Vector3, for_agent_id: int = -1, exclude_ids: Array = []) -> int:
	return _mod_economy.find_nearest_food_source(from, for_agent_id, exclude_ids)
func find_nearest_wood_source(from: Vector3, for_agent_id: int = -1, exclude_ids: Array = []) -> int:
	return _mod_economy.find_nearest_wood_source(from, for_agent_id, exclude_ids)
func find_nearest_resource(from: Vector3, type: String, for_agent_id: int = -1, exclude_ids: Array = []) -> int:
	return _mod_economy.find_nearest_resource(from, type, for_agent_id, exclude_ids)
func reserve_resource(resource_id: int, agent_id: int) -> bool:
	return _mod_economy.reserve_resource(resource_id, agent_id)
func clear_resource_reservation_for_agent(agent_id: int) -> void:
	_mod_economy.clear_resource_reservation_for_agent(agent_id)
func release_resource_reservation_for_agent_on_resource(agent_id: int, resource_id: int) -> void:
	_mod_economy.release_resource_reservation_for_agent_on_resource(agent_id, resource_id)
func get_resource_type(resource_id: int) -> String:
	return _mod_economy.get_resource_type(resource_id)
func find_nearest_agent(exclude_id: int, from: Vector3) -> int:
	return _mod_economy.find_nearest_agent(exclude_id, from)
func find_nearest_attack_target(from_id: int, from_pos: Vector3, max_range: float = ATTACK_TARGET_DETECT_RANGE_NORMAL) -> int:
	return _mod_combat.find_nearest_attack_target(from_id, from_pos, max_range)
func _agent_can_contribute_to_build_site(agent: AgentData, s: Dictionary) -> bool:
	return _mod_economy._agent_can_contribute_to_build_site(agent, s)
func find_build_site_for_agent(agent_id: int) -> int:
	return _mod_economy.find_build_site_for_agent(agent_id)
func should_start_build_site(agent: AgentData) -> bool:
	return _mod_economy.should_start_build_site(agent)
func has_nearby_incomplete_build_site(from: Vector3, max_dist: float) -> bool:
	return _mod_economy.has_nearby_incomplete_build_site(from, max_dist)
func create_build_site(agent: AgentData, site_kind: String = "shelter") -> int:
	return _mod_economy.create_build_site(agent, site_kind)
func wood_needed_at_build_site(agent_id: int) -> bool:
	return _mod_economy.wood_needed_at_build_site(agent_id)
func harvest_resource(resource_id: int) -> String:
	return _mod_economy.harvest_resource(resource_id)
func respawn_resource_after_delay(r: Dictionary) -> void:
	_mod_economy.respawn_resource_after_delay(r)
func contribute_wood_to_build_site(site_id: int, agent_id: int) -> void:
	_mod_economy.contribute_wood_to_build_site(site_id, agent_id)
func get_build_site_contributors(site_id: int) -> Array:
	return _mod_economy.get_build_site_contributors(site_id)
func get_resource_position(resource_id: int) -> Vector3:
	return _mod_economy.get_resource_position(resource_id)
func get_build_site_position(id: int):
	_mod_economy.get_build_site_position(id)
func apply_melee_attack(attacker_id: int, victim_id: int) -> void:
	_mod_combat.apply_melee_attack(attacker_id, victim_id)

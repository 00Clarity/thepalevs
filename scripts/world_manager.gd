class_name WorldManager
extends Node3D

## Central authority for the world. Manages agents, resources, build sites.
## Implements the interface UtilityAI queries.

@export var agent_count: int = 10
@export var food_source_count: int = 8
@export var wood_source_count: int = 6
@export var spawn_radius: float = 30.0
@export var resource_respawn_time: float = 30.0
@export var wood_per_shelter: int = 8

# Prefab placeholders - set these in the inspector
@export var agent_scene: PackedScene
@export var food_source_scene: PackedScene
@export var wood_source_scene: PackedScene
@export var build_site_scene: PackedScene

var agents: Dictionary = {}          # id -> AgentData
var bodies: Dictionary = {}        # id -> AgentBody node
var resources: Dictionary = {}       # id -> resource dict
var build_sites: Dictionary = {}    # id -> build_site dict
var next_id: int = 1

## Faction tint (mutual affection > threshold, transitive). Recomputed every 3s.
var _faction_colors: Dictionary = {} # agent_id -> Color (rebuilt each recompute)
## Persistent color per faction_id (clique root); pruned when no clique uses that id.
var _faction_color_assignments: Dictionary = {} # faction_id -> Color
## Hues for active assignments — used to keep new factions visually separated on the wheel.
var _faction_assignment_hues: Dictionary = {} # faction_id -> float in [0, 1)
var _faction_tick: float = 0.0
const FACTION_RECOMPUTE_INTERVAL: float = 3.0

var _diag_tick: float = 0.0
const DIAG_INTERVAL: float = 5.0
var _sim_time_total: float = 0.0
const MUTUAL_FACTION_THRESHOLD: float = 30.0

var combat_attacks_total: int = 0
var deaths_total: int = 0
var shelters_completed: int = 0
var _final_metrics_printed: bool = false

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
	var nav_region: NavigationRegion3D = get_parent().get_node_or_null("NavigationRegion3D") as NavigationRegion3D
	if nav_region != null:
		await nav_region.bake_finished
		await get_tree().physics_frame
	else:
		await get_tree().physics_frame
	spawn_resources()
	spawn_agents()
	_recompute_factions()
	set_process(true)


func _process(delta: float) -> void:
	_sim_time_total += delta
	_faction_tick += delta
	if _faction_tick >= FACTION_RECOMPUTE_INTERVAL:
		_faction_tick = 0.0
		_recompute_factions()
	_diag_tick += delta
	if _diag_tick >= DIAG_INTERVAL:
		_diag_tick = 0.0
		_print_sim_diagnostic()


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
		"wander": 0, "gather": 0, "eat": 0, "rest": 0, "socialize": 0, "build": 0, "attack": 0, "_other": 0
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
		"[actions] wander=%d gather=%d eat=%d rest=%d socialize=%d build=%d attack=%d other=%d"
		% [
			action_counts["wander"], action_counts["gather"], action_counts["eat"],
			action_counts["rest"], action_counts["socialize"], action_counts["build"],
			action_counts["attack"], action_counts["_other"]
		]
	)
	print(
		"[combat] melee_hits=%d deaths_total=%d shelters_completed=%d"
		% [combat_attacks_total, deaths_total, shelters_completed]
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
				contrib_names.append(agents[cid].agent_name)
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


func _existing_assignment_hues_excluding(exclude_fid: int) -> Array[float]:
	var out: Array[float] = []
	for k in _faction_assignment_hues.keys():
		if k == exclude_fid:
			continue
		out.append(_faction_assignment_hues[k] as float)
	return out


func _pick_new_faction_hue(exclude_fid: int) -> float:
	var taken: Array[float] = _existing_assignment_hues_excluding(exclude_fid)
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


func _ensure_faction_color_assigned(fid: int) -> void:
	if _faction_color_assignments.has(fid):
		return
	var h: float = _pick_new_faction_hue(fid)
	var c: Color = Color.from_hsv(h, FACTION_HSV_S, FACTION_HSV_V, 1.0)
	_faction_color_assignments[fid] = c
	_faction_assignment_hues[fid] = h


func _prune_faction_color_assignments(active_faction_ids: Array) -> void:
	var active: Dictionary = {}
	for x in active_faction_ids:
		active[x as int] = true
	for k in _faction_color_assignments.keys():
		if not active.has(k):
			_faction_color_assignments.erase(k)
			_faction_assignment_hues.erase(k)


func _recompute_factions() -> void:
	_faction_colors.clear()
	var ids: Array = []
	for id in agents.keys():
		var ad: AgentData = agents[id]
		if ad.is_alive:
			ids.append(id)
	if ids.is_empty():
		_prune_faction_color_assignments([])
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
	var active_fids: Array = []
	for root in roots:
		var members: Array = groups[root]
		if members.size() >= 2:
			active_fids.append(root as int)
	_prune_faction_color_assignments(active_fids)
	for root in roots:
		var members: Array = groups[root]
		if members.size() < 2:
			for mid in members:
				_faction_colors[mid] = FACTION_LONER_COLOR
				agents[mid].faction_id = -1
		else:
			var fid: int = root
			_ensure_faction_color_assigned(fid)
			var c: Color = _faction_color_assignments[fid] as Color
			for mid in members:
				_faction_colors[mid] = c
				agents[mid].faction_id = fid


func get_faction_color(agent_id: int) -> Color:
	return _faction_colors.get(agent_id, FACTION_LONER_COLOR)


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
		data.position = random_position()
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


func find_nearest_attack_target(from_id: int, from_pos: Vector3, max_range: float = 15.0) -> int:
	var self_d: AgentData = agents.get(from_id)
	if self_d == null or not self_d.is_alive or self_d.faction_id < 0:
		return -1
	var max_sq: float = max_range * max_range
	var best_dist: float = INF
	var best_id: int = -1
	for a in agents.values():
		if not a.is_alive or a.id == from_id:
			continue
		if a.faction_id < 0 or a.faction_id == self_d.faction_id:
			continue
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
		"complete": false, "contributors": []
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
	var node_bs: Node = s.node
	if node_bs != null and node_bs.has_method("set_opacity"):
		var frac: float = clampf(float(s.wood_contributed) / float(s.wood_needed), 0.0, 1.0)
		node_bs.set_opacity(lerpf(0.25, 0.95, frac))
	if s.wood_contributed >= s.wood_needed:
		s.complete = true
		shelters_completed += 1
		var names := PackedStringArray()
		for c_id in s.contributors:
			if agents.has(c_id):
				names.append(agents[c_id].agent_name)
		print("Shelter ", s.id, " completed by ", ", ".join(names))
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
	const DMG: float = 28.0
	vic.health -= DMG
	combat_attacks_total += 1
	att.modify_affection(victim_id, -15.0)
	vic.modify_affection(attacker_id, -25.0)
	att.record_memory("Attacked " + vic.agent_name)
	vic.record_memory("Attack from " + att.agent_name)
	if vic.health <= 0.0:
		vic.health = 0.0
		start_agent_death(victim_id)


func start_agent_death(agent_id: int) -> void:
	var d: AgentData = agents.get(agent_id)
	if d == null or not d.is_alive:
		return
	d.is_alive = false
	var body: AgentBody = bodies.get(agent_id)
	bodies.erase(agent_id)
	deaths_total += 1
	_schedule_agent_data_removal(agent_id, 10.0)
	if body != null:
		body.play_death_visual()


func _schedule_agent_data_removal(agent_id: int, delay_sec: float) -> void:
	var tw: SceneTreeTimer = get_tree().create_timer(delay_sec)
	tw.timeout.connect(
		func () -> void:
			if agents.has(agent_id):
				agents.erase(agent_id)
			_faction_colors.erase(agent_id)
	)


func _exit_tree() -> void:
	if _final_metrics_printed:
		return
	_final_metrics_printed = true
	var alive_n: int = 0
	var max_aff: float = 0.0
	for a in agents.values():
		if a.is_alive:
			alive_n += 1
		for v in a.relationships.values():
			max_aff = maxf(max_aff, v)
	print("========== FINAL METRICS (sim_time=%.2fs frames=%d) ==========" % [_sim_time_total, Engine.get_process_frames()])
	print("alive_agents=%d data_entries=%d" % [alive_n, agents.size()])
	print("combat_melee_hits=%d deaths_total=%d shelters_completed=%d max_affection=%.2f" % [combat_attacks_total, deaths_total, shelters_completed, max_aff])
	print("========== END FINAL METRICS ==========")

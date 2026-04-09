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

## Faction tint per agent (mutual affection > 40, transitive). Updated every 2s.
var _faction_colors: Dictionary = {} # agent_id -> Color
var _faction_tick: float = 0.0
const FACTION_RECOMPUTE_INTERVAL: float = 2.0

var _diag_tick: float = 0.0
const DIAG_INTERVAL: float = 5.0
var _sim_time_total: float = 0.0
const MUTUAL_FACTION_THRESHOLD: float = 40.0

const FACTION_LONER_COLOR := Color(0.82, 0.82, 0.86)
const FACTION_PALETTE: Array[Color] = [
	Color(0.90, 0.18, 0.14),
	Color(0.12, 0.53, 0.90),
	Color(0.16, 0.72, 0.22),
	Color(0.96, 0.78, 0.10),
	Color(0.58, 0.12, 0.65),
	Color(0.98, 0.48, 0.0),
	Color(0.0, 0.62, 0.68),
	Color(0.82, 0.09, 0.38),
	Color(0.40, 0.26, 0.20),
	Color(0.22, 0.29, 0.67),
]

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
	print("[agents] count=%d" % agents.size())
	var action_counts: Dictionary = {
		"wander": 0, "gather": 0, "eat": 0, "rest": 0, "socialize": 0, "build": 0, "_other": 0
	}
	for a in agents.values():
		var act: String = a.current_action
		if action_counts.has(act):
			action_counts[act] = action_counts[act] + 1
		else:
			action_counts["_other"] = action_counts["_other"] + 1
	print(
		"[actions] wander=%d gather=%d eat=%d rest=%d socialize=%d build=%d other=%d"
		% [
			action_counts["wander"], action_counts["gather"], action_counts["eat"],
			action_counts["rest"], action_counts["socialize"], action_counts["build"],
			action_counts["_other"]
		]
	)
	var directed_edges: int = 0
	var max_affection: float = 0.0
	for a in agents.values():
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


func _recompute_factions() -> void:
	_faction_colors.clear()
	var ids: Array = agents.keys()
	if ids.is_empty():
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
	var palette_i: int = 0
	for root in roots:
		var members: Array = groups[root]
		if members.size() < 2:
			for mid in members:
				_faction_colors[mid] = FACTION_LONER_COLOR
		else:
			var c: Color = FACTION_PALETTE[palette_i % FACTION_PALETTE.size()]
			palette_i += 1
			for mid in members:
				_faction_colors[mid] = c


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
		if a.id == exclude_id:
			continue
		var d: float = from.distance_squared_to(a.position)
		if d < best_dist:
			best_dist = d
			best_id = a.id
	return best_id


func find_build_site_for_agent(agent_id: int) -> int:
	# Prefer a site this agent contributed to
	for s in build_sites.values():
		if not s.complete and agent_id in s.contributors:
			return s.id
	# Otherwise nearest incomplete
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
	if s.wood_contributed >= s.wood_needed:
		s.complete = true
		var names := PackedStringArray()
		for c_id in s.contributors:
			names.append(agents[c_id].agent_name)
		print("Shelter ", s.id, " completed by ", ", ".join(names))
		# Visual: tint the build site green
		if s.node != null:
			var mesh_inst: MeshInstance3D = s.node.find_child("MeshInstance3D", true, false) as MeshInstance3D
			if mesh_inst and mesh_inst.mesh:
				var mat: StandardMaterial3D = StandardMaterial3D.new()
				mat.albedo_color = Color(0.3, 0.9, 0.3)
				mesh_inst.material_override = mat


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
		return agents[id].position
	return null


func get_build_site_position(id: int):
	if build_sites.has(id):
		return build_sites[id].position
	return null


func get_agent_data(id: int) -> AgentData:
	if agents.has(id):
		return agents[id]
	return null

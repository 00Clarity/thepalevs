class_name AgentBody
extends CharacterBody3D

## The visual/physical body of an agent. Holds a reference to AgentData.
## In v1 every AgentData has a body. In v2 bodies despawn when far from player.

@export var move_speed: float = 3.5

var data: AgentData
var nav_agent: NavigationAgent3D
var world: WorldManager
var action_timer: float = 0.0
const ACTION_INTERVAL: float = 0.5

var mesh_instance: MeshInstance3D
var body_material: StandardMaterial3D
var tint_timer: float = 0.0
const TINT_INTERVAL: float = 1.0


func initialize(agent_data: AgentData, world_ref: WorldManager) -> void:
	data = agent_data
	world = world_ref
	global_position = data.position

	mesh_instance = find_child("MeshInstance3D", false, false) as MeshInstance3D
	if mesh_instance != null:
		body_material = StandardMaterial3D.new()
		body_material.metallic = 0.15
		body_material.roughness = 0.55
		mesh_instance.material_override = body_material
		update_faction_visual()

	# Create NavigationAgent3D child for pathfinding
	nav_agent = NavigationAgent3D.new()
	nav_agent.path_desired_distance = 0.5
	nav_agent.target_desired_distance = 1.0
	add_child(nav_agent)


func update_faction_visual() -> void:
	if body_material == null or world == null or data == null:
		return
	body_material.albedo_color = world.get_faction_color(data.id)


func _physics_process(delta: float) -> void:
	if data == null:
		return

	# Sync position back to logical state
	data.position = global_position

	# Decay needs (tuned for compressed time: ~1 game minute per real second)
	data.hunger = max(0.0, data.hunger - delta * 2.0)
	data.rest = max(0.0, data.rest - delta * 1.5)
	data.social = max(0.0, data.social - delta * 1.8)

	# Periodically re-evaluate what to do
	action_timer += delta
	if action_timer >= ACTION_INTERVAL:
		action_timer = 0.0
		reevaluate_action()

	tint_timer += delta
	if tint_timer >= TINT_INTERVAL:
		tint_timer = 0.0
		update_faction_visual()

	execute_current_action(delta)
	move_along_path(delta)


func reevaluate_action() -> void:
	var choice: Dictionary = UtilityAI.choose_action(data, world)
	data.current_action = choice.action
	data.current_target_id = choice.target_id
	print(data.agent_name, " -> ", choice.action)

	match choice.action:
		"gather":
			var pos = world.get_resource_position(choice.target_id)
			if pos != null:
				nav_agent.target_position = pos
		"socialize":
			var pos = world.get_agent_position(choice.target_id)
			if pos != null:
				nav_agent.target_position = pos
		"build":
			var pos = world.get_build_site_position(choice.target_id)
			if pos != null:
				nav_agent.target_position = pos
		"wander":
			var wander_target: Vector3 = global_position + Vector3(
				randf_range(-10.0, 10.0), 0, randf_range(-10.0, 10.0)
			)
			nav_agent.target_position = wander_target
		"rest", "eat":
			nav_agent.target_position = global_position


func move_along_path(delta: float) -> void:
	if nav_agent.is_navigation_finished():
		velocity = Vector3.ZERO
		move_and_slide()
		return
	var next_point: Vector3 = nav_agent.get_next_path_position()
	var direction: Vector3 = (next_point - global_position).normalized()
	velocity = direction * move_speed
	move_and_slide()


func execute_current_action(delta: float) -> void:
	match data.current_action:
		"eat":
			if data.carrying == "food":
				data.hunger = min(100.0, data.hunger + 60.0)
				data.carrying = "none"
				data.record_memory("Ate food")
		"rest":
			data.rest = min(100.0, data.rest + delta * 8.0)
		"gather":
			if nav_agent.is_navigation_finished():
				var item: String = world.harvest_resource(data.current_target_id)
				if item != "none":
					data.carrying = item
					data.record_memory("Gathered " + item)
		"socialize":
			if nav_agent.is_navigation_finished():
				var other: AgentData = world.get_agent_data(data.current_target_id)
				if other != null and global_position.distance_to(other.position) < 3.0:
					data.social = min(100.0, data.social + delta * 15.0)
					other.social = min(100.0, other.social + delta * 15.0)
					var bump: float = delta * 15.0
					data.modify_affection(other.id, bump)
					other.modify_affection(data.id, bump)
		"build":
			if nav_agent.is_navigation_finished() and data.carrying == "wood":
				world.contribute_wood_to_build_site(data.current_target_id, data.id)
				data.carrying = "none"
				data.record_memory("Helped build shelter")
				var contributors: Array = world.get_build_site_contributors(data.current_target_id)
				for c_id in contributors:
					if c_id == data.id:
						continue
					data.modify_affection(c_id, 5.0)
					var c: AgentData = world.get_agent_data(c_id)
					if c != null:
						c.modify_affection(data.id, 5.0)

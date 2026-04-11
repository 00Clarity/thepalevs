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

var _base_move_speed: float = 3.5
var _social_debug_cooldown: float = 0.0
var _audit_state_accum: float = 0.0
var _gather_progress: float = 0.0
var _needs_immediate_reeval: bool = false


func initialize(agent_data: AgentData, world_ref: WorldManager) -> void:
	data = agent_data
	world = world_ref
	global_position = data.position
	_base_move_speed = move_speed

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
	if not data.is_alive:
		return

	data.age += delta
	if data.age > data.max_age:
		world.start_agent_death(data.id, true)
		return

	if not data.elderly_debuff_applied and data.age > data.max_age * 0.7:
		data.elderly_debuff_applied = true
		data.max_health *= 0.8
		data.health = minf(data.health, data.max_health)
		_base_move_speed *= 0.8
		if SimAuditLog.level >= SimAuditLog.Level.FULL:
			SimAuditLog.log_custom_full(
				"elderly_debuff",
				{"agent_id": data.id, "agent": data.agent_name, "age": data.age, "max_age": data.max_age}
			)

	move_speed = _base_move_speed

	# Sync position back to logical state
	data.position = global_position

	# Decay needs (tuned for compressed time: ~1 game minute per real second)
	var need_decay: float = world.get_need_decay_multiplier_for_agent(data)
	data.hunger = max(0.0, data.hunger - delta * 0.4 * need_decay)
	data.rest = max(0.0, data.rest - delta * 1.5 * need_decay)
	data.social = max(0.0, data.social - delta * 1.8 * need_decay)

	if data.hunger <= WorldManager.STARVATION_HUNGER_THRESHOLD:
		data.hunger_critical_time += delta
		if data.hunger_critical_time >= WorldManager.STARVATION_TIME_LIMIT:
			world.start_agent_death(data.id, true, "starvation")
			return
	else:
		data.hunger_critical_time = 0.0

	if data.commitment_interrupt_attack:
		data.commitment_interrupt_attack = false
		if data.current_action_commitment_remaining > 0.0:
			_commitment_emergency_cancel("attacked")

	if data.current_action_commitment_remaining > 0.0:
		if data.hunger < 20.0:
			_commitment_emergency_cancel("hunger_critical")
		elif data.rest < 15.0:
			_commitment_emergency_cancel("rest_critical")
		elif not world.is_agent_commitment_target_valid(data):
			_commitment_emergency_cancel("invalid_target")

	if data.current_action_commitment_remaining > 0.0:
		data.current_action_commitment_remaining = maxf(0.0, data.current_action_commitment_remaining - delta)
		if data.current_action_commitment_remaining <= 0.0:
			world.clear_hunt_reservation_for_agent(data.id)
			world.clear_resource_reservation_for_agent(data.id)

	if SimAuditLog.level >= SimAuditLog.Level.FULL:
		_audit_state_accum += delta
		while _audit_state_accum >= 1.0:
			_audit_state_accum -= 1.0
			SimAuditLog.log_state_tick(
				data.id,
				data.agent_name,
				data.hunger,
				data.rest,
				data.social,
				data.health,
				data.carrying,
				data.faction_id,
				data.hunger_critical_time,
				data.current_action,
				data.current_target_id,
				data.position,
				world.get_gather_speed_multiplier(data)
			)

	# Periodically re-evaluate what to do (skipped while action commitment active)
	action_timer += delta
	if _needs_immediate_reeval:
		_needs_immediate_reeval = false
		action_timer = 0.0
		reevaluate_action()
	elif action_timer >= ACTION_INTERVAL:
		action_timer = 0.0
		if data.current_action_commitment_remaining <= 0.0:
			reevaluate_action()

	tint_timer += delta
	if tint_timer >= TINT_INTERVAL:
		tint_timer = 0.0
		update_faction_visual()

	execute_current_action(delta)
	move_along_path(delta)


func _commitment_emergency_cancel(reason: String) -> void:
	if data.current_action_commitment_remaining <= 0.0:
		return
	data.current_action_commitment_remaining = 0.0
	world.clear_hunt_reservation_for_agent(data.id)
	world.clear_resource_reservation_for_agent(data.id)
	world.log_commitment_override(data.agent_name, data.id, reason)
	_needs_immediate_reeval = true


func reevaluate_action() -> void:
	if data.current_action != "gather":
		_gather_progress = 0.0
	var prev_action: String = data.current_action
	var prev_target: int = data.current_target_id
	var choice: Dictionary = UtilityAI.choose_action(data, world)
	var na: String = choice.action
	var nt: int = int(choice.target_id)
	if prev_action == "gather" and prev_target >= 0 and (na != "gather" or nt != prev_target):
		world.release_resource_reservation_for_agent_on_resource(data.id, prev_target)
	data.withdraw_kind = str(choice.get("withdraw_kind", "")) if na == "withdraw" else ""
	if na != data.current_action:
		_gather_progress = 0.0
	if SimAuditLog.level >= SimAuditLog.Level.FULL:
		if na != data.current_action or nt != data.current_target_id:
			SimAuditLog.log_action_change(
				data.id, data.agent_name, data.current_action, data.current_target_id, na, nt
			)
	data.current_action = na
	data.current_target_id = nt

	if na == "hunt" or na == "build" or na == "craft" or na == "deposit" or na == "withdraw":
		# Avoid commitment when already in crisis — would cancel next frame and fight utility every tick.
		if data.hunger >= 20.0 and data.rest >= 15.0:
			data.current_action_commitment_remaining = WorldManager.ACTION_COMMITMENT_DURATION_SEC
			if na == "hunt" and nt >= 0:
				world.reserve_hunt_target(nt, data.id)
		else:
			data.current_action_commitment_remaining = 0.0
			world.clear_hunt_reservation_for_agent(data.id)
			world.clear_resource_reservation_for_agent(data.id)
	else:
		data.current_action_commitment_remaining = 0.0
		world.clear_hunt_reservation_for_agent(data.id)
		world.clear_resource_reservation_for_agent(data.id)

	match na:
		"gather":
			var pos: Vector3 = world.get_resource_position(nt)
			if pos != Vector3.ZERO:
				nav_agent.target_position = pos
		"socialize":
			var pos = world.get_agent_position(nt)
			if pos != null:
				nav_agent.target_position = pos
		"build":
			var pos = world.get_build_site_position(nt)
			if pos != null:
				nav_agent.target_position = pos
		"wander":
			var wander_target: Vector3 = global_position + Vector3(
				randf_range(-10.0, 10.0), 0, randf_range(-10.0, 10.0)
			)
			wander_target.y = global_position.y
			wander_target = world.clamp_position_xz_to_play_area(wander_target)
			nav_agent.target_position = wander_target
		"rest", "eat":
			nav_agent.target_position = global_position
		"attack":
			var pos_a = world.get_agent_position(nt)
			if pos_a != null:
				nav_agent.target_position = pos_a
		"attack_wall":
			var wp = world.get_wall_position(nt)
			if wp != null:
				nav_agent.target_position = wp as Vector3
		"hunt":
			var ap = world.get_animal_position(nt)
			if ap != null:
				nav_agent.target_position = ap as Vector3
		"deposit", "craft":
			var bsp = world.get_build_site_position(nt)
			if bsp != null:
				nav_agent.target_position = bsp
		"withdraw":
			var wsp = world.get_build_site_position(nt)
			if wsp != null:
				nav_agent.target_position = wsp


func play_death_visual() -> void:
	set_physics_process(false)
	collision_layer = 0
	collision_mask = 0
	for ch in get_children():
		if ch is CollisionShape3D:
			(ch as CollisionShape3D).disabled = true
	var tw: Tween = create_tween()
	tw.set_parallel(true)
	tw.tween_property(self, "scale", Vector3(0.01, 0.01, 0.01), 0.5).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	if body_material != null:
		var c0: Color = body_material.albedo_color
		body_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		tw.tween_method(
			func (alpha: float) -> void:
				body_material.albedo_color = Color(c0.r, c0.g, c0.b, alpha),
			c0.a, 0.0, 0.5
		)
	tw.chain().tween_callback(queue_free)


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
				world.log_debug_event("eat", "%s ate food" % data.agent_name)
			elif data.carrying == "food_rich":
				data.hunger = min(100.0, data.hunger + 88.0)
				data.carrying = "none"
				data.record_memory("Ate rich game")
				world.log_debug_event("eat", "%s ate game (rich)" % data.agent_name)
		"rest":
			data.rest = min(100.0, data.rest + delta * 8.0)
		"gather":
			var target_pos: Vector3 = world.get_resource_position(data.current_target_id)
			var at_target: bool = target_pos != Vector3.ZERO and global_position.distance_to(target_pos) <= 2.5
			if nav_agent.is_navigation_finished() and at_target:
				var spd: float = world.get_gather_speed_multiplier(data)
				_gather_progress += delta * spd
				if _gather_progress >= 1.0:
					_gather_progress = 0.0
					world.log_debug_event(
						"gather",
						"agent_at_harvest name=%s apos=(%.1f,%.1f) target=%d" % [data.agent_name, global_position.x, global_position.z, data.current_target_id]
					)
					var item: String = world.harvest_resource(data.current_target_id)
					if item != "none":
						data.carrying = item
						data.record_memory("Gathered " + item)
						world.log_debug_event("gather", "%s gathered %s" % [data.agent_name, item])
					else:
						world.clear_resource_reservation_for_agent(data.id)
		"hunt":
			if nav_agent.is_navigation_finished():
				var apos = world.get_animal_position(data.current_target_id)
				if apos != null and global_position.distance_to(apos as Vector3) <= 14.0:
					world.apply_melee_to_animal(data.id, data.current_target_id)
		"deposit":
			if nav_agent.is_navigation_finished():
				if world.is_completed_storehouse_site(data.current_target_id):
					if world.try_deposit_to_storehouse(data.id, data.current_target_id):
						data.record_memory("Deposited at storehouse")
				elif world.try_deposit_stash_at_workshop(data.id, data.current_target_id):
					data.record_memory("Deposited at workshop")
		"withdraw":
			if nav_agent.is_navigation_finished() and data.withdraw_kind != "":
				if world.try_withdraw_from_storehouse(data.id, data.current_target_id, data.withdraw_kind):
					data.record_memory("Withdrew " + data.withdraw_kind)
		"craft":
			if nav_agent.is_navigation_finished():
				world.advance_craft(data.id, data.current_target_id, delta)
		"socialize":
			_social_debug_cooldown -= delta
			if nav_agent.is_navigation_finished():
				var other: AgentData = world.get_agent_data(data.current_target_id)
				if other != null and global_position.distance_to(other.position) < 3.0:
					if _social_debug_cooldown <= 0.0:
						world.log_debug_event("social", "%s ↔ %s socialize" % [data.agent_name, other.agent_name])
						_social_debug_cooldown = 2.0
					data.social = min(100.0, data.social + delta * 15.0)
					other.social = min(100.0, other.social + delta * 15.0)
					var bump: float = delta * 15.0
					if (
						data.faction_id != other.faction_id
						and not world.is_bandit_agent(data)
						and not world.is_bandit_agent(other)
					):
						bump *= 0.3
					data.modify_affection(other.id, bump)
					other.modify_affection(data.id, bump)
		"build":
			if nav_agent.is_navigation_finished():
				world.contribute_wood_to_build_site(data.current_target_id, data.id)
				data.record_memory("Helped build site")
				var contributors: Array = world.get_build_site_contributors(data.current_target_id)
				for c_id in contributors:
					if c_id == data.id:
						continue
					data.modify_affection(c_id, 5.0)
					var c: AgentData = world.get_agent_data(c_id)
					if c != null:
						c.modify_affection(data.id, 5.0)
		"attack":
			if nav_agent.is_navigation_finished():
				var other: AgentData = world.get_agent_data(data.current_target_id)
				if other != null and global_position.distance_to(other.position) <= 15.0:
					world.apply_melee_attack(data.id, data.current_target_id)
		"attack_wall":
			if nav_agent.is_navigation_finished():
				var wp = world.get_wall_position(data.current_target_id)
				if wp != null and global_position.distance_to(wp as Vector3) <= 15.0:
					world.apply_wall_attack(data.id, data.current_target_id)

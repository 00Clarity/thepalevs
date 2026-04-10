extends SimAnimal

## Deer: wanders, flees agents within flee_radius, reports damage to WorldManager.

@export var flee_radius: float = 10.0
@export var wander_speed: float = 1.2
@export var flee_speed: float = 4.5

var _wander_timer: float = 0.0
var _wander_target: Vector3 = Vector3.ZERO


func setup_wm(world_ref: WorldManager, id: int) -> void:
	world = world_ref
	animal_id = id
	_wander_target = global_position


func _ready() -> void:
	_wander_target = global_position


func _physics_process(delta: float) -> void:
	if world == null or animal_id < 0:
		return
	if not world.is_animal_alive(animal_id):
		return
	var nearest_d_sq: float = world.get_min_alive_agent_dist_sq_to(global_position)
	var flee: bool = nearest_d_sq <= flee_radius * flee_radius
	if flee:
		var nearest_pos: Vector3 = world.get_nearest_alive_agent_position_to(global_position)
		var away: Vector3 = global_position - nearest_pos
		away.y = 0.0
		if away.length_squared() > 0.0001:
			velocity = away.normalized() * flee_speed
		else:
			velocity = Vector3(randf() - 0.5, 0.0, randf() - 0.5).normalized() * flee_speed
	else:
		_wander_timer -= delta
		if _wander_timer <= 0.0:
			_wander_timer = randf_range(1.5, 4.0)
			_wander_target = global_position + Vector3(randf_range(-8.0, 8.0), 0.0, randf_range(-8.0, 8.0))
		var to_t: Vector3 = _wander_target - global_position
		to_t.y = 0.0
		if to_t.length() > 0.6:
			velocity = to_t.normalized() * wander_speed
		else:
			velocity = Vector3.ZERO
	move_and_slide()
	world.update_animal_position(animal_id, global_position)


func apply_damage_from_agent(amount: float, attacker_agent_id: int) -> void:
	if world != null and animal_id >= 0:
		world.damage_animal(animal_id, amount, attacker_agent_id)

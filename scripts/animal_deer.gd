extends SimAnimal

## Deer: wanders, flees agents within flee_radius, reports damage to WorldManager.
## Locomotion cycles sprint → rest → slow (each phase 3–4s) so hunters can close during rest/slow.
## Position is clamped to WorldManager play area so deer stay on the plane.

enum _LocoPhase { SPRINT, REST, SLOW }

@export var flee_radius: float = 10.0
@export var wander_speed: float = 1.2
@export var wander_slow_speed: float = 0.4
@export var flee_speed: float = 4.5
@export var flee_slow_speed: float = 1.2
@export var phase_duration_min: float = 3.0
@export var phase_duration_max: float = 4.0

var _wander_target: Vector3 = Vector3.ZERO
var _wander_retarget_timer: float = 0.0
var _wander_phase: _LocoPhase = _LocoPhase.SPRINT
var _wander_phase_timer: float = 0.0
var _flee_phase: _LocoPhase = _LocoPhase.SPRINT
var _flee_phase_timer: float = 0.0
var _was_fleeing: bool = false


func setup_wm(world_ref: WorldManager, id: int) -> void:
	world = world_ref
	animal_id = id
	_wander_target = _clamp_pos(global_position)
	_wander_retarget_timer = randf_range(1.5, 4.0)
	_start_wander_phase(_LocoPhase.SPRINT)


func _ready() -> void:
	_wander_target = global_position


func _phase_duration() -> float:
	return randf_range(phase_duration_min, phase_duration_max)


func _start_wander_phase(p: _LocoPhase) -> void:
	_wander_phase = p
	_wander_phase_timer = _phase_duration()


func _start_flee_phase(p: _LocoPhase) -> void:
	_flee_phase = p
	_flee_phase_timer = _phase_duration()


func _advance_phase(p: _LocoPhase) -> _LocoPhase:
	match p:
		_LocoPhase.SPRINT:
			return _LocoPhase.REST
		_LocoPhase.REST:
			return _LocoPhase.SLOW
		_:
			return _LocoPhase.SPRINT


func _clamp_pos(p: Vector3) -> Vector3:
	if world == null:
		return p
	return world.clamp_position_xz_to_play_area(p)


func _pick_wander_target() -> void:
	var raw: Vector3 = global_position + Vector3(randf_range(-8.0, 8.0), 0.0, randf_range(-8.0, 8.0))
	_wander_target = _clamp_pos(raw)


func _physics_process(delta: float) -> void:
	if world == null or animal_id < 0:
		return
	if not world.is_animal_alive(animal_id):
		return

	var nearest_d_sq: float = world.get_min_alive_agent_dist_sq_to(global_position)
	var fleeing: bool = nearest_d_sq <= flee_radius * flee_radius

	if fleeing:
		if not _was_fleeing:
			_was_fleeing = true
			_start_flee_phase(_LocoPhase.SPRINT)
		_flee_phase_timer -= delta
		if _flee_phase_timer <= 0.0:
			_flee_phase = _advance_phase(_flee_phase)
			_flee_phase_timer = _phase_duration()

		var nearest_pos: Vector3 = world.get_nearest_alive_agent_position_to(global_position)
		var away: Vector3 = global_position - nearest_pos
		away.y = 0.0
		if away.length_squared() <= 0.0001:
			away = Vector3(randf() - 0.5, 0.0, randf() - 0.5)
		var dir: Vector3 = away.normalized()

		var flee_rate: float = 0.0
		match _flee_phase:
			_LocoPhase.SPRINT:
				flee_rate = flee_speed
			_LocoPhase.SLOW:
				flee_rate = flee_slow_speed
			_:
				flee_rate = 0.0
		velocity = dir * flee_rate
	else:
		if _was_fleeing:
			_was_fleeing = false
			_start_wander_phase(_LocoPhase.SLOW)

		_wander_phase_timer -= delta
		if _wander_phase_timer <= 0.0:
			_wander_phase = _advance_phase(_wander_phase)
			_wander_phase_timer = _phase_duration()

		_wander_retarget_timer -= delta
		if _wander_retarget_timer <= 0.0:
			_wander_retarget_timer = randf_range(1.5, 4.0)
			_pick_wander_target()

		var to_t: Vector3 = _wander_target - global_position
		to_t.y = 0.0
		var wander_rate: float = 0.0
		match _wander_phase:
			_LocoPhase.SPRINT:
				wander_rate = wander_speed
			_LocoPhase.SLOW:
				wander_rate = wander_slow_speed
			_:
				wander_rate = 0.0
		if to_t.length() > 0.6 and wander_rate > 0.0:
			velocity = to_t.normalized() * wander_rate
		else:
			velocity = Vector3.ZERO

	move_and_slide()
	global_position = _clamp_pos(global_position)
	world.update_animal_position(animal_id, global_position)


func apply_damage_from_agent(amount: float, attacker_agent_id: int) -> void:
	if world != null and animal_id >= 0:
		world.damage_animal(animal_id, amount, attacker_agent_id)

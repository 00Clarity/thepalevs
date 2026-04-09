class_name BuildableWall
extends Node3D

## Faction-built barrier. Segment uses StaticBody3D for nav + combat; gate has mesh only (no collision).

signal wall_destroyed(wall_id: int)

@export var max_health: float = 200.0

var wall_id: int = -1
var faction_id: int = -1
var health: float = 200.0
var world: Node = null
var last_damage_attacker_id: int = -1


func _ready() -> void:
	health = max_health


func take_damage(amount: float, attacker_agent_id: int = -1) -> void:
	if amount <= 0.0:
		return
	if attacker_agent_id >= 0:
		last_damage_attacker_id = attacker_agent_id
	health -= amount
	if health <= 0.0:
		on_destroyed()


func on_destroyed() -> void:
	if world != null and world.has_method("on_wall_destroyed_with_attacker"):
		world.on_wall_destroyed_with_attacker(wall_id, last_damage_attacker_id)
	wall_destroyed.emit(wall_id)
	queue_free()

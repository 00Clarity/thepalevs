class_name AgentData
extends Resource

## Pure logical state of an agent. No scene/node dependencies.
## Lives independently of whether the agent has a body in the world.
## This separation is the most important architectural decision in the project.

# Identity
var id: int = 0
var agent_name: String = ""

# Personality - randomized at spawn, never changes. 0..1 range.
# These bias action scoring so each agent feels different.
var sociability: float = 0.5
var industriousness: float = 0.5
var aggression: float = 0.5
var caution: float = 0.5

# Needs - decay over time. 0 = critical, 100 = fully satisfied.
var hunger: float = 100.0
var rest: float = 100.0
var social: float = 100.0

# Position in world space. Updated by AgentBody when bodied.
var position: Vector3 = Vector3.ZERO

# What the agent is currently doing
var current_action: String = "wander"
var current_target_id: int = -1

# Carrying - simple single-slot inventory for v1. "none" / "food" / "wood"
var carrying: String = "none"

# Relationships - keyed by other agent's id, value is affection (-100..100)
var relationships: Dictionary = {}

## Rate limit for create_build_site eligibility (world_manager.should_start_build_site).
var last_build_site_attempt: float = 0.0

# Memory - last 10 significant events
var memory: Array = []
const MAX_MEMORIES: int = 10


func record_memory(description: String) -> void:
	memory.append({"description": description, "timestamp": Time.get_ticks_msec() / 1000.0})
	while memory.size() > MAX_MEMORIES:
		memory.pop_front()


func get_affection(other_id: int) -> float:
	return relationships.get(other_id, 0.0)


func modify_affection(other_id: int, delta: float) -> void:
	var current: float = get_affection(other_id)
	relationships[other_id] = clamp(current + delta, -100.0, 100.0)

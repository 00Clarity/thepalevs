class_name AgentData
extends Resource

## Pure logical state of an agent. No scene/node dependencies.
## Lives independently of whether the agent has a body in the world.
## This separation is the most important architectural decision in the project.

# Identity
var id: int = 0
var agent_name: String = ""
## Sprint 1: forager, woodcutter, builder, hunter, crafter, warrior, leader, none
var profession: String = "none"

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
## Sim seconds spent consecutively at/below WorldManager.STARVATION_HUNGER_THRESHOLD; reset when fed.
var hunger_critical_time: float = 0.0

# Position in world space. Updated by AgentBody when bodied.
var position: Vector3 = Vector3.ZERO

# Faction: union-find root id when in a multi-agent clique (mutual affection), else -1.
var faction_id: int = -1
var max_health: float = 100.0
var health: float = 100.0
var is_alive: bool = true

# Aging (sim seconds)
var age: float = 0.0
## Lifespan cap; randomized at spawn (typically 180–240s).
var max_age: float = 200.0
## One-shot flags for elderly modifiers
var elderly_debuff_applied: bool = false

# Reproduction (sim seconds)
var last_reproduction_time: float = -10000.0

# Completed shelter this agent treats as home (-1 = none)
var home_site_id: int = -1

# What the agent is currently doing
var current_action: String = "wander"
var current_target_id: int = -1
## Sim seconds remaining for committed multi-step actions (hunt/build/craft/deposit/withdraw); skips utility re-pick while > 0.
var current_action_commitment_remaining: float = 0.0
## Set true when this agent takes melee damage; AgentBody clears commitment on next tick.
var commitment_interrupt_attack: bool = false

# Carrying - simple single-slot inventory for v1. "none" / "food" / "wood" / "food_rich"
var carrying: String = "none"
## Set by UtilityAI when action == "withdraw" (food | wood).
var withdraw_kind: String = ""

# Relationships - keyed by other agent's id, value is affection (-100..100)
var relationships: Dictionary = {}

## Known reputation from witnessed events etc. (-100..100)
var reputation: Dictionary = {}

## Rate limit for create_build_site eligibility (world_manager.should_start_build_site).
var last_build_site_attempt: float = 0.0

## Throttle melee / wall strikes (sim time seconds).
var last_melee_strike_sim_time: float = -1000.0

# Memory - last 10 significant events
var memory: Array = []
const MAX_MEMORIES: int = 10


func record_memory(description: String) -> void:
	memory.append({"description": description, "timestamp": Time.get_ticks_msec() / 1000.0})
	while memory.size() > MAX_MEMORIES:
		memory.pop_front()
	SimAuditLog.log_memory(id, agent_name, description)


func get_affection(other_id: int) -> float:
	return relationships.get(other_id, 0.0)


func modify_affection(other_id: int, delta: float) -> void:
	var current: float = get_affection(other_id)
	var new_val: float = clamp(current + delta, -100.0, 100.0)
	relationships[other_id] = new_val
	var actual: float = new_val - current
	if absf(actual) > 1e-5:
		SimAuditLog.log_affection(id, agent_name, other_id, actual, current, new_val, "")


func get_reputation(target_agent_id: int) -> float:
	return reputation.get(target_agent_id, 0.0)


func modify_reputation(target_agent_id: int, delta: float) -> void:
	var current: float = get_reputation(target_agent_id)
	var new_val: float = clamp(current + delta, -100.0, 100.0)
	reputation[target_agent_id] = new_val
	var actual: float = new_val - current
	if absf(actual) > 1e-5:
		SimAuditLog.log_reputation(id, agent_name, target_agent_id, actual, current, new_val, "")


func has_memory_containing(substr: String) -> bool:
	for entry in memory:
		if entry is Dictionary and entry.has("description"):
			var desc: String = str(entry.description)
			if desc.find(substr) >= 0:
				return true
	return false

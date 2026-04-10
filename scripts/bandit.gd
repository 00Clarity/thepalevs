extends RefCounted

## Hostile externals (faction_id == WorldManager.BANDIT_FACTION_ID) share AgentData + AgentBody
## but use this template instead of civilian spawn rolls. Loaded via preload from WorldManager
## so registration order does not depend on class_name.


static func apply_personality_template(data: AgentData) -> void:
	data.sociability = randf_range(0.1, 0.3)
	data.industriousness = randf_range(0.25, 0.55)
	data.aggression = randf_range(0.8, 1.0)
	data.caution = randf_range(0.25, 0.55)

class_name UtilityAI
extends RefCounted

## Utility AI scorer. For each tick, scores all possible actions and picks the highest.
## Personality biases are applied here - this is where two agents with different
## personalities make different choices in the same situation.


static func choose_action(agent: AgentData, world) -> Dictionary:
	var best: Dictionary = {"action": "wander", "score": 0.0, "target_id": -1}
	if not agent.is_alive:
		return best

	# EAT - only if carrying food
	if agent.carrying == "food":
		var eat_score: float = (100.0 - agent.hunger) * 1.2
		if eat_score > best.score:
			best = {"action": "eat", "score": eat_score, "target_id": -1}

	# GATHER FOOD - if hungry and not carrying
	if agent.carrying == "none":
		var gather_food_score: float = (100.0 - agent.hunger) * (0.6 + agent.industriousness * 0.4)
		var nearest_food: int = world.find_nearest_food_source(agent.position)
		if nearest_food >= 0 and gather_food_score > best.score:
			best = {"action": "gather", "score": gather_food_score, "target_id": nearest_food}

	# GATHER WOOD - lower priority unless build site needs it
	if agent.carrying == "none":
		var wood_score: float
		if world.wood_needed_at_build_site(agent.id):
			wood_score = 50.0 * (0.7 + agent.industriousness * 0.5)
		else:
			wood_score = 15.0 * agent.industriousness
		var has_friend_for_build: bool = false
		for v in agent.relationships.values():
			if v > 20.0:
				has_friend_for_build = true
				break
		if has_friend_for_build and world.has_nearby_incomplete_build_site(agent.position, 30.0):
			wood_score *= 2.0
		var nearest_wood: int = world.find_nearest_wood_source(agent.position)
		if nearest_wood >= 0 and wood_score > best.score:
			best = {"action": "gather", "score": wood_score, "target_id": nearest_wood}

	# REST - rises as rest need falls
	var rest_score: float = (100.0 - agent.rest) * (0.8 + agent.caution * 0.4)
	if rest_score > best.score:
		best = {"action": "rest", "score": rest_score, "target_id": -1}

	# SOCIALIZE - rises as social need falls, sociable agents weight it much higher
	var social_score: float = (100.0 - agent.social) * (0.5 + agent.sociability * 1.0)
	var nearest_agent: int = world.find_nearest_agent(agent.id, agent.position)
	if nearest_agent >= 0 and social_score > best.score:
		best = {"action": "socialize", "score": social_score, "target_id": nearest_agent}

	# ATTACK - cross-faction only; juiced base so combat is visible in short test runs
	if agent.carrying == "none":
		var atk_tid: int = world.find_nearest_attack_target(agent.id, agent.position)
		if atk_tid >= 0:
			var other: AgentData = world.get_agent_data(atk_tid)
			if other != null:
				var grudge_bonus: float = 30.0 if agent.has_memory_containing("Attack") else 0.0
				var atk_score: float = (
					80.0 + (100.0 - other.health) * 0.3 + agent.aggression * 40.0 + grudge_bonus
				)
				if atk_score > best.score:
					best = {"action": "attack", "score": atk_score, "target_id": atk_tid}

	# BUILD - if carrying wood and there's an active build site
	if agent.carrying == "wood":
		var build_site: int = world.find_build_site_for_agent(agent.id)
		if build_site >= 0:
			var build_score: float = 60.0 * (0.7 + agent.industriousness * 0.6)
			if build_score > best.score:
				best = {"action": "build", "score": build_score, "target_id": build_site}

	# WANDER is the floor
	if best.score < 5.0:
		best = {"action": "wander", "score": 5.0, "target_id": -1}

	return best

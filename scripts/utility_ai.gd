class_name UtilityAI
extends RefCounted

## Utility AI scorer. For each tick, scores all possible actions and picks the highest.
## Personality biases are applied here - this is where two agents with different
## personalities make different choices in the same situation.
##
## Leader mimic (+15 when non-leader within 30m of leader) can synchronize raids;
## that emergent coordination may cascade into faction wipes — tune if needed.


static func choose_action(agent: AgentData, world) -> Dictionary:
	var best: Dictionary = {"action": "wander", "score": 0.0, "target_id": -1}
	if not agent.is_alive:
		return best

	var mimic: Dictionary = world.get_leader_action_mimic_bonus(agent)
	var mimic_bonus: float = float(mimic.get("bonus", 0.0))
	var mimic_act: String = str(mimic.get("action", ""))

	# EAT - only if carrying food
	if agent.carrying == "food":
		var eat_score: float = (100.0 - agent.hunger) * 1.2
		if mimic_act == "eat":
			eat_score += mimic_bonus
		if eat_score > best.score:
			best = {"action": "eat", "score": eat_score, "target_id": -1}

	# GATHER FOOD - if hungry and not carrying
	if agent.carrying == "none":
		var gather_food_score: float = (100.0 - agent.hunger) * (0.6 + agent.industriousness * 0.4)
		if mimic_act == "gather":
			gather_food_score += mimic_bonus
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
		if mimic_act == "gather":
			wood_score += mimic_bonus
		var nearest_wood: int = world.find_nearest_wood_source(agent.position)
		if nearest_wood >= 0 and wood_score > best.score:
			best = {"action": "gather", "score": wood_score, "target_id": nearest_wood}

	# REST - stronger near completed home shelter (within 15m)
	var rest_score: float = (100.0 - agent.rest) * (0.8 + agent.caution * 0.4)
	rest_score *= world.get_home_rest_bonus_factor(agent)
	if mimic_act == "rest":
		rest_score += mimic_bonus
	if rest_score > best.score:
		best = {"action": "rest", "score": rest_score, "target_id": -1}

	# SOCIALIZE (cross-faction bonuses when collective inter-faction avg is "fine" or cooperative)
	var social_score: float = (100.0 - agent.social) * (0.5 + agent.sociability * 1.0)
	if mimic_act == "socialize":
		social_score += mimic_bonus
	var nearest_agent: int = world.find_nearest_agent(agent.id, agent.position)
	if nearest_agent >= 0:
		social_score += world.get_inter_faction_social_cooperation_bonus(agent, nearest_agent)
	if nearest_agent >= 0 and social_score > best.score:
		best = {"action": "socialize", "score": social_score, "target_id": nearest_agent}

	# ATTACK agent vs ATTACK wall (wall only when no in-range enemy agent)
	if agent.carrying == "none":
		var atk_tid: int = world.find_nearest_attack_target(agent.id, agent.position)
		var atk_score: float = -1.0
		if atk_tid >= 0:
			var other: AgentData = world.get_agent_data(atk_tid)
			if other != null:
				var grudge_bonus: float = 30.0 if agent.has_memory_containing("Attack") else 0.0
				atk_score = 80.0 + (100.0 - other.health) * 0.3 + agent.aggression * 40.0 + grudge_bonus
				atk_score += world.get_inter_faction_blood_feud_attack_bonus(agent.faction_id, other.faction_id)
				if mimic_act == "attack":
					atk_score += mimic_bonus
				if atk_score > best.score:
					best = {"action": "attack", "score": atk_score, "target_id": atk_tid}

		var wall_tid: int = world.find_nearest_enemy_wall(agent.id, agent.position)
		if wall_tid >= 0 and atk_tid < 0:
			var wscore: float = 36.0 + agent.aggression * 22.0
			if mimic_act == "attack_wall":
				wscore += mimic_bonus
			if wscore > best.score:
				best = {"action": "attack_wall", "score": wscore, "target_id": wall_tid}

	# BUILD - if carrying wood and there's an active build site
	if agent.carrying == "wood":
		var build_site: int = world.find_build_site_for_agent(agent.id)
		if build_site >= 0:
			var build_score: float = 60.0 * (0.7 + agent.industriousness * 0.6)
			build_score += world.get_inter_faction_build_cooperation_bonus(agent, build_site)
			if mimic_act == "build":
				build_score += mimic_bonus
			if build_score > best.score:
				best = {"action": "build", "score": build_score, "target_id": build_site}

	# WANDER is the floor
	if best.score < 5.0:
		best = {"action": "wander", "score": 5.0, "target_id": -1}

	return best

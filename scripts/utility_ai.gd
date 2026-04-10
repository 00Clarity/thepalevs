class_name UtilityAI
extends RefCounted

## Utility AI scorer. Personality + profession (1.5× primary category) + Sprint 1 hunt/craft/deposit.


static func _profession_category_multiplier(agent: AgentData, category: String) -> float:
	match agent.profession:
		"forager":
			return 1.5 if category == "gather_food" else 1.0
		"woodcutter":
			return 1.5 if category == "gather_wood" else 1.0
		"builder":
			return 1.5 if category == "build" else 1.0
		"hunter":
			return 1.5 if category == "hunt" else 1.0
		"crafter":
			return 1.5 if category == "craft" else 1.0
		"warrior":
			return 1.5 if category == "attack" else 1.0
		"leader":
			return 1.5 if category == "socialize" else 1.0
		_:
			return 1.0


static func _choose_bandit(agent: AgentData, world) -> Dictionary:
	var best: Dictionary = {"action": "wander", "score": 0.0, "target_id": -1}
	var mimic: Dictionary = world.get_leader_action_mimic_bonus(agent)
	var mimic_bonus: float = float(mimic.get("bonus", 0.0))
	var mimic_act: String = str(mimic.get("action", ""))
	if agent.carrying == "food" or agent.carrying == "food_rich":
		var eat_score: float = (100.0 - agent.hunger) * 1.2
		if mimic_act == "eat":
			eat_score += mimic_bonus
		best = {"action": "eat", "score": eat_score, "target_id": -1}
	var rest_score: float = (100.0 - agent.rest) * 0.85
	rest_score *= world.get_home_rest_bonus_factor(agent)
	if mimic_act == "rest":
		rest_score += mimic_bonus
	if rest_score > best.score:
		best = {"action": "rest", "score": rest_score, "target_id": -1}
	var atk_tid: int = world.find_nearest_attack_target(agent.id, agent.position)
	if atk_tid >= 0:
		var other: AgentData = world.get_agent_data(atk_tid)
		if other != null:
			var atk_score: float = 88.0 + (100.0 - other.health) * 0.25 + agent.aggression * 48.0
			atk_score += world.get_inter_faction_blood_feud_attack_bonus(agent.faction_id, other.faction_id)
			if mimic_act == "attack":
				atk_score += mimic_bonus
			if atk_score > best.score:
				best = {"action": "attack", "score": atk_score, "target_id": atk_tid}
	var wall_tid: int = world.find_nearest_enemy_wall(agent.id, agent.position)
	if wall_tid >= 0 and atk_tid < 0:
		var wscore: float = 40.0 + agent.aggression * 24.0
		if mimic_act == "attack_wall":
			wscore += mimic_bonus
		if wscore > best.score:
			best = {"action": "attack_wall", "score": wscore, "target_id": wall_tid}
	if best.score < 5.0:
		best = {"action": "wander", "score": 5.0, "target_id": -1}
	return best


static func choose_action(agent: AgentData, world) -> Dictionary:
	var best: Dictionary = {"action": "wander", "score": 0.0, "target_id": -1}
	if not agent.is_alive:
		return best
	if world.is_bandit_agent(agent):
		return _choose_bandit(agent, world)

	var mimic: Dictionary = world.get_leader_action_mimic_bonus(agent)
	var mimic_bonus: float = float(mimic.get("bonus", 0.0))
	var mimic_act: String = str(mimic.get("action", ""))

	if agent.carrying == "food" or agent.carrying == "food_rich":
		var eat_score: float = (100.0 - agent.hunger) * 1.2
		if mimic_act == "eat":
			eat_score += mimic_bonus
		if eat_score > best.score:
			best = {"action": "eat", "score": eat_score, "target_id": -1}

	if agent.profession == "crafter" and agent.carrying == "none" and agent.faction_id >= 0:
		var craft_ws: int = world.find_nearest_completed_workshop_for_faction(agent, agent.position)
		if craft_ws >= 0 and world.workshop_has_craftable_recipe(craft_ws):
			var craft_score: float = 72.0 + agent.industriousness * 28.0
			craft_score *= _profession_category_multiplier(agent, "craft")
			if mimic_act == "craft":
				craft_score += mimic_bonus
			if craft_score > best.score:
				best = {"action": "craft", "score": craft_score, "target_id": craft_ws}

	if agent.faction_id >= 0 and (agent.carrying == "wood" or agent.carrying == "food"):
		var dep_ws: int = world.find_nearest_completed_workshop_for_faction(agent, agent.position)
		if dep_ws >= 0:
			var dep_score: float = 54.0 + agent.industriousness * 20.0
			if agent.profession == "crafter":
				dep_score *= 1.35
			if mimic_act == "deposit":
				dep_score += mimic_bonus
			if dep_score > best.score:
				best = {"action": "deposit", "score": dep_score, "target_id": dep_ws}

	if agent.carrying == "none":
		var hunt_tid: int = world.find_nearest_huntable_animal(agent.position, 52.0)
		if hunt_tid >= 0:
			var hunt_score: float = 38.0 + agent.aggression * 32.0 + (100.0 - agent.hunger) * 0.35
			hunt_score *= _profession_category_multiplier(agent, "hunt")
			var mean_h: float = world.get_faction_mean_hunger(agent.faction_id)
			if mean_h < 48.0:
				hunt_score += 40.0
			if mimic_act == "hunt":
				hunt_score += mimic_bonus
			if hunt_score > best.score:
				best = {"action": "hunt", "score": hunt_score, "target_id": hunt_tid}

	if agent.carrying == "none":
		var gather_food_score: float = (100.0 - agent.hunger) * (0.6 + agent.industriousness * 0.4)
		gather_food_score *= _profession_category_multiplier(agent, "gather_food")
		if mimic_act == "gather":
			gather_food_score += mimic_bonus
		var nearest_food: int = world.find_nearest_food_source(agent.position)
		if nearest_food >= 0 and gather_food_score > best.score:
			best = {"action": "gather", "score": gather_food_score, "target_id": nearest_food}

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
		wood_score *= _profession_category_multiplier(agent, "gather_wood")
		if mimic_act == "gather":
			wood_score += mimic_bonus
		var nearest_wood: int = world.find_nearest_wood_source(agent.position)
		if nearest_wood >= 0 and wood_score > best.score:
			best = {"action": "gather", "score": wood_score, "target_id": nearest_wood}

	var rest_score: float = (100.0 - agent.rest) * (0.8 + agent.caution * 0.4)
	rest_score *= world.get_home_rest_bonus_factor(agent)
	if mimic_act == "rest":
		rest_score += mimic_bonus
	if rest_score > best.score:
		best = {"action": "rest", "score": rest_score, "target_id": -1}

	var social_score: float = (100.0 - agent.social) * (0.5 + agent.sociability * 1.0)
	social_score *= _profession_category_multiplier(agent, "socialize")
	if mimic_act == "socialize":
		social_score += mimic_bonus
	var nearest_agent: int = world.find_nearest_agent(agent.id, agent.position)
	if nearest_agent >= 0:
		social_score += world.get_inter_faction_social_cooperation_bonus(agent, nearest_agent)
	if nearest_agent >= 0 and social_score > best.score:
		best = {"action": "socialize", "score": social_score, "target_id": nearest_agent}

	if agent.carrying == "none":
		var atk_tid2: int = world.find_nearest_attack_target(agent.id, agent.position)
		var atk_score2: float = -1.0
		if atk_tid2 >= 0:
			var other2: AgentData = world.get_agent_data(atk_tid2)
			if other2 != null:
				var grudge_bonus: float = 30.0 if agent.has_memory_containing("Attack") else 0.0
				atk_score2 = 80.0 + (100.0 - other2.health) * 0.3 + agent.aggression * 40.0 + grudge_bonus
				atk_score2 += world.get_inter_faction_blood_feud_attack_bonus(agent.faction_id, other2.faction_id)
				atk_score2 *= _profession_category_multiplier(agent, "attack")
				if mimic_act == "attack":
					atk_score2 += mimic_bonus
				if atk_score2 > best.score:
					best = {"action": "attack", "score": atk_score2, "target_id": atk_tid2}

		var wall_tid2: int = world.find_nearest_enemy_wall(agent.id, agent.position)
		if wall_tid2 >= 0 and atk_tid2 < 0:
			var wscore2: float = 36.0 + agent.aggression * 22.0
			if mimic_act == "attack_wall":
				wscore2 += mimic_bonus
			if wscore2 > best.score:
				best = {"action": "attack_wall", "score": wscore2, "target_id": wall_tid2}

	if agent.carrying == "wood":
		var build_site: int = world.find_build_site_for_agent(agent.id)
		if build_site >= 0:
			var build_score: float = 60.0 * (0.7 + agent.industriousness * 0.6)
			build_score *= _profession_category_multiplier(agent, "build")
			build_score += world.get_inter_faction_build_cooperation_bonus(agent, build_site)
			if mimic_act == "build":
				build_score += mimic_bonus
			if build_score > best.score:
				best = {"action": "build", "score": build_score, "target_id": build_site}

	if best.score < 5.0:
		best = {"action": "wander", "score": 5.0, "target_id": -1}

	return best

extends Node
class_name WorldManagerEconomy

var wm: WorldManager

func setup(main: WorldManager) -> void:
	wm = main

func get_home_rest_bonus_factor(agent: AgentData) -> float:
	if agent.home_site_id < 0 or not wm.build_sites.has(agent.home_site_id):
		return 1.0
	var s: Dictionary = wm.build_sites[agent.home_site_id]
	if not s.get("complete", false):
		return 1.0
	var p: Vector3 = s.position as Vector3
	if agent.position.distance_to(p) <= 15.0:
		return 2.0
	return 1.0



func get_faction_mean_hunger(fid: int) -> float:
	if fid < 0:
		return 55.0
	var sum: float = 0.0
	var n: int = 0
	for a in wm.agents.values():
		if a.is_alive and a.faction_id == fid:
			sum += a.hunger
			n += 1
	if n == 0:
		return 55.0
	return sum / float(n)



func get_faction_weapon_stock(fid: int) -> int:
	if fid < 0:
		return 0
	return get_faction_store_total(fid, "weapons")



func get_gather_speed_multiplier(agent: AgentData) -> float:
	if agent.faction_id < 0:
		return 1.0
	if get_faction_store_total(agent.faction_id, "tools") > 0:
		return 1.3
	return 1.0



func get_need_decay_multiplier_for_agent(agent: AgentData) -> float:
	if agent.faction_id < 0:
		return 1.0
	if get_faction_store_total(agent.faction_id, "clothing") > 0:
		return 0.8
	return 1.0



func _build_site_matches_faction(s: Dictionary, fid: int) -> bool:
	if fid < 0:
		return false
	if int(s.get("owner_faction_id", -1)) == fid:
		return true
	if int(s.get("starter_faction_id", -1)) == fid:
		return true
	for c_id in s.contributors:
		if wm.agents.has(c_id) and (wm.agents[c_id] as AgentData).faction_id == fid:
			return true
	return false



func _empty_store_inv() -> Dictionary:
	return {"food": 0, "wood": 0, "tools": 0, "weapons": 0, "clothing": 0}



func _empty_store_reserved() -> Dictionary:
	return {"food": 0, "wood": 0, "tools": 0, "weapons": 0, "clothing": 0}



func _ensure_site_store_reserved(s: Dictionary) -> void:
	if not s.has("store_reserved") or not (s.get("store_reserved") is Dictionary):
		s["store_reserved"] = _empty_store_reserved()



func _storehouse_unreserved_amount(s: Dictionary, key: String) -> int:
	if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
		return 0
	var inv: Dictionary = s.get("store_inv", {}) as Dictionary
	var have: int = int(inv.get(key, 0))
	_ensure_site_store_reserved(s)
	var res: Dictionary = s.get("store_reserved", {}) as Dictionary
	var rsv: int = int(res.get(key, 0))
	return maxi(0, have - rsv)



func get_faction_store_unreserved_total(fid: int, key: String) -> int:
	if fid < 0:
		return 0
	var sum: int = 0
	for s in wm.build_sites.values():
		if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
			continue
		if not _build_site_matches_faction(s, fid):
			continue
		sum += _storehouse_unreserved_amount(s, key)
	return sum



func count_living_faction_members(fid: int) -> int:
	var n: int = 0
	for a in wm.agents.values():
		if a.is_alive and a.faction_id == fid:
			n += 1
	return n



func faction_has_completed_storehouse(fid: int) -> bool:
	if fid < 0:
		return false
	for s in wm.build_sites.values():
		if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
			continue
		if _build_site_matches_faction(s, fid):
			return true
	return false



func faction_has_incomplete_storehouse(fid: int) -> bool:
	if fid < 0:
		return false
	for s in wm.build_sites.values():
		if s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
			continue
		if _build_site_matches_faction(s, fid):
			return true
	return false



func should_start_storehouse(agent: AgentData) -> bool:
	if wm.is_bandit_agent(agent) or agent.faction_id < 0:
		return false
	if count_living_faction_members(agent.faction_id) < WorldManager.FACTION_MIN_MEMBERS_FOR_STOREHOUSE:
		return false
	if faction_has_completed_storehouse(agent.faction_id) or faction_has_incomplete_storehouse(agent.faction_id):
		return false
	return true



func get_faction_store_total(fid: int, key: String) -> int:
	if fid < 0:
		return 0
	var sum: int = 0
	for s in wm.build_sites.values():
		if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
			continue
		if not _build_site_matches_faction(s, fid):
			continue
		var inv: Dictionary = s.get("store_inv", {}) as Dictionary
		sum += int(inv.get(key, 0))
	return sum



func _add_faction_store_resource(fid: int, key: String, amount: int) -> void:
	if fid < 0 or amount <= 0:
		return
	var tc_id: int = int(wm._faction_town_center_site_id.get(fid, -1))
	var target: Dictionary = {}
	if tc_id >= 0 and wm.build_sites.has(tc_id):
		target = wm.build_sites[tc_id]
	else:
		for s in wm.build_sites.values():
			if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
				continue
			if not _build_site_matches_faction(s, fid):
				continue
			target = s
			break
	if target.is_empty():
		return
	var inv: Dictionary = (target.get("store_inv", _empty_store_inv()) as Dictionary).duplicate()
	inv[key] = int(inv.get(key, 0)) + amount
	target["store_inv"] = inv



func _consume_faction_store_resource(fid: int, key: String, amount: int, near_pos: Vector3) -> bool:
	if fid < 0 or amount <= 0:
		return false
	if get_faction_store_total(fid, key) < amount:
		return false
	var remaining: int = amount
	var entries: Array = []
	for s in wm.build_sites.values():
		if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
			continue
		if not _build_site_matches_faction(s, fid):
			continue
		var inv: Dictionary = s.get("store_inv", {}) as Dictionary
		var have: int = int(inv.get(key, 0))
		if have <= 0:
			continue
		entries.append({"s": s, "d": near_pos.distance_squared_to(s.position as Vector3)})
		entries.sort_custom(
			func(a, b) -> bool: return float((a as Dictionary).d) < float((b as Dictionary).d)
		)
	for e in entries:
		var s: Dictionary = e.s as Dictionary
		var inv: Dictionary = (s.get("store_inv", _empty_store_inv()) as Dictionary).duplicate()
		var have: int = int(inv.get(key, 0))
		var take: int = mini(have, remaining)
		inv[key] = have - take
		s["store_inv"] = inv
		remaining -= take
		if remaining <= 0:
			return true
	return false



func find_nearest_completed_storehouse_for_deposit(agent: AgentData, from_pos: Vector3, max_dist: float) -> int:
	if agent.faction_id < 0:
		return -1
	var best_d: float = INF
	var best_id: int = -1
	var max_sq: float = max_dist * max_dist
	for s in wm.build_sites.values():
		if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
			continue
		if not _build_site_matches_faction(s, agent.faction_id):
			continue
		var d: float = from_pos.distance_squared_to(s.position)
		if d <= max_sq and d < best_d:
			best_d = d
			best_id = int(s.id)
	return best_id



func find_nearest_storehouse_with_stock(agent: AgentData, from_pos: Vector3, key: String, max_dist: float) -> int:
	if agent.faction_id < 0:
		return -1
	var best_d: float = INF
	var best_id: int = -1
	var max_sq: float = max_dist * max_dist
	for s in wm.build_sites.values():
		if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
			continue
		if not _build_site_matches_faction(s, agent.faction_id):
			continue
		if _storehouse_unreserved_amount(s, key) <= 0:
			continue
		var d: float = from_pos.distance_squared_to(s.position)
		if d <= max_sq and d < best_d:
			best_d = d
			best_id = int(s.id)
	return best_id



func is_completed_storehouse_site(site_id: int) -> bool:
	if not wm.build_sites.has(site_id):
		return false
	var s: Dictionary = wm.build_sites[site_id]
	return s.complete and str(s.get("site_kind", "shelter")) == "storehouse"



func try_deposit_to_storehouse(agent_id: int, site_id: int) -> bool:
	var ag: AgentData = wm.agents.get(agent_id)
	if ag == null or not ag.is_alive or wm.is_bandit_agent(ag) or ag.faction_id < 0:
		return false
	if not is_completed_storehouse_site(site_id):
		return false
	var s: Dictionary = wm.build_sites[site_id]
	if not _build_site_matches_faction(s, ag.faction_id):
		return false
	if ag.position.distance_to(s.position) > WorldManager.STOREHOUSE_DEPOSIT_RANGE:
		return false
	if ag.carrying == "none":
		return false
	var inv: Dictionary = (s.get("store_inv", _empty_store_inv()) as Dictionary).duplicate()
	var k: String = "food"
	var add: int = 1
	if ag.carrying == "wood":
		k = "wood"
	elif ag.carrying == "food" or ag.carrying == "food_rich":
		k = "food"
	else:
		return false
	inv[k] = int(inv.get(k, 0)) + add
	s["store_inv"] = inv
	ag.carrying = "none"
	wm.log_debug_event("sprint1", "deposit %s -> storehouse %d %s+%d" % [ag.agent_name, site_id, k, add])
	return true



func try_withdraw_from_storehouse(agent_id: int, site_id: int, kind: String) -> bool:
	var ag: AgentData = wm.agents.get(agent_id)
	if ag == null or not ag.is_alive or wm.is_bandit_agent(ag) or ag.faction_id < 0:
		return false
	if ag.carrying != "none":
		return false
	if not is_completed_storehouse_site(site_id):
		return false
	var s: Dictionary = wm.build_sites[site_id]
	if not _build_site_matches_faction(s, ag.faction_id):
		return false
	if ag.position.distance_to(s.position) > WorldManager.STOREHOUSE_WITHDRAW_RANGE:
		return false
	if kind != "food" and kind != "wood":
		return false
	if _storehouse_unreserved_amount(s, kind) <= 0:
		return false
	var inv: Dictionary = (s.get("store_inv", _empty_store_inv()) as Dictionary).duplicate()
	if int(inv.get(kind, 0)) <= 0:
		return false
	inv[kind] = int(inv.get(kind, 0)) - 1
	s["store_inv"] = inv
	ag.carrying = "food" if kind == "food" else "wood"
	wm.log_debug_event("sprint1", "withdraw %s <- storehouse %d %s" % [ag.agent_name, site_id, kind])
	return true



func has_incomplete_workshop_for_faction(fid: int) -> bool:
	if fid < 0:
		return false
	for s in wm.build_sites.values():
		if str(s.get("site_kind", "shelter")) != "workshop":
			continue
		if s.complete:
			continue
		if _build_site_matches_faction(s, fid):
			return true
	return false



func crafter_is_near_faction_workshop(agent: AgentData, radius: float = 8.0) -> bool:
	if agent.faction_id < 0:
		return false
	var rsq: float = radius * radius
	for s in wm.build_sites.values():
		if str(s.get("site_kind", "shelter")) != "workshop":
			continue
		if not _build_site_matches_faction(s, agent.faction_id):
			continue
		if agent.position.distance_squared_to(s.position) <= rsq:
			return true
	return false



func find_incomplete_workshop_for_wood_within(agent: AgentData, max_dist: float = 30.0) -> int:
	if agent.faction_id < 0:
		return -1
	var best_d: float = INF
	var best_id: int = -1
	var max_sq: float = max_dist * max_dist
	for s in wm.build_sites.values():
		if s.complete:
			continue
		if str(s.get("site_kind", "shelter")) != "workshop":
			continue
		if not _agent_can_contribute_to_build_site(agent, s):
			continue
		var d: float = agent.position.distance_squared_to(s.position)
		if d <= max_sq and d < best_d:
			best_d = d
			best_id = int(s.id)
	return best_id



func faction_needs_workshop_wood_supply(fid: int) -> bool:
	if fid < 0 or not has_incomplete_workshop_for_faction(fid):
		return false
	for a in wm.agents.values():
		if a.is_alive and a.faction_id == fid and a.profession == "crafter":
			return true
	return false



func maybe_log_workshop_prioritized(agent: AgentData, site_id: int) -> void:
	var fid: int = agent.faction_id
	if fid < 0:
		return
	var last: float = float(wm._workshop_prioritized_log_sim_by_faction.get(fid, -1e9))
	if wm._sim_time_total - last < 10.0:
		return
	wm._workshop_prioritized_log_sim_by_faction[fid] = wm._sim_time_total
	print("[sprint1] workshop_prioritized agent=%s site=%d" % [agent.agent_name, site_id])
	wm.log_debug_event("sprint1", "workshop_prioritized %s site=%d" % [agent.agent_name, site_id])



func should_start_workshop_for_crafter(agent: AgentData) -> bool:
	if wm.is_bandit_agent(agent) or agent.profession != "crafter" or agent.faction_id < 0:
		return false
	if has_incomplete_workshop_for_faction(agent.faction_id):
		return false
	if crafter_is_near_faction_workshop(agent, 8.0):
		return false
	var has_light_bond: bool = false
	for v in agent.relationships.values():
		if float(v) > 15.0:
			has_light_bond = true
			break
	if not has_light_bond:
		return false
	var t_sec: float = Time.get_ticks_msec() / 1000.0
	var last_w: float = float(wm._workshop_start_cooldown_wall_sec.get(agent.id, -1e9))
	if t_sec - last_w < 20.0:
		return false
	wm._workshop_start_cooldown_wall_sec[agent.id] = t_sec
	print("[sprint1] workshop_triggered agent=%s faction=%d" % [agent.agent_name, agent.faction_id])
	wm.log_debug_event("sprint1", "workshop_triggered %s faction=%d" % [agent.agent_name, agent.faction_id])
	return true



func workshop_has_craftable_recipe(site_id: int) -> bool:
	return _pick_craft_recipe_for_site(site_id) != ""



func find_nearest_completed_workshop_for_faction(agent: AgentData, from_pos: Vector3, max_dist: float = 45.0) -> int:
	if agent.faction_id < 0:
		return -1
	var best_d: float = INF
	var best_id: int = -1
	var max_sq: float = max_dist * max_dist
	for s in wm.build_sites.values():
		if str(s.get("site_kind", "shelter")) != "workshop" or not s.complete:
			continue
		if int(s.get("owner_faction_id", -1)) != agent.faction_id:
			continue
		var d: float = from_pos.distance_squared_to(s.position)
		if d <= max_sq and d < best_d:
			best_d = d
			best_id = int(s.id)
	return best_id


## Nearest completed faction workshop within `max_dist` where _pick_craft_recipe_for_site != "".

func find_nearest_craft_ready_workshop_within(
	agent: AgentData, from_pos: Vector3, max_dist: float
) -> int:
	if agent.faction_id < 0:
		return -1
	var best_d: float = INF
	var best_id: int = -1
	var max_sq: float = max_dist * max_dist
	for s in wm.build_sites.values():
		if str(s.get("site_kind", "shelter")) != "workshop" or not s.complete:
			continue
		if int(s.get("owner_faction_id", -1)) != agent.faction_id:
			continue
		var d: float = from_pos.distance_squared_to(s.position)
		if d > max_sq:
			continue
		if not workshop_has_craftable_recipe(int(s.id)):
			continue
		if d < best_d:
			best_d = d
			best_id = int(s.id)
	return best_id



func try_deposit_stash_at_workshop(agent_id: int, site_id: int) -> bool:
	var ag: AgentData = wm.agents.get(agent_id)
	if ag == null or not ag.is_alive or wm.is_bandit_agent(ag):
		return false
	if not wm.build_sites.has(site_id):
		return false
	var s: Dictionary = wm.build_sites[site_id]
	if str(s.get("site_kind", "shelter")) != "workshop" or not s.complete:
		return false
	if int(s.get("owner_faction_id", -1)) != ag.faction_id:
		return false
	if ag.position.distance_to(s.position) > 5.0:
		return false
	if ag.carrying == "wood":
		ag.carrying = "none"
		s.stash_wood = int(s.get("stash_wood", 0)) + 1
		wm.log_debug_event("craft", "%s deposited wood workshop=%d stash_wood=%d" % [ag.agent_name, site_id, s.stash_wood])
		return true
	if ag.carrying == "food" or ag.carrying == "food_rich":
		ag.carrying = "none"
		s.stash_food = int(s.get("stash_food", 0)) + 1
		wm.log_debug_event("craft", "%s deposited food workshop=%d" % [ag.agent_name, site_id])
		return true
	return false



func _consume_workshop_stash_wood(s: Dictionary, amount: int) -> int:
	if amount <= 0:
		return 0
	var have: int = int(s.get("stash_wood", 0))
	var take: int = mini(have, amount)
	if take > 0:
		s["stash_wood"] = have - take
	return take



func _consume_workshop_stash_food(s: Dictionary, amount: int) -> int:
	if amount <= 0:
		return 0
	var have: int = int(s.get("stash_food", 0))
	var take: int = mini(have, amount)
	if take > 0:
		s["stash_food"] = have - take
	return take



func _pick_craft_recipe_for_site(site_id: int) -> String:
	if not wm.build_sites.has(site_id):
		return ""
	var s: Dictionary = wm.build_sites[site_id]
	if str(s.get("site_kind", "shelter")) != "workshop" or not s.complete:
		return ""
	var fid: int = int(s.get("owner_faction_id", -1))
	if fid < 0:
		return ""
	var stash_w: int = int(s.get("stash_wood", 0))
	var stash_f: int = int(s.get("stash_food", 0))
	var w: int = stash_w + get_faction_store_total(fid, "wood")
	var f: int = stash_f + get_faction_store_total(fid, "food")
	var tools: int = get_faction_store_total(fid, "tools")
	if f >= 1 and tools >= 1:
		return "clothing"
	if w >= 2 and tools >= 1:
		return "weapon"
	if w >= 2:
		return "tool"
	return ""



func _consume_craft_and_grant(site_id: int, kind: String) -> void:
	if not wm.build_sites.has(site_id):
		return
	var s: Dictionary = wm.build_sites[site_id]
	var fid: int = int(s.get("owner_faction_id", -1))
	if fid < 0:
		return
	var near: Vector3 = s.position as Vector3
	if kind == "tool":
		var tw: int = 2 - _consume_workshop_stash_wood(s, 2)
		if tw > 0:
			_consume_faction_store_resource(fid, "wood", tw, near)
		_add_faction_store_resource(fid, "tools", 1)
	elif kind == "weapon":
		var ww: int = 2 - _consume_workshop_stash_wood(s, 2)
		if ww > 0:
			_consume_faction_store_resource(fid, "wood", ww, near)
		_consume_faction_store_resource(fid, "tools", 1, near)
		_add_faction_store_resource(fid, "weapons", 1)
	elif kind == "clothing":
		var cf: int = 1 - _consume_workshop_stash_food(s, 1)
		if cf > 0:
			_consume_faction_store_resource(fid, "food", cf, near)
		_consume_faction_store_resource(fid, "tools", 1, near)
		_add_faction_store_resource(fid, "clothing", 1)



func _release_reservation_entries(entries: Array) -> void:
	for e in entries:
		var ed: Dictionary = e as Dictionary
		var sid: int = int(ed.get("site_id", -1))
		if sid < 0 or not wm.build_sites.has(sid):
			continue
		var s: Dictionary = wm.build_sites[sid]
		_ensure_site_store_reserved(s)
		var res: Dictionary = (s.get("store_reserved", _empty_store_reserved()) as Dictionary).duplicate()
		for rk in ed.keys():
			if str(rk) == "site_id":
				continue
			var k: String = str(rk)
			var amt: int = int(ed.get(k, 0))
			if amt <= 0:
				continue
			res[k] = maxi(0, int(res.get(k, 0)) - amt)
		s["store_reserved"] = res



func _try_reserve_faction_materials(fid: int, requirements: Dictionary) -> Array:
	var rem: Dictionary = {}
	for rk in requirements.keys():
		var kk: String = str(rk)
		rem[kk] = int(requirements[kk])
	var sites: Array = []
	for s in wm.build_sites.values():
		if not s.complete or str(s.get("site_kind", "shelter")) != "storehouse":
			continue
		if not _build_site_matches_faction(s, fid):
			continue
		sites.append(s)
	if sites.is_empty():
		return []
	var tc_id: int = int(wm._faction_town_center_site_id.get(fid, -1))
	sites.sort_custom(
		func(a, b) -> bool:
			var aid: int = int((a as Dictionary).id)
			var bid: int = int((b as Dictionary).id)
			var apref: int = 0 if aid == tc_id else 1
			var bpref: int = 0 if bid == tc_id else 1
			if apref != bpref:
				return apref < bpref
			return aid < bid
	)
	var entries: Array = []
	for rk2 in rem.keys():
		var key: String = str(rk2)
		var need_left: int = int(rem.get(key, 0))
		if need_left <= 0:
			continue
		for svar in sites:
			if need_left <= 0:
				break
			var s2: Dictionary = svar as Dictionary
			var avail: int = _storehouse_unreserved_amount(s2, key)
			if avail <= 0:
				continue
			var take: int = mini(need_left, avail)
			_ensure_site_store_reserved(s2)
			var res2: Dictionary = (s2.get("store_reserved", _empty_store_reserved()) as Dictionary).duplicate()
			res2[key] = int(res2.get(key, 0)) + take
			s2["store_reserved"] = res2
			var found_chunk: bool = false
			for ex in entries:
				var xd: Dictionary = ex as Dictionary
				if int(xd.get("site_id", -1)) == int(s2.id):
					xd[key] = int(xd.get(key, 0)) + take
					found_chunk = true
					break
			if not found_chunk:
				var nd: Dictionary = {"site_id": int(s2.id), key: take}
				entries.append(nd)
			need_left -= take
		if need_left > 0:
			_release_reservation_entries(entries)
			return []
	return entries



func _faction_goals_array(fid: int) -> Array:
	if not wm._faction_goals.has(fid):
		wm._faction_goals[fid] = []
	return wm._faction_goals[fid] as Array



func _faction_has_active_goal_kind(fid: int, kind: String) -> bool:
	for g in _faction_goals_array(fid):
		var gd: Dictionary = g as Dictionary
		if str(gd.get("kind", "")) != kind:
			continue
		var st: String = str(gd.get("status", ""))
		if st == "active" or st == "blocked":
			return true
	return false



func _remove_goal_by_id(fid: int, goal_id: int) -> void:
	var arr: Array = _faction_goals_array(fid)
	for i in range(arr.size() - 1, -1, -1):
		var gd: Dictionary = arr[i] as Dictionary
		if int(gd.get("id", -1)) == goal_id:
			arr.remove_at(i)
			break



func _transfer_goal_to_faction(from_fid: int, goal: Dictionary, to_fid: int) -> void:
	if from_fid == to_fid:
		return
	var gid: int = int(goal.get("id", -1))
	_remove_goal_by_id(from_fid, gid)
	goal["faction_id"] = to_fid
	_append_goal(to_fid, goal)
	wm.sprint_goals_transferred += 1
	var k: String = str(goal.get("kind", "?"))
	wm.sprint_goals_transferred_by_kind[k] = int(wm.sprint_goals_transferred_by_kind.get(k, 0)) + 1
	print("[sprint1] goal_transferred_faction_merge goal_id=%d from_fid=%d to_fid=%d kind=%s" % [gid, from_fid, to_fid, k])
	wm.log_debug_event(
		"sprint1",
		"goal_transferred_faction_merge goal_id=%d from_fid=%d to_fid=%d kind=%s" % [gid, from_fid, to_fid, k]
	)



func _abandon_goal(fid: int, goal: Dictionary, log_key: String) -> void:
	var gid: int = int(goal.get("id", -1))
	_release_reservation_entries(goal.get("reserved_entries", []) as Array)
	goal["status"] = "abandoned"
	wm.sprint_goals_abandoned += 1
	var k: String = str(goal.get("kind", "?"))
	print("[sprint1] %s goal_id=%d fid=%d kind=%s" % [log_key, gid, fid, k])
	wm.log_debug_event("sprint1", "%s goal_id=%d fid=%d kind=%s" % [log_key, gid, fid, k])
	_remove_goal_by_id(fid, gid)



func _complete_goal(fid: int, goal: Dictionary) -> void:
	var gid: int = int(goal.get("id", -1))
	_release_reservation_entries(goal.get("reserved_entries", []) as Array)
	goal["status"] = "completed"
	wm.sprint_goals_completed += 1
	var k: String = str(goal.get("kind", "?"))
	print("[sprint1] goal_completed goal_id=%d fid=%d kind=%s" % [gid, fid, k])
	wm.log_debug_event("sprint1", "goal_completed goal_id=%d fid=%d kind=%s" % [gid, fid, k])
	_remove_goal_by_id(fid, gid)



func _log_goal_proposed(fid: int, goal: Dictionary) -> void:
	var k: String = str(goal.get("kind", "?"))
	wm.sprint_goals_proposed += 1
	wm.sprint_goals_proposed_by_kind[k] = int(wm.sprint_goals_proposed_by_kind.get(k, 0)) + 1
	var gid: int = int(goal.get("id", -1))
	print("[sprint1] goal_proposed goal_id=%d fid=%d kind=%s" % [gid, fid, k])
	wm.log_debug_event("sprint1", "goal_proposed goal_id=%d fid=%d kind=%s" % [gid, fid, k])



func _log_goal_assigned(fid: int, goal: Dictionary, agent_id: int) -> void:
	wm.sprint_goals_assigned += 1
	var ag: AgentData = wm.agents.get(agent_id) as AgentData
	var an: String = ag.agent_name if ag != null else str(agent_id)
	var gid: int = int(goal.get("id", -1))
	var k: String = str(goal.get("kind", "?"))
	print("[sprint1] goal_assigned goal_id=%d fid=%d kind=%s agent=%s" % [gid, fid, k, an])
	wm.log_debug_event("sprint1", "goal_assigned goal_id=%d fid=%d kind=%s agent=%s" % [gid, fid, k, an])



func count_living_profession_in_faction(fid: int, profession: String) -> int:
	var n: int = 0
	for a in wm.agents.values():
		if a.is_alive and a.faction_id == fid and a.profession == profession:
			n += 1
	return n



func _pick_assignee_for_build_goal(fid: int) -> int:
	var order: Array = ["builder", "woodcutter", "leader", "crafter", "forager", "hunter", "warrior"]
	for prof in order:
		for a in wm.agents.values():
			if not a.is_alive or a.faction_id != fid or wm.is_bandit_agent(a):
				continue
			if a.profession == prof:
				return a.id
	for a2 in wm.agents.values():
		if a2.is_alive and a2.faction_id == fid and not wm.is_bandit_agent(a2):
			return a2.id
	return -1



func _pick_crafter_for_faction(fid: int) -> int:
	var best: int = -1
	for a in wm.agents.values():
		if not a.is_alive or a.faction_id != fid or a.profession != "crafter":
			continue
		if best < 0 or a.id < best:
			best = a.id
	return best



func _first_completed_workshop_site_id(fid: int) -> int:
	var best_id: int = -1
	for s in wm.build_sites.values():
		if str(s.get("site_kind", "shelter")) != "workshop" or not s.complete:
			continue
		if int(s.get("owner_faction_id", -1)) != fid:
			continue
		var sid: int = int(s.id)
		if best_id < 0 or sid < best_id:
			best_id = sid
	return best_id



func _append_goal(fid: int, goal: Dictionary) -> void:
	_faction_goals_array(fid).append(goal)



func _faction_goals_validate_churn_after_recompute() -> void:
	var fids: Array = wm._faction_goals.keys()
	for fid in fids:
		var fid_i: int = int(fid)
		if not wm._faction_goals.has(fid_i):
			continue
		var pass1: Array = _faction_goals_array(fid_i).duplicate()
		for g2 in pass1:
			var gd: Dictionary = g2 as Dictionary
			var st: String = str(gd.get("status", ""))
			if st != "active" and st != "blocked":
				continue
			var aid: int = int(gd.get("assigned_agent_id", -1))
			if aid < 0:
				continue
			var ag: AgentData = wm.agents.get(aid) as AgentData
			if ag == null or not ag.is_alive:
				_abandon_goal(fid_i, gd, "goal_abandoned_faction_churn")
				continue
			var nf: int = ag.faction_id
			if nf < 0:
				_abandon_goal(fid_i, gd, "goal_abandoned_faction_churn")
				continue
			if nf != fid_i:
				_transfer_goal_to_faction(fid_i, gd, nf)
		if count_living_faction_members(fid_i) <= 0:
			for g_rem in _faction_goals_array(fid_i).duplicate():
				var gd2: Dictionary = g_rem as Dictionary
				var st2: String = str(gd2.get("status", ""))
				if st2 != "active" and st2 != "blocked":
					continue
				var aid2: int = int(gd2.get("assigned_agent_id", -1))
				var ag2: AgentData = wm.agents.get(aid2) as AgentData
				if ag2 != null and ag2.is_alive and ag2.faction_id >= 0:
					_transfer_goal_to_faction(fid_i, gd2, ag2.faction_id)
				else:
					_abandon_goal(fid_i, gd2, "goal_abandoned_empty_faction")
			wm._faction_goals.erase(fid_i)



func _faction_goals_tick_ttl() -> void:
	for fid in wm._faction_goals.keys():
		var fid_i: int = int(fid)
		var arr: Array = _faction_goals_array(fid_i).duplicate()
		for g in arr:
			var gd: Dictionary = g as Dictionary
			var st: String = str(gd.get("status", ""))
			if st != "active" and st != "blocked":
				continue
			var t0: float = float(gd.get("created_sim_time", 0.0))
			var ttl: float = float(gd.get("ttl_seconds", 60.0))
			if wm._sim_time_total - t0 > ttl:
				_abandon_goal(fid_i, gd, "goal_abandoned_ttl")



func _maybe_propose_faction_goals(fid: int, leader_id: int) -> void:
	if not wm.is_civilizational_faction(fid) or leader_id < 0:
		return
	var leader: AgentData = wm.agents.get(leader_id) as AgentData
	if leader == null or not leader.is_alive or leader.faction_id != fid:
		return
	if not faction_has_completed_storehouse(fid) and not faction_has_incomplete_storehouse(fid):
		if not _faction_has_active_goal_kind(fid, "build_storehouse"):
			var site_sh: int = create_build_site(leader, "storehouse")
			var gsh: Dictionary = {
				"id": wm._next_faction_goal_id,
				"kind": "build_storehouse",
				"target_count": 1,
				"current_count": 0,
				"assigned_agent_id": -1,
				"reserved_resources": {},
				"status": "blocked",
				"created_sim_time": wm._sim_time_total,
				"ttl_seconds": WorldManager.GOAL_TTL_BUILD,
				"target_site_id": site_sh,
				"target_workshop_id": -1,
				"reserved_entries": [],
			}
			wm._next_faction_goal_id += 1
			var assign_sh: int = _pick_assignee_for_build_goal(fid)
			gsh["assigned_agent_id"] = assign_sh
			gsh["status"] = "active" if assign_sh >= 0 else "blocked"
			_append_goal(fid, gsh)
			_log_goal_proposed(fid, gsh)
			if assign_sh >= 0:
				_log_goal_assigned(fid, gsh, assign_sh)
	var has_complete_ws: bool = false
	for sx in wm.build_sites.values():
		if (
			str(sx.get("site_kind", "shelter")) == "workshop"
			and sx.complete
			and int(sx.get("owner_faction_id", -1)) == fid
		):
			has_complete_ws = true
			break
	if (
		count_living_profession_in_faction(fid, "crafter") > 0
		and not has_complete_ws
		and not has_incomplete_workshop_for_faction(fid)
		and not _faction_has_active_goal_kind(fid, "build_workshop")
	):
		var site_ws: int = create_build_site(leader, "workshop")
		var gws: Dictionary = {
			"id": wm._next_faction_goal_id,
			"kind": "build_workshop",
			"target_count": 1,
			"current_count": 0,
			"assigned_agent_id": -1,
			"reserved_resources": {},
			"status": "blocked",
			"created_sim_time": wm._sim_time_total,
			"ttl_seconds": WorldManager.GOAL_TTL_BUILD,
			"target_site_id": site_ws,
			"target_workshop_id": -1,
			"reserved_entries": [],
		}
		wm._next_faction_goal_id += 1
		var assign_ws: int = _pick_assignee_for_build_goal(fid)
		gws["assigned_agent_id"] = assign_ws
		gws["status"] = "active" if assign_ws >= 0 else "blocked"
		_append_goal(fid, gws)
		_log_goal_proposed(fid, gws)
		if assign_ws >= 0:
			_log_goal_assigned(fid, gws, assign_ws)
	var ws_id: int = _first_completed_workshop_site_id(fid)
	if ws_id >= 0 and count_living_profession_in_faction(fid, "crafter") > 0:
		if get_faction_store_total(fid, "tools") < 2 and not _faction_has_active_goal_kind(fid, "produce_tools"):
			var crafter_t: int = _pick_crafter_for_faction(fid)
			if crafter_t >= 0:
				var req_t: Dictionary = {"wood": 2}
				var ent_t: Array = _try_reserve_faction_materials(fid, req_t)
				if not ent_t.is_empty():
					var gt: Dictionary = {
						"id": wm._next_faction_goal_id,
						"kind": "produce_tools",
						"target_count": 1,
						"current_count": 0,
						"assigned_agent_id": crafter_t,
						"reserved_resources": req_t.duplicate(),
						"status": "active",
						"created_sim_time": wm._sim_time_total,
						"ttl_seconds": WorldManager.GOAL_TTL_PRODUCE,
						"target_site_id": -1,
						"target_workshop_id": ws_id,
						"reserved_entries": ent_t,
					}
					wm._next_faction_goal_id += 1
					_append_goal(fid, gt)
					_log_goal_proposed(fid, gt)
					_log_goal_assigned(fid, gt, crafter_t)
	var warr_n: int = count_living_profession_in_faction(fid, "warrior")
	if (
		ws_id >= 0
		and warr_n > 0
		and get_faction_store_total(fid, "weapons") < warr_n
		and not _faction_has_active_goal_kind(fid, "produce_weapons")
		and get_faction_store_total(fid, "tools") >= 1
	):
		var crafter_w: int = _pick_crafter_for_faction(fid)
		if crafter_w >= 0:
			var req_w: Dictionary = {"wood": 2, "tools": 1}
			var ent_w: Array = _try_reserve_faction_materials(fid, req_w)
			if not ent_w.is_empty():
				var gw: Dictionary = {
					"id": wm._next_faction_goal_id,
					"kind": "produce_weapons",
					"target_count": 1,
					"current_count": 0,
					"assigned_agent_id": crafter_w,
					"reserved_resources": req_w.duplicate(),
					"status": "active",
					"created_sim_time": wm._sim_time_total,
					"ttl_seconds": WorldManager.GOAL_TTL_PRODUCE,
					"target_site_id": -1,
					"target_workshop_id": ws_id,
					"reserved_entries": ent_w,
				}
				wm._next_faction_goal_id += 1
				_append_goal(fid, gw)
				_log_goal_proposed(fid, gw)
				_log_goal_assigned(fid, gw, crafter_w)
	var mem_n: int = count_living_faction_members(fid)
	var clothing_cap: int = maxi(1, mem_n / 3)
	if (
		ws_id >= 0
		and count_living_profession_in_faction(fid, "crafter") > 0
		and get_faction_store_total(fid, "clothing") < clothing_cap
		and not _faction_has_active_goal_kind(fid, "produce_clothing")
		and get_faction_store_total(fid, "tools") >= 1
		and get_faction_store_total(fid, "food") >= 1
	):
		var crafter_c: int = _pick_crafter_for_faction(fid)
		if crafter_c >= 0:
			var req_c: Dictionary = {"food": 1, "tools": 1}
			var ent_c: Array = _try_reserve_faction_materials(fid, req_c)
			if not ent_c.is_empty():
				var gc: Dictionary = {
					"id": wm._next_faction_goal_id,
					"kind": "produce_clothing",
					"target_count": 1,
					"current_count": 0,
					"assigned_agent_id": crafter_c,
					"reserved_resources": req_c.duplicate(),
					"status": "active",
					"created_sim_time": wm._sim_time_total,
					"ttl_seconds": WorldManager.GOAL_TTL_PRODUCE,
					"target_site_id": -1,
					"target_workshop_id": ws_id,
					"reserved_entries": ent_c,
				}
				wm._next_faction_goal_id += 1
				_append_goal(fid, gc)
				_log_goal_proposed(fid, gc)
				_log_goal_assigned(fid, gc, crafter_c)



func _faction_goals_tick_proposal_and_ttl() -> void:
	_faction_goals_tick_ttl()
	var seen: Dictionary = {}
	for a in wm.agents.values():
		if not a.is_alive or wm.is_bandit_agent(a) or a.faction_id < 0:
			continue
		var fid: int = a.faction_id
		if seen.has(fid):
			continue
		seen[fid] = true
		var lid: int = wm.get_faction_leader_id(fid)
		_maybe_propose_faction_goals(fid, lid)



func get_assigned_goal_for_agent(agent_id: int) -> Dictionary:
	for fid in wm._faction_goals.keys():
		for g in _faction_goals_array(int(fid)):
			var gd: Dictionary = g as Dictionary
			if int(gd.get("assigned_agent_id", -2)) != agent_id:
				continue
			var st: String = str(gd.get("status", ""))
			if st == "active":
				return gd
	return {}



func get_goal_utility_bonus(agent: AgentData, action: String, target_id: int, withdraw_kind: String) -> float:
	if agent == null or not agent.is_alive:
		return 0.0
	var g: Dictionary = get_assigned_goal_for_agent(agent.id)
	if g.is_empty():
		return 0.0
	var kind: String = str(g.get("kind", ""))
	var bonus: float = WorldManager.GOAL_BONUS_GENERAL
	if kind == "build_storehouse" or kind == "build_workshop":
		if action == "build" and target_id == int(g.get("target_site_id", -2)):
			return bonus
		if action == "gather" and agent.carrying == "none":
			return bonus
		if action == "withdraw" and withdraw_kind == "wood":
			return bonus
		return 0.0
	var tws: int = int(g.get("target_workshop_id", -1))
	if kind == "produce_tools":
		if action == "craft" and target_id == tws:
			return WorldManager.GOAL_BONUS_PRODUCE_CRAFT
		if action == "withdraw" and withdraw_kind == "wood":
			return bonus
		if action == "gather" and agent.carrying == "none":
			return bonus
		if action == "deposit" and target_id == tws and (agent.carrying == "wood" or agent.carrying == "food"):
			return bonus
		return 0.0
	if kind == "produce_weapons":
		if action == "craft" and target_id == tws:
			return WorldManager.GOAL_BONUS_PRODUCE_CRAFT
		if action == "withdraw" and (withdraw_kind == "wood" or withdraw_kind == "food"):
			return bonus
		if action == "gather" and agent.carrying == "none":
			return bonus
		if action == "deposit" and target_id == tws:
			return bonus
		return 0.0
	if kind == "produce_clothing":
		if action == "craft" and target_id == tws:
			return WorldManager.GOAL_BONUS_PRODUCE_CRAFT
		if action == "withdraw":
			return bonus
		if action == "gather" and agent.carrying == "none":
			return bonus
		if action == "deposit" and target_id == tws:
			return bonus
		return 0.0
	return 0.0



func _on_craft_completed_for_goals(agent_id: int, site_id: int, recipe_kind: String) -> void:
	var ag: AgentData = wm.agents.get(agent_id) as AgentData
	if ag == null:
		return
	var fid: int = ag.faction_id
	if fid < 0:
		return
	var want: String = ""
	match recipe_kind:
		"tool":
			want = "produce_tools"
		"weapon":
			want = "produce_weapons"
		"clothing":
			want = "produce_clothing"
		_:
			return
	for g in _faction_goals_array(fid):
		var gd: Dictionary = g as Dictionary
		if str(gd.get("status", "")) != "active":
			continue
		if int(gd.get("assigned_agent_id", -1)) != agent_id:
			continue
		if str(gd.get("kind", "")) != want:
			continue
		if int(gd.get("target_workshop_id", -2)) != site_id:
			continue
		_release_reservation_entries(gd.get("reserved_entries", []) as Array)
		gd["reserved_entries"] = []
		gd["current_count"] = int(gd.get("current_count", 0)) + 1
		if int(gd["current_count"]) >= int(gd.get("target_count", 1)):
			_complete_goal(fid, gd)
		return



func _on_build_site_completed_for_goals(site_id: int, site_kind: String) -> void:
	var s: Dictionary = wm.build_sites.get(site_id, {}) as Dictionary
	var owner_f: int = int(s.get("owner_faction_id", -1))
	if owner_f < 0:
		return
	var want: String = ""
	if site_kind == "storehouse":
		want = "build_storehouse"
	elif site_kind == "workshop":
		want = "build_workshop"
	else:
		return
	for g in _faction_goals_array(owner_f):
		var gd: Dictionary = g as Dictionary
		if str(gd.get("status", "")) != "active":
			continue
		if str(gd.get("kind", "")) != want:
			continue
		if int(gd.get("target_site_id", -2)) != site_id:
			continue
		gd["current_count"] = int(gd.get("current_count", 0)) + 1
		if int(gd["current_count"]) >= int(gd.get("target_count", 1)):
			_complete_goal(owner_f, gd)
		return



func advance_craft(agent_id: int, site_id: int, delta: float) -> void:
	var agent: AgentData = wm.agents.get(agent_id)
	if agent == null or not agent.is_alive or wm.is_bandit_agent(agent) or agent.profession != "crafter":
		wm._craft_progress.erase(agent_id)
		return
	if not wm.build_sites.has(site_id):
		wm._craft_progress.erase(agent_id)
		return
	var s: Dictionary = wm.build_sites[site_id]
	if str(s.get("site_kind", "shelter")) != "workshop" or not s.complete:
		wm._craft_progress.erase(agent_id)
		return
	if agent.position.distance_to(s.position) > 5.0:
		wm._craft_progress.erase(agent_id)
		return
	if not wm._craft_progress.has(agent_id):
		var k0: String = _pick_craft_recipe_for_site(site_id)
		if k0 == "":
			return
		wm._craft_progress[agent_id] = {"site": site_id, "kind": k0, "t": 0.0}
	var pr: Dictionary = wm._craft_progress[agent_id]
	if int(pr.site) != site_id:
		wm._craft_progress.erase(agent_id)
		return
	pr.t = float(pr.t) + delta
	if float(pr.t) < WorldManager.CRAFT_ACTION_DURATION:
		return
	var k: String = str(pr.kind)
	_consume_craft_and_grant(site_id, k)
	_on_craft_completed_for_goals(agent_id, site_id, k)
	if k == "tool":
		wm.sprint_tools_crafted += 1
	elif k == "weapon":
		wm.sprint_weapons_crafted += 1
	elif k == "clothing":
		wm.sprint_clothing_crafted += 1
	wm.log_debug_event("craft", "%s finished %s at workshop %d" % [agent.agent_name, k, site_id])
	wm._craft_progress.erase(agent_id)



func _resource_reserved_by_other(r: Dictionary, for_agent_id: int) -> bool:
	var rid: int = int(r.get("reserved_by_agent_id", -1))
	if rid < 0:
		return false
	if rid == for_agent_id:
		return false
	var holder: AgentData = wm.agents.get(rid)
	if holder == null or not holder.is_alive:
		return false
	return holder.current_target_id == r.id


func reserve_resource(resource_id: int, agent_id: int) -> bool:
	if not wm.resources.has(resource_id):
		return false
	var r = wm.resources[resource_id]
	if not r.available:
		return false
	var existing: int = int(r.get("reserved_by_agent_id", -1))
	if existing >= 0 and existing != agent_id:
		var holder: AgentData = wm.agents.get(existing)
		if holder != null and holder.is_alive and holder.current_target_id == resource_id:
			return false
	r["reserved_by_agent_id"] = agent_id
	return true


func clear_resource_reservation_for_agent(agent_id: int) -> void:
	for r in wm.resources.values():
		if int(r.get("reserved_by_agent_id", -1)) == agent_id:
			r["reserved_by_agent_id"] = -1


func release_resource_reservation_for_agent_on_resource(agent_id: int, resource_id: int) -> void:
	if not wm.resources.has(resource_id):
		return
	var r = wm.resources[resource_id]
	if int(r.get("reserved_by_agent_id", -1)) == agent_id:
		r["reserved_by_agent_id"] = -1


func find_nearest_food_source(from: Vector3, for_agent_id: int = -1, exclude_ids: Array = []) -> int:
	return find_nearest_resource(from, "food", for_agent_id, exclude_ids)



func find_nearest_wood_source(from: Vector3, for_agent_id: int = -1, exclude_ids: Array = []) -> int:
	return find_nearest_resource(from, "wood", for_agent_id, exclude_ids)



func find_nearest_resource(from: Vector3, type: String, for_agent_id: int = -1, exclude_ids: Array = []) -> int:
	var excluded: Dictionary = {}
	for e in exclude_ids:
		excluded[int(e)] = true
	var best_dist: float = INF
	var best_id: int = -1
	for r in wm.resources.values():
		if not r.available or r.type != type:
			continue
		if excluded.has(r.id):
			continue
		if _resource_reserved_by_other(r, for_agent_id):
			continue
		var d: float = from.distance_squared_to(r.position)
		if d < best_dist:
			best_dist = d
			best_id = r.id
	return best_id



func find_nearest_agent(exclude_id: int, from: Vector3) -> int:
	var best_dist: float = INF
	var best_id: int = -1
	for a in wm.agents.values():
		if not a.is_alive or a.id == exclude_id:
			continue
		var d: float = from.distance_squared_to(a.position)
		if d < best_dist:
			best_dist = d
			best_id = a.id
	return best_id



func _agent_can_contribute_to_build_site(agent: AgentData, s: Dictionary) -> bool:
	if agent.id in s.contributors:
		return true
	if agent.faction_id >= 0 and _build_site_matches_faction(s, agent.faction_id):
		return true
	return false



func find_build_site_for_agent(agent_id: int) -> int:
	# Prefer a site this agent contributed to
	for s in wm.build_sites.values():
		if not s.complete and agent_id in s.contributors:
			return s.id
	# Otherwise nearest incomplete site this agent may help (same faction / starter, not random enemies')
	if not wm.agents.has(agent_id):
		return -1
	var agent: AgentData = wm.agents[agent_id]
	var best_dist: float = INF
	var best_id: int = -1
	for s in wm.build_sites.values():
		if s.complete:
			continue
		if not _agent_can_contribute_to_build_site(agent, s):
			continue
		var d: float = agent.position.distance_squared_to(s.position)
		if d < best_dist:
			best_dist = d
			best_id = s.id
	# If none exist and agent has a friend (rate-limited), create workshop or shelter
	if best_id < 0 and should_start_storehouse(agent):
		best_id = create_build_site(agent, "storehouse")
	if best_id < 0 and should_start_workshop_for_crafter(agent):
		best_id = create_build_site(agent, "workshop")
	if best_id < 0 and should_start_build_site(agent):
		best_id = create_build_site(agent, "shelter")
	return best_id



func should_start_build_site(agent: AgentData) -> bool:
	if wm.is_bandit_agent(agent):
		return false
	var t_sec: float = Time.get_ticks_msec() / 1000.0
	if agent.last_build_site_attempt > 0.0 and t_sec - agent.last_build_site_attempt < 10.0:
		return false
	for v in agent.relationships.values():
		if v > 20.0:
			agent.last_build_site_attempt = t_sec
			return true
	return false



func has_nearby_incomplete_build_site(from: Vector3, max_dist: float) -> bool:
	var max_sq: float = max_dist * max_dist
	for s in wm.build_sites.values():
		if s.complete:
			continue
		if from.distance_squared_to(s.position) <= max_sq:
			return true
	return false



func create_build_site(agent: AgentData, site_kind: String = "shelter") -> int:
	var id: int = wm.next_id
	wm.next_id += 1
	var pos: Vector3 = agent.position + Vector3(
		randf_range(-3.0, 3.0), 0, randf_range(-3.0, 3.0)
	)
	var node: Node3D = wm.build_site_scene.instantiate()
	wm.add_child(node)
	node.global_position = pos
	node.name = "BuildSite_" + str(id)
	var wneed: int = wm.wood_per_shelter
	if site_kind == "workshop":
		wneed = WorldManager.WORKSHOP_WOOD_REQUIRED
	elif site_kind == "storehouse":
		wneed = WorldManager.STOREHOUSE_WOOD_REQUIRED
	var starter_f: int = agent.faction_id if agent.faction_id >= 0 else -1
	wm.build_sites[id] = {
		"id": id, "position": pos, "node": node,
		"wood_needed": wneed, "wood_contributed": 0,
		"complete": false, "contributors": [], "owner_faction_id": -1,
		"starter_faction_id": starter_f,
		"site_kind": site_kind, "stash_wood": 0, "stash_food": 0
	}
	if node.has_method("set_opacity"):
		node.set_opacity(0.25)
	var label: String = site_kind if site_kind == "workshop" or site_kind == "storehouse" else "shelter"
	agent.record_memory("Started building " + label)
	return id



func wood_needed_at_build_site(agent_id: int) -> bool:
	for s in wm.build_sites.values():
		if not s.complete and agent_id in s.contributors and s.wood_contributed < s.wood_needed:
			return true
	return false


# ===== Interactions =====


func harvest_resource(resource_id: int) -> String:
	if not wm.resources.has(resource_id):
		return "none"
	var r = wm.resources[resource_id]
	if not r.available:
		return "none"
	var rpv: Vector3 = r.position as Vector3
	wm.log_debug_event(
		"gather",
		"harvest_fired id=%d rpos=(%.1f,%.1f) by_agent=%d" % [resource_id, rpv.x, rpv.z, int(r.get("reserved_by_agent_id", -1))]
	)
	r["reserved_by_agent_id"] = -1
	r.available = false
	if r.node != null:
		r.node.visible = false
		wm.log_debug_event("gather", "node_hidden id=%d type=%s harvested_by_agent" % [resource_id, r.type])
	respawn_resource_after_delay(r)
	return r.type



func respawn_resource_after_delay(r: Dictionary) -> void:
	await wm.get_tree().create_timer(wm.resource_respawn_time).timeout
	r.available = true
	if r.node != null:
		r.node.visible = true
		wm.log_debug_event("gather", "node_respawned id=%d type=%s" % [int(r.id), r.type])



func contribute_wood_to_build_site(site_id: int, agent_id: int) -> void:
	if not wm.build_sites.has(site_id):
		return
	var s = wm.build_sites[site_id]
	if s.complete:
		return
	var contrib_agent: AgentData = wm.agents.get(agent_id)
	if contrib_agent == null:
		return
	if contrib_agent.carrying == "wood":
		contrib_agent.carrying = "none"
	elif contrib_agent.position.distance_to(s.position) <= 8.0 and _consume_faction_store_resource(
		contrib_agent.faction_id, "wood", 1, contrib_agent.position
	):
		pass
	else:
		return
	s.wood_contributed += 1
	if not agent_id in s.contributors:
		s.contributors.append(agent_id)
	wm.log_debug_event("build", "%s contributed wood (%d/%d) site=%d" % [contrib_agent.agent_name, s.wood_contributed, s.wood_needed, site_id])
	var node_bs: Node = s.node
	if node_bs != null and node_bs.has_method("set_opacity"):
		var frac: float = clampf(float(s.wood_contributed) / float(s.wood_needed), 0.0, 1.0)
		node_bs.set_opacity(lerpf(0.25, 0.95, frac))
	if s.wood_contributed >= s.wood_needed:
		s.complete = true
		var names := PackedStringArray()
		var owner_f: int = -1
		for c_id in s.contributors:
			if wm.agents.has(c_id):
				var cd: AgentData = wm.agents[c_id] as AgentData
				names.append(cd.agent_name)
				if owner_f < 0 and cd.faction_id >= 0:
					owner_f = cd.faction_id
		s["owner_faction_id"] = owner_f
		var sk: String = str(s.get("site_kind", "shelter"))
		if sk == "workshop":
			wm.log_debug_event("build", "Workshop complete site=%d: %s" % [site_id, ", ".join(names)])
			if node_bs != null and node_bs.has_method("mark_complete"):
				node_bs.mark_complete()
			_on_build_site_completed_for_goals(site_id, sk)
		elif sk == "storehouse":
			s["store_inv"] = {"food": 4, "wood": 4, "tools": 0, "weapons": 0, "clothing": 0}
			s["store_reserved"] = _empty_store_reserved()
			print("[sprint1] storehouse_bootstrap site=%d fid=%d food=4 wood=4" % [site_id, owner_f])
			if owner_f >= 0:
				if not wm._faction_town_center_site_id.has(owner_f):
					wm._faction_town_center_site_id[owner_f] = site_id
					s["is_town_center"] = true
				else:
					s["is_town_center"] = false
			wm.log_debug_event("build", "Storehouse complete site=%d fid=%d: %s" % [site_id, owner_f, ", ".join(names)])
			if node_bs != null and node_bs.has_method("mark_complete"):
				node_bs.mark_complete()
			_on_build_site_completed_for_goals(site_id, sk)
		else:
			wm.shelters_completed += 1
			print("Shelter ", s.id, " completed by ", ", ".join(names))
			wm.log_debug_event("build", "Shelter complete site=%d: %s" % [site_id, ", ".join(names)])
			for c_id in s.contributors:
				if wm.agents.has(c_id):
					(wm.agents[c_id] as AgentData).home_site_id = s.id
			if node_bs != null and node_bs.has_method("mark_complete"):
				node_bs.mark_complete()



func get_build_site_contributors(site_id: int) -> Array:
	if wm.build_sites.has(site_id):
		return wm.build_sites[site_id].contributors
	return []



func get_resource_position(resource_id: int) -> Vector3:
	if wm.resources.has(resource_id):
		return wm.resources[resource_id].position as Vector3
	return Vector3.ZERO


func get_resource_type(resource_id: int) -> String:
	if wm.resources.has(resource_id):
		return str(wm.resources[resource_id].type)
	return ""



func get_build_site_position(id: int):
	if wm.build_sites.has(id):
		return wm.build_sites[id].position
	return null

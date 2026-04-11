extends Node
class_name WorldManagerCombat

var wm: WorldManager

func setup(main: WorldManager) -> void:
	wm = main

func find_nearest_enemy_wall(from_id: int, from_pos: Vector3, max_range: float = 15.0) -> int:
	var self_d: AgentData = wm.agents.get(from_id)
	if self_d == null or not self_d.is_alive:
		return -1
	if self_d.faction_id == -1:
		return -1
	if self_d.faction_id < 0 and not wm.is_hostile_external_faction(self_d.faction_id):
		return -1
	var max_sq: float = max_range * max_range
	var best_d: float = INF
	var best_id: int = -1
	for wid in wm.walls.keys():
		var w: Dictionary = wm.walls[wid]
		var wf: int = int(w["faction_id"])
		if wf == self_d.faction_id:
			continue
		if not wm.can_factions_fight_each_other(self_d.faction_id, wf):
			continue
		var node: Node3D = w["node"] as Node3D
		if node == null or not is_instance_valid(node):
			continue
		var wp: Vector3 = node.global_position
		var d: float = from_pos.distance_squared_to(wp)
		if d <= max_sq and d < best_d:
			best_d = d
			best_id = int(w["id"])
	return best_id



func get_wall_position(wall_id: int) -> Variant:
	if not wm.walls.has(wall_id):
		return null
	var entry: Dictionary = wm.walls[wall_id]
	var node: Node3D = entry["node"] as Node3D
	if node == null or not is_instance_valid(node):
		return null
	return node.global_position



func is_wall_id(wall_id: int) -> bool:
	return wm.walls.has(wall_id)



func on_wall_destroyed_with_attacker(wall_id: int, attacker_agent_id: int) -> void:
	var wall_pos: Vector3 = Vector3.ZERO
	if wm.walls.has(wall_id):
		var node: Node3D = wm.walls[wall_id]["node"] as Node3D
		if node != null and is_instance_valid(node):
			wall_pos = node.global_position
		wm.walls.erase(wall_id)
	wm.walls_destroyed_interval += 1
	wm.walls_destroyed_total += 1
	var an: String = ""
	if attacker_agent_id >= 0 and wm.agents.has(attacker_agent_id):
		var ad: AgentData = wm.agents[attacker_agent_id]
		if ad.is_alive:
			an = ad.agent_name
	wm.log_debug_event("wall", "wall %d destroyed by %s" % [wall_id, an if an != "" else "?"])
	if attacker_agent_id >= 0 and wm.agents.has(attacker_agent_id):
		var att: AgentData = wm.agents[attacker_agent_id]
		if att.is_alive and att.faction_id >= 0:
			var af: int = att.faction_id
			for a in wm.agents.values():
				if not a.is_alive or a.faction_id != af:
					continue
				if a.position.distance_to(wall_pos) <= 20.0:
					a.record_memory("Destroyed enemy wall")
	wm.request_navigation_rebake()



func on_wall_destroyed(wall_id: int) -> void:
	on_wall_destroyed_with_attacker(wall_id, -1)



func _try_build_walls_all_factions() -> void:
	if wm.wall_segment_scene == null or wm.wall_gate_scene == null or wm._nav_region == null:
		return
	var tried: Dictionary = {}
	for a in wm.agents.values():
		if not a.is_alive or a.faction_id < 0:
			continue
		var fid: int = a.faction_id
		if tried.has(fid):
			continue
		tried[fid] = true
		var cnt: int = 0
		for b in wm.agents.values():
			if b.is_alive and b.faction_id == fid:
				cnt += 1
		if cnt < 3:
			continue
		var has_home: bool = false
		for c in wm.agents.values():
			if not c.is_alive or c.faction_id != fid:
				continue
			if c.home_site_id >= 0 and wm.build_sites.has(c.home_site_id):
				var st: Dictionary = wm.build_sites[c.home_site_id]
				if st.get("complete", false):
					has_home = true
					break
		if not has_home:
			continue
		var last_t: float = float(wm._faction_wall_last_build.get(fid, -9999.0))
		if wm._sim_time_total - last_t < WorldManager.FACTION_WALL_BUILD_COOLDOWN:
			continue
		if not wm._territory_centroids.has(fid):
			continue
		var tcent: Variant = wm._territory_centroids.get(fid, null)
		var cpos: Vector3 = Vector3.ZERO
		if tcent != null:
			cpos = (tcent as Dictionary)["centroid"] as Vector3
		if wm.get_faction_store_total(fid, "wood") >= WorldManager.WALL_RING_WOOD_FROM_STORE:
			wm._consume_faction_store_resource(fid, "wood", WorldManager.WALL_RING_WOOD_FROM_STORE, cpos)
			wm.log_debug_event("sprint1", "walls_from_store fid=%d wood=%d" % [fid, WorldManager.WALL_RING_WOOD_FROM_STORE])
		_build_wall_ring_for_faction(fid)
		wm._faction_wall_last_build[fid] = wm._sim_time_total



func _build_wall_ring_for_faction(fid: int) -> void:
	var t: Variant = wm._territory_centroids.get(fid, null)
	if t == null:
		return
	var centroid: Vector3 = t["centroid"] as Vector3
	var lim_edge: float = wm.spawn_radius - 10.0
	if absf(centroid.x) > lim_edge or absf(centroid.z) > lim_edge:
		wm.log_debug_event(
			"sprint1",
			"wall_ring_skipped_edge fid=%d centroid=(%.1f, %.1f)" % [fid, centroid.x, centroid.z]
		)
		return
	var tr: float = float(t["radius"])
	var ring_r: float = tr + 3.0
	var gate_axis: Vector3 = Vector3(0, 0, 1)
	var best_d: float = INF
	for ok in wm._territory_centroids.keys():
		if int(ok) == fid:
			continue
		var ot: Dictionary = wm._territory_centroids[ok] as Dictionary
		var oc: Vector3 = ot["centroid"] as Vector3
		var d: float = centroid.distance_to(oc)
		if d < best_d:
			best_d = d
			gate_axis = oc - centroid
	if gate_axis.length_squared() < 0.0001:
		gate_axis = Vector3(0, 0, 1)
	else:
		gate_axis.y = 0.0
		gate_axis = gate_axis.normalized()
	var base_ang: float = atan2(gate_axis.x, gate_axis.z)
	var segments: int = 8
	for i in range(segments):
		var ang: float = base_ang + TAU * float(i) / float(segments)
		var dir: Vector3 = Vector3(sin(ang), 0.0, cos(ang))
		var is_gate_slot: bool = i == 0 or i == 4
		var pos: Vector3 = centroid + dir * ring_r
		pos.y = 0.0
		if absf(pos.x) > wm.spawn_radius or absf(pos.z) > wm.spawn_radius:
			continue
		var yaw: float = atan2(dir.x, dir.z)
		if is_gate_slot:
			_spawn_wall_entity(wm.wall_gate_scene, pos, yaw, fid, true)
		else:
			_spawn_wall_entity(wm.wall_segment_scene, pos, yaw, fid, false)



func _spawn_wall_entity(scene: PackedScene, pos: Vector3, yaw: float, fid: int, is_gate: bool) -> void:
	var wid: int = wm.next_id
	wm.next_id += 1
	var root: Node3D = scene.instantiate() as Node3D
	wm._nav_region.add_child(root)
	root.global_position = pos
	root.rotation.y = yaw
	var bw: Node = root
	if bw.has_method("take_damage"):
		bw.set("wall_id", wid)
		bw.set("faction_id", fid)
		bw.set("world", self)
	wm.walls[wid] = {"id": wid, "faction_id": fid, "node": root, "is_gate": is_gate}
	wm.walls_built_total += 1
	wm.request_navigation_rebake()



func _register_attack_witnesses(attacker_id: int, victim_id: int) -> void:
	var att: AgentData = wm.agents.get(attacker_id)
	var vic: AgentData = wm.agents.get(victim_id)
	if att == null or vic == null or not att.is_alive or not vic.is_alive:
		return
	for a in wm.agents.values():
		if not a.is_alive or a.id == attacker_id:
			continue
		if a.position.distance_to(att.position) > 20.0:
			continue
		a.modify_reputation(attacker_id, -5.0)
		var key: String = str(a.id) + "_" + str(attacker_id) + "_" + str(victim_id)
		if not wm._witness_memory_keys.has(key):
			wm._witness_memory_keys[key] = true
			a.record_memory("Witnessed " + att.agent_name + " attack " + vic.agent_name)
			_witness_memory_keys_trim_if_needed()



func _witness_memory_keys_trim_if_needed() -> void:
	if wm._witness_memory_keys.size() <= WorldManager.WITNESS_MEMORY_KEYS_MAX:
		return
	var keys: Array = wm._witness_memory_keys.keys()
	var n: int = keys.size()
	var drop: int = n / 2
	for i in range(drop):
		wm._witness_memory_keys.erase(keys[i])



func _territory_violation_on_attack(attacker: AgentData, victim: AgentData) -> void:
	if victim.faction_id < 0:
		return
	if attacker.faction_id >= 0 and not wm.can_factions_fight_each_other(attacker.faction_id, victim.faction_id):
		return
	var tv: Variant = wm._territory_centroids.get(victim.faction_id, null)
	if tv == null:
		return
	var centroid: Vector3 = tv["centroid"] as Vector3
	var radius: float = float(tv["radius"])
	if attacker.position.distance_to(centroid) > radius:
		return
	var vf: int = victim.faction_id
	wm.log_debug_event("territory", "%s hit %s inside faction %d territory" % [attacker.agent_name, victim.agent_name, vf])
	var rally: Array[AgentData] = []
	for a in wm.agents.values():
		if not a.is_alive or a.faction_id != vf:
			continue
		if a.position.distance_to(attacker.position) <= 30.0:
			rally.append(a)
	for i in range(rally.size()):
		for j in range(i + 1, rally.size()):
			var ra: AgentData = rally[i]
			var rb: AgentData = rally[j]
			ra.modify_affection(rb.id, 20.0)
			rb.modify_affection(ra.id, 20.0)
	for a in rally:
		a.record_memory("Territory violated by " + attacker.agent_name)



func apply_wall_attack(attacker_id: int, wall_id: int) -> void:
	var att: AgentData = wm.agents.get(attacker_id)
	if att == null or not att.is_alive:
		return
	if not wm.walls.has(wall_id):
		return
	var wentry: Dictionary = wm.walls[wall_id]
	var wf: int = int(wentry["faction_id"])
	if wf == att.faction_id:
		return
	if att.faction_id >= 0 and not wm.can_factions_fight_each_other(att.faction_id, wf):
		return
	if wm._sim_time_total - att.last_melee_strike_sim_time < WorldManager.MELEE_STRIKE_INTERVAL:
		return
	att.last_melee_strike_sim_time = wm._sim_time_total
	wm.combat_attacks_total += 1
	wm.log_debug_event("wall", "%s hits wall %d (enemy faction %d)" % [att.agent_name, wall_id, wf])
	var root: Node = wentry["node"] as Node
	if root != null and root.has_method("take_damage"):
		root.call("take_damage", 28.0, attacker_id)
		if SimAuditLog.level >= SimAuditLog.Level.FULL:
			SimAuditLog.log_wall_damage(attacker_id, wall_id, 28.0)



func is_animal_alive(animal_id: int) -> bool:
	if not wm._animals.has(animal_id):
		return false
	return float(wm._animals[animal_id].health) > 0.0



func update_animal_position(animal_id: int, pos: Vector3) -> void:
	if wm._animals.has(animal_id):
		wm._animals[animal_id].position = pos



func damage_animal(animal_id: int, amount: float, attacker_agent_id: int) -> void:
	if not wm._animals.has(animal_id):
		return
	var e: Dictionary = wm._animals[animal_id]
	e.health = float(e.health) - amount
	wm.log_debug_event("hunt", "animal %d hit by %d dmg=%.1f hp=%.1f" % [animal_id, attacker_agent_id, amount, e.health])
	if float(e.health) <= 0.0:
		_finish_animal_kill(animal_id, attacker_agent_id)



func _finish_animal_kill(animal_id: int, killer_id: int) -> void:
	if not wm._animals.has(animal_id):
		return
	var e: Dictionary = wm._animals[animal_id]
	var zi: int = int(e.zone_idx)
	var node: Node = e.node as Node
	wm._animals.erase(animal_id)
	wm.sprint_animals_killed += 1
	if wm.agents.has(killer_id):
		var k: AgentData = wm.agents[killer_id]
		if k.is_alive and k.carrying == "none":
			k.carrying = "food_rich"
	wm.log_debug_event("hunt", "animal %d killed by agent %d -> food_rich" % [animal_id, killer_id])
	if node != null and is_instance_valid(node):
		node.queue_free()
	var tw: SceneTreeTimer = wm.get_tree().create_timer(42.0)
	tw.timeout.connect(func () -> void: wm._spawn_deer_at_zone(zi))



func _animal_hunt_reservation_available(e: Dictionary, hunter_agent_id: int) -> bool:
	var rid: int = int(e.get("reserved_by_agent_id", -1))
	if rid < 0:
		return true
	if rid == hunter_agent_id:
		return true
	var holder: AgentData = wm.agents.get(rid) as AgentData
	if holder == null or not holder.is_alive:
		return true
	return false



func find_nearest_huntable_animal(from_pos: Vector3, max_range: float, hunter_agent_id: int = -1) -> int:
	var best_d: float = INF
	var best_id: int = -1
	var max_sq: float = max_range * max_range
	for aid in wm._animals.keys():
		var e: Dictionary = wm._animals[aid]
		if float(e.health) <= 0.0:
			continue
		if hunter_agent_id >= 0 and not _animal_hunt_reservation_available(e, hunter_agent_id):
			continue
		var p: Vector3 = e.position as Vector3
		var d: float = from_pos.distance_squared_to(p)
		if d <= max_sq and d < best_d:
			best_d = d
			best_id = int(aid)
	return best_id



func clear_hunt_reservation_for_agent(agent_id: int) -> void:
	for aid in wm._animals.keys():
		var e: Dictionary = wm._animals[aid]
		if int(e.get("reserved_by_agent_id", -1)) == agent_id:
			e["reserved_by_agent_id"] = -1



func reserve_hunt_target(animal_id: int, agent_id: int) -> void:
	clear_hunt_reservation_for_agent(agent_id)
	if not wm._animals.has(animal_id):
		return
	var e: Dictionary = wm._animals[animal_id]
	e["reserved_by_agent_id"] = agent_id



func log_commitment_override(agent_name: String, agent_id: int, reason: String) -> void:
	wm.sprint_commitment_overrides += 1
	var msg: String = "commitment_override agent=%s id=%d reason=%s" % [agent_name, agent_id, reason]
	wm.log_debug_event("sprint1", msg)



func is_agent_commitment_target_valid(agent: AgentData) -> bool:
	if agent == null:
		return false
	var act: String = agent.current_action
	var tid: int = agent.current_target_id
	match act:
		"hunt":
			return is_animal_alive(tid)
		"build":
			if not wm.build_sites.has(tid):
				return false
			var sb = wm.build_sites[tid]
			return not sb.complete
		"craft":
			if not wm.build_sites.has(tid):
				return false
			var sc = wm.build_sites[tid]
			return str(sc.site_kind) == "workshop" and sc.complete
		"deposit":
			return wm.build_sites.has(tid)
		"withdraw":
			if not wm.build_sites.has(tid):
				return false
			var sw = wm.build_sites[tid]
			return str(sw.site_kind) == "storehouse" and sw.complete
		_:
			return true



func get_animal_position(animal_id: int) -> Variant:
	if not wm._animals.has(animal_id):
		return null
	return wm._animals[animal_id].position



func apply_melee_to_animal(attacker_id: int, animal_id: int) -> void:
	var att: AgentData = wm.agents.get(attacker_id)
	if att == null or not att.is_alive:
		return
	if wm._sim_time_total - att.last_melee_strike_sim_time < WorldManager.MELEE_STRIKE_INTERVAL:
		return
	var dmg: float = 28.0
	if att.profession == "warrior" and wm.get_faction_weapon_stock(att.faction_id) > 0:
		dmg *= 1.5
	att.last_melee_strike_sim_time = wm._sim_time_total
	wm.combat_attacks_total += 1
	damage_animal(animal_id, dmg, attacker_id)


# ===== Query interface used by UtilityAI =====


func find_nearest_attack_target(from_id: int, from_pos: Vector3, max_range: float = WorldManager.ATTACK_TARGET_DETECT_RANGE_NORMAL) -> int:
	var self_d: AgentData = wm.agents.get(from_id)
	if self_d == null or not self_d.is_alive or self_d.faction_id == -1:
		return -1
	var best_dist: float = INF
	var best_id: int = -1
	for a in wm.agents.values():
		if not a.is_alive or a.id == from_id:
			continue
		if not wm.attack_pair_allowed(self_d, a):
			continue
		var eff_range: float = max_range
		if (
			wm.is_civilizational_faction(self_d.faction_id)
			and wm.is_civilizational_faction(a.faction_id)
			and wm.should_factions_seek_kill_each_other(self_d.faction_id, a.faction_id)
		):
			eff_range = maxf(max_range, WorldManager.ATTACK_TARGET_DETECT_RANGE_BLOOD_FEUD)
		var max_sq: float = eff_range * eff_range
		var d: float = from_pos.distance_squared_to(a.position)
		if d <= max_sq and d < best_dist:
			best_dist = d
			best_id = a.id
	return best_id



func apply_melee_attack(attacker_id: int, victim_id: int) -> void:
	var att: AgentData = wm.agents.get(attacker_id)
	var vic: AgentData = wm.agents.get(victim_id)
	if att == null or vic == null or not att.is_alive or not vic.is_alive:
		return
	if not wm.attack_pair_allowed(att, vic):
		return
	if wm._sim_time_total - att.last_melee_strike_sim_time < WorldManager.MELEE_STRIKE_INTERVAL:
		return
	att.last_melee_strike_sim_time = wm._sim_time_total
	var dmg: float = 28.0
	if att.profession == "warrior" and wm.get_faction_weapon_stock(att.faction_id) > 0:
		dmg *= 1.5
	vic.health -= dmg
	vic.commitment_interrupt_attack = true
	if SimAuditLog.level >= SimAuditLog.Level.FULL:
		SimAuditLog.log_combat_melee(attacker_id, victim_id, dmg, vic.health)
	wm.combat_attacks_total += 1
	_register_attack_witnesses(attacker_id, victim_id)
	_territory_violation_on_attack(att, vic)
	att.modify_affection(victim_id, -15.0)
	vic.modify_affection(attacker_id, -25.0)
	att.record_memory("Attacked " + vic.agent_name)
	vic.record_memory("Attack from " + att.agent_name)
	wm.log_debug_event("combat", "%s melee %s (%.0f HP)" % [att.agent_name, vic.agent_name, vic.health])
	if vic.health <= 0.0:
		vic.health = 0.0
		if wm.is_bandit_agent(vic):
			wm.sprint_bandits_killed += 1
		elif wm.is_bandit_agent(att) and wm.is_civilizational_faction(vic.faction_id):
			wm.sprint_civilians_killed_by_bandits += 1
		wm.start_agent_death(victim_id, false)

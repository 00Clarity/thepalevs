extends Node
class_name WorldManagerSocial

var wm: WorldManager

func setup(main: WorldManager) -> void:
	wm = main

func _faction_color_hex(c: Color) -> String:
	return c.to_html(false)



func get_faction_leader_id(faction_id: int) -> int:
	if faction_id < 0:
		return -1
	return wm._faction_leaders.get(faction_id, -1) as int



func is_agent_leader(agent_id: int) -> bool:
	var ad: AgentData = wm.agents.get(agent_id)
	if ad == null or not ad.is_alive or ad.faction_id < 0:
		return false
	return get_faction_leader_id(ad.faction_id) == agent_id



func get_territory_for_faction(faction_id: int) -> Variant:
	return wm._territory_centroids.get(faction_id, null)



func get_inter_faction_relationship_avg(faction_a: int, faction_b: int) -> float:
	if faction_a < 0 or faction_b < 0 or faction_a == faction_b:
		return 0.0
	var members_a: Array[AgentData] = []
	var members_b: Array[AgentData] = []
	for a in wm.agents.values():
		if not a.is_alive:
			continue
		if a.faction_id == faction_a:
			members_a.append(a)
		elif a.faction_id == faction_b:
			members_b.append(a)
	if members_a.is_empty() or members_b.is_empty():
		return 0.0
	var sum_pairs: float = 0.0
	var n_pairs: int = 0
	for x in members_a:
		for y in members_b:
			var pair_avg: float = (x.get_affection(y.id) + y.get_affection(x.id)) * 0.5
			sum_pairs += pair_avg
			n_pairs += 1
	return sum_pairs / float(n_pairs)



func is_hostile_external_faction(fid: int) -> bool:
	return fid <= WorldManager.BANDIT_FACTION_ID and fid >= WorldManager.HOSTILE_FACTION_MIN_ID



func is_civilizational_faction(fid: int) -> bool:
	return fid > 0



func is_bandit_agent_id(agent_id: int) -> bool:
	return wm._bandit_agent_ids.has(agent_id)



func is_bandit_agent(agent: AgentData) -> bool:
	return agent != null and agent.faction_id == WorldManager.BANDIT_FACTION_ID



func can_factions_fight_each_other(faction_a: int, faction_b: int) -> bool:
	if faction_a == faction_b:
		return false
	if is_hostile_external_faction(faction_a) and is_civilizational_faction(faction_b):
		return true
	if is_hostile_external_faction(faction_b) and is_civilizational_faction(faction_a):
		return true
	if faction_a < 0 or faction_b < 0:
		return false
	return get_inter_faction_relationship_avg(faction_a, faction_b) <= WorldManager.INTER_FACTION_HOSTILE_MAX



func should_factions_seek_kill_each_other(faction_a: int, faction_b: int) -> bool:
	if faction_a == faction_b:
		return false
	if is_hostile_external_faction(faction_a) or is_hostile_external_faction(faction_b):
		return false
	if faction_a < 0 or faction_b < 0:
		return false
	return get_inter_faction_relationship_avg(faction_a, faction_b) <= WorldManager.INTER_FACTION_BLOOD_FEUD_MAX



func attack_pair_allowed(attacker: AgentData, victim: AgentData) -> bool:
	if attacker == null or victim == null or not attacker.is_alive or not victim.is_alive:
		return false
	if attacker.id == victim.id:
		return false
	if attacker.faction_id == victim.faction_id:
		return false
	var af: int = attacker.faction_id
	var vf: int = victim.faction_id
	if is_hostile_external_faction(af) and is_civilizational_faction(vf):
		return true
	if is_hostile_external_faction(vf) and is_civilizational_faction(af):
		return true
	if is_civilizational_faction(af) and is_civilizational_faction(vf):
		return can_factions_fight_each_other(af, vf)
	return false



func get_inter_faction_blood_feud_attack_bonus(faction_a: int, faction_b: int) -> float:
	if not should_factions_seek_kill_each_other(faction_a, faction_b):
		return 0.0
	return 95.0



func get_inter_faction_social_cooperation_bonus(_agent: AgentData, _other_agent_id: int) -> float:
	## Cross-faction socialize no longer gets utility bonuses from mean inter-faction affection (was driving universal merge).
	return 0.0



func get_inter_faction_build_cooperation_bonus(agent: AgentData, site_id: int) -> float:
	if not wm.build_sites.has(site_id) or agent.faction_id < 0:
		return 0.0
	var s: Dictionary = wm.build_sites[site_id]
	var best_avg: float = -INF
	for cid in s.contributors:
		if cid == agent.id:
			continue
		if not wm.agents.has(cid):
			continue
		var o: AgentData = wm.agents[cid] as AgentData
		if not o.is_alive or o.faction_id < 0 or o.faction_id == agent.faction_id:
			continue
		var av: float = get_inter_faction_relationship_avg(agent.faction_id, o.faction_id)
		best_avg = maxf(best_avg, av)
	if best_avg <= WorldManager.INTER_FACTION_HOSTILE_MAX:
		return 0.0
	if best_avg > WorldManager.INTER_FACTION_COOPERATE_MIN:
		return 35.0
	if best_avg > WorldManager.INTER_FACTION_FINE_MIN:
		return 10.0
	return 0.0



func get_leader_action_mimic_bonus(agent: AgentData) -> Dictionary:
	## Returns { "action": String, "bonus": float } for follower coordination.
	if agent.faction_id < 0:
		return {"action": "", "bonus": 0.0}
	var lid: int = get_faction_leader_id(agent.faction_id)
	if lid < 0 or lid == agent.id:
		return {"action": "", "bonus": 0.0}
	var leader: AgentData = wm.get_agent_data(lid)
	if leader == null:
		return {"action": "", "bonus": 0.0}
	if agent.position.distance_to(leader.position) > 30.0:
		return {"action": "", "bonus": 0.0}
	return {"action": leader.current_action, "bonus": 15.0}



func _compute_territory_centroids() -> void:
	wm._territory_centroids.clear()
	## Keyed by **current** faction_id of living wm.agents with a completed home only
	## (avoids stale owner_faction roots after union-find shifts).
	var by_f: Dictionary = {}
	for a in wm.agents.values():
		if not a.is_alive or a.faction_id < 0:
			continue
		if a.home_site_id < 0 or not wm.build_sites.has(a.home_site_id):
			continue
		var st: Dictionary = wm.build_sites[a.home_site_id]
		if not st.get("complete", false):
			continue
		var fid: int = a.faction_id
		if not by_f.has(fid):
			by_f[fid] = {}
		(by_f[fid] as Dictionary)[a.home_site_id] = st.position as Vector3
	var fids_to_compute: Dictionary = {}
	for fk in by_f.keys():
		fids_to_compute[int(fk)] = true
	for a2 in wm.agents.values():
		if not a2.is_alive or a2.faction_id < 0:
			continue
		if wm._faction_town_center_site_id.has(a2.faction_id):
			fids_to_compute[a2.faction_id] = true
	for fid in fids_to_compute.keys():
		var fid_i: int = int(fid)
		var tc_id: int = int(wm._faction_town_center_site_id.get(fid_i, -1))
		if tc_id >= 0 and wm.build_sites.has(tc_id):
			var tc_site: Dictionary = wm.build_sites[tc_id]
			if bool(tc_site.get("complete", false)):
				var anchor: Vector3 = tc_site.position as Vector3
				var max_d: float = 0.0
				var n_mem: int = 0
				for am in wm.agents.values():
					if not am.is_alive or am.faction_id != fid_i:
						continue
					n_mem += 1
					max_d = maxf(max_d, anchor.distance_to(am.position))
				if n_mem == 0:
					continue
				var radius_tc: float = maxf(max_d, 20.0)
				radius_tc = maxf(radius_tc, 12.0 + sqrt(float(n_mem)) * 5.0)
				wm._territory_centroids[fid_i] = {"centroid": anchor, "radius": radius_tc}
				continue
		if not by_f.has(fid_i):
			continue
		var pos_map: Dictionary = by_f[fid_i]
		if pos_map.is_empty():
			continue
		var positions: Array[Vector3] = []
		for p in pos_map.values():
			positions.append(p as Vector3)
		var centroid: Vector3 = Vector3.ZERO
		for p in positions:
			centroid += p
		centroid /= float(positions.size())
		var radius: float = 0.0
		for p in positions:
			radius = maxf(radius, centroid.distance_to(p))
		if positions.size() == 1:
			radius = maxf(radius, 20.0)
		wm._territory_centroids[fid_i] = {"centroid": centroid, "radius": radius}
	wm.territories_peak = maxi(wm.territories_peak, wm._territory_centroids.size())



func _update_faction_leaders() -> void:
	wm._faction_leaders_prev = wm._faction_leaders.duplicate()
	wm._faction_leaders.clear()
	var members_by_f: Dictionary = {}
	for a in wm.agents.values():
		if not a.is_alive or a.faction_id < 0:
			continue
		var fid: int = a.faction_id
		if not members_by_f.has(fid):
			members_by_f[fid] = []
		(members_by_f[fid] as Array).append(a)
	for fid in members_by_f.keys():
		var members: Array = members_by_f[fid]
		if members.size() < 2:
			continue
		var best_id: int = -1
		var best_sum: float = -INF
		for mvar in members:
			var mid: AgentData = mvar as AgentData
			var inc: float = 0.0
			for ovar in members:
				var other: AgentData = ovar as AgentData
				if other.id == mid.id:
					continue
				inc += other.get_affection(mid.id)
			if inc > best_sum:
				best_sum = inc
				best_id = mid.id
		if best_id >= 0:
			wm._faction_leaders[fid] = best_id



func _count_leader_changes_since_last() -> void:
	var all_f: Dictionary = {}
	for k in wm._faction_leaders.keys():
		all_f[k] = true
	for k in wm._faction_leaders_prev.keys():
		all_f[k] = true
	var n_changes: int = 0
	for k in all_f.keys():
		var fid: int = int(k)
		var cur: int = int(wm._faction_leaders.get(fid, -1))
		var prev: int = int(wm._faction_leaders_prev.get(fid, -1))
		if cur != prev:
			n_changes += 1
	wm.leader_changes_interval += n_changes
	wm.leader_changes_total += n_changes



func _apply_gossip_bleed() -> void:
	for a in wm.agents.values():
		if not a.is_alive or is_bandit_agent(a):
			continue
		for tid in a.reputation.keys():
			var oid: int = int(tid)
			if not wm.agents.has(oid):
				continue
			var rep: float = float(a.reputation[tid])
			if absf(rep) < 0.001:
				continue
			var frac: float = WorldManager.GOSSIP_BLEED_NEGATIVE if rep < 0.0 else WorldManager.GOSSIP_BLEED_POSITIVE
			a.modify_affection(oid, rep * frac)



func _apply_cross_faction_affection_decay() -> void:
	for a in wm.agents.values():
		if not a.is_alive:
			continue
		for tid in a.relationships.keys():
			var oid: int = int(tid)
			if not wm.agents.has(oid):
				continue
			var b: AgentData = wm.agents[oid]
			if not b.is_alive:
				continue
			if a.faction_id >= 0 and b.faction_id >= 0 and a.faction_id == b.faction_id:
				continue
			if is_hostile_external_faction(a.faction_id) or is_hostile_external_faction(b.faction_id):
				continue
			var v: float = float(a.relationships[tid])
			if absf(v) < 0.0001:
				continue
			var v_before: float = v
			v *= WorldManager.CROSS_FACTION_AFFECTION_DECAY_FACTOR
			if absf(v) < 0.01:
				v = 0.0
			a.relationships[tid] = v
			if SimAuditLog.level >= SimAuditLog.Level.RELATIONSHIPS and absf(v - v_before) > 1e-6:
				SimAuditLog.log_affection(a.id, a.agent_name, oid, v - v_before, v_before, v, "cross_faction_decay")



func _apply_cross_faction_archetype_affection_drift() -> void:
	for a in wm.agents.values():
		if not a.is_alive or is_bandit_agent(a):
			continue
		if not is_civilizational_faction(a.faction_id):
			continue
		for tid in a.relationships.keys():
			var oid: int = int(tid)
			if not wm.agents.has(oid):
				continue
			var b: AgentData = wm.agents[oid]
			if not b.is_alive or is_bandit_agent(b):
				continue
			if not is_civilizational_faction(b.faction_id):
				continue
			if a.faction_id == b.faction_id:
				continue
			var adist: float = _faction_archetype_distance(a.faction_id, b.faction_id)
			if adist < 1e-6:
				continue
			var delta: float = -WorldManager.CROSS_FACTION_ARCHETYPE_DRIFT_SCALE * adist
			var v_before: float = float(a.relationships[tid])
			var new_val: float = clampf(v_before + delta, -100.0, 100.0)
			a.relationships[tid] = new_val
			if SimAuditLog.level >= SimAuditLog.Level.RELATIONSHIPS and absf(new_val - v_before) > 1e-6:
				SimAuditLog.log_affection(
					a.id, a.agent_name, oid, new_val - v_before, v_before, new_val, "archetype_cross_drift"
				)



func _faction_find(parent: Dictionary, x: int) -> int:
	if parent[x] != x:
		parent[x] = _faction_find(parent, parent[x])
	return parent[x]



func _faction_union(parent: Dictionary, a: int, b: int) -> void:
	var ra: int = _faction_find(parent, a)
	var rb: int = _faction_find(parent, b)
	if ra != rb:
		parent[rb] = ra



func _hue_circular_distance(a: float, b: float) -> float:
	var d: float = absf(a - b)
	return minf(d, 1.0 - d)



func _member_ids_to_signature(member_ids: Array) -> String:
	var parts: PackedStringArray = []
	for x in member_ids:
		parts.append(str(int(x)))
	return ",".join(parts)



func _jaccard_from_signatures(sig_a: String, sig_b: String) -> float:
	var set_a: Dictionary = {}
	var set_b: Dictionary = {}
	for s in sig_a.split(","):
		if s.is_empty():
			continue
		set_a[int(s)] = true
	for s in sig_b.split(","):
		if s.is_empty():
			continue
		set_b[int(s)] = true
	var inter: int = 0
	for k in set_a.keys():
		if set_b.has(k):
			inter += 1
	var uni: int = set_a.size() + set_b.size() - inter
	if uni == 0:
		return 0.0
	return float(inter) / float(uni)



func _existing_cluster_hues() -> Array[float]:
	var out: Array[float] = []
	for c in wm._faction_color_by_member_signature.values():
		var col: Color = c as Color
		out.append(col.h)
	return out



func _pick_new_cluster_hue() -> float:
	var taken: Array[float] = _existing_cluster_hues()
	for _attempt in WorldManager.FACTION_HUE_MAX_ATTEMPTS:
		var h: float = randf()
		var ok: bool = true
		for th: float in taken:
			if _hue_circular_distance(h, th) < WorldManager.FACTION_HUE_MIN_SEP:
				ok = false
				break
		if ok:
			return h
	return randf()



func _generate_new_cluster_color() -> Color:
	var h: float = _pick_new_cluster_hue()
	return Color.from_hsv(h, WorldManager.FACTION_HSV_S, WorldManager.FACTION_HSV_V, 1.0)



func _faction_pair_key(id_a: int, id_b: int) -> String:
	var lo: int = id_a if id_a < id_b else id_b
	var hi: int = id_b if id_a < id_b else id_a
	return "%d:%d" % [lo, hi]



func _faction_merge_pair_faction_key(fa: int, fb: int) -> String:
	var lo: int = fa if fa < fb else fb
	var hi: int = fb if fa < fb else fa
	return "%d:%d" % [lo, hi]



func _faction_geographic_anchor_position(faction_id: int) -> Variant:
	if faction_id < 0:
		return null
	var tca: int = int(wm._faction_town_center_site_id.get(faction_id, -1))
	if tca >= 0 and wm.build_sites.has(tca):
		var sa: Dictionary = wm.build_sites[tca]
		if bool(sa.get("complete", false)):
			return sa.get("position", Vector3.ZERO) as Vector3
	if wm._faction_origin_position.has(faction_id):
		return wm._faction_origin_position[faction_id] as Vector3
	return null



func _faction_archetype_distance(fa: int, fb: int) -> float:
	if fa < 0 or fb < 0 or fa == fb:
		return 0.0
	if not wm._faction_archetype.has(fa) or not wm._faction_archetype.has(fb):
		return 0.0
	var a: Dictionary = wm._faction_archetype[fa] as Dictionary
	var b: Dictionary = wm._faction_archetype[fb] as Dictionary
	var keys: PackedStringArray = PackedStringArray(["aggression", "industriousness", "sociability", "caution"])
	var sumd: float = 0.0
	for k in keys:
		sumd += absf(float(a.get(k, 0.5)) - float(b.get(k, 0.5)))
	return sumd


## TC distance >40 (both completed) or hybrid anchor distance >35 (otherwise); cultural if archetype L1 > 1.2.

func _merge_resistance_details(da: AgentData, db: AgentData) -> Dictionary:
	var fa: int = da.faction_id
	var fb: int = db.faction_id
	if fa < 0 or fb < 0 or fa == fb:
		return {"high": false, "reason": ""}
	var geo: bool = false
	var cultural: bool = false
	var tca: int = int(wm._faction_town_center_site_id.get(fa, -1))
	var tcb: int = int(wm._faction_town_center_site_id.get(fb, -1))
	var both_tc: bool = false
	if tca >= 0 and tcb >= 0 and wm.build_sites.has(tca) and wm.build_sites.has(tcb):
		var sa: Dictionary = wm.build_sites[tca]
		var sb: Dictionary = wm.build_sites[tcb]
		if bool(sa.get("complete", false)) and bool(sb.get("complete", false)):
			both_tc = true
			var pa_tc: Vector3 = sa.get("position", Vector3.ZERO) as Vector3
			var pb_tc: Vector3 = sb.get("position", Vector3.ZERO) as Vector3
			if pa_tc.distance_to(pb_tc) > WorldManager.MERGE_RESIST_TOWN_CENTER_DISTANCE:
				geo = true
	if not both_tc:
		var pa: Variant = _faction_geographic_anchor_position(fa)
		var pb: Variant = _faction_geographic_anchor_position(fb)
		if pa != null and pb != null:
			if (pa as Vector3).distance_to(pb as Vector3) > WorldManager.MERGE_RESIST_ORIGIN_DISTANCE:
				geo = true
	var adist: float = _faction_archetype_distance(fa, fb)
	if adist > WorldManager.MERGE_RESIST_ARCHETYPE_DISTANCE:
		cultural = true
	if not geo and not cultural:
		return {"high": false, "reason": ""}
	var rsn: String = "both" if (geo and cultural) else ("geographic" if geo else "cultural")
	return {"high": true, "reason": rsn}



func _resolve_new_faction_from_site_contributors(site_id: int) -> int:
	if site_id < 0 or not wm.build_sites.has(site_id):
		return -1
	var scontrib: Variant = wm.build_sites[site_id].get("contributors", [])
	if scontrib is Array:
		for c_id in scontrib as Array:
			if wm.agents.has(c_id):
				var cd: AgentData = wm.agents[c_id] as AgentData
				if cd.is_alive and cd.faction_id >= 0:
					return cd.faction_id
	return -1


## After union-find, faction_id is min(member); town-center keys may still use pre-merge fids — re-key from site contributors.

func _migrate_town_center_faction_keys_after_recompute() -> void:
	var stale_fids: Array = []
	for fk in wm._faction_town_center_site_id.keys():
		var fki: int = int(fk)
		var alive_here: bool = false
		for ag in wm.agents.values():
			if ag.is_alive and ag.faction_id == fki:
				alive_here = true
				break
		if not alive_here:
			stale_fids.append(fki)
	for old_f in stale_fids:
		var site_id: int = int(wm._faction_town_center_site_id.get(old_f, -1))
		wm._faction_town_center_site_id.erase(old_f)
		if site_id < 0 or not wm.build_sites.has(site_id):
			continue
		var new_f: int = _resolve_new_faction_from_site_contributors(site_id)
		if new_f < 0:
			continue
		if not wm._faction_town_center_site_id.has(new_f):
			wm._faction_town_center_site_id[new_f] = site_id
		else:
			var ex: int = int(wm._faction_town_center_site_id[new_f])
			if site_id < ex:
				wm._faction_town_center_site_id[new_f] = site_id
		_transfer_faction_identity_if_missing(old_f, new_f)



func _transfer_faction_identity_if_missing(old_f: int, new_f: int) -> void:
	if old_f < 0 or new_f < 0 or old_f == new_f:
		return
	if wm._faction_origin_position.has(old_f) and not wm._faction_origin_position.has(new_f):
		wm._faction_origin_position[new_f] = wm._faction_origin_position[old_f]
	if wm._faction_archetype.has(old_f) and not wm._faction_archetype.has(new_f):
		wm._faction_archetype[new_f] = wm._faction_archetype[old_f]
	if wm._faction_formed_sim_time.has(old_f):
		var t_old: float = float(wm._faction_formed_sim_time[old_f])
		if not wm._faction_formed_sim_time.has(new_f):
			wm._faction_formed_sim_time[new_f] = t_old
		else:
			wm._faction_formed_sim_time[new_f] = minf(float(wm._faction_formed_sim_time[new_f]), t_old)
	wm._faction_origin_position.erase(old_f)
	wm._faction_archetype.erase(old_f)
	wm._faction_formed_sim_time.erase(old_f)



func _prune_faction_identity_stale_keys() -> void:
	var alive_f: Dictionary = {}
	for ag in wm.agents.values():
		var ad: AgentData = ag as AgentData
		if ad.is_alive and ad.faction_id >= 0 and not wm._bandit_agent_ids.has(ad.id):
			alive_f[ad.faction_id] = true
	for fk in wm._faction_origin_position.keys().duplicate():
		if not alive_f.has(int(fk)):
			wm._faction_origin_position.erase(fk)
	for fk2 in wm._faction_archetype.keys().duplicate():
		if not alive_f.has(int(fk2)):
			wm._faction_archetype.erase(fk2)
	for fk3 in wm._faction_formed_sim_time.keys().duplicate():
		if not alive_f.has(int(fk3)):
			wm._faction_formed_sim_time.erase(fk3)



func _recompute_factions() -> void:
	var merge_resist_logged: Dictionary = {}
	var prev_faction: Dictionary = {}
	var prev_color: Dictionary = {}
	for id in wm.agents.keys():
		var ad0: AgentData = wm.agents[id]
		if ad0.is_alive:
			prev_faction[id] = ad0.faction_id
			prev_color[id] = wm._faction_colors.get(id, WorldManager.FACTION_LONER_COLOR)
	wm._faction_colors.clear()
	var ids: Array = []
	for id in wm.agents.keys():
		var ad: AgentData = wm.agents[id]
		if not ad.is_alive:
			continue
		if wm._bandit_agent_ids.has(id):
			continue
		ids.append(id)
	if ids.is_empty():
		wm._faction_mutual_bonds.clear()
		wm._faction_color_by_member_signature.clear()
		return
	var id_set: Dictionary = {}
	for id in ids:
		id_set[id] = true
	for pk in wm._faction_mutual_bonds.keys().duplicate():
		var parts: PackedStringArray = String(pk).split(":")
		if parts.size() != 2:
			wm._faction_mutual_bonds.erase(pk)
			continue
		var id_lo: int = int(parts[0])
		var id_hi: int = int(parts[1])
		if not id_set.has(id_lo) or not id_set.has(id_hi):
			wm._faction_mutual_bonds.erase(pk)
	var parent: Dictionary = {}
	for id in ids:
		parent[id] = id
	var n: int = ids.size()
	for i in range(n):
		for j in range(i + 1, n):
			var id_a: int = ids[i]
			var id_b: int = ids[j]
			var da: AgentData = wm.agents[id_a]
			var db: AgentData = wm.agents[id_b]
			var ab: float = da.get_affection(id_b)
			var ba: float = db.get_affection(id_a)
			var pkey: String = _faction_pair_key(id_a, id_b)
			var was_bonded: bool = wm._faction_mutual_bonds.has(pkey)
			var add_edge: bool = false
			if was_bonded:
				if ab < WorldManager.MUTUAL_FACTION_BREAK_THRESHOLD and ba < WorldManager.MUTUAL_FACTION_BREAK_THRESHOLD:
					wm._faction_mutual_bonds.erase(pkey)
				else:
					add_edge = true
			else:
				var form_thresh: float = WorldManager.MUTUAL_FACTION_THRESHOLD
				var mr: Dictionary = _merge_resistance_details(da, db)
				if bool(mr.get("high", false)):
					form_thresh = WorldManager.MERGE_RESIST_AFFECTION_THRESHOLD
					if ab > WorldManager.MUTUAL_FACTION_THRESHOLD and ba > WorldManager.MUTUAL_FACTION_THRESHOLD:
						if ab <= form_thresh or ba <= form_thresh:
							var fkey: String = _faction_merge_pair_faction_key(da.faction_id, db.faction_id)
							if not merge_resist_logged.has(fkey):
								merge_resist_logged[fkey] = true
								var rsn: String = str(mr.get("reason", "unknown"))
								match rsn:
									"both":
										wm.sprint_merge_resisted_both += 1
									"geographic":
										wm.sprint_merge_resisted_geographic += 1
									"cultural":
										wm.sprint_merge_resisted_cultural += 1
									_:
										pass
								var mr_msg: String = (
									"merge_resisted pair=%s reason=%s need_affection>%.0f ab=%.1f ba=%.1f"
									% [fkey, rsn, form_thresh, ab, ba]
								)
								print("[sprint1] %s" % mr_msg)
								wm.log_debug_event("sprint1", mr_msg)
				if ab > form_thresh and ba > form_thresh:
					wm._faction_mutual_bonds[pkey] = true
					add_edge = true
			if add_edge:
				_faction_union(parent, id_a, id_b)
	var groups: Dictionary = {}
	for id in ids:
		var r: int = _faction_find(parent, id)
		if not groups.has(r):
			groups[r] = []
		groups[r].append(id)
	var roots: Array = groups.keys()
	roots.sort()
	var cluster_list: Array = []
	for root in roots:
		var members: Array = groups[root]
		if members.size() < 2:
			for mid in members:
				wm._faction_colors[mid] = WorldManager.FACTION_LONER_COLOR
				wm.agents[mid].faction_id = -1
			continue
		var member_ids: Array = []
		for mid in members:
			member_ids.append(int(mid))
		member_ids.sort()
		cluster_list.append(member_ids)
	cluster_list.sort_custom(func(a, b): return int(a[0]) < int(b[0]))
	var active_signatures: Dictionary = {}
	for member_ids in cluster_list:
		var fid: int = int(member_ids[0])
		var sig_new: String = _member_ids_to_signature(member_ids)
		var best_key: String = ""
		var best_j: float = -1.0
		var keys_scan: Array = wm._faction_color_by_member_signature.keys()
		for old_key in keys_scan:
			if not wm._faction_color_by_member_signature.has(old_key):
				continue
			var j: float = _jaccard_from_signatures(sig_new, str(old_key))
			if j >= 0.5 and j > best_j:
				best_j = j
				best_key = str(old_key)
		var c: Color
		var match_lbl: String
		if best_key != "":
			c = wm._faction_color_by_member_signature[best_key] as Color
			wm._faction_color_by_member_signature.erase(best_key)
			match_lbl = "jaccard≥0.5 from [%s] (j=%.2f)" % [best_key, best_j]
		else:
			c = _generate_new_cluster_color()
			match_lbl = "new_color"
		wm._faction_color_by_member_signature[sig_new] = c
		active_signatures[sig_new] = true
		wm.log_debug_event(
			"faction",
			"clique fid=%d members=%s color=%s %s" % [fid, str(member_ids), _faction_color_hex(c), match_lbl]
		)
		for mid in member_ids:
			wm._faction_colors[mid] = c
			wm.agents[mid].faction_id = fid
		var src_counts: Dictionary = {}
		for mid2 in member_ids:
			var pfp: int = int(prev_faction.get(mid2, -1))
			if pfp >= 0:
				src_counts[pfp] = int(src_counts.get(pfp, 0)) + 1
		var is_merge_cluster: bool = false
		if not src_counts.is_empty():
			if src_counts.size() > 1:
				is_merge_cluster = true
			else:
				var only_k: int = -1
				for sk in src_counts:
					only_k = int(sk)
					break
				is_merge_cluster = only_k != fid
		var is_birth_cluster: bool = src_counts.is_empty()
		if is_birth_cluster:
			wm.sprint_faction_born += 1
			var sum_p: Vector3 = Vector3.ZERO
			for mid_b in member_ids:
				sum_p += (wm.agents[mid_b] as AgentData).position
			var nb: float = float(member_ids.size())
			wm._faction_origin_position[fid] = sum_p / nb
			var ta: float = 0.0
			var ti: float = 0.0
			var ts: float = 0.0
			var tcv: float = 0.0
			for mid_b2 in member_ids:
				var gb: AgentData = wm.agents[mid_b2] as AgentData
				ta += gb.aggression
				ti += gb.industriousness
				ts += gb.sociability
				tcv += gb.caution
			wm._faction_archetype[fid] = {
				"aggression": ta / nb,
				"industriousness": ti / nb,
				"sociability": ts / nb,
				"caution": tcv / nb,
			}
			wm._faction_formed_sim_time[fid] = wm._sim_time_total
			var ar_b: Dictionary = wm._faction_archetype[fid] as Dictionary
			var born_msg: String = (
				"faction_born fid=%d archetype=[%.3f,%.3f,%.3f,%.3f] members=%d"
				% [fid, float(ar_b["aggression"]), float(ar_b["industriousness"]), float(ar_b["sociability"]), float(ar_b["caution"]), member_ids.size()]
			)
			print("[sprint1] %s" % born_msg)
			wm.log_debug_event("sprint1", born_msg)
		elif is_merge_cluster:
			var tw: float = 0.0
			var wa: float = 0.0
			var wi: float = 0.0
			var ws: float = 0.0
			var wc_m: float = 0.0
			for src_fid in src_counts.keys():
				var cnt: float = float(src_counts[src_fid])
				tw += cnt
				if wm._faction_archetype.has(src_fid):
					var od: Dictionary = wm._faction_archetype[src_fid] as Dictionary
					wa += float(od.get("aggression", 0.5)) * cnt
					wi += float(od.get("industriousness", 0.5)) * cnt
					ws += float(od.get("sociability", 0.5)) * cnt
					wc_m += float(od.get("caution", 0.5)) * cnt
				else:
					var sa_loc: float = 0.0
					var si_loc: float = 0.0
					var ss_loc: float = 0.0
					var sc_loc: float = 0.0
					var nloc: int = 0
					for mid_m in member_ids:
						if int(prev_faction.get(mid_m, -1)) != int(src_fid):
							continue
						var gm: AgentData = wm.agents[mid_m] as AgentData
						sa_loc += gm.aggression
						si_loc += gm.industriousness
						ss_loc += gm.sociability
						sc_loc += gm.caution
						nloc += 1
					var denom: float = maxf(1.0, float(nloc))
					wa += (sa_loc / denom) * cnt
					wi += (si_loc / denom) * cnt
					ws += (ss_loc / denom) * cnt
					wc_m += (sc_loc / denom) * cnt
			if tw > 0.0:
				wm._faction_archetype[fid] = {
					"aggression": wa / tw,
					"industriousness": wi / tw,
					"sociability": ws / tw,
					"caution": wc_m / tw,
				}
			var wo: Vector3 = Vector3.ZERO
			var wsum: float = 0.0
			for src_fid2 in src_counts.keys():
				var cnt2: float = float(src_counts[src_fid2])
				var op: Vector3
				if wm._faction_origin_position.has(src_fid2):
					op = wm._faction_origin_position[src_fid2] as Vector3
				else:
					var sm: Vector3 = Vector3.ZERO
					var nc2: int = 0
					for mid_o in member_ids:
						if int(prev_faction.get(mid_o, -1)) != int(src_fid2):
							continue
						sm += (wm.agents[mid_o] as AgentData).position
						nc2 += 1
					op = sm / maxf(1.0, float(nc2))
				wo += op * cnt2
				wsum += cnt2
			if wsum > 0.0:
				wm._faction_origin_position[fid] = wo / wsum
			var formed_min: float = wm._sim_time_total
			for src_fid3 in src_counts.keys():
				if wm._faction_formed_sim_time.has(src_fid3):
					formed_min = minf(formed_min, float(wm._faction_formed_sim_time[src_fid3]))
			wm._faction_formed_sim_time[fid] = formed_min
			for src_fid4 in src_counts.keys():
				var sfi: int = int(src_fid4)
				if sfi == fid:
					continue
				wm._faction_origin_position.erase(sfi)
				wm._faction_archetype.erase(sfi)
				wm._faction_formed_sim_time.erase(sfi)
	for k in wm._faction_color_by_member_signature.keys().duplicate():
		if not active_signatures.has(str(k)):
			wm._faction_color_by_member_signature.erase(k)
	for id2 in wm.agents.keys():
		var ad2: AgentData = wm.agents[id2]
		if not ad2.is_alive:
			continue
		var pf2: int = int(prev_faction.get(id2, -1))
		var nf2: int = ad2.faction_id
		var pc2: Color = prev_color.get(id2, WorldManager.FACTION_LONER_COLOR)
		var nc2: Color = get_faction_color(id2)
		if pf2 != nf2 or _faction_color_hex(pc2) != _faction_color_hex(nc2):
			wm.log_debug_event("color", "%s: faction %s→%s %s→%s" % [ad2.agent_name, str(pf2), str(nf2), _faction_color_hex(pc2), _faction_color_hex(nc2)])
	for bid in wm._bandit_agent_ids.keys():
		if not wm.agents.has(bid):
			continue
		var bd: AgentData = wm.agents[bid]
		if bd.is_alive:
			bd.faction_id = WorldManager.BANDIT_FACTION_ID
			wm._faction_colors[bid] = Color(0.38, 0.18, 0.14)
	_migrate_town_center_faction_keys_after_recompute()
	_prune_faction_identity_stale_keys()
	wm._faction_goals_validate_churn_after_recompute()



func get_faction_color(agent_id: int) -> Color:
	return wm._faction_colors.get(agent_id, WorldManager.FACTION_LONER_COLOR)



func get_faction_assignment_color_for_overlay(faction_id: int) -> Color:
	if faction_id < 0:
		var c0: Color = WorldManager.FACTION_LONER_COLOR
		return Color(c0.r, c0.g, c0.b, 0.4)
	for a in wm.agents.values():
		var ad: AgentData = a as AgentData
		if ad.is_alive and ad.faction_id == faction_id:
			var c: Color = get_faction_color(ad.id)
			return Color(c.r, c.g, c.b, 0.4)
	return Color(WorldManager.FACTION_LONER_COLOR.r, WorldManager.FACTION_LONER_COLOR.g, WorldManager.FACTION_LONER_COLOR.b, 0.4)



func get_territory_overlay_rings() -> Array:
	## Each entry: { "centroid": Vector3, "radius": float, "color": Color }
	var out: Array = []
	for k in wm._territory_centroids.keys():
		var fid: int = int(k)
		var alive_members: int = 0
		for a in wm.agents.values():
			if a.is_alive and a.faction_id == fid:
				alive_members += 1
		if alive_members < 2:
			continue
		var t: Dictionary = wm._territory_centroids[k] as Dictionary
		out.append(
			{
				"centroid": t["centroid"] as Vector3,
				"radius": float(t["radius"]),
				"color": get_faction_assignment_color_for_overlay(fid)
			}
		)
	return out




#!/usr/bin/env python3
"""Split world_manager.gd into core + world_manager_{social,economy,combat}.gd modules."""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WM_PATH = ROOT / "world_manager.gd"

WM_VARS = [
    "_workshop_prioritized_log_sim_by_faction",
    "_workshop_start_cooldown_wall_sec",
    "_faction_town_center_site_id",
    "_faction_origin_position",
    "_faction_formed_sim_time",
    "sprint_goals_transferred_by_kind",
    "sprint_goals_proposed_by_kind",
    "_witness_memory_keys",
    "_faction_color_by_member_signature",
    "_final_metrics_printed",
    "natural_deaths_interval",
    "walls_destroyed_interval",
    "leader_changes_interval",
    "_sprint_profession_mid_printed",
    "sprint_commitment_overrides",
    "sprint_civilians_killed_by_bandits",
    "_nav_rebake_pending",
    "_territory_centroids",
    "_faction_leaders_prev",
    "_faction_mutual_bonds",
    "_reproduction_tick",
    "combat_attacks_total",
    "deaths_combat_total",
    "deaths_natural_total",
    "sprint_faction_born",
    "sprint_merge_resisted_geographic",
    "sprint_merge_resisted_cultural",
    "sprint_merge_resisted_both",
    "sprint_goals_transferred",
    "sprint_goals_proposed",
    "sprint_goals_assigned",
    "sprint_goals_completed",
    "sprint_goals_abandoned",
    "_faction_archetype",
    "_faction_leaders",
    "_next_faction_goal_id",
    "_craft_progress",
    "_bandit_agent_ids",
    "_wild_zone_positions",
    "walls_destroyed_total",
    "sprint_animals_killed",
    "sprint_tools_crafted",
    "sprint_weapons_crafted",
    "sprint_clothing_crafted",
    "sprint_bandits_killed",
    "_faction_goals",
    "_sim_time_total",
    "_faction_colors",
    "territories_peak",
    "leader_changes_total",
    "walls_built_total",
    "shelters_completed",
    "births_total",
    "_used_agent_names",
    "_faction_tick",
    "_diag_tick",
    "build_sites",
    "resources",
    "next_animal_id",
    "_animals",
    "next_id",
    "agents",
    "bodies",
    "walls",
    "births_interval",
    "_nav_region",
    "_faction_wall_last_build",
]

WM_CONSTS = [
    "WITNESS_MEMORY_KEYS_MAX",
    "MUTUAL_FACTION_THRESHOLD",
    "MUTUAL_FACTION_BREAK_THRESHOLD",
    "MERGE_RESIST_TOWN_CENTER_DISTANCE",
    "MERGE_RESIST_ORIGIN_DISTANCE",
    "MERGE_RESIST_ARCHETYPE_DISTANCE",
    "MERGE_RESIST_AFFECTION_THRESHOLD",
    "GOSSIP_BLEED_NEGATIVE",
    "GOSSIP_BLEED_POSITIVE",
    "CROSS_FACTION_AFFECTION_DECAY_FACTOR",
    "CROSS_FACTION_ARCHETYPE_DRIFT_SCALE",
    "INTER_FACTION_HOSTILE_MAX",
    "INTER_FACTION_BLOOD_FEUD_MAX",
    "INTER_FACTION_FINE_MIN",
    "INTER_FACTION_COOPERATE_MIN",
    "ATTACK_TARGET_DETECT_RANGE_NORMAL",
    "ATTACK_TARGET_DETECT_RANGE_BLOOD_FEUD",
    "MELEE_STRIKE_INTERVAL",
    "FACTION_RECOMPUTE_INTERVAL",
    "BANDIT_FACTION_ID",
    "HOSTILE_FACTION_MIN_ID",
    "WORKSHOP_WOOD_REQUIRED",
    "STOREHOUSE_WOOD_REQUIRED",
    "FACTION_MIN_MEMBERS_FOR_STOREHOUSE",
    "STOREHOUSE_DEPOSIT_RANGE",
    "STOREHOUSE_WITHDRAW_RANGE",
    "WALL_RING_WOOD_FROM_STORE",
    "CRAFT_ACTION_DURATION",
    "ANIMAL_DEER_HEALTH",
    "ANIMAL_DEER_FLEE_RADIUS",
    "ANIMAL_DEER_FOOD_YIELD",
    "ANIMALS_PER_ZONE",
    "WILD_ZONE_COUNT",
    "GOAL_TTL_BUILD",
    "GOAL_TTL_PRODUCE",
    "GOAL_BONUS_GENERAL",
    "GOAL_BONUS_PRODUCE_CRAFT",
    "FACTION_LONER_COLOR",
    "FACTION_HSV_S",
    "FACTION_HSV_V",
    "FACTION_HUE_MIN_SEP",
    "FACTION_HUE_MAX_ATTEMPTS",
    "ACTION_COMMITMENT_DURATION_SEC",
    "FACTION_WALL_BUILD_COOLDOWN",
    "POPULATION_CAP",
    "REPRO_MIN_AGE",
    "REPRO_COOLDOWN",
    "REPRO_MUTUAL_AFFECTION",
    "CHILD_FACTION_ALLEGIANCE_START",
    "STARVATION_HUNGER_THRESHOLD",
    "STARVATION_TIME_LIMIT",
]

WM_EXPORTS = [
    "wood_per_shelter",
    "resource_respawn_time",
    "spawn_radius",
    "build_site_scene",
    "wall_segment_scene",
    "wall_gate_scene",
    "debug_log_interactions",
    "animal_deer_scene",
    "bandit_spawn_position",
    "bandit_count",
    "agent_scene",
    "food_source_scene",
    "wood_source_scene",
]

CORE_IMPL = {
    "_ready",
    "_process",
    "request_navigation_rebake",
    "count_alive_agents",
    "get_sim_time",
    "get_play_area_xz_half_extent",
    "clamp_position_xz_to_play_area",
    "log_debug_event",
    "spawn_agents",
    "spawn_resources",
    "random_position",
    "_init_wild_zones",
    "_profession_scores_from_personality",
    "_pick_best_profession_from_scores",
    "assign_profession_for_new_agent",
    "assign_profession_for_child",
    "_assign_all_spawn_professions",
    "_print_profession_distribution",
    "spawn_bandits",
    "spawn_animals_initial",
    "_spawn_deer_at_zone",
    "get_min_alive_agent_dist_sq_to",
    "get_nearest_alive_agent_position_to",
    "_tick_reproduction",
    "_can_reproduce_pair",
    "_blend_trait",
    "_unique_agent_name",
    "_seed_child_faction_allegiance",
    "_spawn_child_from_parents",
    "_cleanup_stale_agent_refs",
    "_natural_death_neighbor_memories",
    "_print_sim_diagnostic",
    "_exit_tree",
    "start_agent_death",
    "_schedule_agent_data_removal",
    "_leader_fallen_memories",
    "get_agent_data",
    "get_agent_position",
}

SOCIAL_FUNCS = {
    "_faction_color_hex",
    "get_faction_leader_id",
    "is_agent_leader",
    "get_territory_for_faction",
    "get_inter_faction_relationship_avg",
    "is_hostile_external_faction",
    "is_civilizational_faction",
    "is_bandit_agent_id",
    "is_bandit_agent",
    "can_factions_fight_each_other",
    "should_factions_seek_kill_each_other",
    "attack_pair_allowed",
    "get_inter_faction_blood_feud_attack_bonus",
    "get_inter_faction_social_cooperation_bonus",
    "get_inter_faction_build_cooperation_bonus",
    "get_leader_action_mimic_bonus",
    "_compute_territory_centroids",
    "_update_faction_leaders",
    "_count_leader_changes_since_last",
    "_apply_gossip_bleed",
    "_apply_cross_faction_affection_decay",
    "_apply_cross_faction_archetype_affection_drift",
    "_faction_find",
    "_faction_union",
    "_hue_circular_distance",
    "_member_ids_to_signature",
    "_jaccard_from_signatures",
    "_existing_cluster_hues",
    "_pick_new_cluster_hue",
    "_generate_new_cluster_color",
    "_faction_pair_key",
    "_faction_merge_pair_faction_key",
    "_faction_geographic_anchor_position",
    "_faction_archetype_distance",
    "_merge_resistance_details",
    "_resolve_new_faction_from_site_contributors",
    "_migrate_town_center_faction_keys_after_recompute",
    "_transfer_faction_identity_if_missing",
    "_prune_faction_identity_stale_keys",
    "_recompute_factions",
    "get_faction_color",
    "get_faction_assignment_color_for_overlay",
    "get_territory_overlay_rings",
}

ECON_FUNCS = {
    "get_home_rest_bonus_factor",
    "get_faction_mean_hunger",
    "get_faction_weapon_stock",
    "get_gather_speed_multiplier",
    "get_need_decay_multiplier_for_agent",
    "_build_site_matches_faction",
    "_empty_store_inv",
    "_empty_store_reserved",
    "_ensure_site_store_reserved",
    "_storehouse_unreserved_amount",
    "get_faction_store_unreserved_total",
    "count_living_faction_members",
    "faction_has_completed_storehouse",
    "faction_has_incomplete_storehouse",
    "should_start_storehouse",
    "get_faction_store_total",
    "_add_faction_store_resource",
    "_consume_faction_store_resource",
    "find_nearest_completed_storehouse_for_deposit",
    "find_nearest_storehouse_with_stock",
    "is_completed_storehouse_site",
    "try_deposit_to_storehouse",
    "try_withdraw_from_storehouse",
    "has_incomplete_workshop_for_faction",
    "crafter_is_near_faction_workshop",
    "find_incomplete_workshop_for_wood_within",
    "faction_needs_workshop_wood_supply",
    "maybe_log_workshop_prioritized",
    "should_start_workshop_for_crafter",
    "workshop_has_craftable_recipe",
    "find_nearest_completed_workshop_for_faction",
    "find_nearest_craft_ready_workshop_within",
    "try_deposit_stash_at_workshop",
    "_consume_workshop_stash_wood",
    "_consume_workshop_stash_food",
    "_pick_craft_recipe_for_site",
    "_consume_craft_and_grant",
    "_release_reservation_entries",
    "_try_reserve_faction_materials",
    "_faction_goals_array",
    "_faction_has_active_goal_kind",
    "_remove_goal_by_id",
    "_transfer_goal_to_faction",
    "_abandon_goal",
    "_complete_goal",
    "_log_goal_proposed",
    "_log_goal_assigned",
    "count_living_profession_in_faction",
    "_pick_assignee_for_build_goal",
    "_pick_crafter_for_faction",
    "_first_completed_workshop_site_id",
    "_append_goal",
    "_faction_goals_validate_churn_after_recompute",
    "_faction_goals_tick_ttl",
    "_maybe_propose_faction_goals",
    "_faction_goals_tick_proposal_and_ttl",
    "get_assigned_goal_for_agent",
    "get_goal_utility_bonus",
    "_on_craft_completed_for_goals",
    "_on_build_site_completed_for_goals",
    "advance_craft",
    "find_nearest_food_source",
    "find_nearest_wood_source",
    "find_nearest_resource",
    "find_nearest_agent",
    "_agent_can_contribute_to_build_site",
    "find_build_site_for_agent",
    "should_start_build_site",
    "has_nearby_incomplete_build_site",
    "create_build_site",
    "wood_needed_at_build_site",
    "harvest_resource",
    "respawn_resource_after_delay",
    "contribute_wood_to_build_site",
    "get_build_site_contributors",
    "get_resource_position",
    "get_build_site_position",
}

COMBAT_FUNCS = {
    "find_nearest_enemy_wall",
    "get_wall_position",
    "is_wall_id",
    "on_wall_destroyed_with_attacker",
    "on_wall_destroyed",
    "_try_build_walls_all_factions",
    "_build_wall_ring_for_faction",
    "_spawn_wall_entity",
    "apply_wall_attack",
    "_register_attack_witnesses",
    "_witness_memory_keys_trim_if_needed",
    "_territory_violation_on_attack",
    "apply_melee_attack",
    "apply_melee_to_animal",
    "is_animal_alive",
    "update_animal_position",
    "damage_animal",
    "_finish_animal_kill",
    "_animal_hunt_reservation_available",
    "find_nearest_huntable_animal",
    "clear_hunt_reservation_for_agent",
    "reserve_hunt_target",
    "get_animal_position",
    "log_commitment_override",
    "is_agent_commitment_target_valid",
    "find_nearest_attack_target",
}


def module_for(name: str) -> str:
    if name in SOCIAL_FUNCS:
        return "social"
    if name in ECON_FUNCS:
        return "economy"
    if name in COMBAT_FUNCS:
        return "combat"
    if name in CORE_IMPL:
        return "core"
    raise KeyError(name)


def parse_functions(lines):
    funcs = []
    for i, line in enumerate(lines):
        m = re.match(r"^func (\w+)", line)
        if m:
            funcs.append((m.group(1), i))
    out = []
    for j, (name, start) in enumerate(funcs):
        end = funcs[j + 1][1] if j + 1 < len(funcs) else len(lines)
        out.append((name, start, end))
    return out


def collect_signature_lines(lines, start: int) -> tuple[str, int]:
    """Join multiline func signature; return (joined, first_body_line_idx)."""
    parts: list[str] = []
    i = start
    while i < len(lines):
        stripped = lines[i].rstrip("\n")
        parts.append(lines[i])
        if re.search(r"\)\s*(?:->\s*.+)?\s*:\s*$", stripped):
            return "".join(parts), i + 1
        i += 1
    return "".join(parts), i


def split_params(inner: str) -> list[str]:
    if not inner.strip():
        return []
    depth = 0
    cur: list[str] = []
    parts: list[str] = []
    for c in inner:
        if c in "([{":
            depth += 1
            cur.append(c)
        elif c in ")]}":
            depth -= 1
            cur.append(c)
        elif c == "," and depth == 0:
            parts.append("".join(cur).strip())
            cur = []
        else:
            cur.append(c)
    if cur:
        parts.append("".join(cur).strip())
    names = []
    for p in parts:
        if not p:
            continue
        names.append(p.split(":", 1)[0].strip())
    return names


def make_stub(sig_block: str, mod: str) -> str:
    one_line = " ".join(sig_block.split())
    m = re.match(r"^func\s+(\w+)\s*\((.*)\)\s*(?:->\s*(.+?))?\s*:\s*$", one_line)
    if not m:
        raise ValueError(f"Bad signature block: {sig_block!r}")
    name, inner, ret = m.group(1), m.group(2), m.group(3)
    args = split_params(inner)
    argcall = ", ".join(args)
    target = {"social": "_mod_social", "economy": "_mod_economy", "combat": "_mod_combat"}[mod]
    # Preserve original formatting: use first line of sig for func decl if single line else multiline
    decl_lines = sig_block.rstrip("\n").splitlines()
    if len(decl_lines) == 1:
        decl = decl_lines[0]
    else:
        decl = sig_block.rstrip()
    if ret is None:
        return f"{decl}\n\t{target}.{name}({argcall})\n"
    if ret == "void":
        return f"{decl}\n\t{target}.{name}({argcall})\n"
    return f"{decl}\n\treturn {target}.{name}({argcall})\n"


def transform_body(body: str, mod: str) -> str:
    body = re.sub(r"\bget_tree\(\)", "wm.get_tree()", body)
    body = re.sub(r"\badd_child\(", "wm.add_child(", body)
    body = re.sub(r"\bis_inside_tree\(\)", "wm.is_inside_tree()", body)
    for v in sorted(WM_VARS, key=len, reverse=True):
        body = re.sub(rf"\b{re.escape(v)}\b", f"wm.{v}", body)
    for c in WM_CONSTS:
        body = re.sub(rf"\b{re.escape(c)}\b", f"WorldManager.{c}", body)
    for ex in WM_EXPORTS:
        body = re.sub(rf"\b{re.escape(ex)}\b", f"wm.{ex}", body)
    return body


def postprocess_social(t: str) -> str:
    t = t.replace(
        "_faction_goals_validate_churn_after_recompute()",
        "wm._faction_goals_validate_churn_after_recompute()",
    )
    t = t.replace("log_debug_event(", "wm.log_debug_event(")
    t = t.replace("get_agent_data(", "wm.get_agent_data(")
    return t


def postprocess_combat(t: str) -> str:
    t = t.replace("wm._nav_region.wm.add_child(", "wm._nav_region.add_child(")
    reps = [
        ("attack_pair_allowed(", "wm.attack_pair_allowed("),
        ("can_factions_fight_each_other(", "wm.can_factions_fight_each_other("),
        ("is_civilizational_faction(", "wm.is_civilizational_faction("),
        ("should_factions_seek_kill_each_other(", "wm.should_factions_seek_kill_each_other("),
        ("is_hostile_external_faction(", "wm.is_hostile_external_faction("),
        ("is_bandit_agent(", "wm.is_bandit_agent("),
        ("get_faction_weapon_stock(", "wm.get_faction_weapon_stock("),
        ("log_debug_event(", "wm.log_debug_event("),
        ("request_navigation_rebake()", "wm.request_navigation_rebake()"),
        ("start_agent_death(", "wm.start_agent_death("),
        ("get_agent_data(", "wm.get_agent_data("),
        ("get_inter_faction_blood_feud_attack_bonus(", "wm.get_inter_faction_blood_feud_attack_bonus("),
        ("get_faction_store_total(", "wm.get_faction_store_total("),
        ("_consume_faction_store_resource(", "wm._consume_faction_store_resource("),
        ("_spawn_deer_at_zone(", "wm._spawn_deer_at_zone("),
    ]
    for a, b in reps:
        t = t.replace(a, b)
    return t


def postprocess_economy(t: str) -> str:
    reps = [
        ("log_debug_event(", "wm.log_debug_event("),
        ("is_bandit_agent(", "wm.is_bandit_agent("),
        ("get_faction_leader_id(", "wm.get_faction_leader_id("),
        ("is_civilizational_faction(", "wm.is_civilizational_faction("),
        ("get_inter_faction_relationship_avg(", "wm.get_inter_faction_relationship_avg("),
        ("get_territory_for_faction(", "wm.get_territory_for_faction("),
    ]
    for a, b in reps:
        t = t.replace(a, b)
    return t


def patch_core_process_and_ready(text: str) -> str:
    reps_proc = [
        ("\t\t_recompute_factions()\n", "\t\t_mod_social._recompute_factions()\n"),
        ("\t\t_compute_territory_centroids()\n", "\t\t_mod_social._compute_territory_centroids()\n"),
        ("\t\t_update_faction_leaders()\n", "\t\t_mod_social._update_faction_leaders()\n"),
        ("\t\t_count_leader_changes_since_last()\n", "\t\t_mod_social._count_leader_changes_since_last()\n"),
        ("\t\t_faction_goals_tick_proposal_and_ttl()\n", "\t\t_mod_economy._faction_goals_tick_proposal_and_ttl()\n"),
        ("\t\t_apply_gossip_bleed()\n", "\t\t_mod_social._apply_gossip_bleed()\n"),
        ("\t\t_apply_cross_faction_affection_decay()\n", "\t\t_mod_social._apply_cross_faction_affection_decay()\n"),
        (
            "\t\t_apply_cross_faction_archetype_affection_drift()\n",
            "\t\t_mod_social._apply_cross_faction_archetype_affection_drift()\n",
        ),
        ("\t\t_try_build_walls_all_factions()\n", "\t\t_mod_combat._try_build_walls_all_factions()\n"),
    ]
    for a, b in reps_proc:
        text = text.replace(a, b)
    reps_ready = [
        ("\t_recompute_factions()\n", "\t_mod_social._recompute_factions()\n"),
        ("\t_compute_territory_centroids()\n", "\t_mod_social._compute_territory_centroids()\n"),
        ("\t_update_faction_leaders()\n", "\t_mod_social._update_faction_leaders()\n"),
    ]
    for a, b in reps_ready:
        text = text.replace(a, b)
    return text


def main():
    lines = WM_PATH.read_text().splitlines(keepends=True)
    first_func = next(i for i, ln in enumerate(lines) if re.match(r"^func ", ln))
    header = "".join(lines[:first_func])

    inject = (
        "\nconst _WorldManagerSocialScr = preload(\"res://scripts/world_manager_social.gd\")\n"
        "const _WorldManagerEconomyScr = preload(\"res://scripts/world_manager_economy.gd\")\n"
        "const _WorldManagerCombatScr = preload(\"res://scripts/world_manager_combat.gd\")\n\n"
        "var _mod_social: Node\nvar _mod_economy: Node\nvar _mod_combat: Node\n\n"
    )
    hl = header.splitlines(keepends=True)
    ins_at = 0
    for i in range(len(hl) - 1, -1, -1):
        if hl[i].startswith("const "):
            ins_at = i + 1
            break
    header = "".join(hl[:ins_at]) + inject + "".join(hl[ins_at:])

    func_blocks = parse_functions(lines)
    by_mod: dict[str, list[str]] = {"social": [], "economy": [], "combat": []}
    stubs: list[str] = []

    for name, start, end in func_blocks:
        mod = module_for(name)
        sig_block, body_start = collect_signature_lines(lines, start)
        body = "".join(lines[body_start:end])
        full_func = sig_block + body
        if mod == "core":
            continue
        body_t = transform_body(full_func, mod)
        if mod == "social":
            body_t = postprocess_social(body_t)
        elif mod == "combat":
            body_t = postprocess_combat(body_t)
        elif mod == "economy":
            body_t = postprocess_economy(body_t)
        by_mod[mod].append(body_t)
        stubs.append(make_stub(sig_block, mod))

    MODULE_HEADER = (
        "extends Node\nclass_name WorldManagerSocial\n\n"
        "var wm: WorldManager\n\n"
        "func setup(main: WorldManager) -> void:\n"
        "\twm = main\n\n"
    )
    MODULE_HEADER_E = MODULE_HEADER.replace("WorldManagerSocial", "WorldManagerEconomy")
    MODULE_HEADER_C = MODULE_HEADER.replace("WorldManagerSocial", "WorldManagerCombat")

    (ROOT / "world_manager_social.gd").write_text(
        MODULE_HEADER + "\n".join(by_mod["social"]) + "\n"
    )
    (ROOT / "world_manager_economy.gd").write_text(
        MODULE_HEADER_E + "\n".join(by_mod["economy"]) + "\n"
    )
    (ROOT / "world_manager_combat.gd").write_text(
        MODULE_HEADER_C + "\n".join(by_mod["combat"]) + "\n"
    )

    core_parts: list[str] = []
    for name, start, end in func_blocks:
        if module_for(name) != "core":
            continue
        sig_block, body_start = collect_signature_lines(lines, start)
        core_parts.append(sig_block + "".join(lines[body_start:end]))

    ready_new = core_parts[0]
    assert ready_new.startswith("func _ready")
    MOD_SETUP = (
        "\tvar scr_s: GDScript = _WorldManagerSocialScr as GDScript\n"
        "\t_mod_social = scr_s.new()\n"
        "\t_mod_social.name = \"WorldManagerSocial\"\n"
        "\t_mod_social.setup(self)\n"
        "\tadd_child(_mod_social)\n"
        "\tvar scr_e: GDScript = _WorldManagerEconomyScr as GDScript\n"
        "\t_mod_economy = scr_e.new()\n"
        "\t_mod_economy.name = \"WorldManagerEconomy\"\n"
        "\t_mod_economy.setup(self)\n"
        "\tadd_child(_mod_economy)\n"
        "\tvar scr_c: GDScript = _WorldManagerCombatScr as GDScript\n"
        "\t_mod_combat = scr_c.new()\n"
        "\t_mod_combat.name = \"WorldManagerCombat\"\n"
        "\t_mod_combat.setup(self)\n"
        "\tadd_child(_mod_combat)\n"
    )
    ready_new = ready_new.replace("\n\t_init_wild_zones()\n", "\n" + MOD_SETUP + "\t_init_wild_zones()\n")
    core_parts[0] = patch_core_process_and_ready(ready_new)

    for i, part in enumerate(core_parts):
        if part.startswith("func _process"):
            core_parts[i] = patch_core_process_and_ready(part)
        if part.startswith("func _print_sim_diagnostic"):
            core_parts[i] = part.replace(
                "_faction_goals_array(", "_mod_economy._faction_goals_array("
            )
        if part.startswith("func _exit_tree"):
            core_parts[i] = part.replace(
                "\t_mod_social._compute_territory_centroids()\n",
                "\t_mod_social._compute_territory_centroids()\n",
            )
            if "\t_compute_territory_centroids()\n" in core_parts[i]:
                core_parts[i] = core_parts[i].replace(
                    "\t_compute_territory_centroids()\n",
                    "\t_mod_social._compute_territory_centroids()\n",
                )
            core_parts[i] = core_parts[i].replace(
                "_faction_archetype_distance(",
                "_mod_social._faction_archetype_distance(",
            )

    new_wm = header + "".join(core_parts) + "\n" + "".join(stubs)
    new_wm = new_wm.replace(
        "\tclear_hunt_reservation_for_agent(agent_id)\n",
        "\t_mod_combat.clear_hunt_reservation_for_agent(agent_id)\n",
    )
    WM_PATH.write_text(new_wm)
    print("OK lines", len(new_wm.splitlines()))


if __name__ == "__main__":
    main()

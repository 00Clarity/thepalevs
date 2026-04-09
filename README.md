# The Pale vs 1

Godot **4.6** (Forward Plus) 3D simulation: autonomous agents gather resources, build shelters, form **factions** from pairwise affection, negotiate **cross-faction diplomacy** from collective averages, fight or cooperate, reproduce, and die. **WorldManager** owns the world; **AgentData** is pure logic; **AgentBody** is the CharacterBody3D + NavigationAgent3D; **UtilityAI** scores actions each re-evaluation.

Main scene: `main.tscn` → `WorldManager` + navigation mesh + camera + `DebugOverlay`.

---

## Runtime loop

1. **`_process` (WorldManager)**  
   Every **3 s**: `_recompute_factions()` (union-find cliques + colors), `_compute_territory_centroids()`, `_update_faction_leaders()`, leader-change accounting, `_apply_gossip_bleed()`, `_try_build_walls_all_factions()`.  
   Every **2 s**: `_tick_reproduction()`.  
   Every **5 s**: `_print_sim_diagnostic()` (console).

2. **`_physics_process` (AgentBody)**  
   Needs decay; age; **0.5 s** action re-evaluation via `UtilityAI.choose_action`; **1.0 s** faction tint refresh; movement along nav path; action execution (eat, rest, socialize, build, melee, wall hits).

Physics: **Jolt** (`project.godot`).

---

## Exported parameters (`WorldManager`)

| Parameter | Default | Role |
|-----------|---------|------|
| `agent_count` | 10 | Initial agents spawned in `spawn_agents()`. |
| `food_source_count` | 12 | Food pickups (50% above an original 8 baseline). |
| `wood_source_count` | 6 | Wood pickups. |
| `spawn_radius` | 30 | Random XZ spread for agents and resources (`random_position()`, y = 0.5). |
| `resource_respawn_time` | 30 | Seconds before a harvested resource becomes available again. |
| `wood_per_shelter` | 8 | Wood units required to complete a shelter at a build site. |

Scenes must be assigned on `WorldManager`: `agent_scene`, `food_source_scene`, `wood_source_scene`, `build_site_scene`, `wall_segment_scene`, `wall_gate_scene`.

---

## Core constants (`world_manager.gd`)

### Time / cadence

| Constant | Value | Role |
|----------|-------|------|
| `FACTION_RECOMPUTE_INTERVAL` | 3.0 s | Faction membership + colors + related updates. |
| `REPRODUCTION_INTERVAL` | 2.0 s | Reproduction scan cadence. |
| `DIAG_INTERVAL` | 5.0 s | Diagnostic print interval. |
| `MELEE_STRIKE_INTERVAL` | 0.5 s | Minimum time between melee or wall strikes per attacker. |

### Factions (same-faction cliques)

| Constant | Value | Role |
|----------|-------|------|
| `MUTUAL_FACTION_THRESHOLD` | 30 | Edges connect if **both** `get_affection` directions exceed this; union-find yields components. |
| | | Cliques with **≥ 2** members get a stable `faction_id` (root id) and a shared HSV color; singletons are **loners** (`faction_id = -1`, gray `FACTION_LONER_COLOR`). |
| `FACTION_HUE_MIN_SEP` | 0.08 | Minimum hue separation for new faction colors. |
| `FACTION_HUE_MAX_ATTEMPTS` | 10 | Retries picking a hue. |

### Cross-faction diplomacy

**Average** between faction A and B: mean over all living pairs (a ∈ A, b ∈ B) of  
`(affection_a→b + affection_b→a) / 2`.

| Constant | Value | Role |
|----------|-------|------|
| `INTER_FACTION_HOSTILE_MAX` | −50 | If average **≤** this, factions **may** fight and siege walls. |
| `INTER_FACTION_BLOOD_FEUD_MAX` | −90 | If average **≤** this, **blood feud**: extended attack detection + large attack utility bonus. |
| `INTER_FACTION_FINE_MIN` | 25 | Above this: small socialize bonus vs other faction. |
| `INTER_FACTION_COOPERATE_MIN` | 75 | Above this: larger socialize / build cooperation bonuses. |
| `ATTACK_TARGET_DETECT_RANGE_NORMAL` | 15 | Max distance to **consider** an enemy agent as attack target (non–blood feud). |
| `ATTACK_TARGET_DETECT_RANGE_BLOOD_FEUD` | 55 | Used as `max(normal, 55)` for blood-feud pairs so agents **hunt** at range. |
| Blood feud attack bonus | **+95** | Added to utility attack score (`get_inter_faction_blood_feud_attack_bonus`). |

Loners (`faction_id == -1`) do not participate in cross-faction averages for combat targeting.

### Reproduction

| Constant | Value | Role |
|----------|-------|------|
| `REPRO_MIN_AGE` | 15 | Sim seconds; both parents must be older. |
| `REPRO_COOLDOWN` | 30 | Sim seconds since last birth per parent. |
| `REPRO_MUTUAL_AFFECTION` | 70 | Both directions must exceed this. |
| `POPULATION_CAP` | 40 | No new births when alive count ≥ cap. |

Child: blended traits ±0.1 noise, same `faction_id` as parents, spawned midpoint between parents.

### Gossip / witnesses

| Constant | Value | Role |
|----------|-------|------|
| `GOSSIP_BLEED_FRACTION` | 0.2 | Each faction tick: `modify_affection(oid, reputation[oid] * this)` toward agents with nonzero reputation entries. |
| Witness radius (melee) | 20 | Observers within range of **attacker** get `reputation[attacker] -= 5` and optional memory (deduped by keys, trim at `WITNESS_MEMORY_KEYS_MAX` 500). |

### Walls

| Constant | Value | Role |
|----------|-------|------|
| `FACTION_WALL_BUILD_COOLDOWN` | 30 | Sim seconds between automatic wall rings per faction. |
| Ring placement | — | Requires ≥ **3** members, ≥ **1** completed home in faction, territory centroid exists; **8** segments; **2** gates (slots 0 and 4); ring radius = territory radius + **3**. |

Wall / melee **damage**: **28** HP per hit (`apply_melee_attack`, `apply_wall_attack` → `take_damage`).

---

## Agent model (`AgentData`)

- **Personality** (0–1, fixed at spawn): `sociability`, `industriousness`, `aggression`, `caution`.
- **Needs** (0–100, decay in body): `hunger`, `rest`, `social`.
- **Relationships**: `relationships[other_id]` affection in **[−100, 100]**.
- **Reputation**: `reputation[target_id]` from witnessed events; feeds gossip bleed into affection.
- **Memory**: up to **10** string entries; grudge check looks for substring `"Attack"`.
- **Aging**: `max_age` random **180–240** sim seconds at spawn; past `max_age` → natural death; after **70%** of lifespan, elderly debuff (max health ×0.8, speed ×0.8 once).

---

## Utility AI (summary)

Highest scored action wins; **wander** is floor score **5**. **Leader mimic**: non-leaders within **30** m of their faction leader copy the leader’s current action with **+15** bonus.

Notable scoring hooks:

- **Eat** if carrying food: need-based.
- **Gather** food/wood: hunger and industriousness; wood boosted if build site needs wood or friends + nearby incomplete site.
- **Rest**: need × caution; **×2** if within **15** m of completed home site.
- **Socialize**: nearest agent + cross-faction cooperation bonus if diplomacy allows.
- **Attack**: nearest valid enemy in range (blood feud uses extended range); base score + aggression + grudge + blood-feud bonus.
- **Attack wall**: only if no enemy agent target in range; aggression-weighted.
- **Build**: when carrying wood at a build site + cross-faction build cooperation bonus.

---

## Combat and territory

- **Melee** requires nav finished and distance to victim **≤ 15** (body).
- **Territory violation** (attacker inside victim faction disk): rally pairs among defenders within **30** m of attacker get **+20** mutual affection bursts and a memory.

---

## Leaders

Per faction with ≥ 2 members: leader = member with **maximum sum of incoming affection from other members**. Used for mimic bonus only; **tint color does not depend on leader**.

---

## Debug overlay (`debug_overlay.gd`)

Draws faction **territory rings** (ground circles, faction color at ~40% alpha) and HUD text; raycasts from camera for agent hover. Assign `world_manager` and `camera` in the editor.

---

## Project layout (scripts)

| Script | Role |
|--------|------|
| `world_manager.gd` | Simulation authority, spawning, diplomacy, combat, buildings, walls, diagnostics. |
| `agent_data.gd` | Logical agent state. |
| `agent_body.gd` | Movement, needs decay, action execution. |
| `utility_ai.gd` | Action scoring. |
| `debug_overlay.gd` | HUD + territory visualization. |
| `wall.gd` | Wall segment/gate health and destruction hooks. |
| `build_site.gd`, `fly_camera.gd`, `nav_region_bake.gd` | Scene helpers. |

---

## Headless / export

`.godot/` is gitignored. Use Godot’s export presets for builds; `export.cfg` is ignored by default in this repo.

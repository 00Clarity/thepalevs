# The Pale vs 1

Godot **4.6** (Forward Plus) 3D simulation: autonomous agents gather resources, build shelters, form **factions** from pairwise affection, negotiate **cross-faction diplomacy** from collective averages, fight or cooperate, reproduce, starve, and die. **WorldManager** owns the world; **AgentData** is pure logic; **AgentBody** is the CharacterBody3D + NavigationAgent3D; **UtilityAI** scores actions each re-evaluation.

Main scene: `main.tscn` — root `Node3D` with **`NavigationRegion3D`** (ground mesh + collision + `nav_region_bake.gd` bake), **`WorldManager`**, **`Camera3D`** (`fly_camera.gd`), **`CanvasLayer`** / **`DebugOverlay`**.

**Autoload:** `SimDebugLog` (`scripts/sim_debug_log.gd`) — ring buffer of interaction events (HUD + optional console + headless export).

Long-form design notes (not required to run the game): `scripts/The_Pale_Full_Systems_Architecture.md`.

---

## Runtime loop

1. **`_process` (WorldManager)**  
   Every **3 s**: `_recompute_factions()` (union-find cliques + visual colors), `_compute_territory_centroids()`, `_update_faction_leaders()`, leader-change accounting, `_apply_gossip_bleed()`, `_apply_cross_faction_affection_decay()`, `_try_build_walls_all_factions()`.  
   Every **2 s**: `_tick_reproduction()`.  
   Every **5 s**: `_print_sim_diagnostic()` (console).  
   When **`request_navigation_rebake()`** was called (e.g. after wall destroy), rebake runs **at most once** on the next frame.  
   `_sim_time_total` accumulates real `delta` (wall-clock seconds in normal play; in headless with `--fixed-fps`, step size is fixed so **sim time** tracks frame count × `delta`).

2. **`_physics_process` (AgentBody)**  
   Needs decay; aging; **starvation** check; **0.5 s** action re-evaluation via `UtilityAI.choose_action`; **1.0 s** faction tint refresh; movement along nav path; action execution (eat, rest, socialize, build, melee, wall hits).

Physics: **Jolt** (`project.godot`).

---

## Exported parameters (`WorldManager`)

| Parameter | Default | Role |
|-----------|---------|------|
| `agent_count` | 10 | Initial agents spawned in `spawn_agents()`. |
| `food_source_count` | 12 | Food pickups. |
| `wood_source_count` | 6 | Wood pickups. |
| `spawn_radius` | 30 | Random XZ spread for agents and resources (`random_position()`, y = 0.5). |
| `resource_respawn_time` | 30 | Seconds before a harvested resource becomes available again. |
| `wood_per_shelter` | 8 | Wood units required to complete a shelter at a build site. |
| `debug_log_interactions` | `true` | When `true`, `log_debug_event()` sends lines to **SimDebugLog** (and mirrors to stdout if headless / F4). |
| `audit_log_level` | **Off** | **SimAuditLog** file under `user://audit_logs/run_<unix>.jsonl` (JSON Lines). Does not require the debug pane. |

Scenes must be assigned on `WorldManager`: `agent_scene`, `food_source_scene`, `wood_source_scene`, `build_site_scene`, `wall_segment_scene`, `wall_gate_scene` (see `prefabs/*.tscn`).

---

## Agent body cadence (`agent_body.gd`)

| Item | Value | Role |
|------|-------|------|
| `ACTION_INTERVAL` | 0.5 s | `UtilityAI.choose_action` + nav target refresh. |
| `TINT_INTERVAL` | 1.0 s | Faction tint mesh update from `WorldManager.get_faction_color`. |
| `move_speed` | 3.5 (`@export`) | Base walk speed; elderly debuff multiplies by **0.8** once. |
| Wander offset | ±10 m | Random target when action is `wander`. |
| Socialize proximity | **≤ 3** m | Affection + social gain only when close to partner. |
| Melee / wall strike range | **≤ 15** m | `execute_current_action` distance check (separate from blood-feud **detect** range). |
| Rest gain | +8 / s | While action `rest`. |
| Social gain | +15 / s (+ directed affection) | While socializing in range. |
| Build cooperation | +5 each way | Contributor pairs when wood is delivered. |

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

Connectivity uses **union–find** on living agents: an edge exists between two agents iff **both** directions of affection exceed `MUTUAL_FACTION_THRESHOLD`.

| Constant / rule | Value | Role |
|-----------------|-------|------|
| `MUTUAL_FACTION_THRESHOLD` | 30 | Mutual edge threshold (both `get_affection` > this). |
| **Clique size** | ≥ 2 | Component becomes a faction; **singletons are loners** (`faction_id = -1`, `FACTION_LONER_COLOR`). |
| **Canonical `faction_id`** | `min(living agent id in component)` | Stable id; not the raw union-find root (which can vary with union order). |
| **Color** | HSV per **member-set continuity** | `_faction_color_by_member_signature`: each tick’s cluster is a sorted **signature** of member ids. A new cluster **reuses** the stored color of the best prior signature with **Jaccard similarity ≥ 0.5** (`|∩|/|∪|`); otherwise a new HSV color is picked (separating from existing hues). **Gameplay `faction_id`** remains `min(living id)`; **tint is not keyed by `faction_id`**, so canonical id shifts do not recolor the whole group. |
| `FACTION_LONER_COLOR` | ≈ (0.82, 0.82, 0.86) | Singletons / overlay fallback. |
| `FACTION_HSV_S` / `FACTION_HSV_V` | 1.0 / 0.85 | Saturation / value for procedurally picked faction hues. |
| `FACTION_HUE_MIN_SEP` | 0.08 | Minimum hue separation for **new** assignments. |
| `FACTION_HUE_MAX_ATTEMPTS` | 10 | Retries picking a hue. |

### Cross-faction diplomacy

**Average** between faction A and B: mean over all living pairs (a ∈ A, b ∈ B) of  
`(affection_a→b + affection_b→a) / 2`.

| Constant | Value | Role |
|----------|-------|------|
| `INTER_FACTION_HOSTILE_MAX` | −30 | If average **≤** this, factions **may** fight and siege walls (fragile peace). |
| `INTER_FACTION_BLOOD_FEUD_MAX` | −90 | If average **≤** this, **blood feud**: extended attack detection + large attack utility bonus. |
| `INTER_FACTION_FINE_MIN` | 25 | Above this: small socialize bonus vs other faction. |
| `INTER_FACTION_COOPERATE_MIN` | 75 | Above this: larger socialize / build cooperation bonuses. |
| `ATTACK_TARGET_DETECT_RANGE_NORMAL` | 15 | Max distance to consider an enemy agent (non–blood feud); melee still requires **≤ 15** m to strike. |
| `ATTACK_TARGET_DETECT_RANGE_BLOOD_FEUD` | 55 | Effective detect range is `max(normal, 55)` for blood-feud pairs. |
| Blood feud attack bonus | **+95** | Added to utility attack score (`get_inter_faction_blood_feud_attack_bonus`). |

Loners (`faction_id == -1`) do not participate in cross-faction combat targeting / averages.

### Starvation

| Constant | Value | Role |
|----------|-------|------|
| `STARVATION_HUNGER_THRESHOLD` | 15 | At or below: agent accumulates `hunger_critical_time`. |
| `STARVATION_TIME_LIMIT` | 42 | Consecutive sim seconds at/under threshold → `start_agent_death(..., true, "starvation")`. |
| Reset | — | When hunger rises **above** threshold, `hunger_critical_time` resets to 0. |

### Reproduction

| Constant | Value | Role |
|----------|-------|------|
| `REPRO_MIN_AGE` | 15 | Sim seconds; both parents must be older. |
| `REPRO_COOLDOWN` | 30 | Sim seconds since last birth per parent. |
| `REPRO_MUTUAL_AFFECTION` | 70 | Both directions must exceed this. |
| `POPULATION_CAP` | 40 | No new births when alive count ≥ cap. |

Child: mean of parents’ traits ±**0.1** noise (clamped 0–1); parents’ **`faction_id`**; spawn at midpoint (**y = 0.5**); fresh needs/health; **+10** affection each way between parents; **one** birth per reproduction tick (first eligible pair in scan order). Reproduction only considers pairs in the **same** faction (`faction_id ≥ 0`).

### Gossip / witnesses

| Constant | Value | Role |
|----------|-------|------|
| `GOSSIP_BLEED_NEGATIVE` | 0.4 | Negative reputation bleeds into affection faster (scandals spread). |
| `GOSSIP_BLEED_POSITIVE` | 0.15 | Positive reputation bleeds more slowly (good news travels slowly). |
| Witness radius (melee) | 20 | Observers within range of **attacker** get `reputation[attacker] -= 5` and optional memory (deduped; trim at `WITNESS_MEMORY_KEYS_MAX` **500**). |

### Cross-faction affection decay

Every **3 s** (same cadence as faction recompute), each **directed** affection edge between agents in **different** factions (or involving a loner) is multiplied by **`CROSS_FACTION_AFFECTION_DECAY_FACTOR` (0.99)**—**1% drift toward 0** per tick. Pairs in the **same** faction (`faction_id ≥ 0` and equal) are **unchanged** so clique formation (`MUTUAL_FACTION_THRESHOLD`) stays stable.

### Walls

| Constant | Value | Role |
|----------|-------|------|
| `FACTION_WALL_BUILD_COOLDOWN` | 30 | Sim seconds between automatic wall rings per faction. |
| Ring placement | — | ≥ **3** members, ≥ **1** completed home, territory centroid exists; **8** segments; **2** gates (slots 0 and 4); ring radius = territory radius + **3**; gate opening axis points toward nearest other faction centroid when possible. |

Wall / melee **damage**: **28** HP per strike to **agents** and to **walls** (`apply_melee_attack`, `apply_wall_attack`). **`BuildableWall`** (`wall.gd`): default **`max_health` 200**; destruction triggers nav **rebake** and ally memories within **20** m.

### Build sites

| Rule | Value | Role |
|------|-------|------|
| `wood_per_shelter` | 8 (`WorldManager` export) | Wood ticks to complete. |
| New site spawn | — | `create_build_site`: offset ±3 m from agent; contributors get `home_site_id` on complete. |
| Auto-create site | — | `should_start_build_site`: agent needs some relationship **> 20**; **10 s** real-time cooldown per agent (`last_build_site_attempt`, wall-clock `Time.get_ticks_msec`). |
| Wood gather AI boost | **30** m | If agent has a friend (>20 affection) and `has_nearby_incomplete_build_site(..., 30)`, wood gather score **×2**. |

---

## Agent model (`AgentData`)

- **Personality** (0–1, fixed at spawn): `sociability`, `industriousness`, `aggression`, `caution`.
- **Needs** (0–100, decay in body): `hunger`, `rest`, `social`.
- **`hunger_critical_time`**: consecutive sim seconds at/below starvation threshold; reset when fed.
- **Relationships**: `relationships[other_id]` affection in **[−100, 100]**.
- **Reputation**: `reputation[target_id]` from witnessed events; feeds gossip bleed into affection.
- **Memory**: up to **10** entries; grudge bonus checks substring `"Attack"`.
- **Aging**: `max_age` random **180–240** sim seconds at spawn; past `max_age` → natural death (`"old_age"`); after **70%** lifespan, elderly debuff (max health ×0.8, move speed ×0.8 once).

---

## Needs decay (`AgentBody`)

Per second of sim time (scaled by `delta`): hunger **−0.4** (5× slower than the original −2), rest **−1.5**, social **−1.8**. **Eat** (when carrying food): hunger **+60** in one tick.

---

## Utility AI (`utility_ai.gd`)

Highest scored action wins; **wander** floor score **5**. **Leader mimic**: non-leaders within **30** m of faction leader add **+15** to the score of the leader’s current action type.

| Action | Score sketch (see code for exact formulas) |
|--------|---------------------------------------------|
| **Eat** | `(100 - hunger) * 1.2` if carrying food. |
| **Gather** food | `(100 - hunger) * (0.6 + industriousness * 0.4)`; needs nearest food. |
| **Gather** wood | If `wood_needed_at_build_site`: `50 * (0.7 + industriousness * 0.5)`; else `15 * industriousness`; friend + nearby incomplete site (**30** m) → **×2**; needs nearest wood. |
| **Rest** | `(100 - rest) * (0.8 + caution * 0.4)` × `get_home_rest_bonus_factor` (**×2** within **15** m of completed home). |
| **Socialize** | `(100 - social) * (0.5 + sociability)` + `get_inter_faction_social_cooperation_bonus`: **+12** if inter-faction avg > `INTER_FACTION_FINE_MIN`, **+45** if > `INTER_FACTION_COOPERATE_MIN`. Nearest living agent (any distance). |
| **Attack** | Only if carrying none; nearest enemy with `can_factions_fight_each_other`; **80** + **(100 − victim HP) * 0.3** + **aggression * 40** + **30** if memory contains `"Attack"` + blood-feud bonus (**+95**). Blood feud uses `max(15, 55)` m detect range. |
| **Attack wall** | Only if no enemy **agent** target in range; **36 + aggression * 22**; wall search default **15** m. |
| **Build** | Carrying wood; **60 * (0.7 + industriousness * 0.6)** + `get_inter_faction_build_cooperation_bonus`: **+10** / **+35** vs fine / cooperative contributor factions (0 if hostile average). |

**Social** log throttle in body: **2 s** between socialize debug lines per agent.

---

## Combat, death, territory

- **Melee**: `apply_melee_attack` — affection **−15** (attacker→victim), **−25** (victim→attacker); victim death → `start_agent_death(..., false)`.
- **Natural death**: `start_agent_death(agent_id, true, natural_cause)` with `natural_cause` e.g. `"old_age"`, `"starvation"` — neighbor memories differ by cause.
- **Territory violation** (attacker inside victim’s faction disk, combat allowed): pairwise **+20** affection among defenders within **30** m of attacker + memory.
- **Leader death**: same-faction agents within **30** m record a leader-fallen memory.

---

## Leaders

Per faction with ≥ 2 members: leader = member with **maximum sum of incoming affection from other members**. Used for mimic bonus; **tint does not depend on leader**.

---

## Interaction logging (`log_debug_event` + `SimDebugLog`)

When `debug_log_interactions` is true, **WorldManager** and **AgentBody** emit categorized events: **`faction`**, **`color`**, **`gather`**, **`eat`**, **`social`**, **`build`**, **`combat`**, **`death`**, **`birth`**, **`wall`**, **`territory`**, etc.

Implementation resolves the autoload at runtime: `get_tree().root.get_node_or_null("SimDebugLog")` in **WorldManager** and **DebugOverlay** (avoids parse issues with global autoload names).

### `SimDebugLog` behavior

| Mode | Buffer | Console | Export |
|------|--------|---------|--------|
| Editor / game | Default **500** entries (ring) | Off unless **F4** mirror | — |
| **Headless** (`--headless` / feature / display) | **2_000_000** cap | **Mirror on** | On **`_exit_tree`**, writes **`user://headless_sim_debug_log.json`** (full JSON array of `{t, cat, msg}`) and prints absolute path |

### `SimAuditLog` (file audit trail)

Autoload: `scripts/sim_audit_log.gd`. **`log_debug_event()`** always mirrors to the audit file when level ≥ **Mirror**, even if **`debug_log_interactions`** is `false` (HUD/JSON interaction export can stay quiet while the audit file still records).

| Level | What is written |
|-------|------------------|
| **Off** | No file. |
| **Mirror** | Same narrative lines as interaction log (`kind`: `interaction`, `cat`, `msg`) plus `faction` / `color` / `death` / `wall` destroy / `territory` (all routed through `log_debug_event`). |
| **Relationships** | Mirror + every **`modify_affection`** / **`modify_reputation`** (with `from`/`to`), **`record_memory`**, and **cross-faction decay** edges (`src`: `cross_faction_decay`). |
| **Full** | Relationships + **`action_change`** on utility re-pick, **`state_tick`** once per **sim second** per living agent (needs, health, carrying, faction, position, …), **`combat_melee`**, **`wall_damage`**, **`elderly_debuff`**. |

**CLI overrides** (optional, for headless/scripts): `--audit-off`, `--audit-mirror`, `--audit-relationships`, `--audit-full` (override the export for that run).

**Limits:** Not a literal dump of every float every physics frame (that would be enormous). **Full** is ~1 state line per agent per **sim** second plus all relationship edits and high-level events. Direct writes that bypass `AgentData` helpers (only cross-faction decay is special-cased) are otherwise not duplicated.

---

## Debug overlay (`debug_overlay.gd`)

| Export | Default | Role |
|--------|---------|------|
| `world_manager` | *(unset)* | Required: hover + territory data. |
| `camera` | *(unset)* | Required: mouse ray for agent hover. |
| `show_interaction_log` | `true` | Left panel of recent **SimDebugLog** lines (`category_color`). |

- Territory **rings**: **32** segments (`TERRITORY_SEGMENTS`), color from `get_faction_assignment_color_for_overlay` (~40% alpha).
- **Hover** panel: personality, needs, action, relationships, memory.
- Resolves autoload via `get_tree().root.get_node_or_null("SimDebugLog")` (same pattern as `WorldManager`).
- **F3**: toggle log **enabled** (stop recording). **F4**: console mirror. **F5**: clear entries.
- Log panel layout constants: `LOG_PANEL_W` × `LOG_PANEL_H`, `LOG_MAX_VISIBLE` lines.

---

## Navigation (`nav_region_bake.gd`)

`NavigationRegion3D` bakes from static collider children. After wall spawn/destroy, **`request_rebake()`** debounces to one deferred **`bake_navigation_mesh`**. Representative mesh settings: **`cell_size` / `cell_height` 0.25**, **`agent_radius` 0.5**, **`agent_height` 2.0**, **`agent_max_climb` 0.25**.

---

## Fly camera (`fly_camera.gd`)

| Export | Default |
|--------|---------|
| `move_speed` | 15 |
| `fast_multiplier` | 3 (hold **Shift**) |
| `mouse_sensitivity` | 0.002 |

**Right mouse**: capture cursor for look; **WASDEQ** move.

---

## Headless runs

Example (≈ **600 s sim time** at 60 steps/sec):

```bash
/Applications/Godot.app/Contents/MacOS/Godot --headless --fixed-fps 60 --path /path/to/the-pale-vs-1 --quit-after 36000 --no-header
```

(`36000 / 60 = 600` sim seconds; wall clock is much shorter than real-time.)

- Full **stdout**: diagnostics + mirrored interaction lines.
- Copy **`user://headless_sim_debug_log.json`** from Godot user data, or keep project copies under **`logs/`** (see below).

---

## `logs/` folder

Project **`logs/`** can hold captured runs (e.g. `headless_10min_run.log`, `headless_sim_debug_log.json`). **Not** required for the game to run.

---

## Project layout

### Scripts (`scripts/`)

| Script | Role |
|--------|------|
| `world_manager.gd` | Simulation authority, spawning, diplomacy, combat, buildings, walls, starvation, diagnostics, `log_debug_event`, faction colors, territory, leaders, gossip. |
| `agent_data.gd` | Logical agent state (`AgentData`). |
| `agent_body.gd` | `CharacterBody3D` + `NavigationAgent3D`: movement, needs decay, starvation, action execution (`AgentBody`). |
| `utility_ai.gd` | Static `UtilityAI.choose_action`. |
| `debug_overlay.gd` | HUD + territory + interaction log. |
| `sim_debug_log.gd` | Autoload: event buffer, headless JSON export. |
| `sim_audit_log.gd` | Autoload: per-run JSON Lines audit file (`user://audit_logs/`). |
| `wall.gd` | **`BuildableWall`**: segment/gate HP, `take_damage`, destroy → world hook. |
| `build_site.gd` | **`BuildSite`**: shelter shell visuals, opacity, completion. |
| `fly_camera.gd` | Editor fly camera. |
| `nav_region_bake.gd` | Navigation mesh bake + debounced rebake. |
| `The_Pale_Full_Systems_Architecture.md` | Extended architecture notes (supplementary). |

### Scenes

| Path | Role |
|------|------|
| `main.tscn` | Playable main scene (see top of README). |
| `prefabs/agent.tscn`, `food_source.tscn`, `wood_source.tscn`, `build_site.tscn`, `wall_segment.tscn`, `wall_gate.tscn` | Instantiated by `WorldManager` exports. |
| `node_3d.tscn` | Minimal empty scene (unused by default run config). |

---

## Diagnostics & shutdown

Periodic **`[SIM DIAGNOSTIC]`** blocks report agents, action counts, combat/natural deaths, reproduction, territory, walls, gossip, leaders, faction cliques, relationships, resources, build sites, critical needs. Exit may print **`[cleanup_verify]`** (witness keys, orphan relationship/reputation refs), **`FINAL METRICS`**, and engine warnings (e.g. ObjectDB leaks in headless).

---

## Git / export

`.godot/` is gitignored. Use Godot’s export presets for builds; `export.cfg` is ignored by default in this repo.

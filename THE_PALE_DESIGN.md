# The Pale — Agent Simulation Design Document

*Master plan for the civilizational agent simulation underlying The Pale.*

---

## 1. Pitch

A god-game immersive sim where the player is a single person living in a procedurally simulated world of named villagers who form factions, build civilizations, fight wars, trade, reproduce, age, die, and remember. Somewhere in the world, disguised as a random villager, lives a god the player must find and kill. The god has hidden stats and reincarnates across centuries if killed. When the player dies, 100 in-game years pass and they wake in a new life, in a world shaped by what their previous lives did — or failed to do.

The core skill being trained is **attention**. The game rewards contemplation over reflexes. Emergent agent behavior provides the texture; scripted elements (a Merlin-figure who explains the god, the god himself) provide the narrative spine. The rest is Elder Scrolls meets RimWorld: you walk around, interact, take fetch quests, and occasionally intervene in events that ripple across generations.

---

## 2. Core Architectural Principles

These are non-negotiable and should be preserved through every buildout pass.

**Data/body split.** Every agent has two parts: `AgentData` (pure logical state, no scene dependencies) and `AgentBody` (disposable CharacterBody3D with navigation, rendering, collision). Bodies are linked to data by ID. When the player is far from a region, bodies despawn but data keeps ticking. This is what enables simulating the whole world even when the player isn't watching.

**Text-first file formats.** All scenes, scripts, and project files are human-readable text so the AI assistant can reason about the whole project natively. No binary state.

**Event-stream debugging.** Every significant sim event flows through a single structured log (`SimDebugLog` autoload) with consistent categorization: `faction`, `combat`, `gather`, `birth`, `death`, `trade`, `craft`, `tech`, `anomaly`, etc. Each event carries timestamp, category, agent_id (if applicable), faction_id (if applicable), and a message. Debugging is done by querying the log, not by watching the screen.

**Interface-based systems.** Agents interact with the world through query functions (`find_nearest_attack_target`, `get_resource_at`, etc.) rather than hardcoded assumptions. New entity types plug in by implementing the interface, not by modifying existing systems.

**Faction ID as category system.** Faction IDs are not just "which villager group" — they're a category system:
- `> 0`: positive integers are civilizational factions (villager groups)
- `0`: reserved for the player and player-loyal entities
- `-1`: loners (unaffiliated individuals)
- `-2 to -99`: hostile external groups (bandits=-2, wolves=-3, undead=-4, etc.)
- Every system that branches on faction_id must handle all four categories explicitly.

**Time as multi-scale.** The sim runs at three time scales: real-time when the player is observing a region, accelerated (10-100x) for regions the player isn't near, and deep-time (1000x+) when the player dies or explicitly fast-forwards. Systems must be designed to run coherently at any scale.

---

## 3. The Agent Model

Every agent in the world — villager, bandit, wolf, merchant, player-loyal follower, the god — is built from the same base template with different parameter sets. This is what makes the system extensible.

**Identity.** Unique integer ID, display name, birth timestamp, entity type (villager/bandit/wolf/merchant/player/god/etc).

**Personality vector.** Floats 0-1: sociability, industriousness, aggression, caution, curiosity, loyalty, greed, piety. Fixed at spawn, drifts slightly with lived experience.

**Needs.** Hunger, rest, social, safety, meaning. Decay over time at rates that can be overridden per entity type. Wolves have no social need. Merchants have a travel need. Bandits have a low meaning floor.

**Preferences and goals.** Derived from personality plus current situation. Short-term goals (eat, sleep, socialize with Mira) are set by utility AI. Long-term goals (become leader, found a faction, avenge father) are set at specific narrative triggers and persist across many decision cycles.

**Relationships.** Dict of `other_id -> affection (-100 to 100)`. Modified by direct interactions.

**Reputation.** Dict of `other_id -> reputation (-100 to 100)`. Modified by witnessed events and gossip. Distinct from affection: you can have high affection for someone with bad reputation (love despite rumors) or the reverse.

**Memory.** Bounded log of significant events with timestamps and participants. Capped at 20 entries. Used for grudge bonuses, story surfacing, and the legibility layer.

**Political stance.** Per agent, a dict of `faction_id -> stance (-100 to 100)` representing how the agent feels about each faction they know about. Separate from personal affections because you can hate a faction's leader but love the faction, or vice versa.

**Knowledge.** What the agent has observed about the world: known resource locations, known enemy positions (with staleness timestamps), known faction territories, known historical events. This is the information asymmetry layer. Agents act on knowledge, not on truth.

**Lifecycle state.** Age, max_age, health, is_alive, profession, home_site_id, faction_id, is_leader, current_action, current_target.

**Entity type config.** A reference to a config resource that defines what this entity type can do, which systems apply to it, spawn/despawn rules, and default parameter ranges. This is the hook for extensibility — adding bandits means creating a new entity type config and a personality template.

---

## 4. Civilization Layers

The nine layers that turn agents into civilizations. Each is a focused pass with tuning between.

### Layer 1 — Specialization and professions

Agents pick a profession based on personality and faction needs: forager, woodcutter, builder, hunter, trader, warrior, crafter, scout, spy, leader. Profession biases utility AI scoring and grants small skill bonuses that compound. Children inherit a slight bias toward parents' professions.

### Layer 2 — Hunting and wildlife

New entity type: animals. Deer, boars, rabbits wander the world and flee from agents. Hunters track and kill them for large food yields. Animals spawn from wild zones and respawn slowly. First test of the extensibility system — animals should plug in as a new entity type config without modifying core agent code.

### Layer 3 — Crafting and finished goods

Crafters turn raw materials into finished goods at workshops: tools (boost gathering), weapons (boost combat), clothing (reduce need decay), decorations (boost faction affection bonuses). Finished goods are stored at storehouses and distributed by need.

### Layer 4 — Buildings and infrastructure

Multiple building types: shelter (rest), workshop (crafting), storehouse (pooling), shrine/hall (faction hub), shop (player-facing trade), watchtower (extends faction knowledge range). Each has construction requirements and ongoing effects on nearby agents.

### Layer 5 — Faction intent and RTS-style strategy

Faction leaders every 10-15 seconds evaluate situation and set a strategic intent: consolidate, expand, raid, defend, retreat, ally. Follower scoring biases toward intent. This is the layer that makes factions *plan* instead of react.

### Layer 6 — Information asymmetry, scouting, and spying

Agents act on their faction's *known* world state, not ground truth. Scouts update knowledge by observing. Spies infiltrate enemy factions. Knowledge decays over time. This creates real strategic depth: factions can be deceived, surprised, or kept in the dark. Also enables the player's "god hidden as peon" central mechanic — the god is unknown to the world because the world's knowledge is incomplete.

### Layer 7 — Technology and knowledge

Factions discover technologies over time: toolmaking, fire, agriculture, masonry, metallurgy, writing. Discovery happens at workshops with crafter skill + faction population as inputs. Technologies persist across generations and give lasting advantages. This is what makes generation 10 meaningfully different from generation 1.

### Layer 8 — Persistent death, lineages, and inheritance

When agents die they leave corpses/graves in the world. Faction members gain affection from visiting memorials. Personal items, homes, and reputation pass to specific living relatives. Factions accumulate historical events (first leader, first war, devastating losses) that influence current behavior across generations. This is the history layer — without it, generations feel disconnected.

### Layer 9 — Cultural memory and decline pressures

Factions have cultural memory: shared beliefs, grudges, founding myths, historical grievances. Decline pressures ensure no faction grows infinitely: resource exhaustion, internal political pressure (high-affection cliques can split off during succession crises), external pressure from rivals, environmental events. Civilizations must rise *and* fall.

### Layer 10 — The legibility layer

The surfaces that make simulation readable: hover panels on agents and buildings, in-world monuments inscribed with names and events, NPC dialogue that references history, automatic chronicle generation that turns event logs into narrative text, a journal that populates when the player witnesses significant events. Without this layer the simulation produces stories that nobody can see. Arguably the most important layer of all.

---

## 5. Extensibility — Adding New Entity Types

The single biggest architectural goal after the base substrate is that new entity types (bandits, wolves, merchants, monsters, the god himself) can be added *without modifying core systems*. The pattern:

**Entity type config.** A Godot resource file (`.tres`) that defines: entity name, base personality ranges, need profiles (which needs apply, decay rates), valid professions, valid actions, spawn source requirements, despawn rules, visual prefab reference, faction_id category (civilizational, loner, hostile, player), special behaviors (does it reproduce? does it age? does it participate in factions? can it become a leader?).

**Personality template.** A function or data block that generates a personality vector appropriate to the entity type. Bandits are high-aggression, low-loyalty, low-piety. Wolves are high-aggression, zero-sociability, high-caution. Merchants are high-sociability, low-aggression, high-greed.

**Spawn source.** A world entity that periodically spawns specific entity types. Bandit camps spawn 2-4 bandits every 2 minutes. Wolf dens spawn wolves from wild zones. Merchant arrivals trigger when factions hit prosperity thresholds. Spawn sources are their own entity type with their own lifecycle.

**Despawn rule.** Determines when instances of this entity type get removed. Bandits wandering too far from camps despawn after N minutes. Wolves that reach pack cap stop spawning. Merchants leave after completing trades. Keeps the world bounded over long runs.

**Integration points.** When you add a new entity type, the following systems automatically handle it because they query through interfaces: combat targeting, navigation, need decay, death handling, corpse persistence, event logging, diagnostic reporting, player detection. You don't modify any of these — you just create the entity config and the substrate absorbs the new type.

**Example: Adding bandits.** Create `bandit.tres` with hostile faction_id range, high aggression, no reproduction, no building, combat and raid professions only. Create `bandit_camp.tres` as a spawn source that spawns 2-4 bandits every 2 minutes up to a global cap of 20. Add the camp prefab. Register both in the world manager's entity type registry. Done. The existing faction system sees bandits as a hostile faction (they have faction_id -2), the combat system targets them normally, the civilian factions treat them as enemies, the player can fight them or (if charismatic enough) recruit them. No core code changes.

This pattern should apply to: bandits, wolves and other wildlife, wandering merchants, religious pilgrims, refugees from collapsed factions, mercenary companies, the god-figure himself, bosses, environmental hazards (via a slightly different pattern), and eventually player-summoned or player-loyal entities.

---

## 6. The Player Layer

The player is an agent in the world, not a separate system. They have an `AgentData` with personality, needs, relationships, reputation, memory, and knowledge — just like any NPC. The difference is that their actions are driven by human input rather than utility AI, and the world remembers them with unusual precision because the player remembers them.

**Player verbs (minimum viable set):**
- Talk (opens dialogue, contributes to reputation and knowledge)
- Give (transfer items, raises affection with target)
- Take (steal or trade, raises reputation risk)
- Attack (combat, raises hostility)
- Claim (assert a statement as truth — "I am the son of Bram" — which propagates through gossip as a claim that may or may not match reality)

**Multi-life structure.** Death is not a reset. When the player dies, 100 in-game years pass at deep-time scale. The world continues: factions rise and fall, buildings crumble, descendants of people the player knew inherit the world. The player wakes up as a new character in the same world, carrying no direct inventory but carrying *the world's memory of previous lives*. Previous characters become historical figures the current character can encounter evidence of: graves, legends, descendants, monuments, rumors.

**The god mechanic.** Somewhere in the world, disguised as a random agent, is the god. Hidden stats: extreme persuasion, combat, magic. Acts like a peon day-to-day but reveals his nature if engaged the right way. If the player accidentally kills him (in a brawl, in a war), the player dies, 100 years pass, and the god reincarnates as a new peon in the new world. The player's long-term goal is to find and identify him across lives, then confront him. Killing him triggers the ending (to be designed).

**Claims and lies as game mechanics.** The player can make statements to NPCs that enter the world's reputation/gossip system as claims. False claims propagate the same as true ones. The player can build factions on lies, spread rumors to destabilize enemies, or become remembered as a prophet or deceiver depending on which claims turned out to align with reality. This is the single most distinctive mechanic in the game and it costs almost nothing to implement on top of the existing gossip system.

---

## 7. Debugging Infrastructure (Critical)

Everything in this project depends on the debugging staying legible to an AI assistant. The following infrastructure is non-negotiable and must be maintained through every buildout pass.

**Structured event log.** Every significant event flows through `SimDebugLog` as a structured entry: `{timestamp, sim_time, category, agent_id, faction_id, message, causal_parent_event_id}`. All new systems emit events in this format.

**Per-faction and per-agent streams.** The log supports filtering by faction_id or agent_id so you can reconstruct the full history of a single agent or a single faction across an entire run.

**Causal linking.** When event A causes event B, event B's entry includes a reference to A's ID. This makes causal analysis possible — "why did this faction collapse" becomes a traceable query through the causal graph.

**State snapshots.** Every 30 sim seconds, dump a complete world state to a snapshot file: all agents, factions, buildings, relationships, reputations, known world states. Snapshots enable rewind and diff — "what changed between minute 5 and minute 10."

**Anomaly detection.** When something unexpected happens (starvation when food is abundant, faction collapse with no apparent cause, leader with low affection from members), emit an `[anomaly]` event with full context. First thing to grep for after any headless run.

**Session reports.** After each headless run, generate a structured summary: births/deaths by cause, factions formed/collapsed, technologies discovered, wars fought, player interactions, anomaly count. Save reports across runs to track whether changes are improving or degrading sim quality.

**Headless run pipeline.** Cursor (or Claude Code) can invoke `Godot --headless --fixed-fps 60 --path <project> --quit-after <frames>` to run N minutes of simulated time in seconds of wall clock, capture the full log, and reason about it. This loop is the core productivity multiplier. Every system must be testable this way.

---

## 8. Buildout Plan — Seven Passes

The substrate through the civilizational layers, as a sequence of focused sessions. Each pass is roughly one evening's work (3-5 hours) plus a tuning window.

**Pass 1 — Specialization + Hunting + Crafting.** Professions, animals as first extensibility test, crafting value chain. The economic foundation.

**Pass 2 — Buildings + Faction Hubs + Storehouses.** Multiple building types, faction centers of gravity, storehouse pooling. Infrastructure.

**Pass 3 — Faction Intent + Information Asymmetry + Scouting.** Strategic AI and the knowledge/belief system. The single biggest payoff pass because it enables deception, surprise, and the hidden-god mechanic.

**Pass 4 — Technology + Knowledge Progression.** Multi-generational progress. What makes generation 10 different from generation 1.

**Pass 5 — Persistent Death + Lineages + Cultural Memory.** The history layer. Graves, inheritance, faction chronicles, grudges across generations.

**Pass 6 — Decline Pressures + Player Character + Player Verbs.** Civilizational arcs that end, plus the minimum viable player surface.

**Pass 7 — Legibility Layer.** Hover panels, chronicles, monuments, dialogue references, journal, automatic narrative surfacing. The layer that makes the simulation *readable*.

After pass 7, the substrate is complete. Visual pass (models, textures, PSX shaders) and terrain integration come next, followed by the god mechanic and multi-life structure.

**Timeline estimate.** Seven evening sessions plus tuning = roughly 10-14 days of focused work. Can be stretched over 3-4 weeks if life intervenes. Not a speedrun — a realistic pace that preserves tuning discipline.

---

## 9. What This Project Is (and Isn't)

**It is:** an emergent agent simulation with civilizational depth, played from the perspective of a single person across many lives, where the central skill is attention and the central mechanic is finding a god disguised as a peon. It's Dwarf Fortress plus Skyrim plus Shadow of Mordor, at indie scale, in 3D, with PSX aesthetics.

**It isn't:** a combat-focused RPG, a power-fantasy, a min-max build game, a scripted narrative campaign, or a sandbox without shape. Resist additions that pull toward those categories. Every feature must be evaluated against: *does this reward attention?* If yes, it belongs. If no, it probably doesn't.

**The risk that matters most:** not technical failure. Technical is solvable. The risk is drift toward convention — adding stat screens, gear progression, combat balance, scripted quests — because games usually have those. This game doesn't need them and might be hurt by them. Stay close to the contemplative core.

---

*Document version 1.0. Update as decisions are made and systems land.*

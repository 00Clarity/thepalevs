# The Pale — Full Systems Architecture
## Vertical Slice That Scales to the Complete Game

---

## Philosophy

This document defines how The Pale works as a system of systems. It's designed so that:

1. You can build the prototype (one biome, one village, one enemy, death loop) using this architecture
2. Every system you add later slots into a defined place with defined interfaces
3. No system needs to be rewritten when you scale up — only extended
4. Any individual system can be handed to Cursor as a bounded task

**The key insight:** The Pale is not one game. It's several interlocking systems that create emergent complexity. Each system is simple. The game is in how they compose.

---

## Master Systems Map

```
┌─────────────────────────────────────────────────────────────────────┐
│                        PERSISTENCE LAYER                           │
│  SaveManager ─── serializes/deserializes all persistent state      │
│  KnowledgeBank ─── what the player has learned across all runs     │
│  ColonyLedger ─── village state, NPC relationships, built structs  │
│  RunHistory ─── record of each run (cause of death, duration, etc) │
└──────────────────────────┬──────────────────────────────────────────┘
                           │ persists across deaths
                           │
┌──────────────────────────┴──────────────────────────────────────────┐
│                         GAME LOOP LAYER                            │
│  GameManager (singleton) ─── orchestrates everything               │
│  RunManager ─── start/end runs, death pause, respawn               │
│  GameEvents ─── static event bus, all cross-system communication   │
└──────────────────────────┬──────────────────────────────────────────┘
                           │
        ┌──────────────────┼──────────────────────┐
        │                  │                      │
┌───────┴───────┐  ┌───────┴────────┐  ┌──────────┴──────────┐
│  WORLD LAYER  │  │  ENTITY LAYER  │  │  INTERFACE LAYER    │
│               │  │                │  │                     │
│  WorldGen     │  │  PlayerManager │  │  UIManager          │
│  ChunkManager │  │  NPCManager    │  │  DialogueManager    │
│  BiomeSystem  │  │  EnemyManager  │  │  InputManager       │
│  VillageGen   │  │  FactionSystem │  │  CameraController   │
│  StructurePl. │  │  CombatSystem  │  │                     │
└───────────────┘  │  MagicSystem   │  └─────────────────────┘
                   │  AlchemySystem │
                   └────────────────┘
```

---

## Core Rule: The Event Bus Contract

**Every cross-system interaction goes through GameEvents.** No exceptions.

This means:
- VillageGen does NOT call NPCManager directly. It fires `OnVillageSpawned(villageData)` and NPCManager listens.
- CombatSystem does NOT check KnowledgeBank. It fires `OnEnemyDefeated(enemyData)` and KnowledgeBank listens.
- PlayerManager does NOT tell UIManager to update health. It fires `OnPlayerHealthChanged(current, max)` and UIManager listens.

**Why this matters for your Cursor workflow:** When you ask Cursor to build a system, you only need to tell it what events the system FIRES and what events it LISTENS TO. It doesn't need to know about any other system's internals.

---

## PERSISTENCE LAYER — What Survives Death

These systems persist across runs. They are the player's accumulated progress.

### KnowledgeBank

```
Purpose: The player's accumulated understanding of the world.
Persists: Always (across runs AND play sessions)
Data structure:

KnowledgeEntry {
    string id                  // unique key, e.g., "shadow_weakness_left"
    string category            // "bestiary", "world", "npc", "alchemy", "magic", "lore"
    string title               // "Shadow Creature — Left Side Vulnerability"
    string description         // player-readable text
    string source              // how it was learned: "death", "observation", "npc:elder", "item:journal"
    int runLearned             // which run number
    string[] prerequisites     // knowledge IDs that had to exist first
    string[] unlocks           // what this knowledge makes available (dialogue, recipes, etc.)
}

Storage: HashSet<string> for quick lookup, List<KnowledgeEntry> for full data
Serialized to JSON on save.

Events fired:
    OnKnowledgeGained(KnowledgeEntry entry)

Events listened to:
    OnPlayerDeath → evaluate death-based knowledge grants
    OnItemExamined → evaluate observation-based knowledge
    OnNPCDialogueComplete → evaluate dialogue-based knowledge
    OnLocationDiscovered → evaluate exploration-based knowledge
    OnAlchemyResult → evaluate experimentation-based knowledge

Key methods:
    bool HasKnowledge(string id)
    bool HasAllPrerequisites(string[] prereqIds)
    List<KnowledgeEntry> GetByCategory(string category)
    List<KnowledgeEntry> GetAll()
    void TryGrant(string id) — checks prereqs, avoids duplicates, fires event

Design note:
    Knowledge is the META-PROGRESSION SYSTEM. It replaces leveling.
    The player character doesn't get stronger. The PLAYER gets smarter.
    Every system in the game should feed into KnowledgeBank somehow.
    Every system should read from KnowledgeBank to modify its behavior.
```

### ColonyLedger

```
Purpose: Tracks the state of villages and the player's relationship with them.
Persists: Across runs (villages remember you between deaths)
Data structure:

VillageState {
    string villageId
    string name
    Vector2Int gridPosition          // which world chunk this village is in
    List<string> builtStructureIds   // what's been built
    List<string> destroyedStructures // what's been lost
    Dictionary<string, int> resources // village resource stockpiles
    float stability                  // 0-1, how well the village is doing
    int population
}

NPCRelationship {
    string npcId
    string villageId
    float trust            // -1 to 1
    List<string> sharedKnowledge  // knowledge IDs this NPC has given the player
    bool isAlive
    int deathRun           // if dead, when
}

Events fired:
    OnVillageStateChanged(string villageId)
    OnNPCRelationshipChanged(string npcId, float oldTrust, float newTrust)
    OnStructureBuilt(string villageId, string structureId)

Events listened to:
    OnRunStart → potentially degrade villages that player hasn't helped
    OnNPCInteract → update relationship
    OnResourceDelivered → update village resources
    OnVillageAttacked → update stability, potentially kill NPCs

Key methods:
    VillageState GetVillage(string villageId)
    NPCRelationship GetRelationship(string npcId)
    void ModifyTrust(string npcId, float delta)

Design note:
    The colony system is what makes the WORLD feel alive across deaths.
    Villages degrade if you ignore them. NPCs die permanently.
    Your choices about which villages to help create your unique playthrough.
    This is where The Pale diverges from standard roguelikes — the world
    has memory, not just the player.
```

### RunHistory

```
Purpose: Record of every run. Used for analytics, knowledge grants, and flavor.
Persists: Across sessions
Data structure:

RunRecord {
    int runNumber
    float duration              // seconds
    string causeOfDeath         // or "survived" if ongoing
    Vector3 deathPosition
    List<string> knowledgeGained
    List<string> villagesVisited
    List<string> npcsSpoken
    List<string> enemiesKilled
    int furthestBiome           // how far they got
}

Events fired:
    OnRunRecorded(RunRecord record)

Events listened to:
    OnRunStart → create new RunRecord
    OnPlayerDeath → finalize and save RunRecord

Design note:
    RunHistory lets the game comment on patterns. "You've died to shadow
    creatures 7 times." It's also the data source for the death screen
    and any meta-narrative about the player's journey.
```

### SaveManager

```
Purpose: Serializes persistence layer to disk, loads on startup.
Persists: It IS persistence.

Responsibilities:
    - Serialize KnowledgeBank, ColonyLedger, RunHistory to JSON
    - Save to Application.persistentDataPath
    - Load on game start
    - Handle missing/corrupted saves gracefully (start fresh)
    - NO auto-save during runs (save on death, save on quit)

Events fired:
    OnSaveComplete
    OnLoadComplete

Events listened to:
    OnPlayerDeath → save after knowledge grant
    OnApplicationQuit → save

Design note:
    Keep save format simple (JSON, not binary). You'll be debugging saves
    constantly during development. Readability > performance here.
    Consider versioning the save format from day 1 (int saveVersion at top).
```

---

## WORLD LAYER — How the 10km x 10km Map Works

This is where your terrain generator lives. The key architectural insight:
**The world is chunked, not monolithic.**

### ChunkManager

```
Purpose: Divides the world into chunks. Loads/unloads chunks around the player.
         The world is too big to have everything active at once.

Data structure:

WorldChunk {
    Vector2Int gridPosition    // chunk's position in the world grid
    ChunkState state           // Unloaded, Loading, Active, Unloading
    TerrainData terrain        // heightmap, textures, etc.
    BiomeType biome            // which biome this chunk belongs to
    List<StructurePlacement> structures   // buildings, ruins, landmarks
    List<EntitySpawnPoint> entitySpawns   // NPCs, enemies, creatures
    bool hasVillage
    string villageId           // if hasVillage, reference to ColonyLedger
}

Configuration:
    Chunk size: decide this early and don't change it. Suggest 500m x 500m.
    That gives you a 20x20 grid for a 10km x 10km world.
    Active radius: 3x3 chunks around the player (9 active at a time).
    Load radius: 5x5 (preload neighbors for seamless transition).

Responsibilities:
    - Track player's current chunk (Vector2Int)
    - When player crosses chunk boundary: load new chunks, unload far chunks
    - Provide chunk data to other systems (WorldGen, VillageGen, EnemyManager)
    - Own the master grid of what goes where

Events fired:
    OnChunkLoaded(Vector2Int position, WorldChunk chunk)
    OnChunkUnloaded(Vector2Int position)
    OnPlayerChunkChanged(Vector2Int oldChunk, Vector2Int newChunk)

Events listened to:
    OnRunStart → load chunks around spawn point
    Player position polling (not event-based — check in Update)

Key methods:
    WorldChunk GetChunk(Vector2Int position)
    bool IsChunkLoaded(Vector2Int position)
    List<WorldChunk> GetActiveChunks()

Design note:
    ChunkManager is the TRAFFIC COP for the world. It doesn't generate
    terrain — it tells WorldGen "I need chunk (3,7) loaded" and WorldGen
    provides the data. It doesn't spawn enemies — it tells EnemyManager
    "chunk (3,7) is now active" and EnemyManager handles spawning.

    This separation is WHY your village spawner was failing. If VillageGen
    is trying to spawn a village without knowing what chunk it's in, what
    the terrain looks like, and whether the chunk is even loaded, it has
    no ground truth to work from.
```

### WorldGen (Your Existing Terrain Generator)

```
Purpose: Generates terrain data for a given chunk. Deterministic from seed.

Input: Vector2Int chunkPosition, int worldSeed
Output: TerrainData (heightmap, splat maps, biome assignment)

Responsibilities:
    - Generate heightmap for a chunk using noise (Perlin, Simplex, whatever you have)
    - Assign biome based on position + height + moisture (or your existing system)
    - Provide TerrainData that ChunkManager can instantiate as a Unity Terrain
    - MUST be deterministic: same seed + same position = same terrain every time
    - Should be able to run on a background thread (no Unity API calls in generation)

Events fired:
    OnTerrainGenerated(Vector2Int position, TerrainData data)

Events listened to:
    OnChunkLoaded → generate terrain for newly loaded chunk (or retrieve from cache)

Does NOT:
    - Place structures (that's StructurePlacer)
    - Spawn entities (that's EnemyManager/NPCManager)
    - Decide where villages go (that's VillageGen)

Design note:
    Your existing terrain generator probably does too much. Separate terrain
    generation (heightmap + textures) from content placement. Terrain is
    geology. Content is civilization. Different concerns, different systems.
```

### BiomeSystem

```
Purpose: Defines biome rules. Each biome has different terrain params,
         enemy types, resource availability, and visual style.

Data structure:

BiomeDefinition (ScriptableObject) {
    string biomeId              // "pale_wastes", "dead_forest", "salt_flats"
    float noiseScale            // terrain roughness
    float baseHeight
    AnimationCurve heightCurve  // shape the heightmap
    Material[] terrainMaterials
    Color fogColor
    float fogDensity

    // Content rules
    string[] validEnemyTypes    // what spawns here
    string[] validStructureTypes // what can be found here
    float villageChance         // probability of a village in this biome
    float resourceDensity

    // PSX aesthetic
    Material skyboxMaterial
    Color ambientColor
    float drawDistance          // shorter = more PSX fog
}

Responsibilities:
    - Provide biome parameters to WorldGen based on chunk position
    - Define what content is valid in each biome
    - Configure visual atmosphere per biome

For prototype:
    ONE BiomeDefinition ScriptableObject. That's it.
    Add more biomes later by creating more ScriptableObjects.
```

### VillageGen — THE SYSTEM THAT WAS FAILING

```
Purpose: Determines where villages go and what they contain.
         Does NOT handle NPCs (that's NPCManager).
         Does NOT handle the village's ongoing state (that's ColonyLedger).

THIS is where the architecture matters most, because this is what broke.

The problem before: VillageGen was trying to do everything at once —
pick a location, generate buildings, spawn NPCs, set up interactions.
That's four different responsibilities tangled together.

Now it has ONE job: given a chunk, decide if it gets a village, and if so,
generate the LAYOUT (positions and types of buildings). That's it.

Input: WorldChunk data (terrain heightmap, biome type)
Output: VillageLayout

Data structure:

VillageLayout {
    string villageId            // unique ID, generated from seed + position
    Vector3 centerPosition      // world-space center
    float radius                // how big the village is
    List<BuildingPlacement> buildings
    List<Vector3> npcSpawnPoints
    List<Vector3> entryPoints   // paths into the village
}

BuildingPlacement {
    string buildingType         // "house", "workshop", "elder_hall", "watchtower"
    Vector3 position            // world position
    Quaternion rotation         // face toward village center or road
    Vector3 scale
}

Responsibilities:
    - Called by ChunkManager when a chunk with hasVillage=true is loaded
    - Sample terrain heightmap to find flat area for village center
    - Place buildings in a pattern (circle, grid, along-road, organic cluster)
    - Validate placements: not overlapping, not on steep slopes, not in water
    - Output a VillageLayout that StructurePlacer will instantiate

Events fired:
    OnVillageLayoutGenerated(VillageLayout layout)

Events listened to:
    OnChunkLoaded → if chunk.hasVillage, generate layout

Does NOT:
    - Instantiate GameObjects (StructurePlacer does that)
    - Spawn NPCs (NPCManager does that, listening to OnVillageLayoutGenerated)
    - Track village state (ColonyLedger does that)
    - Handle player interaction with buildings (individual building scripts do that)

WHICH VILLAGES GET PLACED WHERE:
    During world initialization (before the first run), the master chunk grid
    is seeded. For each chunk, roll against biome.villageChance to determine
    hasVillage. Store this in the master grid. This is deterministic from the
    world seed — same seed always produces villages in the same chunks.

    For the prototype: ONE chunk has hasVillage = true. Hardcode it.
    The system is built to support procedural placement, but you don't
    need it until you have multiple biomes.

Algorithm for building placement (simple version):
    1. Find flattest point in chunk (sample heightmap in a grid, pick lowest variance area)
    2. That's the village center
    3. Place elder_hall at center
    4. Place 3-8 houses in a rough circle around center, radius 10-30m
    5. Place 1-2 functional buildings (workshop, watchtower) at edge
    6. For each building, raycast down to terrain to set Y position
    7. Rotate buildings to roughly face center
    8. Validate: no overlaps (check distance between placements)
    9. Generate npcSpawnPoints near building doors
    10. Generate entryPoints at cardinal edges of the circle
```

### StructurePlacer

```
Purpose: Instantiates building prefabs from a VillageLayout (or any StructurePlacement).
         Pure instantiation — no logic about WHAT goes where.

Input: VillageLayout (or individual BuildingPlacement)
Output: GameObjects in the scene

Responsibilities:
    - Maintain a prefab registry: Dictionary<string, GameObject> mapping
      buildingType strings to prefabs
    - On receiving a VillageLayout: instantiate each building at its placement
    - Parent all buildings under a "Village_[id]" container GameObject
    - When chunk unloads: destroy the container and all children

Events fired:
    OnVillageInstantiated(string villageId, GameObject villageRoot)

Events listened to:
    OnVillageLayoutGenerated → instantiate buildings
    OnChunkUnloaded → destroy buildings in that chunk

Design note:
    For the prototype, prefabs are cubes with different scales and colors.
    Later, swap in real PSX-style assets. The system doesn't care what
    the prefab looks like — it just instantiates it at the right position.
```

---

## ENTITY LAYER — Things That Live in the World

### PlayerManager

```
Purpose: Owns the player. Spawns, respawns, tracks alive/dead state.

Sub-components (on the Player prefab):
    PlayerController — movement (WASD, eventually abilities)
    PlayerHealth — HP, damage, death
    PlayerInteractor — detects interactable objects (NPCs, items, structures)
    PlayerInventory — (later) items carried this run. RESETS on death.

Events fired:
    OnPlayerSpawned(GameObject player)
    OnPlayerHealthChanged(int current, int max)
    OnPlayerDeath → (fired by PlayerHealth, payload: run, position, cause)

Events listened to:
    OnRunStart → spawn/respawn player at village spawn point

Design note:
    The player has TWO kinds of state:
    1. Run state (HP, inventory, position) — resets on death
    2. Meta state (knowledge, NPC relationships) — persists
    PlayerManager owns run state. Persistence layer owns meta state.
    The player prefab should NEVER hold references to KnowledgeBank or ColonyLedger.
    It communicates through events only.
```

### NPCManager

```
Purpose: Spawns NPCs into villages. Manages NPC lifecycle.
         Does NOT handle dialogue (DialogueManager does that).

Data structure:

NPCDefinition (ScriptableObject) {
    string npcType              // "elder", "scout", "blacksmith", "healer"
    GameObject prefab
    string defaultDialogueSet   // which dialogue tree to use
    float baseTrust             // starting trust level
    string[] knowledgeCanShare  // knowledge IDs this NPC type can teach
    string[] knowledgeRequires  // knowledge IDs needed before NPC shares anything useful
}

NPCInstance {
    string npcId                // unique: "[villageId]_[npcType]_[index]"
    string npcType
    string villageId
    Vector3 spawnPosition
    GameObject gameObject       // the actual instantiated NPC
}

Responsibilities:
    - When a village is instantiated, spawn NPCs at the village's npcSpawnPoints
    - Assign NPC types based on village needs (every village gets an elder,
      others vary by biome and village size)
    - Create/retrieve NPCRelationship from ColonyLedger for each NPC
    - Manage NPC lifecycle (alive, dead, absent)

Events fired:
    OnNPCSpawned(NPCInstance npc)
    OnNPCInteract(string npcId, int runNumber)

Events listened to:
    OnVillageInstantiated → spawn NPCs into the village
    OnChunkUnloaded → despawn NPCs in that chunk
    OnRunStart → check ColonyLedger for dead NPCs, don't respawn them

For prototype:
    Two NPCDefinitions: "elder" and "scout". Hardcode them.
    One village, so two NPCs total.
```

### EnemyManager

```
Purpose: Spawns and manages enemies in the world.

Data structure:

EnemyDefinition (ScriptableObject) {
    string enemyType            // "shadow_creature", "pale_hound", "watcher"
    GameObject prefab
    float patrolSpeed
    float chaseSpeed
    float detectionRadius
    int damage
    int health
    string[] validBiomes        // which biomes this enemy appears in
    string[] knowledgeOnKill    // knowledge granted when player kills it (later)
    string[] knowledgeOnDeath   // knowledge granted when it kills the player
}

Responsibilities:
    - When a chunk is loaded, determine enemy spawn points
      (use predefined points or scatter based on biome rules)
    - Instantiate enemies, assign patrol routes
    - Track active enemies per chunk
    - Despawn when chunk unloads

Events fired:
    OnEnemySpawned(string enemyType, Vector3 position)
    OnEnemyKilled(string enemyType, Vector3 position, string killedBy)

Events listened to:
    OnChunkLoaded → spawn enemies for this chunk
    OnChunkUnloaded → despawn enemies in this chunk
    OnRunStart → reset all enemy states

For prototype:
    One EnemyDefinition: "shadow_creature". One spawn point. Three waypoints.
```

### CombatSystem

```
Purpose: Resolves combat interactions between entities.
         For now, extremely simple. Later, this is where magic interacts with enemies.

Responsibilities:
    - Detect when player and enemy are in attack range
    - Apply damage (call TakeDamage on the target)
    - Later: check for elemental weaknesses, magic interactions, equipment bonuses
    - Later: knowledge-based combat modifiers (knowing a weakness = bonus damage)

Events fired:
    OnDamageDealt(string source, string target, int amount)
    OnEnemyKilled(string enemyType, ...)

Events listened to:
    (Mostly operates through direct collision/trigger detection on prefabs)

Design note:
    Keep combat as a thin layer for now. The interesting combat in The Pale
    isn't about DPS — it's about KNOWING something that changes the encounter.
    "I know this creature is weak on the left" should be a player-skill thing
    (approach from the left) not a stats thing (+10% damage from left).
    The combat system doesn't need to be complex. The knowledge system does.
```

### FactionSystem (Later — Do Not Build Yet)

```
Purpose: Tracks relationships between groups. Villages have factions.
         Your actions toward one faction affect others.

Data structure:

Faction {
    string factionId
    string name
    Dictionary<string, float> relationships  // factionId → standing (-1 to 1)
    string[] controlledVillages
    string[] enemies
    string ideology               // affects what knowledge they share/withhold
}

Events fired:
    OnFactionStandingChanged(string factionId, float oldStanding, float newStanding)

Design note:
    Factions add COST to the death-knowledge loop. Dying in one faction's
    territory might lower standing. Helping one faction might anger another.
    Knowledge from one faction might be lies designed to manipulate you.
    This is where The Pale gets its moral complexity — but it's meaningless
    until villages, NPCs, and knowledge are all working. Build last.
```

### MagicSystem (Later — Do Not Build Yet)

```
Purpose: The 5 magic schools and how they interact with the world.

Design note:
    Magic in The Pale should be KNOWLEDGE-GATED. You don't learn spells
    by leveling up. You learn them by understanding how they work —
    through death, experimentation, NPC teaching, and found texts.

    KnowledgeBank entry "fire_theory_basic" → unlocks ability to attempt
    basic fire magic. But attempting it without "fire_control" knowledge
    means it backfires. Death by backfire teaches "fire_control."

    This means MagicSystem is a consumer of KnowledgeBank, not a parallel
    progression system. Don't build it until KnowledgeBank is robust.

    Each school: 4-5 knowledge entries that unlock progressively.
    Total: ~20-25 magic-related knowledge entries across 5 schools.
```

### AlchemySystem (Later — Do Not Build Yet)

```
Purpose: Crafting system where recipes are DISCOVERED, not given.

Design note:
    Same philosophy as magic — knowledge-gated. You find ingredients.
    You combine them. It explodes. You die. KnowledgeBank records
    "mixing X and Y causes explosion." Next run, you know not to
    do that — or you know that's exactly what you need.

    Alchemy recipes should be discoverable through:
    - Trial and error (death as teacher)
    - NPC hints (knowledge-gated dialogue)
    - Found texts (environmental knowledge)
    - Logical deduction (combining knowledge entries)

    This is the most "exploit the system" part of the game.
    Don't build until knowledge + NPCs + death loop are solid.
```

---

## INTERFACE LAYER

### DialogueManager

```
Purpose: Serves the right dialogue for any NPC based on current game state.

Data structure:

DialogueSet {
    string npcType              // matches NPCDefinition.npcType
    List<DialogueNode> nodes
}

DialogueNode {
    string nodeId
    string text                 // what the NPC says
    string[] requiredKnowledge  // player must have ALL of these
    string[] excludedKnowledge  // player must NOT have any of these
    float minTrust              // minimum trust level required
    int priority                // higher priority = checked first
    string grantsKnowledge      // if non-empty, grants this knowledge ID after display
    DialogueChoice[] choices    // player response options (later — for now, linear)
}

Resolution logic:
    1. Get all nodes for this NPC type
    2. Filter: player has all requiredKnowledge
    3. Filter: player has none of excludedKnowledge
    4. Filter: NPC trust >= minTrust
    5. Sort by priority (descending)
    6. Return highest priority match
    7. If no match: return default ("..." or generic greeting)

Events fired:
    OnDialogueStarted(string npcId)
    OnDialogueComplete(string npcId, string nodeId)
    OnNPCDialogueComplete → (KnowledgeBank listens for knowledge grants)

Events listened to:
    OnNPCInteract → resolve and display dialogue

Design note:
    Dialogue is a KNOWLEDGE DELIVERY SYSTEM. NPCs don't exist for flavor
    (yet). They exist to give you information that helps you survive.
    The trust mechanic means some information requires RELATIONSHIP
    investment — you have to help the village, come back multiple runs,
    prove yourself. This makes the death loop social, not just mechanical.

For prototype:
    Hardcode DialogueNodes for elder and scout (as in the prototype spec).
    The system supports data-driven dialogue, but don't build the data
    pipeline until you have more than 2 NPCs.
```

### UIManager

```
Purpose: All UI elements. Receives events, displays information.
         NEVER contains game logic. Display only.

Elements:
    - HUD (run counter, health bar)
    - Dialogue box (shows NPC dialogue, dismiss on input)
    - Knowledge log (toggle overlay, lists all knowledge)
    - Death screen (shows cause, new knowledge, run stats)
    - Interaction prompt ("[E] Talk", "[E] Examine")
    - Minimap (later — when world is big enough to need it)
    - Village info panel (later — shows village state from ColonyLedger)

Events listened to:
    OnRunStart, OnPlayerDeath, OnPlayerHealthChanged,
    OnKnowledgeGained, OnDialogueStarted, OnDialogueComplete,
    OnVillageStateChanged (later)

Events fired:
    None. UI is a pure consumer.
```

---

## EVENT BUS — Complete Event Registry

Every event in the game, organized by domain. This is the contract between all systems.

```
// === RUN LIFECYCLE ===
OnRunStart(int runNumber)
OnRunEnd(int runNumber, RunRecord record)
OnPlayerDeath(int runNumber, Vector3 position, string cause)
OnSaveComplete()
OnLoadComplete()

// === WORLD ===
OnChunkLoaded(Vector2Int position, WorldChunk chunk)
OnChunkUnloaded(Vector2Int position)
OnPlayerChunkChanged(Vector2Int oldChunk, Vector2Int newChunk)
OnTerrainGenerated(Vector2Int position, TerrainData data)
OnVillageLayoutGenerated(VillageLayout layout)
OnVillageInstantiated(string villageId, GameObject villageRoot)

// === PLAYER ===
OnPlayerSpawned(GameObject player)
OnPlayerHealthChanged(int current, int max)

// === NPCs ===
OnNPCSpawned(NPCInstance npc)
OnNPCInteract(string npcId, int runNumber)
OnNPCRelationshipChanged(string npcId, float oldTrust, float newTrust)
OnDialogueStarted(string npcId)
OnDialogueComplete(string npcId, string nodeId)
OnNPCDialogueComplete(string npcId, string nodeId)

// === ENEMIES ===
OnEnemySpawned(string enemyType, Vector3 position)
OnEnemyKilled(string enemyType, Vector3 position, string killedBy)
OnDamageDealt(string source, string target, int amount)

// === KNOWLEDGE ===
OnKnowledgeGained(KnowledgeEntry entry)
OnItemExamined(string itemId)
OnLocationDiscovered(string locationId)

// === COLONY (later) ===
OnVillageStateChanged(string villageId)
OnStructureBuilt(string villageId, string structureId)
OnResourceDelivered(string villageId, string resourceType, int amount)
OnVillageAttacked(string villageId, string attackerFaction)

// === FACTION (later) ===
OnFactionStandingChanged(string factionId, float oldStanding, float newStanding)

// === ALCHEMY (later) ===
OnAlchemyResult(string[] ingredients, string result, bool success)
```

---

## BUILD ORDER — From Prototype to Vertical Slice to Full Game

### Phase 1: Prototype (Use the First Playable Spec)

Build the 12-script prototype with cubes and capsules. Get the death loop feeling right. This uses a simplified subset of the architecture above, but everything you build is compatible — you're just not using chunks yet, not using ScriptableObjects yet, not using the full event registry yet.

What you're validating: Death → Knowledge → NPC dialogue → Strategic improvement → Progress

### Phase 2: Foundation Upgrade

Once the prototype loop feels good, upgrade the foundations:

```
Step 2.1: Replace hardcoded events with the full GameEvents registry above
Step 2.2: Add SaveManager (JSON serialization of KnowledgeBank)
Step 2.3: Convert enemy/NPC definitions to ScriptableObjects
Step 2.4: Add RunHistory tracking
Step 2.5: Add DialogueManager with the node-based resolution system
          (replacing the hardcoded if/else dialogue)
```

### Phase 3: World Scale

Now bring your terrain generator back in, but properly:

```
Step 3.1: Implement ChunkManager with your existing terrain gen
Step 3.2: Implement BiomeSystem with one BiomeDefinition
Step 3.3: Implement VillageGen — layout generation only (no instantiation)
Step 3.4: Implement StructurePlacer — instantiates from VillageLayout
Step 3.5: Hook NPCManager to OnVillageInstantiated
Step 3.6: Hook EnemyManager to OnChunkLoaded
Step 3.7: Test: walk from village into unexplored chunks, see terrain load,
          encounter enemies, die, respawn, knowledge persists
```

### Phase 4: Content Depth

```
Step 4.1: Second enemy type with different knowledge chain
Step 4.2: Environmental knowledge (examine objects)
Step 4.3: ColonyLedger — village state tracking
Step 4.4: NPC trust system (actions affect relationship)
Step 4.5: PSX visual pass (shaders, assets, fog, draw distance)
Step 4.6: Second biome
```

### Phase 5: Systems Complexity

```
Step 5.1: First magic school (knowledge-gated spells)
Step 5.2: Basic alchemy (discovery through death)
Step 5.3: Colony management (build structures, deliver resources)
Step 5.4: FactionSystem basics
Step 5.5: Multiple villages with different factions
Step 5.6: Procedural history generation
```

### Phase 6: The God

```
Step 6.1: The six exploit paths — each requires specific knowledge chains
Step 6.2: End-game encounters
Step 6.3: The god fight / god exploitation
Step 6.4: Victory conditions
```

---

## Data Flow Diagram: What Happens When the Player Dies

This is the single most important flow in the game. Every system touches it.

```
Player HP reaches 0
    │
    ▼
PlayerHealth.Die()
    │
    ├── Fire GameEvents.OnPlayerDeath(runNumber, position, "shadow creature")
    │
    ▼
WHO'S LISTENING:
    │
    ├── RunManager
    │     └── Start 2-second death pause coroutine
    │
    ├── KnowledgeBank
    │     ├── Evaluate: what can this death teach?
    │     ├── Check prerequisites and duplicates
    │     ├── If new knowledge: add to HashSet
    │     └── Fire GameEvents.OnKnowledgeGained(entry)
    │           │
    │           └── UIManager listens → show "You learned something" on death screen
    │
    ├── RunHistory
    │     └── Finalize RunRecord, add to history
    │
    ├── ColonyLedger (later)
    │     └── Record that player died — villages may degrade
    │
    ├── SaveManager
    │     └── Serialize persistence layer to disk
    │
    └── UIManager
          └── Show death screen with cause + knowledge + run stats
    │
    ▼
After 2-second pause:
    │
    ▼
RunManager.StartNewRun()
    │
    ├── Fire GameEvents.OnRunStart(runNumber + 1)
    │
    ▼
WHO'S LISTENING:
    │
    ├── PlayerManager → destroy old player, spawn new at village
    ├── EnemyManager → reset all enemies to patrol positions
    ├── WorldManager → reset per-run world state
    ├── UIManager → update run counter, hide death screen
    └── (World/chunks stay loaded — no terrain regeneration needed)
```

---

## The Mantra (Extended)

- If you can't test it in 30 seconds, the task is too big.
- If Cursor is confused, you didn't tell it what already exists.
- If you're debugging for an hour, you skipped a step.
- If two systems need to talk, they go through events. No exceptions.
- Data flows DOWN (managers to instances). Events flow UP (instances to managers).
- The player doesn't get stronger. The player gets SMARTER.
- Death is progress. For the player and for you.
- Build the smallest thing that proves the next hypothesis.

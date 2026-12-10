# GW2BuffWatch: analysis of the inspirations and technical recommendations

*First version 2026-12-06, updated 2026-12-07 (added Pie UI, why GW2 memory readers are closed,
ready-made data sources, policy update). Scope:
`temp/inspirations/base_proj__gw2-reffect-main`, `temp/inspirations/legacy_outdated__GW2Clarity-master`
and `temp/inspirations/base2__pie_ui-master` (read-only, nothing modified there).*

---

## TL;DR

1. **You're right to use C++.** The addon has to be a native x64 DLL running inside `Gw2-64.exe`. In C++ the addon host API (Nexus, a C header), ImGui, D3D11 and MSVC's built-in SEH (`__try/__except`, which stops a bad memory read from crashing the game) all work directly. Pie UI, the third inspiration, uses exactly this stack: C++, ImGui, nlohmann/json and MinHook through Nexus. Rust is a reasonable second choice, but only if you want to fork Reffect's UI (see §3).
2. **None of the three inspirations includes its memory-reading code.** That changes your plan.
   - **Reffect** is only *partially* open source. The memory reader (`reffect_internal`) is closed source, and the repository ships a **dummy stub** that turns off every buff feature.
   - **GW2Clarity** gets its buffs from a **prebuilt closed binary**, `getbuffs.dll`, which is also years out of date.
   - **Pie UI is not open source at all.** Its repository holds documentation, one integration header, translations, themes and screenshots. The license is proprietary and forbids decompiling or reverse engineering the DLL.
   - All three block or disable PvP/WvW **inside their closed parts**. You can't remove the map check and get a working addon: **you have to write your own memory reader.** That is the main work and the main risk of this project.
3. **Writing your own reader is clearly feasible.**
   - At least five independent GW2 memory readers exist: arcdps, Reffect's closed part, Pie UI, Raidcore's RTAPI, and the old `getbuffs.dll`, which is only **44 KB**.
   - Pie UI's author built far more coverage than you need, and says it was *"largely created using Claude"*.
   - They're all closed because **ArenaNet has asked addon authors to keep these details private**, and nobody wants to hand out a cheat template, **not** because reading the memory is unusually hard. RTAPI says it directly: *"closed-source in compliance with requests by ArenaNet"*. (§2.2–2.3)
4. **There's no ready-made buff reader to plug in.** Raidcore's **RTAPI** shares real-time character, map, group and camera data with other addons, but **no buffs and no target**. It's useful as an optional companion, not as the buff source. (§2.4)
5. **What you can reuse is the design and the data, not the reader.**
   - **From Reffect (LGPL-3.0):** the buff data model, the trigger/filter/pack configuration model, the rendering approach and its information policy.
   - **From GW2Clarity (MIT):** the list of about 800 buff IDs, the count-threshold "styles" idea and the border/glow effect.
   - **From Pie UI (ideas only, no code):** its "Data Parity" policy, layout profiles that switch by game mode, and the optional-dependency pattern over Nexus events.
   - **Not GW2Clarity's infrastructure.** Its loader (GW2 Addon Loader) is obsolete and its `GW2Common` submodule is missing.
6. **Use Nexus** (Raidcore) as the addon host, like Reffect and Pie UI do. Don't build on arcdps or on your own D3D hooks.
7. **Hide the buff source behind an interface** (`IBuffSource`): a memory reader now, a fake source for development, and the vision module later. **Keep the memory reader in its own private module**, the way every existing GW2 addon does (§2.8).
8. **Enemy (target) boons are feasible.** Reffect modelled `Target` buffs, and Pie UI shows the target's boons and conditions as optional strips. The game's target frame shows those boons too, so showing them bigger only repeats what the game already displays.
9. **The WvW/PvP premise is still unconfirmed, and the evidence now points the other way.**
   - Two searches found **no official ArenaNet statement** allowing addons in competitive modes.
   - Pie UI (2026, v1.0.x) and Reffect **still disable** combat overlays in PvP and WvW, and RTAPI limits PvP data to score events.
   - **Find the announcement you heard about** before the project depends on it. Until then, make competitive modes a single config switch. (§8)
10. **This PC is ready to build.** The VS 2026 C++ workload is installed (MSVC 14.52, CMake, Ninja, vcpkg).

---

## 1. What is inside the inspirations

### 1.1 Reffect (`base_proj__gw2-reffect-main`)

| Aspect | Finding |
|---|---|
| Language / build | Rust (edition 2024, rust 1.95), Cargo workspace, `cargo-make` for install |
| License | LGPL-3.0-or-later (open part) |
| Host | **Nexus** addon manager, through the author's `nexus-rs` bindings |
| Size | about 13k lines in `reffect/src`, plus `reffect_core` |
| Crates | `reffect` (UI, editor, elements, triggers, rendering), `reffect_core` (data model, Mumble, errors), `reffect_internal` (**dummy**) |
| Memory reading | **Closed source.** In `reffect/Cargo.toml`, `reffect_internal` comes from a git source. The workspace `Cargo.toml` `[patch]` replaces it with a local stub whose `build.rs` prints `"using dummy implementation"` and whose functions all return `Error::Disabled`. The README says: *"there is a closed source portion which is responsible for memory reading … substituted with a dummy implementation, disabling all features that require memory reading."* |
| Competitive block | `Error::CompetitiveMode` is **defined** in `reffect_core/src/error.rs:24` but **never set by open code**, so the block is applied in the closed part. In the open code there is only a *default* filter: new packs get `FilterTrigger::non_competitive()` (`reffect/src/elements/pack/mod.rs:244`), which you can change in the UI anyway. |

**How data flows (worth copying):**

```
Nexus ──load()──► Addon::load
                    ├─ register_render(Render)        → per-frame rendering of all packs
                    ├─ register_render(OptionsRender) → settings/editor
                    ├─ Internal::init()               → [CLOSED] starts the memory reader,
                    │                                    which writes into the shared Context
                    └─ Context worker (500 ms)        → MumbleLink: identity, map id/type

Context (global Mutex)
  ├─ player.buff_info : Result<{ buffs: BTreeMap<u32 id, Buff> }, Error>
  ├─ target.buffs     : Result<BTreeMap<u32, Buff>, Error>   ◄── target/enemy buffs
  ├─ target.affinity  : Friendly | Hostile | Neutral
  ├─ group.members[4].buffs (boons/conditions only)
  └─ updates          : bitflags (PlayerBuffs, TargetBuffs, Map, …) → only dirty elements recompute
```

The `Interface` trait (`reffect_core/src/lib.rs`) exposes only item and skill info plus skill icons. Buffs are **not** returned through it. The closed reader writes them **directly into `Context`**. Its error variants (`GameThread`, `Context`, `World`, `Character`, `Buffs`, `Target`, …) suggest the pointer chain it walks.

**Data model (directly portable):** `reffect_core/src/context/skill/buff.rs`

```rust
struct Buff { stacks: u32, apply_time: u32, runout_time: u32 }   // runout = u32::MAX → infinite / hidden
enum Category { Boon, Effect, Condition, ScreenBorder, SquadHighlight }
enum Stacking { Other, Intensity, Duration }
bitflags Visibility { Player, TargetNonHostile, TargetHostile, Group }
```

**Configuration model ("packs", JSON):** a tree of elements (Pack → Group → Icon / IconList / Text / Bar). Every element has:
- `anchor` and `pos`;
- `trigger`: `source: Buff { combatant: Player|Target|GroupMemberN, ids: [..] }` plus a threshold such as `Present`;
- `filter`: map category, specialization, weapons, traits, mounts, combat;
- visual properties: icon from URL or file, tint, zoom, rounding, border, `duration_bar`, `stacks_text`, `duration_text`.

See `examples/example_boons.json`. When several IDs are listed, their stacks are added together and the latest runout time wins (`trigger/progress/source/mod.rs:214`).

**Rendering:** everything goes through the ImGui *background draw list*: a rounded image, a border rectangle, a **bottom duration bar** (`elements/icon/mod.rs:119`), and stack/duration text. Note that Reffect does **not** draw the in-game style "draining border" timer. You would add that yourself (easy, see §5.4).

**Information policy:** worth adopting almost word for word (README, "Information Policy"):
1. Non-combat information is always fine.
2. Combat information is fine only if the game UI already shows it, presented in another format.
3. No combining pieces of combat information into new, more powerful information.

### 1.2 GW2Clarity (`legacy_outdated__GW2Clarity-master`)

| Aspect | Finding |
|---|---|
| Language / build | C++20, MSVC `.sln` / `.vcxproj`, vcpkg (glm, DirectXTK, nlohmann-json, simpleini, …), HLSL shaders |
| License | MIT |
| Host | **GW2 Addon Loader** (`gw2al`) plus a d3d9 wrapper. **Obsolete**: the community has moved to Nexus. |
| Buildable? | **No, not as-is.** The `GW2Clarity/common` submodule (`Friendly0Fire/GW2Common`) is not checked out, and it holds MumbleLink, configuration, D3D loading, settings menu and more. |
| Buff source | `getbuffs.dll` (44 KB, **closed, prebuilt**, built from a separate private project). It's loaded with `LoadLibrary`, and the addon calls the single export `GetCurrentPlayerStackedBuffs()` every frame (`src/Core.cpp:56-93`). |
| Data returned | An array of `StackedBuff { u32 id; i32 count; }` ending with `id == 0`. **Player only, stack counts only: no durations and no target.** |
| Errors | When `id == 0`, `count` holds an error code: −1 no character context, **−2 "inactive in competitive modes"**, −3 no character, −4 buff table iteration failed, −11..−14 thread snapshot / ntdll / `NtQueryInformationThread` / no matching thread (`src/Buffs.cpp:227-257`). |
| Competitive block | (a) **Inside `getbuffs.dll`** (error −2). (b) An open-source rendering gate `if(!MumbleLink::i().isInCompetitiveMode() && …)` at `src/Grids.cpp:222`. Removing (b) changes nothing while (a) is there. |

**What the `getbuffs.dll` import table shows** (read-only inspection):
- `CreateToolhelp32Snapshot`, `Thread32First/Next`, `OpenThread`, `NtQueryInformationThread`: it **finds the game's main thread** and reads its thread information block, where the game keeps a pointer to its context object in thread-local storage.
- `ReadProcessMemory`: the pointer walk.
- `CreateFileMappingW`, `MapViewOfFile`, `GetCommandLineW` + `CommandLineToArgvW`: it opens the **MumbleLink** shared memory, honouring the `-mumble <name>` launch argument. This is where it reads the "competitive mode" flag.

This matches what Reffect's error variants suggest. It's the classic route: **main thread → TLS → game context → character context → controlled character → buff bar.**

**Reusable parts:**
- `src/BuffsList.inc`: about 800 buff IDs with names and stack caps, grouped by profession, WvW, sigils, relics, raid mechanics and so on (taken from Elite Insights' `SkillIDs.cs`). Some newer effects are missing, but the core boon and condition IDs don't change: Aegis 743, Alacrity 30328, Fury 725, Might 740, Protection 717, Quickness 1187, Regeneration 718, Resistance 26980, Resolution 873, Stability 1122, Swiftness 719, Vigor 726.
- `Styles`: per-stack-count thresholds that set tint, border, glow and pulse. A good model for "Might < 10 is grey, ≥ 25 is gold".
- `shaders/Grids.hlsl`: border and animated glow. A useful idea, but not needed: ImGui draw lists are enough.
- The "Buffs Analyzer" debug window (`Buffs.cpp:97`): a list of all currently active buff IDs with a chat link and a wiki search button. **Very useful for finding IDs, so copy the idea.** (Skip its "say in guild" button, which sends simulated key presses.)

### 1.3 Pie UI (`base2__pie_ui-master`)

> **Correction to the premise:** Pie UI is **not open source**. This repository is its public
> documentation and asset repo. The addon (`PieUI.dll`) is distributed separately, and its source is private.

| Aspect | Finding |
|---|---|
| What the folder contains | **No source code.** README, LICENSE, `INTEGRATION.md`, the cross-addon header `PieUiAPI.h`, generated Doxygen pages for that header (`docs/`), translations (`lang/`), theme images, the Inter font, Kenney controller glyphs, screenshots. 551 files, ~12 MB, a single `.h`. No DLL in the folder. |
| License | **Proprietary, "All rights reserved."** The source is *"intentionally not made public"*. You *"may not copy, modify, redistribute, sell, decompile, disassemble, or otherwise reverse engineer"* the software. The docs, screenshots and theme art may be quoted with attribution. |
| Why closed | LICENSE: publishing the source *"would also publish those reverse-engineering details"*. README: it *"keeps its source closed to avoid providing a cheat template"*. Verified ArenaNet employees can ask for read-only access to the full source. |
| Host / stack | Nexus addon, C++: Dear ImGui (Nexus's shared context), nlohmann/json, **HDE64** (an instruction-length disassembler, credited as *"helps keep features working after game updates"*), and **MinHook** through Nexus *"for safe game-function hooking"*. Its ImGui licence notice is dated *2014–2021*, a hint that Nexus's shared ImGui is a 2021-era 1.8x release (to confirm in `Nexus.h`). |
| Author | One developer. The README's AI notice: *"This addon has been largely created using Claude."* |
| Scope | Replaces nearly the whole HUD: vitals, skill bars with cooldown sweeps and click-to-cast, cast bar, profession/pet/resource bars, **boon, condition and effect bars with stacks and countdowns**, a **target frame with optional strips for the target's boons and conditions**, squad/party frames with health, minimap, content guide, a chat box that can send, loot list and toasts, tooltips built from the game's own data, automatic titles. |
| Competitive block | *"In competitive zones — PvP and WvW — Pie UI automatically disables its combat-relevant overlays (vitals, hotbars, target frame, resource bars, effect bars, minimap and squad/party frames) and restores the native UI."* Other players' health is *"read-only and PvE-only"*. |
| Cross-addon API | Nexus events only: `EV_PIEUI_OPEN_CHATLINK`, `EV_PIEUI_THEME` / `EV_PIEUI_REQUEST_THEME`, `EV_PIE_UI_PING` / `EV_PIE_UI_READY` (`PieUiAPI.h`). *"Pie owns ALL game-memory access"*: it does **not** share game data with other addons. |

**What its README reveals about how it works.** These are inferences from its own descriptions. The DLL wasn't inspected, and its license forbids doing so.
- **Wide memory reading:** character, skill bar and cooldowns, effects, target, squad, chat, events, inventory, wallet, and even the rectangles of open game panels (*"widgets clip out of any open Guild Wars 2 panel"*).
- **Calling the game's own functions on the game thread** (INTEGRATION.md: *"performs that link's native action on the game thread"*): opening the map at a waypoint, wardrobe previews, build templates, title changes, utility skill swaps, and hiding native UI *"through the game's own interface"*. The usual way to do that is to hook a function the game thread runs every frame and execute queued work inside it.
- **Signature scanning with instruction decoding** (HDE64) to keep working after patches. This is the technique in `docs/02-memory-offsets-that-survive-updates.md` §3.5.
- **Reading the local game archive** (`Gw2.dat`): tooltips with *"the game's own artwork, and no web lookup"*, the game's localized strings, and minimap tiles read *"from your local game archive"*.
- **A crash handler** that writes *"a report naming what faulted, recording addresses and file names only"*. In other words, an exception handler that maps the faulting address to a module and offset.

**What's useful for GW2BuffWatch.** No code, because it's proprietary. Some ideas:
- its **"Data Parity"** policy: other players' health only as a bar or percentage; boons and conditions shown the way the native frames show them;
- **layout profiles** that switch automatically by game mode (open world, fractals, raids, competitive);
- the **optional-dependency handshake** (`PING` → `READY`) over Nexus events, which degrades to "do nothing" when the other addon is missing;
- optional: **match Pie UI's theme** through `EV_PIEUI_THEME`. The header is published as the integration contract, so using it is the intended use;
- the boon bar look in `screenshots/boons.png`: icon, name, and a duration bar per boon, with stacks in the label ("Might (25)").

**What it proves:** one developer, helped by an AI assistant, built a reader that covers far more of the client than GW2BuffWatch needs. Reading GW2's memory is clearly doable. The buff and target part you need is a small slice of it.

### 1.4 Side-by-side

| | Reffect | GW2Clarity | Pie UI | **GW2BuffWatch (proposed)** |
|---|---|---|---|---|
| Host | Nexus | GW2 Addon Loader (dead) | Nexus | **Nexus** |
| Language | Rust | C++ | C++ | **C++20** |
| Source | partly open (LGPL) | open (MIT), reader closed | **closed, proprietary** | own |
| Memory reader | closed, maintained | closed binary, outdated | closed, maintained | **own, data-driven offsets, private module** |
| Player buffs + durations | yes | stacks only | yes | **yes** |
| Target (enemy) buffs | yes | no | yes (optional strips) | **yes** |
| PvP / WvW | blocked (closed part) | blocked (closed part) | combat overlays disabled | **a config switch; on only once the policy is confirmed (§8)** |
| Configuration | very general element tree + editor | grids, styles, layouts | settings window, drag-to-place, layout profiles | **simple rule list (JSON) + options window** |
| Timer display | bottom bar | none | duration bars, countdowns | **in-game style draining border + optional bar** |
| Shares game data with other addons | no | no | no (theme and chat links only) | — |

---

## 2. Main consequence: you write the memory reader yourself

### 2.1 Why "just remove the map check" doesn't work

- Every check that matters is inside closed code: Reffect's private crate, `getbuffs.dll` and Pie UI's DLL.
- Patching those binaries is a dead end.
  - `getbuffs.dll`'s offsets are long out of date.
  - Reffect's closed binary has no license, so modifying it is legally risky.
  - Pie UI's license explicitly forbids it.
  - Either way you'd have to redo the patch after every release.
- So the memory reader is **new work in every option**, including a Rust fork of Reffect.

### 2.2 Why almost every GW2 memory reader is closed source

**What the projects themselves say:**

| Project | Its own words |
|---|---|
| **RTAPI** (by Raidcore, the makers of Nexus) | *"Portions or the entirety of the codebase remain closed-source in compliance with requests by ArenaNet."* |
| **Pie UI** | *"keeps its source closed to avoid providing a cheat template"*. Publishing the source *"would also publish those reverse-engineering details"*. |
| **Reffect** | *"there is a closed source portion which is responsible for memory reading"*. Contributors can *request* full builds. |
| **GW2Clarity** | Its reader was only ever distributed as the prebuilt `getbuffs.dll`. |
| **arcdps** | Closed source, distributed as a binary. |

**Why it ended up like this:**
1. **ArenaNet asked for it.** ArenaNet tolerates memory-reading addons (it doesn't approve or endorse any), and according to RTAPI it has asked authors to keep their code closed. The bigger authors are in contact with ArenaNet; Pie UI even offers its source to ArenaNet staff for review.
2. **It would be a cheat template.** The same structures (agents, positions, health, buffs, targets) are exactly what radar, ESP and bot cheats need. Public, maintained offsets would make cheating much easier, and a rise in cheating could make ArenaNet crack down on *all* addons. The community protects that tolerance.
3. **Reverse engineering vs the User Agreement.** Game user agreements usually forbid reverse engineering the client (read GW2's current wording yourself). The whole addon scene relies on ArenaNet tolerating it in practice. Publishing reverse-engineering material openly makes that harder to tolerate.
4. **Community norm and hosting.** Raidcore hosts the Nexus addon library and labels addons that use "Memory Access". Publishing offsets goes against how that ecosystem works.

**So "lots of addons, all closed" doesn't mean the reading is especially hard.** It means the knowledge is deliberately not shared. You have to rediscover it yourself, and should then keep it private too (§2.8).

### 2.3 Is writing your own reader feasible? Yes. The evidence

- **At least five independent, working GW2 readers** exist or existed: arcdps, Reffect's closed part, Pie UI, RTAPI and `getbuffs.dll`. Each author found the structures on their own.
- **The player-buff reader is small.** `getbuffs.dll` is 44 KB *including* C++ runtime code. The difficulty is knowledge (finding the structures), not the amount of code.
- **Pie UI**: one developer, with an AI assistant, covers much more than you need: skills, cooldowns, target, squad, chat, the game's archive and calls into game functions.
- **You already have the basics:** Cheat Engine experience, plus the method in `docs/02-memory-offsets-that-survive-updates.md`.
- **Realistic difficulty: moderate.** The **first** discovery of the root → character → buff bar path, and the target path, is the long part. After that it's maintenance: signatures and calibration make most patches a non-event (§2.6, `docs/02`).
- **What you need is a narrow subset:** the player's buff bar, the target's buff bar, the target's attitude (hostile/friendly), and the game clock used for durations. No hooks, no calls into game functions, no writing.

### 2.4 Is there a ready-made reader you could use instead?

| Option | Player buffs | Target | PvP / WvW | Verdict |
|---|---|---|---|---|
| **RTAPI** (Raidcore, Nexus addon, MIT header, closed implementation) | **no** | **no** (only combat events about agents; *"Hostile players are anonymous, as in the game"*) | works; in PvP, combat data is *"nothing at all … except score events"* | **Not a buff source.** A useful *optional* companion for game state (see below). |
| **Reffect's closed part** | yes | yes | blocked | Can't use: closed, unlicensed, no API for other addons |
| **Pie UI** | yes | yes | disabled | Can't use: proprietary, forbids reverse engineering, shares no game data |
| **ArcDPS combat API** | events only, ~2–3 s late | — | disabled in PvP | No (§2.7) |
| **Old public RE projects** (e.g. `hacklib_gw2`) | outdated layouts | — | — | Orientation only. Years out of date, and some are cheat tooling. (The old offset-notes page I tried no longer exists.) |
| GWCA, GWToolbox++, GWSM | — | — | — | These are **Guild Wars 1** projects, not GW2 |

**RTAPI as an optional companion.** Its `RealTimeData` (DataLink `DL_RTAPI`, frame-synchronized) has:
- `GameBuild` (0 means RTAPI was unloaded), `GameState`, `Language`;
- `MapID`, `MapType`, `GroupType`, `GroupMemberCount`;
- `CharacterPosition`, `CharacterFacing`, `Profession`, `EliteSpecialization`, `MountIndex`, `CharacterLevel`;
- `CharacterState` flags: alive, downed, **in combat**, swimming, underwater, gliding, flying;
- camera data.

That's more precise and lower-latency than MumbleLink. Use it **if installed** (fall back to MumbleLink otherwise) for filters like "in combat" or "downed", and as a **known-value anchor** while reverse engineering. Its exact `CharacterPosition` makes a perfect search key (`docs/02` §5.6).

**Conclusion: no public, maintained GW2 buff reader exists. The reliable route is your own reader, built to survive patches** (§2.6 and `docs/02`).

### 2.5 What the reader has to do (inferred from the inspirations)

Your DLL runs **inside** the game process, so you don't need `ReadProcessMemory`. You read pointers directly, inside SEH guards:

```
main game thread  (Toolhelp32 snapshot + NtQueryInformationThread, or a signature scan)
  └─ TEB → TLS slot → game context
       ├─ character context → controlled character → combatant → buff bar → entries[]
       │                                                  entry: { effect id, stacks, apply time, duration/runout }
       └─ agent/selection context → current target agent → its character → buff bar → entries[]
```

Requirements:
- **SEH around every pointer walk.** Wrap them in MSVC `__try/__except`. A bad pointer after a game patch must produce "reader unavailable", never a crash.
- **Sanity checks:** IDs non-zero and below about 2²⁰, stacks ≤ 25 (≤ 1500 for some conditions), entry counts in a sensible range, timestamps increasing.
- **Data-driven offsets:** signature *recipes* and offsets live in a JSON file next to the DLL, not in code. After a patch you edit data, not C++ (`docs/02` §8).
- **Build detection:** MumbleLink's context has a `buildId` (RTAPI has `GameBuild`). Store the build the offsets were verified on and show a warning when it changes.
- **Debug "buff explorer" window:** raw active IDs, stacks and remaining time for the player and the target. You need it during reverse engineering and later for finding IDs.
- **Good news:** with GW2 in maintenance mode, builds come less often, so offsets should stay valid longer than they used to.

### 2.6 The reliable route: building your own reader step by step

Tools: **Cheat Engine** (finding values), **ReClass.NET** (laying out structs, exporting C++), **x64dbg** (breakpoints on read/write), **Ghidra** (static analysis, strings, signatures, diffing, headless scripts).

0. **Warm up on the practice target** from `docs/02` §9 (your own small program, v1 and v2), so the full find → signature → auto-update cycle is familiar before you touch GW2.
1. **Look around statically.** Load a *copy* of `Gw2-64.exe` into Ghidra:
   - check the executable isn't packed (sensible disassembly, normal sections);
   - list the strings (look for assert texts and source file paths to use as anchors);
   - check whether RTTI names (`.?AV…@@`) are present.
2. **Anchor on values you already know.**
   - MumbleLink's avatar position, or RTAPI's `CharacterPosition`, gives exact numbers.
   - Scan for them, then use "find what accesses" to land in the agent/character code and structures.
3. **Find the buff entries.**
   - Apply Might (ID `740`) and change its stack count; look for `740` next to a counter that follows the stacks.
   - Durations are usually an *end time* compared against a game clock. Look for the value that stays constant while a clock moves towards it.
4. **Walk back to a stable root through the game's own code,** not through pointer-scanner chains. Expect a TLS slot (`mov rax, gs:[58h]` pattern) or a global (`docs/02` §4.6, §5.2).
5. **Find the target path:** target an NPC that has boons, and confirm its buff bar has the same entry layout. Find the target's attitude field.
6. **Turn every hop into a recipe:**
   - a signature plus an extracted displacement in `offsets.json`;
   - runtime calibration for the buff entry fields;
   - a `sigtest` command-line tool that checks the recipes against archived builds (`docs/02` §6).
7. **Check it in game** with the buff explorer, side by side with the native effect bar and target frame.

### 2.7 Alternatives to memory reading that I rejected for the live overlay

| Source | Why not |
|---|---|
| **ArcDPS combat API** (buff apply/remove events) | The ArcDPS API README says the callback runs asynchronously, events arrive **about 2–3 s late**, and it is **"disabled in pvp"**. Rebuilding buff state from events is also fragile (stack caps, overflow, replacement rules). Fine for logs, not for a live boon overlay. |
| **RTAPI** | No buff or target data (§2.4). Good for game state, not for buffs. |
| **GW2 web API** | No live combat state. Useful only for icons and names. |
| **MumbleLink** | No buffs. Still very useful: map ID and type, profession and specialization, combat state, UI size, the competitive flag and `buildId`. Use it for filters and for the vision module. |

### 2.8 Where the reader lives: follow the ecosystem's norm

- **Keep the reader as its own module with a small, stable interface**, as `getbuffs.dll`, `reffect_internal` and RTAPI all do. For example, a static library or DLL with a C function that fills a `BuffSnapshot`.
- **Keep reverse-engineering details private:** signatures, offsets, struct layouts and `offsets.json`.
  - Use a private repository or a git-ignored folder.
  - Don't post them in public repos, issues or Discord.
  - This respects ArenaNet's request (§2.2) and avoids publishing a cheat template.
- **If you ever publish GW2BuffWatch,** publish the overlay (rules, rendering, UI) as source if you like, and ship the reader **only as a binary**, the way Reffect does.
- **For personal use** it's simple: everything stays in your private repo.

---

## 3. Language: C++ vs the alternatives

| Option | Pros | Cons | Verdict |
|---|---|---|---|
| **C++20 (MSVC), own addon** | Nexus API is a plain C header. ImGui is C++. D3D11 is native. MSVC's `__try/__except` makes guarded reads trivial (Reffect needed the `microseh` crate for this). ReClass exports C++ structs and Ghidra/IDA output is C-like, so findings translate directly. Most GW2 addons (Nexus, arcdps, **Pie UI**) are C++, so there are plenty of examples. VS 2026 with the C++ workload is installed. | You manage memory safety and dependencies yourself. You build the UI yourself, which is fine because yours is much simpler than Reffect's or Pie UI's. | ✅ **Recommended** |
| **Rust, fork Reffect** | You get Reffect's whole editor, packs, lists, text, bars, filters and URL icon loading for free, and replace only `reffect_internal` with your own reader. LGPL allows this. | Rust learning curve, if you're new to it. About 13k lines of code you didn't write, with heavy traits and generics. The internal interface is **undocumented**: you'd have to work out from the open code what the closed crate fills in and when. You'd maintain a fork of an active upstream. The reader is just as much work either way. | ⚠️ Viable **only if you already know Rust** and want the full editor |
| **C# (Blish HUD module or external overlay)** | Easy UI. | Runs outside the game process, so no in-process memory access, and an external overlay would need `ReadProcessMemory` plus a transparent window (borderless mode only, extra latency). No D3D integration. | ❌ |

**Conclusion: C++ is the right choice** given that you want something *simpler* and your own. You'd port Reffect's ideas, not translate its code line by line.

---

## 4. Addon host: Nexus

| Host | Notes |
|---|---|
| **Nexus (Raidcore)** ✅ | The current standard; Reffect and Pie UI both use it. It gives you the D3D11 swap chain, a shared **ImGui context**, render callbacks (`Render`, `OptionsRender`, …), a **MumbleLink pointer** (DataLink), texture loading from file, URL or resource, keybinds, quick-access icons, an event bus (including forwarded arcdps events and cross-addon events like Pie UI's), **MinHook**, logging, the addon directory path, GitHub self-update and hot reload (Nexus reloads an addon when its DLL changes on disk, which helps a lot during development). |
| arcdps plugin | Ties you to arcdps. Its combat API is disabled in PvP. |
| GW2 Addon Loader (gw2al) | Obsolete; this is what GW2Clarity uses. |
| Your own D3D11 hook / DLL proxy | A lot of extra work for no gain. |

The addon contract (`GetAddonDef` → `AddonDefinition_t` with a signature, API version, `Load`/`Unload`; `Load` receives `AddonAPI_t*`) comes from the Raidcore docs. Two things had to be checked against the current `Nexus.h` (done in plan step 0.4: **ImGui 1.80**, **API version 6**; see `docs/03` for the loading and hot-reload rules):
- the **exact ImGui version** Nexus is built with. Your ImGui sources must match, and you call `ImGui::SetCurrentContext` and `SetAllocatorFunctions` with the pointers Nexus gives you. Pie UI's notices hint at a 2021-era 1.8x release, and its INTEGRATION.md confirms *"all Nexus addons use Nexus's ImGui"*;
- the current `NEXUS_API_VERSION`.

**Optional companions over DataLink and events:** RTAPI (`DL_RTAPI`, game state, §2.4) and Pie UI (theme). Treat both as optional, using the "subscribe, then ping" pattern, and fall back cleanly when they're absent.

---

## 5. Recommended architecture

### 5.1 Modules

```
Nexus (loader, D3D11, ImGui ctx, MumbleLink, textures, keybinds, events)
 └─ gw2buffwatch.dll
     ├─ core/      BuffSnapshot { player: map<id,Buff>, target: optional<TargetInfo> }, clock,
     │             GameState (map type, profession/spec, combat, downed, UI size, build id)
     │               ├─ from RTAPI when present (precise, frame-synchronized)
     │               └─ from MumbleLink otherwise
     ├─ sources/   IBuffSource
     │               ├─ MemoryBuffSource   → calls into the PRIVATE reader module (below)
     │               ├─ FakeBuffSource     (development: scripted boons, so the renderer can be built before the reader)
     │               └─ VisionBuffSource   (later proof of concept)
     ├─ rules/     TrackRule list (what to watch and when; "competitive modes" = one global switch)
     ├─ render/    overlay: icon, tint, scale, draining-border timer, stacks, pulse at low duration, anchors
     ├─ ui/        options window (rule list editor), buff explorer (debug), "edit layout" drag mode
     └─ config/    JSON load/save (nlohmann/json), reload button, versioned schema, layout profiles per game mode

 reader/ (private: own repo or git-ignored)  ← signatures, offsets.json, struct layouts, calibration, sigtest CLI
     exposes only:  bool BW_ReadSnapshot(BuffSnapshot* out, ReaderStatus* status);
```

**Threading:** keep it simple. Read once per frame (or at a capped 30–60 Hz) on the render callback, inside SEH, into a fresh `BuffSnapshot`. Remaining time is computed at draw time from `runout_time - now`. That reading is racy because the game thread writes the same memory, so the sanity checks discard torn reads. A worker thread isn't needed for a few hundred bytes per frame. You don't need to run anything *on* the game thread (unlike Pie UI, which calls game functions), because GW2BuffWatch only reads.

### 5.2 Rule model (much simpler than Reffect's element tree)

```json
{
  "schema": 1,
  "rules": [
    {
      "name": "My Stability",
      "who": "self",
      "ids": [1122],
      "when": { "maps": ["WvW", "PvP", "PvE"], "inCombat": null, "specs": [] },
      "show": "present",
      "display": {
        "anchor": "TopCenter", "offset": [0, 120], "size": 96,
        "icon": { "url": "https://wiki.guildwars2.com/images/a/ae/Stability.png" },
        "tint": [0.3, 1.0, 0.3, 1.0],
        "timerEdge": { "enabled": true, "color": [1, 1, 1, 0.9], "thickness": 4 },
        "stacks": true, "pulseBelowMs": 2000
      }
    },
    {
      "name": "Enemy has Stability / Aegis / Resistance",
      "who": "target", "targetAffinity": "hostile",
      "ids": [1122, 743, 26980],
      "mode": "eachAsOwnIcon",
      "display": { "anchor": "TopCenter", "offset": [0, 230], "size": 64, "tint": [1, 0.3, 0.3, 1], "timerEdge": { "enabled": true } }
    }
  ]
}
```

- `show`: `present` | `missing`. "Missing" gives you reminders, for example "no Resistance".
- `mode`: `merged` (Reffect's behaviour: one icon, stacks added up) | `eachAsOwnIcon`.
- Optional count thresholds (GW2Clarity's styles): `"styles": [{ "minStacks": 10, "tint": [...] }]`.
- `"maps"` entries for WvW/PvP only take effect when the global competitive switch is on (§8).

### 5.3 Configuration UX, step by step

1. **v1:** JSON file plus a "Reload" button, and an options window that lists rules with basic fields (ID input that accepts chat links, colours, size, anchor).
2. **v1.1:** an "Edit layout" toggle that shows placeholders you can drag to set the offset, plus layout profiles per game mode (Pie UI's idea).
3. **Later:** a fuller in-game editor, if you need it.

### 5.4 The "timer edge"

The game shows a boon's remaining duration as a border that drains around the icon. Reffect's code says durations are *"Always visible for Boons & Conditions (border around them)"*. To draw it with ImGui:
- treat the icon's outline as a path of length `4·side`, starting at the top centre and running clockwise;
- draw the first `progress · perimeter` of that path with `AddLine` / `PathLineTo` + `PathStroke` at the chosen thickness;
- `progress = remaining / duration`.

That's about 40–60 lines. A radial "clock sweep" darkening (`PathArcTo` triangle fan) can be a second style. Pie UI's horizontal duration bars (`screenshots/boons.png`) are a third.

---

## 6. Enemy (target) boon detection

- **Feasible.** The target's buffs sit in the same kind of buff bar as the player's, reached through the target agent. Reffect supports it (`Combatant::Target`, `Visibility::TargetHostile`, `TargetInfo.affinity`), and Pie UI shows target boon and condition strips.
- **Policy-friendly scope:** the **current target only**. That's what the game's target frame already shows, including durations for boons and conditions. Don't scan every nearby enemy, and don't show effects the game hides (Pie UI's "Data Parity" rule).
- `targetAffinity` (hostile / friendly / any) lets the same rule format cover "my target is an enemy with Stability".

---

## 7. Vision module (later proof of concept): what to prepare now

- It plugs in as another `IBuffSource`, so the renderer and rules stay the same.
- **No external screen capture needed.** Nexus gives you the swap chain, so you can copy the back buffer in-process (`GetBuffer` → `CopyResource` to a staging texture, or GPU template matching in a compute shader) before your own overlay is drawn.
- **Inputs it needs:**
  - the UI size from MumbleLink identity (`uisz`) plus the resolution, to work out where the buff bar is;
  - icon templates from the wiki or render service;
  - digit templates for stacks;
  - samples of the duration border pixels.
- **Known limits:** icons covered by other UI or effects, the overflow of the effect bar, a small target frame, colour-blind or UI-scale variations. It's a good playground, and the most "policy-clean" source because it only uses what's on screen. It needs no reverse engineering at all, so it doesn't have the closed-source question either.

---

## 8. Policy and risk

**What I could verify (2026-12-06, re-checked 2026-12-07):**
- **No official ArenaNet statement** allowing addons in WvW or PvP turned up in two searches. ArenaNet's policy page blocks automated access (HTTP 403). The summary in search results: no programs that give *"an unintended, unnatural, or unfair advantage"* or *"automate actions"*; enforcement is *"subject to ArenaNet's discretion"*; ArenaNet *"does not review, approve, or endorse any third-party program"*. 2026 patch notes only repeat the usual warning that third-party programs may break.
- **Pie UI** (current README, v1.0.x) automatically **disables** its combat-relevant overlays, including **effect bars and the target frame**, in PvP and WvW.
- **Reffect**: *"Not available in competitive modes (PvP & WvW)."*
- **RTAPI**: in PvP, combat data contains *"nothing at all … except score events"*. Its code is closed *"in compliance with requests by ArenaNet"*, which shows ArenaNet is in contact with the main addon authors.
- **ArcDPS** (Raidcore FAQ, updated 14 Nov 2026): works in **PvP since October 2026**, but *"windows are hidden during a match by default"*; stats are available afterwards. It cites no ArenaNet source.
- **Raidcore's addon policy** (updated 22 Oct 2026) allows memory access for *"presenting already visible information in a different format"*. It doesn't mention competitive modes.

**What this means:** the established memory-reading addons still treat **combat overlays in PvP and WvW as off-limits**. The only change I can see (ArcDPS in PvP) is limited and hides its windows during matches. That doesn't prove your information is wrong (it may be newer or come from a channel I can't reach), but it's not confirmed.

**Recommendation:**
- **Find the ArenaNet statement** you heard about (forum post, news item, policy page revision) and save a copy in `docs/`. That's the project's foundation for WvW.
- Until then, build GW2BuffWatch with **one global "allow in competitive modes" switch** (off by default). If the policy turns out to differ, you comply by flipping one setting, not by refactoring.
- Build in Reffect's and Pie UI's policy: player and current target only, only effects the game shows, no hidden effects, no automation or input sending.
- Keep the reader private (§2.8).
- **Risks to design for:**
  - memory reading is always at your own risk;
  - every game patch can break the reader, so it must **fail safe** (the overlay disappears and a "reader unavailable / offsets for build X" note appears) and **never crash the game**.

---

## 9. Licensing of what you reuse (practical notes, not legal advice)

- **Reffect open part, LGPL-3.0:** re-implementing the ideas, data model and config concepts in your own C++ is fine. If you translate substantial code line by line, treat that as derived work: keep an LGPL notice on those files, or license the project under a compatible license.
- **Reffect closed part and `getbuffs.dll`:** no source and no license. Don't use, patch or redistribute them.
- **Pie UI, proprietary:**
  - don't decompile, disassemble or otherwise reverse engineer its DLL; the license forbids it;
  - quoting its docs and screenshots with attribution is allowed;
  - using the event names and `PieUiTheme` struct from `PieUiAPI.h` to integrate is what the header is published for.
- **RTAPI header:** MIT, so including `RTAPI.h` to consume its DataLink is fine.
- **GW2Clarity, MIT:** you can copy (for example `BuffsList.inc`) as long as you keep the copyright notice.
- **Icons are ArenaNet assets.** Load them at runtime from wiki or render URLs, as Reffect does, instead of bundling them.

---

## 10. Prerequisites on this machine (checked 2026-12-07)

| Item | State | Action |
|---|---|---|
| Visual Studio 2026 Community | ✅ C++ workload installed: MSVC **14.52**, CMake + Ninja (bundled), vcpkg (bundled) | — |
| Windows SDK | 10.0.26100 present | — |
| Git | present; the project isn't a repo yet | `git init`, `.gitignore` with `temp/`, `build/`, `out/`, and the private `reader/` folder (or a separate private repo) |
| Rust | not installed | Only needed if you choose the Reffect-fork path |
| Python | only the Microsoft Store stub | Optional |
| Guild Wars 2 | registered as installed, path not in the registry | Tell me the install path, so I can set the `addons/` deploy target |
| Nexus | unknown | Install it into GW2. RTAPI optional (from the Nexus library). |
| RE tools | — | Cheat Engine, ReClass.NET, x64dbg, Ghidra |

---

## 11. Decisions needed from you before the implementation plan

1. **Path:** C++ own addon (recommended), or a Rust fork of Reffect with your own reader?
2. **v1 configuration UX:** JSON file + options window list (recommended), or a drag-and-drop in-game editor from the start?
3. **v1 scope:** player buffs first and target in v1.1, or both in v1?
4. **v1 display features:** icon + tint + size + timer edge + stacks + low-duration pulse? Do you also want text, the bottom bar, Pie-UI-style duration bars, or sound?
5. **Distribution:** personal use only, or public on GitHub / Raidcore? This affects licensing, polish and the update mechanism.
6. **Reverse engineering:** you've used Cheat Engine and made basic mods, so the plan will start the reader phase with the practice target from `docs/02` §9. Do you want that step, or go straight to GW2?
7. **Where the reader lives:** a private module in a separate private repo (recommended), a git-ignored folder in this repo, or everything private?
8. **Competitive modes:** can you find and share the ArenaNet statement? Until then, is the "off by default" global switch OK with you?
9. **RTAPI:** use it as an optional game-state source when installed (recommended), or rely on MumbleLink only?

**Phase outline the plan will expand (relative size):**

| Phase | Content | Size |
|---|---|---|
| 0 | Repo, CMake + vcpkg, Nexus skeleton that loads and shows an ImGui window, MumbleLink (+ optional RTAPI) state | S |
| 1 | `FakeBuffSource` + renderer (icon, tint, timer edge, stacks, pulse) + JSON rules | M |
| 2a | Practice target + `SigScanner` + `sigtest` (learning the full cycle safely) | S–M |
| 2b | **Memory reader, player buffs** (reverse engineering, offsets.json recipes, SEH, sanity checks, calibration, buff explorer) | **L, highest uncertainty** |
| 3 | Memory reader, target buffs + attitude | M |
| 4 | Options UI, layout drag mode, chat-link ID input, layout profiles | M |
| 5 | Hardening: build-ID check, fail-safe behaviour, fallback signatures, packaging | S–M |
| 6 | Vision proof of concept (separate) | L |

Phases 1 and 2 don't depend on each other, so the renderer and the config can be finished while the reverse engineering is still going on.

---

## Sources

- Reffect README, source and docs in `temp/inspirations/base_proj__gw2-reffect-main` (files cited inline)
- GW2Clarity source in `temp/inspirations/legacy_outdated__GW2Clarity-master` (files cited inline); `getbuffs.dll` import/export table (read-only)
- Pie UI `README.md`, `LICENSE`, `INTEGRATION.md`, `PieUiAPI.h`, `THIRD-PARTY-NOTICES.txt`, `screenshots/boons.png` in `temp/inspirations/base2__pie_ui-master`
- [Raidcore RTAPI addon page](https://raidcore.gg/gw2/addons/rtapi), [RTAPI releases repo + README](https://github.com/gwdevcommunity/GW2-RealTime-API-Releases), [RTAPI.h](https://github.com/gwdevcommunity/GW2-RealTime-API-Releases/blob/main/RTAPI.h): data fields, PvP limits, "closed-source in compliance with requests by ArenaNet"
- [ArcDPS API README](https://www.deltaconnected.com/arcdps/api/README.txt): combat callback "events are delayed by ~2-3 seconds", "disabled in pvp"
- [Raidcore ArcDPS FAQ](https://raidcore.gg/gw2/guides/tools/arcdps/faq): PvP since October 2026, WvW supported (updated 14 Nov 2026)
- [Raidcore addon policy](https://raidcore.gg/gw2/addon-policy): memory access for presenting already visible information (updated 22 Oct 2026)
- [ArenaNet: Policy: Third-Party Programs](https://help.guildwars2.com/hc/en-us/articles/360013625034-Policy-Third-Party-Programs) (returned 403 during this analysis; read it yourself)
- [Guild Wars 2 Wiki: game updates](https://wiki.guildwars2.com/wiki/Update) and [patchbot GW2 patch notes](https://patchbot.io/games/guild-wars-2): no competitive-mode addon announcement found
- [Raidcore Nexus](https://raidcore.gg/Nexus) and [Nexus addon quickstart](https://docs.raidcore.gg/addon_quickstart.html) (the docs host was unreachable during this analysis)

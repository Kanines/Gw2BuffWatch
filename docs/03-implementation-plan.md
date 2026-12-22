# GW2BuffWatch: implementation plan

*Created 2026-12-07. This is the working plan and source of truth for the project. Keep the
[status log](#10-status-log) and the checkboxes up to date, so any future chat session can pick up where the
last one stopped. Background reading: [01 – analysis and recommendations](01-analysis-and-recommendations.md),
[02 – memory offsets that survive updates](02-memory-offsets-that-survive-updates.md).*

## Contents

1. [Overview](#1-overview)
2. [Prerequisites](#2-prerequisites)
3. [Step-by-step plan](#3-step-by-step-plan)
   - [Working agreement and no-leak rules](#working-agreement-and-no-leak-rules)
   - [Phase 0: Setup and skeleton](#phase-0-setup-and-skeleton)
   - [Phase 1: Static reverse engineering](#phase-1-static-reverse-engineering)
   - [Phase 2: Reader core, sigtest and Lab](#phase-2-reader-core-sigtest-and-lab)
   - [Phase 3: In-game confirmation](#phase-3-in-game-confirmation)
   - [Phase 4: Reader DLL](#phase-4-reader-dll)
   - [Phase 5: Overlay MVP](#phase-5-overlay-mvp)
   - [Phase 6: Integration and in-game configuration](#phase-6-integration-and-in-game-configuration)
   - [Phase 7: Hardening and patch-day workflow](#phase-7-hardening-and-patch-day-workflow)
   - [Phase 8: Splitting into public and private repos](#phase-8-splitting-into-public-and-private-repos)
   - [Phase 9: Vision proof of concept (optional)](#phase-9-vision-proof-of-concept-optional)
4. [Architecture](#4-architecture)
5. [Design principles: why this is the easiest reliable way](#5-design-principles-why-this-is-the-easiest-reliable-way)
6. [Decisions and known facts](#6-decisions-and-known-facts)
7. [Risks and mitigations](#7-risks-and-mitigations)
8. [Out of scope](#8-out-of-scope)
9. [How to resume in a new chat](#9-how-to-resume-in-a-new-chat)
10. [Status log](#10-status-log)

---

## 1. Overview

**GW2BuffWatch** is a Guild Wars 2 addon (a C++ DLL loaded by the **Nexus** addon host). It draws extra,
configurable overlay icons for chosen **boons and effects on your own character and on your current
target** (including enemy players). Example: when you have Stability, a big green Stability icon appears at the
top of the screen with a draining-border timer, just like the native one but more visible.

It gets the buff data by **reading the game client's memory** (read-only). No public library does this, so the
project writes its own **reader**. The reader is kept as a separate module so it can later become a private repo,
while the overlay can be published.

**How we get there, in one paragraph:**
1. Set up the toolchain and an empty Nexus addon.
2. Find the buff structures **statically** in a copy of `Gw2-64.exe`, using Ghidra and the game's own assertion
   strings. Claude does most of this offline.
3. Confirm them in short, read-only in-game sessions using a small research addon (the **Lab**).
4. Write the reader as a separate DLL, based on **signature recipes** rather than hard-coded addresses, so most
   game patches need no update.
5. In parallel, build the overlay against a **fake** buff source.
6. Connect the two, add in-game configuration, and harden for patch days.

**Final result:**

```
Guild Wars 2 ── Nexus ──► gw2buffwatch.dll (overlay: rules, rendering, options UI)
                              │  loads, via a tiny C interface (bw_reader.h)
                              ▼
                          gw2buffwatch/gw2bw_reader.dll (reads player + target buffs, read-only)
```

---

## 2. Prerequisites

### Install / set up

| # | Item | Status | Notes |
|---|---|---|---|
| 1 | **Visual Studio 2026**, "Desktop development with C++" | ✅ done | MSVC 14.52, CMake + Ninja and vcpkg bundled |
| 2 | **Git** | ✅ installed | The repo isn't initialised yet (Phase 0) |
| 3 | **Nexus** addon host (Raidcore) | ✅ done | `<GW2_DIR>\d3d11.dll`, Nexus **2026.11.8.830**. It has run in game and created `addons\Nexus\`. |
| 4 | **Java JDK 25** (64-bit) | ✅ done | Eclipse Temurin **25.0.5.1** LTS, on `PATH`. Ghidra 12.2 **requires Java 25** (`application.java.min=25`). |
| 5 | **Ghidra** | ✅ done | **12.2 PUBLIC** (built 2026-10-16) at `<GHIDRA_DIR>`. The headless launcher `support\analyzeHeadless.bat` was tested and accepts the JDK. |
| 6 | Cheat Engine | optional | Only for broad value scans if needed. Decline any bundled offers in the installer. **Never change or freeze values in the live game.** |
| 7 | x64dbg, ReClass.NET | optional | Rarely needed. The Lab (Phase 2) covers most live inspection. |
| 8 | RTAPI (Nexus addon library) | optional | Extra game-state data (in combat, downed, precise position). The addon works without it. |

Nothing else needs installing. Third-party libraries (ImGui, nlohmann/json, Zydis, doctest) are pulled by CMake
`FetchContent` at **pinned versions**, and the Nexus header is vendored.

### Known environment

Tracked docs use **placeholders** for machine-specific paths: `<REPO>`, `<GW2_DIR>`, `<GHIDRA_DIR>`, `<JDK_DIR>`.
The real values are in **`local/environment.md`**, which is git-ignored. Read it there, and never copy paths into tracked files.

- Game: `<GW2_DIR>\Gw2-64.exe` (43,108,232 bytes, PE timestamp 2026-11-24 22:18 UTC at the time of writing).
- Nexus: `<GW2_DIR>\d3d11.dll` (2026.11.8.830); addon folder `<GW2_DIR>\addons\`.
- Ghidra: `<GHIDRA_DIR>` (headless: `support\analyzeHeadless.bat`). JDK 25 (Temurin) on `PATH`; `JAVA_HOME` not set, and Ghidra doesn't need it.
- Project: `<REPO>`. Read-only references: `temp\inspirations\` (**never modify**, git-ignored).

---

## 3. Step-by-step plan

### Working agreement and no-leak rules

**Commits (agreed 2026-12-07):**
- Claude **never commits or pushes**. After each implementation step Claude stops, summarises the changes for
  **your code review**, and proposes the exact `git add` / `git commit` commands. You review and commit yourself.
- Prefer **bigger, logically grouped commits** with **short messages** (e.g. `Add CMake skeleton and Nexus addon stub`).
  Each step below names its planned commit (🔖).

**No-leak rules (the repo will be pushed to GitHub):**
- `.gitignore` is **deny-by-default at the root**: only `.gitignore`, `.gitattributes`, `.editorconfig`,
  `.clang-format`, `README.md`, `LICENSE`, `CMakeLists.txt`, `CMakePresets.json`, `cmake/`, `docs/`, `scripts/`,
  `src/` and `third_party/` can be committed. Every new top-level folder is private automatically.
  **Adding a new top-level entry means updating the allow-list on purpose.**
- Never committed, anywhere: game binaries and data (`Gw2*.exe`, `*.dat`), any `.exe` / `.dll` / `.pdb`, Ghidra / IDA /
  x64dbg / Cheat Engine / ReClass files, memory dumps, logs, secrets, `CMakeUserPresets.json`,
  `compile_commands.json`, editor folders (`.vscode/`, `.idea/`, `.vs/`).
- **Machine-specific values** (paths, installs) live in `local/` (ignored) and `CMakeUserPresets.json` (ignored).
  Tracked files use placeholders such as `<GW2_DIR>`.
- **Research material** (exe copies, Ghidra projects, decompiled output, Lab exports) lives in `research/` (ignored).
- Before each commit: `git status --short` must list only intended files. When unsure, use `git check-ignore -v <path>`.

**Dependencies between phases:**

```
P0 ─┬─► P1 ─► P2 ─► P3 ─► P4 ──┐
    │         (P2 core can start alongside P1)
    └─► P5 (overlay with FakeSource) ───────┴─► P6 ─► P7 ─► P8 (when it works) ─► P9 (optional)
```

The critical path is **P1 → P4**: getting real buff data out of the client. P5 doesn't depend on it and can be
built at the same time. Sizes are relative (S/M/L). **Who does what:** 🤖 = Claude, 🧑 = you, 🤝 = both.

---

### Phase 0: Setup and skeleton

**Goal:** a building project and an empty Nexus addon that loads in game. **Size:** S

- [x] ✅ 0.1 🧑 Install the missing [prerequisites](#2-prerequisites) (Nexus, JDK 25, Ghidra). *Verified 2026-12-07.*
- [x] ✅ 0.2 🤖 **Git skeleton and no-leak setup** (`git init` was done earlier on `main`):
  - **deny-by-default `.gitignore`** (root allow-list plus deny rules for game files, binaries, reverse-engineering artifacts, logs, secrets, machine-specific files);
  - `.gitattributes` (line endings, binary files);
  - a short `README.md`;
  - `local/environment.md` (ignored) holding the machine paths;
  - absolute paths in the docs replaced by placeholders;
  - the [working agreement](#working-agreement-and-no-leak-rules) recorded.

  *Done 2026-12-07; the commit is yours.*
  🔖 Commit 1 (you): `Add project docs and git setup`
- [x] ✅ 0.3 🤖 **Folder layout and CMake skeleton:**
  - the folders from [§4](#4-architecture): `src/shared`, `src/addon`, `src/reader`, `src/lab`, `src/sigtest`;
  - a top-level `CMakeLists.txt` with one target per module (only the addon is built for now);
  - `CMakePresets.json` (`x64-debug`, `x64-release`, Ninja + MSVC, static runtime `/MT`), plus a documented, ignored `CMakeUserPresets.json` for local values;
  - `FetchContent` with pinned versions: **ImGui `v1.80`**, nlohmann/json, Zydis, doctest;
  - vendored `third_party/nexus/Nexus.h` and `third_party/mumble/Mumble.h`, each with its MIT licence file.

  *Done 2026-12-07:*
  - every dependency is pinned by **URL + SHA-256** and fetched only when a module needs it;
  - Zydis's `zycore` submodule is pinned separately;
  - `scripts/build.ps1` finds VS via `vswhere` and prefers the IDE install;
  - Debug and Release build with no warnings, giving an x64 DLL that depends only on `KERNEL32.dll` (static CRT);
  - Zydis and doctest checked in a throwaway project.
- [x] ✅ 0.4 🤖 **Nexus facts** (checked against the official headers and the Nexus source):
  - `NEXUS_API_VERSION` = **6** (`Nexus.h` from `RaidcoreGG/RCGG-lib-nexus-api`);
  - Nexus bundles **stock ImGui 1.80** with a default `imconfig.h`, so ours must be the same;
  - MumbleLink layout from Raidcore's MIT `Mumble.h` (`RaidcoreGG/RCGG-lib-mumble-api`, formerly `gw2-mumble-cpp`), the same data Nexus shares via `DL_MUMBLE_LINK`. Our copy is the exact commit Nexus's releases build with;
  - **loading and hot reload**, read from the loader source of the released Nexus (v2026.11.8.830, your install; unchanged in v2026.12.7.1220):
    - Nexus watches `<GW2_DIR>\addons\` (top level only) and rescans 100 ms after the last change;
    - when a loaded addon's DLL changes on disk (different MD5), Nexus reloads it: our `Unload`, `FreeLibrary`, `LoadLibrary`, our `Load`;
    - **hot reload needs an `Unload` function and no `AF_DisableHotloading` flag**, otherwise the addon stays locked until the game restarts. (`AF_IsVolatile` is unrelated: it disables the addon after a game update.);
    - Windows refuses to overwrite or delete a loaded DLL but allows renaming it (tested on this machine). Nexus relies on that: a `<name>.dll.update` file next to the addon is swapped in (`.dll` → `.dll.old`, `.dll.update` → `.dll`) and the addon reloads;
    - **however**, the rewritten loader on Nexus's `main` branch (not released yet) no longer looks for `.dll.update` files: it only reacts to the `.dll` itself changing. So the deploy step (0.6) doesn't use `.dll.update`. It renames the loaded DLL away and puts the new one in its place, which both loaders treat as "file changed, reload";
    - a new addon is **not** loaded automatically the first time: you enable it once in Nexus's addon list. After that Nexus remembers it (`IsLoaded` in its addon config) and loads and reloads it by itself;
  - **rules for our `AddonDefinition_t` and `Unload`** (used in 0.5):
    - `Signature` must be non-zero and unique. Nexus's convention for addons not listed on Raidcore is a random **negative** number;
    - `Provider = UP_None` during development, so Nexus doesn't check for updates;
    - `Unload` must undo everything: stop our threads, deregister callbacks, and never hold an extra reference to our own module. Otherwise `FreeLibrary` doesn't unmap it, and the next `LoadLibrary` of the same path can return the old code. (Nexus also removes leftover registrations by address range and logs a warning when it has to.)

  *Done 2026-12-08:* Nexus's log, `<GW2_DIR>\addons\Nexus\Nexus.log`, records every load and unload; that's the first place to look in 0.7.
- [x] ✅ 0.5 🤖 **Minimal `gw2buffwatch.dll`:** it exports `GetAddonDef`, sets up the ImGui context and allocators from Nexus, and shows a small window with MumbleLink data (map ID, map type, `buildId`, profession, in-combat flag). It follows the rules found in 0.4 (`Unload` defined, negative random `Signature`, no updater).

  *Done 2026-12-10:*
  - files: `src/addon/main.cpp` (definition, `Load` / `Unload`), `nexus/Host.*` (the only code that talks to Nexus: API pointer, ImGui setup, DataLink access, logging), `ui/DebugWindow.*` (the window, plus a checkbox in Nexus's options to reopen it), `Version.h` (version from CMake's `project()`);
  - the window shows MumbleLink (UI tick with an "updating" check, build ID, map ID and type, competitive, in combat, mount, UI flags), Nexus's parsed identity (character, profession, specialization, race, UI size) and Nexus's own data (in gameplay, screen size). Escape closes it;
  - `Signature` = `0xEB36B19F` (random, top bit set). **Never change it**: Nexus stores the addon's settings under it;
  - Debug and Release build without warnings. The Release DLL exports only `GetAddonDef` and imports only `KERNEL32.dll`;
  - smoke-tested outside the game with a throwaway fake Nexus host: definition fields, `Load` registers 2 render callbacks + close-on-Escape, the window renders and shows the fake values, Escape hides it, `Unload` removes every registration, `FreeLibrary` really unmaps the DLL, and a second load (a simulated hot reload) works the same.
- [x] ✅ 0.6 🤖 **Deploy step:** a CMake target that installs the build into `<GW2_DIR>\addons\`. **`<GW2_DIR>` comes from `CMakeUserPresets.json` or a `GW2_DIR` environment variable, never from a tracked file.** It is safe while the game runs (0.4):
  1. copy the new DLL next to the target as `gw2buffwatch.dll.tmp` (Nexus ignores that extension);
  2. if `gw2buffwatch.dll` exists, rename it into `addons\Nexus\Temp\` with a unique `.dll.old` name (allowed even while it is loaded);
  3. rename the `.tmp` file to `gw2buffwatch.dll`. Nexus sees the change and reloads the addon;
  4. delete `.dll.old` files left by earlier deploys, skipping any that are still loaded.

  *Done 2026-12-10:*
  - `cmake/Deploy.cmake` adds a `deploy` target (one `deploy_<target>` per addon DLL; the lab DLL can join later). It is **never part of a normal build**; run it with `.\scripts\build.ps1 -Preset local-debug -Deploy` or `cmake --build --preset <preset> --target deploy`;
  - `cmake/DeployAddon.cmake` does the copy and renames above. It refuses to write anything unless the folder contains `Gw2-64.exe` and an existing `addons\`. An unset or placeholder `GW2_DIR` gives a clear message. It skips the copy when the installed DLL is already this build;
  - tested only against a fake game folder (path with spaces) in a scratch directory, **not your game folder**: normal builds install nothing; every error case gives its message; first install; up-to-date no-op; replacing the DLL while another process has it loaded; old copies kept while loaded and removed afterwards; `GW2_DIR` given as a cache value with a trailing backslash; `build.ps1 -Deploy`.

  🔖 Commit 2 (you), after review of 0.3–0.6: `Add CMake skeleton and Nexus addon stub`
- [x] ✅ 0.7 🧑 Load the addon in game through Nexus:
  1. create your `CMakeUserPresets.json` from the example, with your real `GW2_DIR`;
  2. with the game closed or running, run `.\scripts\build.ps1 -Preset local-debug -Deploy`;
  3. enable the addon once in Nexus's addon list, then check that the window shows sensible values;
  4. rebuild + deploy while the game runs, and check that the addon reloads (`Nexus.log` shows the unload and load).

  *Done 2026-12-12 (you, in game): it works. The addon loads, the window shows correct values, and deploying the Release build while the game ran hot-reloaded the addon without problems. `CMakeUserPresets.json` was created by Claude from `local/environment.md` (git-ignored).*

**Done when:** the addon loads, the window shows correct MumbleLink values, rebuild + hot reload works without restarting the game, and `git status` shows only intended files.

---

### Phase 1: Static reverse engineering

**Goal:** a written, code-backed hypothesis of the player and target buff paths and data layouts. Done offline,
**no game running**. **Size:** M–L (the biggest unknown, but the strings make it tractable).

Starting points already confirmed in the current build: the executable is **not packed** (`.text` entropy 6.65).
It contains about 2,365 assertion source paths, for example:
- `...\Code\Gw2\Game\Combat\CombatBuff.cpp`
- `...\Game\Ui\Widgets\AgentStatus\AsBuff.cpp`
- `...\AsOtherBuffsTip.cpp`
- `...\Game\AgentSelection\...`
- `...\Game\AgentView\AvBase.cpp`
- `...\Game\Effect\Cli\EfCliMsg.cpp`

It also contains assertion texts such as `!m_buffs.Find(buffId)`, `!buffData->isActive`, `buffArray`,
`skillBuff->GetStackingType()`, `ShouldShowBuff()` and
`Tried to remove a buff that isn't (or wasn't) applied: ID %u`.

- [x] ✅ 1.1 🤖 Archive the build:
  - copy `Gw2-64.exe` to `research\builds\2026-11-24\`;
  - record its SHA-256, file version and PE timestamp in `research\builds\index.md`;
  - from now on, keep one folder per game build.

  *Done 2026-12-12:*
  - the game updated on 2026-12-11, so there are now **two builds**: **210914** (linked 2026-11-24, the copy from 2026-12-07) and **211604** (linked 2026-12-10, installed now). Both are archived and listed in `research\builds\index.md`;
  - folders are named `<build ID>_<link date>`; the old `2026-11-24\` folder was renamed to `210914_2026-11-24\`;
  - `src/reader/tools/archive-build.ps1` does all of it and is safe to re-run: it reads the game folder the same way the deploy step does, skips builds already archived, verifies the copy, and only reads the game folder;
  - **the build ID can be read offline from the exe**: the game has a tiny function, `mov eax, <build ID>; ret`, found by its code shape (one plausible match in both builds, under 0.1 s). For 211604 it agrees with the build Nexus got from ArenaNet; 210914 is read the same way, 690 builds earlier, which fits the 16 days between them;
  - the file version resource is always 1.0.0.1, so it can't identify a build. The PE timestamp is a real link date, and the PDB "age" (126 → 129) is another fingerprint.
- [x] ✅ 1.2 🤖 Ghidra headless: import and auto-analyse the archived copy into `research\ghidra\`. Raise Ghidra's max memory if needed; the first analysis can take an hour or more.

  *Done 2026-12-12, on the current build 211604:*
  - the program is `/211604/Gw2-64.exe` in the Ghidra project `research\ghidra\Gw2.gpr` (one folder per build, for Version Tracking later). Analysis took **574 s**; the project is 580 MB;
  - `src/reader/ghidra/analyze-build.ps1` runs it and is reusable on patch day: newest archived build by default, Ghidra folder from `-GhidraDir` or `GHIDRA_INSTALL_DIR`, a 16 GB heap set through `GHIDRA_HEADLESS_MAXMEM` (no change to the Ghidra install), earlier logs kept under timestamped names, and a stale lock from a killed run removed only when no Ghidra process is running;
  - **the success check reads the log**, because Ghidra exits with 0 even when it aborts. The 2026-12-07 run "succeeded" that way but had in fact run out of memory and saved nothing;
  - **"Create Address Tables" is switched off** by the pre-script `src/reader/ghidra/scripts/BwPreAnalysis.java`. That analyzer ran out of memory with both 2 GB and 16 GB. Switch tables still come from the decompiler's switch analysis, and vtables with RTTI from the RTTI analyzer; a specific table can be analysed on demand if 1.4 needs one;
  - no PDB exists for the game (expected), and only harmless warnings appear (22, mostly the decompiler failing on a few functions).
- [x] ✅ 1.3 🤖 Write Ghidra scripts (Java, in `src/reader/ghidra/`):
  - `ListStringXrefs`: for a list of anchor strings, list every referencing function with its address;
  - `DecompileFunctions`: decompile chosen functions (plus 1–2 levels of callers and callees) into text files under `research\decomp\`;
  - `MakeSignature`: generate a unique byte pattern for an instruction, wildcarding relative operands (`docs/02` §6.6).

  *Done 2026-12-12* (usage table in `src/reader/README.md`):
  - the three scripts are in `src/reader/ghidra/scripts/`. **`run-script.ps1`** runs one on an analysed build, **read-only** and without re-analysis, in about 10 s. `BwGhidra.psm1` holds the plumbing it shares with `analyze-build.ps1`;
  - **`ListStringXrefs`** searches memory directly (ASCII and UTF-16), so it also finds strings Ghidra didn't define. It collects references to every byte of each string, because the first test showed the walked-back start can include a stray byte before the real string. Output is `.xrefs.md` plus `.xrefs.tsv`;
  - **`DecompileFunctions`** writes, per function, the C code plus the **disassembly with instruction bytes** (the evidence 1.5 needs), adds callers/callees up to the chosen depth, and doesn't expand functions with more than 40 callers or callees;
  - **`MakeSignature`** grows a pattern instruction by instruction until it is unique in executable memory, in two variants: **strict** (RIP-relative offsets, call/jump distances and absolute addresses wildcarded) and **loose** (struct and stack offsets wildcarded too, with their positions listed for extraction). Operand byte positions come from Ghidra's Sleigh operand masks, so opcode, ModRM and SIB bytes stay literal;
  - checked by compiling against the Ghidra jars, then smoke-tested on build 211604:
    - "not found" works for a missing string;
    - an assertion path string gave 4 references from one function;
    - the build ID function from 1.1 decompiles to `return 0x33a94;` (211604) with its 40 callers;
    - `MakeSignature` reproduced the 1.1 hand-made pattern exactly, and wildcarded correctly for call rel32, RIP-relative `lea`, short `jnz`, a stack slot behind a SIB byte, and a struct offset followed by an immediate (only the offset byte);
  - suggested output folders for 1.4: `research\anchors\` (inputs), `research\xrefs\<build>\`, `research\decomp\<build>\<topic>\`, `research\sigs\<build>\`.
- [x] ✅ 1.4 🤖 Run them on the anchors above. Read the decompiled code and reconstruct:
  - **buff entry**: effect ID, stack count (or one entry per stack), apply time, duration / end time, source, `isActive`, stacking type, the "shown in UI" flag (`ShouldShowBuff`);
  - **buff container** (`m_buffs`, `buffArray`): type (array / hash map), count field, iteration;
  - **owner**: which object holds the buff bar (combatant / character), and how the **`AsBuff` widget** gets the buff list for **the player** and **the target**. That's the path the game itself uses, so it's the most stable one to copy;
  - **root**: global or thread-local storage of the game thread (`docs/02` §4.6);
  - **target**: the `AgentSelection` code → current target agent → its character / buff bar, and its attitude (hostile, friendly, neutral);
  - **clock**: which time value durations are measured against, and its unit.

  *Done 2026-12-22, on build 211934 (the game patched on 2026-12-17). Static analysis only; Phase 3 confirms it in game.* Offsets and evidence are in `research\decomp\211934\findings.md` (git-ignored), the input for 1.5. In short:
  - **owner and container**: every character holds a pointer to a buff manager, which is a hash map with **one buff object per stack**. The effect bar rebuilds itself by walking exactly this map, for you and for the target;
  - **buff entry**: effect ID, skill definition, instance ID, source, duration, start time and active flag are all plain fields;
  - **root**: a **single fixed object in the exe** (the target-selection context) leads to both your character and the locked target, so thread-local storage is only a backup route;
  - **clock**: `timeGetTime()`, in ms. Boons whose stacks queue up show the first stack's time left plus the queued durations; all others show the longest stack;
  - **attitude** is cached per agent ID, so it can be read without calling game code;
  - **the raw map also contains effects the game never shows.** The reader must apply the game's own visibility rule (icon, hidden flag, category), to stay within "visible data only";
  - **checked on all three archived builds**: the core offsets are identical, but the attitude cache moved between 210914 and 211604. The pattern still found it, which is why offsets are extracted and not hard-coded;
  - `DecompileFunctions` now creates functions Ghidra missed because they're only reachable through method tables (read-only, the project isn't changed).
- [x] ✅ 1.5 🤖 Write `src/reader/notes/buffs.md`. For every hop it gives the pointer path, struct field offsets, **the instruction bytes that prove each offset**, and candidate signatures (at least 2 per target, from different functions).

  *Done 2026-12-22, on build 211934:* [`src/reader/notes/buffs.md`](../src/reader/notes/buffs.md) has the path, 35 evidence rows (instruction and bytes), the rules the reader must copy (time, visibility) and **36 signatures**.
  - **The document itself was tested, not just written:** a script parsed it, compared every evidence byte with the exe, and ran every signature on all three archived builds. Each signature matches exactly once in each build, and signatures that read the same value agree. A deliberately damaged copy was rejected. Step 2.2 (`bw_sigtest`) should take over this check;
  - every value the reader needs has two independent signatures, except the **hidden-effect bit**, which the exe tests in only one place. If that signature fails, the reader must report "unavailable" and show nothing;
  - the root address and the attitude cache moved between builds, and the signatures followed both.
- [ ] 1.6 🤝 Review the hypothesis together and decide what Phase 3 must confirm.

**Done when:** `buffs.md` describes root → player buffs and root → target buffs completely, with evidence and candidate signatures.

---

### Phase 2: Reader core, sigtest and Lab

**Goal:** the shared tooling the reader is built on, plus a safe in-game research tool. **Size:** M.
2.1–2.2 can start during Phase 1.

- [ ] 2.1 🤖 `reader_core` static library (`src/reader/core/`):
  - `SafeRead<T>` and `SafeReadBytes` with SEH (`__try/__except`), plus checks that a region is committed and readable (cached `VirtualQuery`);
  - PE helpers (module, sections);
  - `SigScanner`: parse and scan patterns, count matches, **require a unique match**;
  - `Zydis` helpers: extract `disp` / `imm` operands, resolve RIP-relative references;
  - **recipe** model and JSON loader (the `offsets.json` format from `docs/02` §8.1);
  - a game-thread / TEB / TLS helper;
  - logging.
- [ ] 2.2 🤖 `bw_sigtest.exe` (`src/sigtest/`): runs all recipes against one or more `Gw2-64.exe` **files on disk** and prints a table of match count, uniqueness and resolved RVAs / offsets per target. It returns a non-zero exit code on failure, and `--all research\builds\*` runs a regression across archived builds.
- [ ] 2.3 🤖 `gw2bw_lab.dll` (`src/lab/`), a private research Nexus addon:
  - a pointer-path evaluator (`Gw2-64.exe+RVA → +58 → +10`, or `recipe:Name`);
  - a hex / struct view that guesses types (int, float, pointer, string);
  - **snapshot and diff** of a memory block;
  - a "who points here?" heap scan;
  - a signature box;
  - a **recipe panel** (evaluates every recipe live);
  - a known-values panel (MumbleLink, and RTAPI if present);
  - **Export to file / clipboard**, so session results can be handed to Claude.

  Every read is SEH-guarded.
- [ ] 2.4 🧑 Optional, recommended for learning: the practice-target exercise from `docs/02` §9, to see the find → signature → auto-update cycle on a toy program first.

**Done when:** sigtest reports **unique** matches for the Phase 1 candidate signatures on the archived executable, and the Lab loads in game and evaluates expressions without any crash, even for invalid addresses.

---

### Phase 3: In-game confirmation

**Goal:** confirm the Phase 1 hypothesis against the live game, **read-only**, in short sessions. **Size:** S–M (a few sessions).

Recommended place: the **Special Forces Training Area** (PvE). Its console can give boons to you and to the
golems (check this in game), which makes tests controllable.

- [ ] 3.1 🧑 **Player buffs:**
  - with the Lab, evaluate the player-buff recipe and compare it with the native effect bar;
  - check Might stacks (count), a boon with a tooltip duration you know (strip boon-duration gear first), a duration-stacking boon (Fury / Swiftness), a condition, and a non-boon effect;
  - Export the results.
- [ ] 3.2 🧑 **Target:** target a golem with chosen boons, then a friendly NPC, then nothing. Compare the target buff list and attitude with the native target frame. Export.
- [ ] 3.3 🧑 **Edge cases:** map change, character select and back, death / downed, mounting, switching target quickly, target dying.
- [ ] 3.4 🤖 Adjust the hypothesis and recipes from the exports. Repeat 3.1–3.3 only for whatever was wrong.

**Done when:** the Lab's recipe panel shows player and target buffs **matching the native UI** in every scenario above, and `buffs.md` is marked "confirmed on build `<build ID>`" (the build ID from `research\builds\index.md`).

---

### Phase 4: Reader DLL

**Goal:** the production reader behind the stable C interface. **Size:** M.

- [ ] 4.1 🤖 `src/shared/bw_reader.h`, the versioned C ABI from [§4.2](#42-the-reader-contract-srcsharedbw_readerh).
- [ ] 4.2 🤖 `gw2bw_reader.dll`:
  - `BW_Init` resolves all recipes (embedded defaults, plus an optional override file `addons\gw2buffwatch\recipes.json`) and validates them;
  - `BW_ReadSnapshot` fills the player and target lists;
  - `BW_GetDiagnostics` reports which recipe failed and on which build;
  - `BW_Shutdown`.
- [ ] 4.3 🤖 **Normalisation inside the reader**, so the addon never sees game internals:
  - **group by effect ID**: intensity stacking (Might) gives a stack count and the longest remaining time; duration stacking gives the active stack's remaining time plus queued stacks;
  - **time**: `durationMs` and `remainingMs`, valid at `timestampQpc` (the snapshot time). The addon extrapolates between reads;
  - only effects the game **shows** (the `ShouldShowBuff` logic, or an equivalent flag);
  - category (boon / condition / effect) when known.
- [ ] 4.4 🤖 **Robustness:**
  - SEH around every walk; sanity limits (counts, IDs, stacks ≤ 25 or 1500, plausible times);
  - **read twice and compare** for the container header, so a torn read is dropped rather than shown;
  - a status per part (player vs target), so one failure doesn't hide the other;
  - nothing ever crosses the C ABI as an exception.
- [ ] 4.5 🤖 **Build-change detection:** store the build ID the recipes were verified on. On a new build, re-resolve. If that works, carry on and log "recipes resolved on new build X". If not, set `BW_RECIPE_FAILED` with details.
- [ ] 4.6 🤖 **Tests:**
  - doctest unit tests for the pure logic (stack grouping, time conversion, recipe parsing, validation);
  - `bw_sigtest --all` as a regression test;
  - a deliberately broken recipe must give a clean status, not a crash.

**Done when:** the Lab's "reader mode" (calling the DLL) shows the same data as Phase 3, every test passes, and the fault-injection checks degrade cleanly.

---

### Phase 5: Overlay MVP

**Goal:** the visible addon, working entirely with **fake data**, so it doesn't depend on Phases 1–4. **Size:** M.

- [ ] 5.1 🤖 `IBuffSource` with two implementations:
  - `FakeSource`: scripted scenarios such as Might building up and decaying, Stability expiring, target switching between a hostile with Aegis + Stability, a friendly, and none;
  - `ReaderDllSource`: loads `gw2buffwatch\gw2bw_reader.dll` via a **shadow copy** (copied to a temp name first, so you can rebuild it while the game runs), checks the API version, and has a "Reload reader" button.
- [ ] 5.2 🤖 `GameState` from MumbleLink (map type, competitive flag, profession / spec, in combat, UI flags such as map open), with RTAPI used **when present**. Hide the overlay on character select, loading screens and when the map is open.
- [ ] 5.3 🤖 Config:
  - the JSON rule model from `docs/01` §5.2 (who, ids, show present / missing, mode, display: anchor, offset, size, icon, tint, timer edge, stacks, pulse, optional stack-count styles);
  - `"schema": 1` with a migration hook;
  - defaults when a value is missing, validation with clear log messages, **atomic save** (write a temp file, then rename), and a reload button.
- [ ] 5.4 🤖 Renderer (ImGui draw lists): icon texture, tint, size and anchor, the **draining-border timer** (`docs/01` §5.4), a stack number, a pulse when time is low, and `missing` mode. It must not allocate memory every frame.
- [ ] 5.5 🤖 Icons:
  - an embedded table mapping effect ID → name → icon URL for all boons and conditions (names seeded from GW2Clarity's MIT `BuffsList.inc`);
  - textures loaded through Nexus (URL or file) and cached;
  - a per-rule URL or file override.
- [ ] 5.6 🤖 Global switches: overlay on/off keybind, "allow in competitive modes" (default as the user decides), per-rule map filters, in-combat only.
- [ ] 5.7 🤖 A default config containing your examples: own Stability shown big and green at top centre; target (hostile) Stability, Aegis and Resistance shown in red.

**Done when:** with `FakeSource` the overlay shows the configured icons with timer edge, stacks and pulse; config edits reload live; the frame cost is negligible (target < 0.2 ms); there are no ImGui assertions.

---

### Phase 6: Integration and in-game configuration

**Goal:** real data, with configuration done in game. **Size:** M.

- [ ] 6.1 🤖 Switch the default source to `ReaderDllSource`. Show a small **status indicator**: reader OK / reader missing / "recipes need update for build X" (click it for diagnostics).
- [ ] 6.2 🤖 **Buff explorer** window: live player and target buffs with ID, name, stacks and remaining time, plus a **"Create rule from this buff"** button. This means you never have to look up IDs by hand.
- [ ] 6.3 🤖 **Options window:**
  - a rule list (add, duplicate, delete, reorder);
  - a rule editor (ID input that accepts chat links, colour pickers, size, anchor, timer edge style, live preview);
  - import / export of a rule set as JSON.
- [ ] 6.4 🤖 **Layout edit mode:** drag the overlays on screen to set their offsets, with a grid and snapping. Optionally, layout profiles per game mode (PvE / WvW / PvP / instances).
- [ ] 6.5 🤖 A Nexus quick-access icon and keybinds (toggle overlay, toggle edit mode, open options).
- [ ] 6.6 🧑 Use it for real in PvE and WvW for about a week, and note what's annoying.

**Done when:** everything can be configured in game without touching JSON, and a week of daily use passes without a crash or wrong data.

---

### Phase 7: Hardening and patch-day workflow

**Goal:** game patches become a short routine instead of a crisis. **Size:** S–M, then ongoing.

- [ ] 7.1 🤖 `src/reader/notes/patch-day.md` runbook:
  1. Nexus or the addon notices a new build ID.
  2. Archive the new build: `src/reader/tools/archive-build.ps1` (copies `Gw2-64.exe` to `research\builds\<build ID>_<link date>\` and updates the index).
  3. Run `bw_sigtest` on it.
  4. If everything is green: done; the runtime resolve already works.
  5. If a target fails: Ghidra headless on the new build (`src/reader/ghidra/analyze-build.ps1`), Version Tracking from the previous annotated build (or re-run the anchor scripts), regenerate the signature, then `bw_sigtest --all`.
  6. Update the embedded recipes, or ship only an updated `recipes.json` override.
  7. Quick check in the Lab.
- [ ] 7.2 🤖 At least two **fallback signatures** for every target. **Runtime calibration** for the buff-entry fields (`docs/02` §6.8), as a last fallback when a struct layout changes.
- [ ] 7.3 🤖 Diagnostics:
  - logs (Nexus log and our own file) that include the build ID, recipe results and timings;
  - a "Copy diagnostics" button.
- [ ] 7.4 🤖 Performance check: read at most once per frame (or 30–60 Hz), cache resolved addresses, no allocations on the hot path.
- [ ] 7.5 🤖 Packaging: a zip containing `gw2buffwatch.dll` plus a `gw2buffwatch\` folder (reader, default config, readme), with version info in the DLL resources.
- [ ] 7.6 🤝 **Rehearse** a patch day: break a recipe on purpose, or test against an older archived build, and follow the runbook end to end.

**Done when:** the rehearsal succeeds by following only the runbook, and the addon degrades cleanly (status message, no wrong data, no crash).

---

### Phase 8: Splitting into public and private repos

**Goal:** publish the overlay without the reverse-engineering details. Only **when it works**. **Size:** S.

- [ ] 8.1 🤝 Create the **private** repo from `src/reader`, `src/lab`, `src/sigtest`, `src/shared` and `research/` notes. Moving the existing history here is fine, because it stays private.
- [ ] 8.2 🤝 Create the **public** repo with **fresh history** (a clean export of `src/addon`, `src/shared`, the public docs and the build files). **Never push the private history publicly**: it contains signatures and reverse-engineering notes.
- [ ] 8.3 🤝 Scrub check before publishing: grep for signatures, offsets, `recipes`, assertion strings and anchor names. **This plan (`docs/03`) and parts of `docs/01`/`docs/02` mention reverse-engineering anchors**, so move them to the private repo or scrub them.
- [ ] 8.4 🤖 The public build works without the reader (it shows "reader not installed" and offers `FakeSource` for a demo). The release zip contains the reader binary only.

---

### Phase 9: Vision proof of concept (optional)

**Goal:** a reader that needs no reverse engineering, for fun. It plugs in as another `IBuffSource`. **Size:** L.

- [ ] 9.1 Copy the back buffer in-process from the swap chain Nexus provides (before our overlay draws).
- [ ] 9.2 Work out where the effect bar and target frame are from resolution + UI size (MumbleLink `uisz`).
- [ ] 9.3 Template-match boon icons, read stack digits, and estimate the remaining duration from the border pixels.
- [ ] 9.4 Compare against the memory reader live, to measure accuracy.

---

## 4. Architecture

### 4.1 Repository layout (one private repo now, easy to split later)

```
Gw2BuffWatch/
├─ docs/                     01 analysis, 02 RE guide, 03 this plan
├─ src/
│  ├─ shared/                bw_reader.h, the ONLY file both sides include           → both repos
│  ├─ addon/                 gw2buffwatch.dll (Nexus addon: overlay, rules, UI)      → public later
│  │   ├─ nexus/ source/ state/ rules/ render/ ui/ config/ data/ (embedded buff names + icon URLs)
│  ├─ reader/                gw2bw_reader.dll                                        → private
│  │   ├─ core/              reader_core static lib (SafeRead, SigScanner, Zydis, PE, recipes, TLS)
│  │   ├─ game/              GW2-specific walkers (player, target, normalisation)
│  │   ├─ recipes/           recipes.json (embedded at build time)
│  │   ├─ ghidra/            headless analysis scripts (Java)
│  │   └─ notes/             buffs.md, patch-day.md (reverse-engineering notes, versioned)
│  ├─ lab/                   gw2bw_lab.dll (research Nexus addon, uses reader_core)  → private
│  └─ sigtest/               bw_sigtest.exe (offline recipe tester, uses reader_core) → private
├─ third_party/              vendored Nexus.h (others via FetchContent)
├─ research/                 (git-ignored) builds\<date>\Gw2-64.exe, ghidra\, decomp\, sessions\
├─ temp/inspirations/        (git-ignored) read-only reference projects
├─ local/                    (git-ignored) machine-specific notes: environment.md (real paths for the placeholders)
├─ CMakeLists.txt, CMakePresets.json, .gitignore, .gitattributes, README.md
└─ CMakeUserPresets.json     (git-ignored) local build values, e.g. GW2_DIR for the deploy step
```

**Boundary rule:** `addon` can include only `src/shared`. It never links `reader`. CMake enforces this, because
the addon target has no dependency on any reader target.

**Deploy layout in the game folder:**

```
<GW2_DIR>\addons\
├─ gw2buffwatch.dll              (Nexus loads this)
├─ gw2bw_lab.dll                 (development only)
└─ gw2buffwatch\                 (Nexus addon directory: not scanned as addons)
    ├─ gw2bw_reader.dll
    ├─ config.json
    └─ recipes.json              (optional override)
```

### 4.2 The reader contract (`src/shared/bw_reader.h`)

A sketch. The final version is written in Phase 4.

```c
#define BW_READER_API_VERSION 1
#define BW_MAX_BUFFS 128

typedef enum BW_Status {
    BW_OK = 0, BW_NOT_IN_GAMEPLAY, BW_NO_CHARACTER, BW_NO_TARGET,
    BW_RECIPE_FAILED, BW_READ_FAULT, BW_DISABLED
} BW_Status;

typedef struct BW_Buff {
    uint32_t id;           // effect id (e.g. 1122 Stability)
    uint32_t stacks;       // intensity stacks, or 1
    uint32_t durationMs;   // full duration of the active stack
    uint32_t remainingMs;  // at BW_Snapshot.timestampQpc; 0xFFFFFFFF = no visible duration
    uint32_t category;     // 0 unknown, 1 boon, 2 condition, 3 effect
} BW_Buff;

typedef struct BW_BuffList { uint32_t status; uint32_t count; BW_Buff buffs[BW_MAX_BUFFS]; } BW_BuffList;

typedef struct BW_Snapshot {
    uint32_t apiVersion;
    uint32_t gameBuild;
    uint64_t timestampQpc;     // QueryPerformanceCounter value when read
    BW_BuffList player;
    uint32_t targetAttitude;   // 0 none, 1 friendly, 2 hostile, 3 neutral, 4 indifferent
    BW_BuffList target;
} BW_Snapshot;

BW_API uint32_t  BW_GetApiVersion(void);
BW_API BW_Status BW_Init(const BW_InitParams* params);   // module base, addon dir, log callback
BW_API BW_Status BW_ReadSnapshot(BW_Snapshot* out);
BW_API size_t    BW_GetDiagnostics(char* buffer, size_t capacity);
BW_API void      BW_Shutdown(void);
```

Why this shape:
- **POD and fixed size:** no allocations or C++ types across the DLL boundary, so either side can be rebuilt independently.
- **Time as remaining-at-timestamp:** the addon never needs the game's clock, and timers stay smooth even if reads are less frequent.
- **Status per list:** the player overlay keeps working even if the target path breaks.

### 4.3 Runtime flow (every frame, on the Nexus render callback)

```
GameState.update()            (MumbleLink / RTAPI: map, combat, UI flags)
if hidden-state → skip
source.read() → BW_Snapshot   (reader: SEH-guarded walk, validated, ≤ 1×/frame)
rules.evaluate(snapshot, gameState, now) → visible items (icon, progress, stacks, pulse)
renderer.draw(items)          (ImGui draw lists, no per-frame allocations)
```

---

## 5. Design principles: why this is the easiest reliable way

1. **Read-only, no hooks, no calls into game functions (in v1).** Hooks and game-function calls are what break worst
   and crash hardest after patches. Reading memory at render time is the smallest possible footprint: when a read is
   wrong, the overlay simply hides.
2. **Read as little as possible.** Player buffs, target buffs, target attitude, and the clock. Every extra thing read
   is extra maintenance after every patch.
3. **Static-first reverse engineering, done by scripts.** The executable is unpacked and full of assertion strings,
   so the code itself tells us the structures. Ghidra headless scripts make the analysis **repeatable** on patch day,
   instead of starting again in Cheat Engine.
4. **Recipes, not addresses.** Signatures plus extracted displacements, at least 2 per target, uniqueness checks,
   embedded defaults with an override file, build archive, and `bw_sigtest` regression (`docs/02`). Most patches
   then need no update at all.
5. **A narrow, versioned C contract** between the reader and the overlay. The overlay can be built and tested
   without the game (`FakeSource`). The reader can be fixed and swapped without touching the overlay. Splitting
   into public and private repos later costs almost nothing.
6. **Fail safe at every layer.** SEH, validation, read-twice consistency, a status per list, a visible status
   indicator. **Hidden is better than wrong, and wrong is better than crashed.**
7. **A fast development loop.** Nexus hot reload, a shadow-copied reader DLL, the Lab for live inspection, and
   exports so results can be handed between you and Claude.
8. **Pinned dependencies.** ImGui exactly matches Nexus's version; everything else is fetched at fixed versions.
   No surprise upgrades.
9. **Simple configuration first.** A flat rule list (JSON plus options window) and a buff explorer with "create
   rule from this buff". A Reffect-style element tree only if you ever need it.
10. **Only information that's visible.** Own buffs and the current target's buffs, only what the game UI shows;
    no hidden effects, no automation, never writing to memory.

**Alternatives considered and rejected** (details in `docs/01`):

| Alternative | Why not |
|---|---|
| Patch or reuse Reffect / Pie UI / getbuffs | Closed binaries (Pie UI forbids reverse engineering), outdated, or blocking PvP / WvW |
| ArcDPS combat events | About 2–3 s late, disabled in PvP |
| RTAPI as the buff source | No buffs and no target data (useful only for game state) |
| Cheat Engine-first discovery | Slow and not repeatable. Used here only to confirm, if at all. |
| Rust fork of Reffect | Still needs your own reader, plus a large foreign codebase with an undocumented internal contract |

---

## 6. Decisions and known facts

| Topic | Decision / fact |
|---|---|
| Language / build | C++20, MSVC 14.52 (VS 2026), CMake + Ninja, `FetchContent` with pinned versions |
| Host | Nexus (Raidcore). Our ImGui pinned to Nexus's version. |
| Repo | **One private repo** (`Gw2BuffWatch`) until it works, then split (Phase 8). Modules are separated by folder under `src/`. |
| Reader | Separate DLL `gw2bw_reader.dll`, loaded by the overlay through `bw_reader.h` |
| Reverse engineering | Static-first (Ghidra headless, done by Claude); in-game confirmation read-only (Lab, done by you) |
| Competitive modes | You consider use there fine (visible data only). A global switch exists anyway. |
| Scope v1 | Own buffs + current target's buffs, configurable icons with timer edge / stacks / pulse |
| Game | `<GW2_DIR>\Gw2-64.exe`: build 210914 (PE timestamp 2026-11-24) when this was written; 211604 (2026-12-10) from 2026-12-11; 211934 (2026-12-17) now; see `research\builds\index.md`. Unpacked. About 2,365 assertion source paths. Game classes mostly without RTTI. |
| Anchors for Phase 1 | `CombatBuff.cpp`, `AsBuff.cpp`, `AsOtherBuffsTip.cpp`, `AgentSelection\*`, `AvBase.cpp`, `EfCliMsg.cpp`. Assertion texts: `m_buffs.Find(buffId)`, `buffData->isActive`, `buffArray`, `GetStackingType()`, `ShouldShowBuff()` |
| Core boon IDs | Aegis 743, Alacrity 30328, Fury 725, Might 740, Protection 717, Quickness 1187, Regeneration 718, Resistance 26980, Resolution 873, Stability 1122, Swiftness 719, Vigor 726 |
| Reference projects | `temp/inspirations/` (Reffect, GW2Clarity, Pie UI): **read-only, never modify** |

---

## 7. Risks and mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| Phase 1 takes longer than hoped (e.g. complex containers, heavy inlining) | Delay | Several anchors (`CombatBuff.cpp`, the `AsBuff` UI widget, assertion texts); fallback to Lab snapshot / diff and targeted scans; the overlay keeps progressing on `FakeSource` |
| A game patch breaks recipes | Overlay unavailable | Fallback signatures, displacement extraction, calibration, `bw_sigtest`, patch-day runbook, override `recipes.json` without a rebuild |
| A struct layout changes | Wrong fields | Validation plus calibration; status "needs update" instead of wrong data |
| Torn or racy reads | Flicker or wrong values | Read twice and compare, sanity limits, hide on inconsistency |
| Crash in game | Bad experience, lost trust | SEH everywhere, no hooks or game-thread calls in v1, fault-injection tests |
| ImGui / Nexus API mismatch | Addon won't load or crashes | Pin to Nexus's ImGui; check `NEXUS_API_VERSION`; vendored header |
| Showing effects the game hides | Policy issue | Apply the game's own "shown in UI" logic (`ShouldShowBuff`) in the reader |
| Account risk from research | — | Static analysis offline; live work read-only, through our own in-process Lab rather than an attached debugger; never write memory |
| Accidentally publishing reverse-engineering details | Breaks the community norm | Private repo until Phase 8; fresh-history public repo; scrub checklist (8.3) |

---

## 8. Out of scope

Kept out on purpose, to keep the project simple and easy to maintain. Can be revisited later.

- Writing to game memory, hooks, calling game functions, sending input, automation of any kind.
- Group / squad members' buffs, nearby non-targeted agents, hidden effects.
- Reading the game's archive (`Gw2.dat`) for icons and names. Use URLs and the embedded table instead.
- A Reffect-style general element editor (text elements, bars, nested groups). v1 is icon rules.
- Cooldowns, resources, health. Possible later, but each one adds maintenance.

---

## 9. How to resume in a new chat

1. Read this file first, especially the [status log](#10-status-log) and the first unchecked box in [§3](#3-step-by-step-plan).
2. For background: `docs/01` (inspirations, decisions, policy), `docs/02` (signature and recipe techniques).
3. For reverse-engineering state: `src/reader/notes/buffs.md` (from Phase 1) and `research/builds/index.md`.
4. Never modify `temp/inspirations/`. Real machine paths are in `local/environment.md` (ignored). Tracked files use placeholders only.
5. When a step is finished, tick its box and add a line to the status log (date, what was done, what's next).
6. **Don't commit.** Stop after each step, summarise for review, and propose `git add` / `git commit` commands with a short message ([working agreement](#working-agreement-and-no-leak-rules)).

---

## 10. Status log

| Date | Phase / step | Notes |
|---|---|---|
| 2026-12-06 | — | Analysis of the inspirations (`docs/01`), recommendations accepted in principle |
| 2026-12-07 | — | RE learning guide (`docs/02`); Pie UI analysed; VS C++ workload installed; static recon of `Gw2-64.exe` (unpacked, assertion strings found); this plan written. |
| 2026-12-07 | 0.1 ✅ | Prerequisites verified: Nexus 2026.11.8.830 (has run in game), Temurin JDK 25.0.5.1, Ghidra 12.2 (requires Java 25, so the plan was corrected from JDK 21; headless launcher tested). **Next: 0.2–0.7 (git, layout, CMake, Nexus skeleton); Phase 1.1–1.2 can start in parallel.** |
| 2026-12-07 | 0.2 ✅ | Git skeleton: deny-by-default `.gitignore`, `.gitattributes`, `README.md`, ignored `local/environment.md`; absolute paths in the docs replaced by placeholders; working agreement recorded (Claude proposes commits, you review and commit). Phase 0 steps renumbered (0.3 = layout + CMake, 0.4 = Nexus facts, 0.5 = addon stub, 0.6 = deploy, 0.7 = in-game test). Nexus facts gathered: API v6, ImGui 1.80 with a default `imconfig.h`, MIT `Mumble.h`. `research/` already holds an archived exe copy and a Ghidra project from earlier today (ignored by git). **Next: your commit 1, then 0.3.** |
| 2026-12-07 | 0.3 ✅ | Commit 1 pushed by you. Layout + CMake skeleton: `CMakeLists.txt` (module options; unimplemented modules fail clearly), `CMakePresets.json`, `cmake/Dependencies.cmake` (ImGui 1.80, json 3.12.0, Zydis 4.1.1 + zycore, doctest 2.5.3, all SHA-256 pinned), `cmake/BwTargetDefaults.cmake`, an example user presets file, vendored `Nexus.h` / `Mumble.h` + licences, module READMEs, a placeholder `src/addon/main.cpp` (compile-time version checks), `scripts/build.ps1`. Both presets build without warnings. **Next: 0.4–0.6, then commit 2.** |
| 2026-12-08 | 0.4 ✅ | Nexus loading and hot reload checked in the source of the released loader (v2026.11.8.830 = your install, unchanged in v2026.12.7.1220): file change → MD5 compare → `Unload` / `FreeLibrary` / `LoadLibrary` / `Load`; `Unload` required for hot reload; first load is manual, later loads are remembered. `.dll.update` drop-in works today but is gone from the unreleased loader on `main`, so 0.6 now uses rename-away + replace, which both loaders handle. "A loaded DLL can be renamed, not overwritten or deleted" tested locally. 0.5–0.7 updated with these rules. **Next: 0.5.** |
| 2026-12-10 | 0.5 ✅ | Minimal addon: `GetAddonDef`, `Load` / `Unload`, ImGui wired to Nexus, MumbleLink / identity / Nexus debug window, options checkbox, Escape to close. Clean Debug + Release builds; fake-host smoke test passes (load, render, Escape, unload, unmap, reload). Our `Mumble.h` confirmed byte-identical to the one Nexus's releases build with (that repo was renamed `RCGG-lib-mumble-api`). **Next: 0.6 (deploy), then commit 2, then 0.7 in game.** |
| 2026-12-10 | 0.6 ✅ | `deploy` target (`cmake/Deploy.cmake`, `cmake/DeployAddon.cmake`) and `build.ps1 -Deploy`. Copies to `.tmp`, renames the loaded DLL into `addons\Nexus\Temp\`, renames the new one into place; sanity checks (`Gw2-64.exe`, `addons\`) before writing anything. Tested only against a fake game folder; your game folder was not touched (no `CMakeUserPresets.json` created, no `GW2_DIR` set). **Next: your commit 2, then 0.7 in game.** |
| 2026-12-12 | 0.7 ✅ | Commit 2 done by you (as two commits: code, then docs). In-game test passed: the addon loads through Nexus, the MumbleLink window shows correct values, and a Release deploy while the game was running hot-reloaded it. **Phase 0 complete. Next: 1.1.** |
| 2026-12-12 | 1.1 ✅ | The game patched on 2026-12-11, so two builds are archived: 210914 (2026-11-24) and 211604 (2026-12-10, current), with `research\builds\index.md`. New `src/reader/tools/archive-build.ps1` (re-runnable, read-only on the game folder) reads the build ID offline from a tiny function in the exe; for 211604 it matches Nexus. The Ghidra project from 2026-12-07 analysed the old build 210914. **Next: 1.2, on the current build 211604.** |
| 2026-12-12 | 1.2 ✅ | Build 211604 imported and analysed into `research\ghidra\Gw2.gpr` (`/211604/Gw2-64.exe`, 574 s). The 2026-12-07 run had in fact run out of memory (2 GB heap) and saved nothing; Ghidra's exit code hid that. 16 GB alone wasn't enough either: the "Create Address Tables" analyzer is switched off by the pre-script `BwPreAnalysis.java`. New `src/reader/ghidra/analyze-build.ps1` judges success from the log, rotates logs, and cleans stale locks. **Next: 1.3 (Ghidra scripts), then your commit.** |
| 2026-12-12 | 1.3 ✅ | Ghidra scripts `ListStringXrefs`, `DecompileFunctions`, `MakeSignature` (Java) plus `run-script.ps1` (read-only, about 10 s a run) and the shared `BwGhidra.psm1`; `analyze-build.ps1` now uses it. Compiled against the Ghidra jars and smoke-tested on build 211604 (string refs, decompile + callers, signatures matching the 1.1 hand-made pattern and the wildcard rules of `docs/02` §3.2). Fixed along the way: an off-by-one string start, and an empty-log crash in the runners. **Next: your commit (1.1–1.3), then 1.4.** |
| 2026-12-22 | 1.4 ✅ | Commits for 1.1–1.3 done by you. New game build 211934 archived and analysed (8 min). Traced from the decompiled code: one fixed root object → your character and the locked target → buff manager → one object per stack, plus the clock, stacking rules, attitude cache and the game's visibility rule. Core offsets identical in all three archived builds; the attitude cache moved once. Details and open questions: `research\decomp\211934\findings.md`. **Next: 1.5 (`buffs.md` with evidence and signatures).** |
| 2026-12-22 | 1.5 ✅ | `src/reader/notes/buffs.md`: path, evidence bytes, time and visibility rules, 36 signatures, all unique in the three archived builds and checked by parsing the document. One single-source value (the hidden-effect bit) must fail closed. **Next: your commit (1.4 + 1.5), then 1.6 (review together).** |

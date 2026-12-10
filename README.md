# GW2BuffWatch

A Guild Wars 2 addon for the [Nexus](https://raidcore.gg/Nexus) addon host that draws configurable,
easy-to-read overlay icons for chosen boons and effects on your character and your current target.

> **Status:** early development, private repository. Not usable yet.

## Documentation

- [Implementation plan](docs/03-implementation-plan.md): phases, current status, how to resume work
- [Analysis and recommendations](docs/01-analysis-and-recommendations.md): reference projects, design decisions
- [Memory offsets that survive updates](docs/02-memory-offsets-that-survive-updates.md): techniques guide

## Repository layout

```text
docs/          design and planning documents
src/           source code (one folder per module, see the plan, §4)
third_party/   vendored third-party headers (with their licences)
```

Machine-specific notes and settings belong in `local/` or `CMakeUserPresets.json`. Research material belongs in
`research/`. All of these are git-ignored and must never be committed.

## Building

Requirements: Windows x64, Visual Studio 2026 with the "Desktop development with C++" workload (provides MSVC,
CMake and Ninja). Third-party libraries are downloaded at configure time, pinned by SHA-256
([`cmake/Dependencies.cmake`](cmake/Dependencies.cmake)).

From any PowerShell:

```powershell
.\scripts\build.ps1                          # x64-debug
.\scripts\build.ps1 -Preset x64-release      # optimised, with PDB
.\scripts\build.ps1 -Preset x64-debug -Clean # fresh build folder
```

Output: `build\<preset>\bin\gw2buffwatch.dll`. Visual Studio ("Open Folder") and VS Code (CMake Tools) pick up
`CMakePresets.json` directly.

Local settings (e.g. the game folder for deploying): copy
[`cmake/CMakeUserPresets.example.json`](cmake/CMakeUserPresets.example.json) to `CMakeUserPresets.json` in the repo
root and fill in your values. That file is git-ignored.

## Deploying to the game

A normal build never touches the game folder. To install the addon, run the `deploy` target explicitly:

```powershell
.\scripts\build.ps1 -Preset local-debug -Deploy   # needs GW2_DIR in your CMakeUserPresets.json
```

Instead of a `local-*` preset you can set the `GW2_DIR` environment variable. The deploy step checks that the folder
contains `Gw2-64.exe` and `addons\`, then replaces `addons\gw2buffwatch.dll` in a way that works while the game is
running: Nexus reloads the addon within a second. The first time, enable the addon in Nexus's addon list.

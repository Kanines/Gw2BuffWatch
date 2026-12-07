# GW2BuffWatch

A Guild Wars 2 addon for the [Nexus](https://raidcore.gg/Nexus) addon host that draws configurable,
easy-to-read overlay icons for chosen boons and effects on your character and your current target.

> **Status:** early development, private repository. Not usable yet.

## Documentation

- [Implementation plan](docs/03-implementation-plan.md): phases, current status, how to resume work
- [Analysis and recommendations](docs/01-analysis-and-recommendations.md): reference projects, design decisions
- [Memory offsets that survive updates](docs/02-memory-offsets-that-survive-updates.md): techniques guide

## Repository layout

```
docs/          design and planning documents
src/           source code (one folder per module, see the plan, §4)
third_party/   vendored third-party headers (with their licences)
```

Machine-specific notes and settings belong in `local/` or `CMakeUserPresets.json`. Research material belongs in
`research/`. All of these are git-ignored and must never be committed.

## Building

Not available yet; it arrives with Phase 0 of the plan (CMake + MSVC, Visual Studio 2026).

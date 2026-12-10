# Third-party code

Vendored files are copied **unmodified** from upstream. To update one, copy the new upstream file, update the
commit below, and review the diff.

| Folder | File | Upstream | Commit | Licence |
| --- | --- | --- | --- | --- |
| `nexus/` | `Nexus.h` (Nexus addon API, `NEXUS_API_VERSION 6`) | [RaidcoreGG/RCGG-lib-nexus-api](https://github.com/RaidcoreGG/RCGG-lib-nexus-api) | `9b2c53df86c00db6495642bfcff2d0611bd957ef` (2025-08-07) | MIT, `nexus/LICENSE` |
| `mumble/` | `Mumble.h` (GW2 MumbleLink layout) | [RaidcoreGG/RCGG-lib-mumble-api](https://github.com/RaidcoreGG/RCGG-lib-mumble-api) (formerly `gw2-mumble-cpp`) | `621a7949a44c00173ed9f95f8ade423432037c9d` (2026-07-30), the commit Nexus itself builds with | MIT, `mumble/LICENSE` |

Libraries fetched at configure time are pinned by URL + SHA-256 in [`cmake/Dependencies.cmake`](../cmake/Dependencies.cmake):

| Library | Version | Used by | Licence |
| --- | --- | --- | --- |
| Dear ImGui | **v1.80** (must match Nexus's bundled ImGui; default `imconfig.h`) | addon, lab | MIT |
| nlohmann/json | v3.12.0 | addon, reader | MIT |
| Zydis + Zycore | v4.1.1 + zycore `0b2432ce` | reader, lab, sigtest | MIT |
| doctest | v2.5.3 | unit tests | MIT |

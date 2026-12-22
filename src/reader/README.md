# src/reader

The reader module (`gw2bw_reader.dll`), which implements `src/shared/bw_reader.h`.
**Private:** it moves to the private repository when the project is split (plan Phase 8).
Not built yet (`BW_BUILD_READER`, Phase 4).

## Notes

- [`notes/buffs.md`](notes/buffs.md): how the game stores buffs, with evidence and signatures (plan step 1.5).

## Tools

Everything they write goes to `research\` (git-ignored).

- [`tools/archive-build.ps1`](tools/archive-build.ps1): copies the installed `Gw2-64.exe` into
  `research\builds\<build ID>_<link date>\` and records it in `research\builds\index.md`. Run it after every game
  update (plan step 1.1, patch-day runbook 7.1).
- [`ghidra/analyze-build.ps1`](ghidra/analyze-build.ps1): imports an archived build into the Ghidra project
  `research\ghidra\Gw2.gpr` and runs Ghidra's auto-analysis headless, about 10 minutes (plan step 1.2).
- [`ghidra/run-script.ps1`](ghidra/run-script.ps1): runs one of the Ghidra scripts below on an analysed build,
  read-only, in about 10 seconds (plan steps 1.3 / 1.4).
- [`ghidra/BwGhidra.psm1`](ghidra/BwGhidra.psm1): the plumbing both runners share (finding Ghidra and the build,
  project lock, log rotation, memory settings, reading the logs).

The Ghidra runners need `-GhidraDir <GHIDRA_DIR>` or the `GHIDRA_INSTALL_DIR` environment variable. Don't open the
project in the Ghidra GUI while they run: Ghidra locks it.

## Ghidra scripts ([`ghidra/scripts/`](ghidra/scripts/), Java)

Input files are plain lists: one item per line, `#` starts a comment, text after the first word is a label.
Addresses may be absolute or RVAs (values below the image base). Outputs give RVAs.

| Script | Arguments | Output |
| --- | --- | --- |
| `ListStringXrefs` | `<anchors file> <output folder>` | For every string containing an anchor (ASCII or UTF-16): the functions referencing it, as `.xrefs.md` and `.xrefs.tsv` |
| `DecompileFunctions` | `<functions file> <output folder> [depth=1] [max=300]` | One `.c` file per function (decompiled C + disassembly with bytes), seeds plus callers/callees up to `depth`, and `index.md`. Creates functions Ghidra missed (reachable only through method tables) |
| `MakeSignature` | `<addresses file> <output .md> [max bytes=64]` | A unique byte pattern per instruction: **strict** (wildcards addresses and branch distances) and **loose** (also struct/stack offsets, with their positions for extraction) |
| `BwPreAnalysis` | (used by `analyze-build.ps1`) | Switches off the "Create Address Tables" analyzer |

Example:

```powershell
.\src\reader\ghidra\run-script.ps1 ListStringXrefs research\anchors\buffs.txt research\xrefs\211604
```

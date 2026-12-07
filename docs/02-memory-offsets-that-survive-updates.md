# Memory offsets that survive game updates: a practical guide

*How mod and addon developers find game data in memory, and how they keep it working after patches,
with as much automation as possible. Assumes you know basic Cheat Engine (value scans, pointers,
"find what accesses").*

> Tool names and APIs are correct as of my knowledge. Where a detail can change between tool versions
> (exact Lua function parameters, plugin names), this guide says so. Check the tool's own docs before
> relying on it.

---

## 0. The short answer to your question

You're **half right**:

- **Hard-coded addresses break on almost every update.** Any recompile moves code and globals around.
- **Experienced developers don't store addresses.** They store **recipes for finding them**: byte
  signatures of the *code* that uses the data, string and RTTI anchors, or the engine's own reflection
  data. The addon runs the recipe at startup and works out the current addresses itself.
- A good recipe survives **most** patches, because the game's own code that reads `player->health`
  rarely changes even when everything around it moves.
- When a recipe does break, they don't go back to value hunting in Cheat Engine. They **diff the old
  and new executables** with tools that port the work over automatically, then regenerate the recipes
  with scripts.
- The slow manual Cheat Engine work happens **once per thing you discover**, not once per patch.

How much can be automated depends mainly on the **engine**:

| Engine type | How much can be automated | Why |
|---|---|---|
| Unity (Mono) | ~100% | You patch by class and method **name** (Harmony). No offsets at all. |
| Unity (IL2CPP) | ~95% | `global-metadata.dat` holds every name, so dumpers rebuild all offsets |
| Unreal Engine 4/5 | ~95% | Engine reflection (GObjects + FNames): find 2–3 roots, dump the full SDK |
| Source engine | high | Netvars/datamaps give field offsets by name at runtime |
| Custom native C++ engine (**GW2**, Bethesda, FFXIV, …) | medium | No reflection. You rely on **signatures + anchors + binary diffing**. Most can still be scripted. |

GW2 is a custom engine, so this guide concentrates on the native-C++ toolbox. Section 7 explains the
other ecosystems because their ideas carry over.

---

## 1. Why addresses break: the mental model

### 1.1 Four different things people call "an address"

| Kind | Example | What breaks it | How often |
|---|---|---|---|
| **Absolute address** | `0x7FF6A1234560` | **ASLR**: the module loads at a different base address on every launch | every launch |
| **Module + RVA** (relative virtual address) | `"Gw2-64.exe"+1E3A5C0` | Any recompile shifts code and globals | nearly every patch |
| **Pointer chain** | `["Gw2-64.exe"+1E3A5C0] → +58 → +1F0 → +10` | Base RVA moves, or *any* structure along the chain changes | most patches |
| **Struct field offset** | `Buff::stacks` at `+0x0C` | Developers add, remove or reorder fields in that struct | occasionally (often survives) |

Function addresses (for hooking or calling) behave like *Module + RVA*: they move on every recompile.

### 1.2 What a patch actually changes

- **Small patches** (balance changes, bug fixes): code is recompiled, so **RVAs shift**. Most struct
  layouts stay the same, and most functions are byte-identical apart from relative jumps and calls.
- **Big patches** (expansions, engine work): structs gain fields, functions are rewritten or inlined
  differently, and the compiler may allocate registers differently.
- **Compiler or flag changes** are rare but painful: whole instruction sequences change shape.

The key point: **the shape of the code that touches a piece of data is far more stable than where
that code or data sits.** Every technique below exploits that.

---

## 2. Store recipes, not addresses: the robustness ladder

From fragile to robust:

```
1. Absolute address            ✗ breaks every launch (ASLR)
2. Module + RVA                ✗ breaks every patch
3. Pointer chain (CE scanner)  ~ breaks on most patches; often goes through unrelated containers
4. Code signature (AOB) + RIP-relative resolve      ✓ survives most patches
5. Code signature that also *extracts struct offsets* from instructions   ✓✓ field offsets update themselves
6. Semantic anchors (strings, asserts, RTTI, vtables, imports, TLS)       ✓✓ survive even reshuffled code
7. Engine reflection / metadata (UE, IL2CPP, Source)                      ✓✓✓ everything regenerates
```

Professional tools use levels **4–6** for native engines and **7** wherever the engine allows it.
Cheat Engine's pointer scanner (level 3) is useful for *discovery*, but it's a weak *storage format*.

---

## 3. Signature (AOB) scanning: the workhorse

### 3.1 The x86-64 encoding basics you need

You don't need to know the whole instruction set. These patterns cover most signatures:

| Bytes | Instruction | Notes |
|---|---|---|
| `48 8B 0D xx xx xx xx` | `mov rcx, [rip+disp32]` | Loads a **global**. `xx` = signed 32-bit offset from the *end* of the instruction |
| `48 8B 05 xx xx xx xx` | `mov rax, [rip+disp32]` | Same, into `rax` |
| `48 8D 15 xx xx xx xx` | `lea rdx, [rip+disp32]` | Takes the address of a global or string |
| `8B 41 xx` | `mov eax, [rcx+disp8]` | **Struct field** read, offset < 0x80 |
| `8B 81 xx xx xx xx` | `mov eax, [rcx+disp32]` | Struct field read, large offset |
| `48 8B 49 xx` | `mov rcx, [rcx+disp8]` | Following a pointer field |
| `E8 xx xx xx xx` | `call rel32` | Target = end of instruction + rel32 |
| `E9 xx xx xx xx` | `jmp rel32` | Same |
| `74 xx` / `0F 84 xx xx xx xx` | `je short` / `je near` | Jump offsets change when code length changes |
| `65 48 8B 04 25 58 00 00 00` | `mov rax, gs:[58h]` | Reads the thread-local storage array (§4.6) |

How to read `8B 81`: the opcode `8B` means *mov reg, r/m*. The ModRM byte `0x81` is binary
`10 000 001`: mod=10 (disp32 follows), reg=000 (eax), rm=001 (rcx). Once you can decode ModRM you can
read most signatures by eye. A disassembler (x64dbg, Ghidra, Cheat Engine's own) does it for you anyway.

### 3.2 Anatomy of a good signature

Say "find what accesses" on the buff stack count shows this code:

```
48 8B 0D 3A 7F 2C 01     mov  rcx, [rip+012C7F3A]   ; load global "BuffManager*"
48 85 C9                 test rcx, rcx
74 1B                    je   short +1B
8B 41 0C                 mov  eax, [rcx+0C]          ; read field at +0x0C
```

The signature, with the bytes that change between builds replaced by wildcards:

```
48 8B 0D ?? ?? ?? ?? 48 85 C9 74 ?? 8B 41 ??
         └─ RIP offset ─┘          │        └─ struct offset (may change; we will EXTRACT it)
                                   └─ short jump distance (changes if code length changes)
```

Rules of thumb:
- **Wildcard** relative offsets (`rel32`/`disp32` in RIP-relative instructions), call/jump targets, and
  any constant you don't depend on.
- **Keep** opcodes, ModRM bytes and distinctive constants (magic numbers, enum values, flag masks).
- Make it **unique**: exactly one match in `.text`. Count the matches while you build it.
- **Short but not too short**: 12–30 bytes is typical. Longer means more unique but more fragile.
- **Stay inside one function** and avoid code that is likely to be inlined or reshuffled.
- **Prefer code next to distinctive things**: a unique constant, a string reference, an unusual
  instruction (`imul` with an odd constant, SSE operations on fixed values).
- Keep **2–3 alternative signatures** per target, taken from *different functions* that use the same
  global or field. If one breaks, another usually survives.

### 3.3 Resolving RIP-relative globals

For `48 8B 0D xx xx xx xx` at address `A` (7 bytes long):

```
global_address = A + 7 + (int32)read32(A + 3)
                 │   │          └─ the disp32 field starts at byte 3
                 │   └─ RIP points to the NEXT instruction
                 └─ where the signature matched
```

For `E8 rel32` (a call), the target is `A + 5 + (int32)read32(A + 1)`. The same formula lets you
reach a **function** through a call site, which is useful when the function itself has no unique bytes
but a caller does.

### 3.4 Extracting struct offsets from instructions (offsets that update themselves)

Most tutorials skip this, but it is what makes offsets **self-updating**:

```
match "8B 41 ??" inside the signature → the ?? byte IS the current offset of the field
```

If the developers add a field and `stacks` moves from `+0x0C` to `+0x10`, the game's own instruction
becomes `8B 41 10`, your signature still matches (the byte was a wildcard), and you read `0x10` out of
it. **The game's code tells you the new layout.**

- If the encoding may switch between `disp8` and `disp32` (when the offset grows past 0x7F), handle
  both. Better: decode the instruction with a disassembler library (§3.5).

### 3.5 Use a disassembler library instead of fixed byte positions

Fixed positions ("the offset is at byte 13") break as soon as the compiler picks a different register
or encoding. A more robust approach:

1. Find the signature match.
2. **Decode the instructions** from there with [Zydis](https://github.com/zyantific/zydis) (C/C++)
   or Capstone.
3. Pick the instruction semantically, for example "the first `mov` whose memory operand base is the
   register that just received the global", and read its `disp` field.

That's more work up front, but it survives register changes and disp8/disp32 changes.

### 3.6 C++ implementation sketch (runtime, inside the game process)

```cpp
#include <windows.h>
#include <cstdint>
#include <cstring>
#include <optional>
#include <span>
#include <string_view>
#include <vector>

struct Pattern {
    std::vector<uint8_t> bytes;
    std::vector<bool>    known;   // false = wildcard
};

// "48 8B 0D ?? ?? ?? ?? 48 85 C9"  ("?" or "??" = wildcard)
Pattern ParsePattern(std::string_view s) {
    Pattern p;
    for (size_t i = 0; i < s.size();) {
        if (s[i] == ' ') { ++i; continue; }
        if (s[i] == '?') {
            p.bytes.push_back(0); p.known.push_back(false);
            i += (i + 1 < s.size() && s[i + 1] == '?') ? 2 : 1;
        } else {
            p.bytes.push_back(static_cast<uint8_t>(std::stoul(std::string(s.substr(i, 2)), nullptr, 16)));
            p.known.push_back(true);
            i += 2;
        }
    }
    return p;
}

// Returns ALL matches, so uniqueness can be enforced.
std::vector<const uint8_t*> Scan(std::span<const uint8_t> hay, const Pattern& p) {
    std::vector<const uint8_t*> out;
    const size_t n = p.bytes.size();
    if (hay.size() < n) return out;
    for (size_t i = 0; i + n <= hay.size(); ++i) {
        size_t j = 0;
        while (j < n && (!p.known[j] || hay[i + j] == p.bytes[j])) ++j;
        if (j == n) out.push_back(hay.data() + i);
    }
    return out;   // naive O(n*m); fine for one-time startup scans (~1 s on a big .text). SIMD/Boyer-Moore if needed.
}

// .text section of a loaded module
std::span<const uint8_t> TextSection(HMODULE mod) {
    auto base = reinterpret_cast<const uint8_t*>(mod);
    auto dos  = reinterpret_cast<const IMAGE_DOS_HEADER*>(base);
    auto nt   = reinterpret_cast<const IMAGE_NT_HEADERS64*>(base + dos->e_lfanew);
    auto sec  = IMAGE_FIRST_SECTION(nt);
    for (WORD i = 0; i < nt->FileHeader.NumberOfSections; ++i, ++sec)
        if (std::memcmp(sec->Name, ".text", 5) == 0)
            return { base + sec->VirtualAddress, sec->Misc.VirtualSize };
    return {};
}

uintptr_t ResolveRip(const uint8_t* instr, size_t dispOffset, size_t instrLen) {
    int32_t rel; std::memcpy(&rel, instr + dispOffset, sizeof rel);
    return reinterpret_cast<uintptr_t>(instr) + instrLen + rel;
}

// Example: find the "BuffManager*" global and the current stacks offset
struct Resolved { uintptr_t buffMgrGlobal; uint32_t stacksOffset; };

std::optional<Resolved> ResolveAll() {
    HMODULE game = GetModuleHandleW(L"Gw2-64.exe");
    auto text = TextSection(game);
    auto hits = Scan(text, ParsePattern("48 8B 0D ?? ?? ?? ?? 48 85 C9 74 ?? 8B 41 ??"));
    if (hits.size() != 1) return std::nullopt;            // 0 = broken, >1 = ambiguous → try the fallback signature
    const uint8_t* m = hits[0];
    return Resolved{
        ResolveRip(m, 3, 7),                               // global address
        m[14]                                              // disp8 of "8B 41 ??" → field offset
    };
}
```

When the scan runs:
- **At runtime**, scan once when the addon loads, then cache the results. The cost is negligible.
- **Offline**, run the same code against the `.exe` file on disk (§6.3). Then you can test signatures
  without starting the game.

### 3.7 The Cheat Engine equivalents (which you may already know)

**AOB injection** (Auto Assembler) uses a signature instead of an address, so the table survives
updates for as long as the signature does:

```asm
[ENABLE]
aobscanmodule(INJECT_STACKS, Gw2-64.exe, 48 8B 0D ?? ?? ?? ?? 48 85 C9 74 ?? 8B 41 ??)
registersymbol(INJECT_STACKS)
// ... code cave / injection as generated by "Template → AOB Injection"
[DISABLE]
unregistersymbol(INJECT_STACKS)
```

**Lua** (the Cheat Engine 7.x API; check `celua.txt` in your CE folder for exact signatures):

```lua
local hit = AOBScanModuleUnique("Gw2-64.exe", "48 8B 0D ?? ?? ?? ?? 48 85 C9 74 ?? 8B 41 ??")
if hit then
  local rel   = readInteger(hit + 3, true)        -- signed read
  local glob  = hit + 7 + rel                     -- RIP-relative resolve
  local off   = readBytes(hit + 14, 1)            -- extracted struct offset
  registerSymbol("BuffMgrGlobal", glob, true)
  print(string.format("global=%X stacksOffset=%X", glob, off))
end
```

Once symbols are registered, table entries can use `[BuffMgrGlobal]+...`, and your whole table
**re-resolves itself** whenever you attach.

---

## 4. Anchors that are more stable than raw bytes

When the bytes around a target are too generic to be unique, anchor on something with *meaning*.

### 4.1 String references (the most useful anchor)

Games are full of strings: log messages, asserts, config keys, UI identifiers, file names.

1. Find a unique string in `.rdata`, for example `"Character not found"` or a config key.
2. Find the code that references it: `lea rcx, [rip+X]` where `X` resolves to the string's address.
   In Ghidra or x64dbg this is just "find references".
3. The global or field you want is usually used **a few instructions away**, in the same function.

This can be fully automated:

```
scan .rdata for the bytes of the string           → string RVA
scan .text for "48 8D ?? ?? ?? ?? ??" (lea r, [rip+disp32]) whose resolved target == string RVA
from that instruction: decode forward N instructions → find the access you need
```

**GW2 tip:** GW2's executable is known to contain many **assertion and debug strings**, such as source
file paths and condition expressions, which older public projects used as anchors. Check this yourself
in Ghidra's *Defined Strings* window. If it holds for the current build, these are excellent anchors,
because assert texts almost never change.

### 4.2 RTTI and vtables (when the game ships with RTTI)

MSVC builds compiled with RTTI contain class names such as `.?AVCharacter@@`. The chain:

```
TypeDescriptor (name ".?AVClassName@@")
   ◄─ CompleteObjectLocator (holds the TypeDescriptor's RVA)
        ◄─ vtable[-1] points to the CompleteObjectLocator
             → vtable address = the class's identity
```

- **Automation:** scan for `.?AV…@@` strings, find the locators that reference them, then the vtables.
  You now know the vtable of every class *by name*. Scan the heap for objects whose first 8 bytes
  equal a given vtable address and you have **every instance of that class**.
- **Tools:** Ghidra's `RecoverClassesFromRTTIScript`, and *Class Informer* for IDA.
- **Caveat:** many shipping games are compiled without RTTI (`/GR-`). Check by searching for `.?AV`.
- **Virtual function indices** (slot N in the vtable) are also fairly stable across small patches.

### 4.3 Imports and exports

Calls to Windows APIs (`CreateFileW`, D3D, `XInputGetState`, …) go through the import table, whose
names never change. "The function that calls `XInputGetState`" is a stable anchor for input code.
Some games also export functions by name (Source engine's `CreateInterface` is the classic example).

### 4.4 Distinctive constants

Magic numbers, hash seeds, enum values, unusual float constants (`0x3F800000` = 1.0f is too common;
`0x42C80000` = 100.0f is less common), and structure sizes passed to allocators. Searching for an
immediate value in Ghidra or x64dbg often lands you in exactly the right function.

### 4.5 Let the game hand you the pointer (hooks)

Instead of finding an object through a chain of pointers, **hook a function** the game already calls
with that object:

- Find, by signature, a function like `Character::Update(Character* this)` that runs every frame.
- Hook it (MinHook; Nexus exposes MinHook to addons), store `this`, then call the original.
- The game now gives you the live object every frame, whatever the static chain looks like this patch.

Hooks need more care than reads (thread safety, calling conventions, not crashing on unload), but
they're very robust.

### 4.6 Thread-local storage (TLS) roots: relevant to GW2

The GW2Clarity reader's imports (thread snapshot + `NtQueryInformationThread`) show GW2 keeps some
roots in **thread-local storage**. On x64 Windows:

```
TEB (per thread)  ── +0x58 ──►  ThreadLocalStoragePointer (array of per-module TLS blocks)
                                  [tls_index] ──► this module's TLS block ──► +varOffset ──► the variable
```

Code that reads a TLS variable always has this shape:

```
65 48 8B 04 25 58 00 00 00     mov rax, gs:[58h]          ; this thread's TLS array (very stable bytes!)
8B 0D ?? ?? ?? ??              mov ecx, [rip+_tls_index]  ; the module's TLS index
48 8B 04 C8                    mov rax, [rax+rcx*8]       ; this module's TLS block
48 8B ?? ?? ?? ?? ??           mov r?, [rax+varOffset]    ; ← extract varOffset from here
```

- The **TLS index** can also be read from the PE file's TLS directory (`AddressOfIndex`).
- To read **another thread's** TLS (the game thread's, while your addon runs on the render thread):
  1. use `NtQueryInformationThread(…, ThreadBasicInformation, …)` to get that thread's `TebBaseAddress`;
  2. read `TEB+0x58`, index into the array, add the offset.

  This is exactly what GW2Clarity's `getbuffs.dll` imports suggest it does.

---

## 5. Discovering things in the first place (beyond plain value scans)

### 5.1 Value scans: what you know, plus the less-known modes

- **Known value**: health, gold, ammo. Easy.
- **Unknown initial value + changed/unchanged/increased/decreased**: anything without a displayed
  number (stamina bars, cooldowns, timers). A timer counting down → "decreased" over and over.
- **Booleans and flags** (the "many more options" in single-player games):
  1. scan *byte*, unknown value; toggle the option → "changed"; leave it → "unchanged"; repeat;
  2. often you end up with a **bit field**, so try "changed" on 4-byte values and inspect the bits.
- **Timestamps**: buff durations are often stored as *apply time + duration*, or as *end time*, not
  as "remaining". "Remaining" never appears in memory, so scan for "unchanged" while the buff ticks
  down and compare with a clock value (§5.6).
- **Float vs int vs double**: if a value won't show up, try other types. Positions, percentages and
  speeds are usually floats.

### 5.2 From data to code: "find what accesses / writes this address"

This is the **most important bridge**. A value's address dies on restart. The instruction that reads
it does not.

1. Find the value (heap address, changes every run).
2. *Find what accesses this address* → e.g. `mov eax, [rcx+0C]` at `Gw2-64.exe+5A2F31`.
3. **That instruction is your signature seed** (§3.2), and its displacement is the field offset.
4. Look at where `rcx` came from (scroll up in the disassembler) to find the parent object. Repeat
   upwards until you reach a global, a TLS slot or a function argument you can hook.

**"The code path is the truth."** The pointer chain the game's own code walks is the one that stays
valid. Cheat Engine's pointer scanner often finds chains through unrelated caches that happen to
work today and break tomorrow.

### 5.3 Structures: dissect and compare

- **Cheat Engine → Memory View → Tools → Dissect data/structures**, or **ReClass.NET**: lay out an
  object, guess field types, name them.
- **Compare two instances** (your character vs an NPC, or the same buff entry at two moments). The
  fields that differ are the interesting ones. Cheat Engine's structure view can show several
  addresses side by side.
- Look for **pointers** (8-byte values that point into the heap or the module), **vtable pointers**
  (point into `.rdata`, usually at offset 0), small integers (IDs, counts) and floats.
- **Arrays of entries** (like a buff list) usually look like `{ T* begin; T* end; T* capacity }`
  (`std::vector` style) or `{ T* data; uint32 count; uint32 capacity }`. Recognising these saves hours.

### 5.4 Behaviour diffing on code (finding *functions* automatically)

To find "the function that runs when I use skill X", or when a buff gets applied:

- **Cheat Engine *Code Filter*** (CE 7.1+): record which functions execute while you are *not*
  doing the action, then keep only the ones that execute when you *do* it. It's a value scan for code.
- **Cheat Engine *Ultimap 2***: the same idea using Intel Processor Trace (needs a supported Intel
  CPU and driver).
- **Coverage diffing**: record two runs (with and without the action) using DynamoRIO `drcov`, then
  diff them in Ghidra or IDA with a coverage plugin such as *Lighthouse*.
- **x64dbg tracing**: trace into a function and log every instruction or memory access.

### 5.5 Breakpoint tricks

- **Hardware breakpoints** (4 per thread) on data: "who writes the stack count when I gain Might?".
  Cheat Engine's *find what writes* uses these under the hood.
- **Conditional breakpoints**: "break only when `rcx` == my character" to filter out NPCs.
- **Logging breakpoints** in x64dbg: log a register at a code location without stopping. Good for
  collecting every buff ID that passes through an "apply buff" function.

### 5.6 Use values the game already gives you as anchors

Anything you can learn **outside** memory makes a reliable search key:
- **GW2 MumbleLink** publishes the avatar position (in meters; the game's internal units are commonly
  inches, ×39.37, so check both), the camera position, map ID, profession, specialization, UI size
  and `buildId`.
  1. Scan for the position floats → you find the player's position field;
  2. "find what accesses" it → you reach the agent/character structure.
- Buff IDs are known from the wiki and from `BuffsList.inc`, so `740` (Might) next to a changing stack
  count is a search key.
- Exact values from the GW2 API (max health for a level and profession, skill IDs) work the same way.

### 5.7 Single-player options: patch code, not data

For "god mode", "free camera", "unlock debug menu" and similar, the useful change is often in
**code**, not data:
- find the code that *reads* the flag or *subtracts* health, then **NOP** it, force a branch
  (`je` → `jmp`), or inject a code cave that rewrites the value;
- debug menus are often still in the binary, behind a single comparison. Search for their strings
  (§4.1);
- use Cheat Engine's **AOB Injection template**, so the patch is located by signature and survives
  updates (§3.7).

*(For your GW2 addon you only **read**. Never patch game code in an online game. This section is for
the single-player side of your modding interest.)*

---

## 6. Automating the update process

### 6.1 The pipeline experienced teams use

```
 new game build
      │
      ▼
 ┌──────────────┐   1. archive the exe (+ build id)           (never lose an old build again)
 │ build archive│
 └──────┬───────┘
        ▼
 ┌──────────────────────────┐   2. run the signature set offline against the new exe
 │ offline resolver / tests │      → which sigs still match uniquely? → new offsets.json
 └──────┬───────────────────┘
        │ all OK? ──yes──► ship the new offsets.json (or nothing at all: the addon resolves at runtime)
        │ no
        ▼
 ┌──────────────────────────┐   3. port your annotations from the old build to the new one (BinDiff, Diaphora,
 │ binary diffing           │      Ghidra Version Tracking / BSim) → the broken target's function is found again
 └──────┬───────────────────┘
        ▼
 ┌──────────────────────────┐   4. regenerate signatures for the broken targets (script),
 │ signature regeneration   │      re-run the tests on ALL archived builds (robustness check)
 └──────┬───────────────────┘
        ▼
 ┌──────────────────────────┐   5. in-game validation: sanity checks, calibration, debug window
 │ runtime validation       │
 └──────────────────────────┘
```

Manual work is needed only in step 3, and only for targets the tools can't match automatically.

### 6.2 Archive every build

- Copy `Gw2-64.exe` after every patch into an archive folder named by build ID: MumbleLink's
  `context.buildId`, or the file version or timestamp. Keep the archive outside the repo; it's large
  and it's ArenaNet's binary.
- Without old builds you can't diff and you can't regression-test. **This is the number one habit
  of people who maintain offsets for years.**
- A small script, or a "build changed" check in the addon that logs a reminder, makes it automatic.

### 6.3 Offline resolver: scan the exe on disk, no game needed

You can run signatures directly against the file:
- parse the PE headers and walk the section table (`VirtualAddress`, `PointerToRawData`,
  `SizeOfRawData`);
- scan the raw bytes of `.text`. Convert a file offset to an RVA with
  `rva = section.VirtualAddress + (fileOff - section.PointerToRawData)`;
- resolve RIP-relative references **in RVA space** (`targetRva = instrRva + len + disp`). Output RVAs,
  not absolute addresses;
- x64 code is mostly RIP-relative, so on-disk bytes match in-memory bytes (apart from rare
  relocations). One caveat: a **packed or encrypted** executable won't match on disk. A quick test is
  whether `.text` disassembles to sensible code or looks like random high-entropy bytes.

The **same scanner code** runs in two places:
- the **addon** (runtime self-resolve);
- a **CLI tool** `sigtest Gw2-64.exe offsets.json` that prints, for each target: matched, unique,
  resolved RVA, extracted offsets.

### 6.4 Runtime self-resolving with fallbacks and validation

At addon load:
1. For each target, try signature A, then B, then C. Accept only a **unique** match.
2. Check the result makes sense: the pointer is non-null and points into a committed, readable
   region, and the struct contents look plausible (IDs in range, counts ≤ 25, a vtable pointer that
   points into `.rdata`).
3. If anything fails, **disable that feature**, show "offsets for build X need updating" and log
   *which* signature failed. Never crash, never show wrong data.

### 6.5 Binary diffing: porting your work across builds automatically

Keep an **annotated database** of the game: named functions, structs, comments. After a big patch,
diffing tools match the functions between the old and new builds, *even though every address moved*.

| Tool | Works with | Notes |
|---|---|---|
| **BinDiff** | IDA, Ghidra (via BinExport), Binary Ninja | Free, and Google open-sourced it. The industry standard for function matching. |
| **Diaphora** | IDA | Free, Python, very good heuristics; ports names and comments |
| **Ghidra Version Tracking** | Ghidra (built in) | Interactive: matches functions and data, then applies your markup to the new build |
| **Ghidra BSim** | Ghidra 11+ | A database of function "behaviour signatures". Find the same function across many builds at scale. |
| **ghidriff** | Ghidra (headless, CLI) | Scriptable diff reports. Good for "what changed in this patch?" |

Typical result: most functions match automatically with high confidence. You check the few that
changed, which are often the very functions whose signatures broke. Then you regenerate signatures.

### 6.6 Headless scripting: regenerate signatures and offsets with no clicking

Ghidra can analyse and run scripts with no UI at all:

```
analyzeHeadless C:\re\ghidra_projects Gw2 ^
    -import D:\gw2_builds\Gw2-64_<build>.exe ^
    -scriptPath C:\re\scripts ^
    -postScript ResolveOffsets.java C:\re\out\offsets_<build>.json ^
    -deleteProject
```

What a `ResolveOffsets` script typically does:
1. For each target, find its anchor: a string reference, an RTTI name, a known signature, or a
   function matched by BSim or Version Tracking.
2. Walk the decompiled code or the instructions to the access you care about (the Ghidra API gives
   you the instructions, operands and references).
3. Emit the RVA and offsets, **and generate a fresh unique signature** for that location (wildcarding
   relative operands automatically, growing the pattern until it's unique).
4. Write `offsets.json`.

Signature-making scripts exist for both tools: *SigMaker* forks for IDA, and `makesig`-style
scripts for Ghidra. Writing your own is a good exercise: walk the instructions, wildcard the bytes
covered by operands that hold addresses or relative offsets, and extend until the pattern is unique.
Ghidra scripts are written in Java or Python (recent Ghidra versions ship PyGhidra for Python 3).

Analysing a large game executable takes a while (minutes to tens of minutes), but it runs unattended.
That's what "automated offset updating" means in practice.

### 6.7 Scripting the Cheat Engine discovery itself

Even the value-hunting steps can be recorded as a script, so after an update you just *replay the
procedure*. Cheat Engine Lua exposes the scanner (exact parameters are in `celua.txt`):

```lua
-- Sketch: "find Might stack count" as a repeatable procedure
local ms = createMemScan()
local fl = createFoundList(ms)

local function scan(first, value)
  if first then
    ms.firstScan(soExactValue, vtDword, rtRounded, tostring(value), "", 0, 0x7fffffffffffffff,
                 "+W-C", fsmAligned, "4", false, false, false, false)
  else
    ms.nextScan(soExactValue, rtRounded, tostring(value), "", false, false, false, false, false)
  end
  ms.waitTillDone(); fl.initialize()
  print(("%d results"):format(fl.Count))
end

scan(true, 740)                                  -- the Might buff ID is in memory near its stack count
messageDialog("Gain/lose Might stacks, then press OK", mtInformation, mbOK)
-- ... continue with structure checks around each hit, print candidates ...
```

Combine it with `AOBScanModuleUnique` checks and you have a semi-automatic "re-discover after update"
assistant. It's handy while you're still building your proper signature set.

### 6.8 Runtime calibration: let the addon find offsets by *meaning*

For small, well-understood structs (like a buff entry), the addon can **work out field offsets
itself**:

1. Get one buff entry you're sure about (for example while Might is up).
2. Within the first ~0x100 bytes of the entry:
   - **ID field** = the `uint32` equal to `740`;
   - **stacks field** = the small integer that equals the stack count and changes as stacks change;
   - **end-time field** = the `uint32` that stays constant while the game clock moves towards it, and
     is greater than the clock;
   - **duration field** = the constant equal to end − apply.
3. Confirm with a second sample (for example Fury) and store the result.

This is how you make a reader that **keeps working after a struct layout change**, with no update.
Use it as a fallback layer on top of signatures, not instead of them.

### 6.9 Regression-test your signature set across all archived builds

```
sigtest --all D:\gw2_builds\*.exe  offsets.json
               Build 1   Build 2   Build 3   Build 4 (new)
CharCtxRoot      ✓         ✓         ✓         ✓
BuffBar.ptr      ✓         ✓         ✗(0)      ✓  (fallback B)
Buff.stacks      ✓ 0x0C    ✓ 0x0C    ✓ 0x10    ✓ 0x10   ← offset changed, auto-extracted
```

Over time this tells you **which signatures are robust**. Prefer patterns that survived many builds,
and replace the ones that break often. This is real engineering, not guesswork.

---

## 7. How other modding ecosystems do it (ideas worth copying)

### 7.1 Bethesda games: SKSE / F4SE + Address Library

- Plugins don't use addresses. They use **stable IDs** (`REL::ID(12345)` in CommonLibSSE).
- A community-maintained **Address Library** file maps *ID → offset* for **each game version**, and
  it is regenerated for every patch, largely by diffing.
- When the game updates, the plugin binaries stay the same. Users download the new Address Library,
  and most plugins keep working.
- **Lesson for you:** separate *names* (what you want) from *locations* (per-build data), and
  regenerate the data per build.

### 7.2 Final Fantasy XIV: Dalamud + FFXIVClientStructs

- A large **community repository of reverse-engineered structs**. Fields and functions carry their
  **signatures** as attributes, and Dalamud resolves them at runtime with its signature scanner.
- The repo also exports a data file of known function names and addresses with **import scripts for
  IDA and Ghidra**, so every contributor's database stays in sync.
- After a patch most signatures still work. Contributors fix the few that break, and everyone gets
  the fix.
- **Lesson:** signatures + struct definitions in one place + tooling that imports them into your RE
  database.

### 7.3 Unreal Engine games: UE4SS, Dumper-7

- The engine keeps a global object array (`GObjects`) and a name pool (`FNamePool`), plus full
  **reflection** of classes, properties and offsets.
- Tools find those **2–3 roots by signature**, then walk the reflection data and **generate a
  complete SDK** (headers with every class and field offset) automatically.
- **Lesson:** if an engine has reflection, maintain only the roots and generate everything else.

### 7.4 Unity games: BepInEx, MelonLoader, Harmony, Il2CppDumper, Cpp2IL

- **Mono** builds: game code is .NET IL. Mods patch methods **by name** with Harmony, with no
  offsets.
- **IL2CPP** builds: native code, but `global-metadata.dat` keeps every type and member name.
  Dumpers rebuild offsets and names, and loaders generate interop assemblies automatically after each
  game update.

### 7.5 Source engine (Valve)

- **Netvars and datamaps** (networked and saved-field tables) give struct field offsets **by name at
  runtime**. Interfaces are obtained by name through the exported `CreateInterface`.
- Offset "dumpers" just read these tables. (Cheats use this heavily too; legitimate tools use exactly
  the same mechanism.)

### 7.6 Cheat Engine table community (e.g. FearlessRevolution)

- Good tables use **AOB injection** and Lua-resolved symbols. They survive minor updates, and the
  table author re-signatures after big ones.
- Reading well-made tables for games you own is a good way to learn signature style.

### 7.7 Guild Wars 2

- arcdps and Reffect keep their readers **closed source**. Their update speed after patches shows
  their resolvers are largely signature-driven.
- Older public GW2 reverse-engineering projects (e.g. `hacklib_gw2`) anchored heavily on **assert
  strings and patterns**. The layouts are outdated, but the approach still applies.
- GW2 has no known public engine reflection, so you're in the **native custom engine** category:
  signatures + string/TLS anchors + diffing + runtime calibration.

---

## 8. Applying this to GW2BuffWatch

### 8.1 Proposed `offsets.json` (recipes, not addresses)

```json
{
  "schema": 1,
  "verifiedBuildId": 0,
  "targets": {
    "GameThreadCtxTlsOffset": {
      "kind": "displacement",
      "signatures": [
        { "pattern": "65 48 8B 04 25 58 00 00 00 8B 0D ?? ?? ?? ?? 48 8B 04 C8 48 8B ?? ?? ?? ?? ??",
          "decode": { "instruction": 3, "operand": "mem.disp" } }
      ]
    },
    "CharCtx.controlledCharacter": {
      "kind": "displacement",
      "signatures": [
        { "pattern": "48 8B 88 ?? ?? ?? ?? 48 85 C9 0F 84", "decode": { "instruction": 0, "operand": "mem.disp" } },
        { "pattern": "…fallback from a different function…", "decode": { "instruction": 1, "operand": "mem.disp" } }
      ],
      "fallbackValue": "0x98"
    },
    "Buff": {
      "kind": "calibrated",
      "fields": ["id", "stacks", "applyTime", "endTime"],
      "calibrateWith": [740, 725]
    }
  }
}
```

*(The patterns are illustrative placeholders, not real GW2 signatures. We'll find the real ones
during reverse engineering.)*

### 8.2 Components to build

| Component | Purpose |
|---|---|
| `SigScanner` (C++, shared) | Parse and scan patterns; resolve RIP-relative references; Zydis-based operand extraction |
| `OffsetResolver` (in the addon) | Runs recipes at load, validates, falls back, exposes "feature available / why not" |
| `sigtest` CLI (separate exe) | Same scanner against `Gw2-64.exe` on disk; regression-tests across the build archive |
| `BuffCalibrator` (in the addon) | Works out buff-entry field offsets from known buffs (§6.8) |
| Buff explorer window | Live raw view of resolved objects. Your in-game debugger. |
| Ghidra project + scripts | Annotated database; headless `ResolveOffsets` script; Version Tracking/BSim after big patches |
| Build archive | Every `Gw2-64.exe` by build ID, outside the repo |

### 8.3 Workflow after a GW2 patch

1. The addon notices a new `buildId` → re-resolves → everything works → done (most patches).
2. If a target fails → run `sigtest` on the new exe → see which one.
3. Open the new build in Ghidra → Version Tracking / BSim from the previous annotated build → find
   the function → regenerate the signature (script) → `sigtest --all` → commit the new
   `offsets.json`.
4. GW2 is in maintenance mode, so patches are rarer. That makes step 1 even more likely to be enough.

---

## 9. Learning path (hands-on exercises)

Ordered from safest and easiest to the real target:

1. **Build your own practice target.** A tiny C++ console app with a global `Game* g_game` →
   `Player*` → `std::vector<Buff>` that changes over time.
   - Compile **v1**, then **v2** with fields added and reordered.
   - Find everything in v1 with Cheat Engine → write signatures → write the resolver → run it on v2
     and watch the offsets update themselves.
   - This teaches the whole cycle with no risk, and you can repeat it as often as you like.
2. **Signatures by hand.** In x64dbg, take one instruction that reads a field, build a unique
   signature by hand, then check it in Cheat Engine with `AOBScanModuleUnique`.
3. **String anchor.** In Ghidra, pick a string → find references → reach a global from there →
   automate it (§4.1).
4. **TLS.** Add a `thread_local` variable to the practice target and resolve it from *another* thread
   using the TEB method (§4.6).
5. **Diffing.** Diff practice v1 and v2 with BinDiff or Ghidra Version Tracking and watch your names
   carry over.
6. **Headless.** Write a Ghidra script that outputs `offsets.json` for the practice target, and run it
   headless.
7. **Single-player game** you own: an AOB-injection table that survives a game update.
8. **GW2 (read-only):** MumbleLink position → character struct → buff bar, following §5.2 and §5.6.

---

## 10. Toolbox

| Purpose | Tools |
|---|---|
| Value scanning, quick experiments, Lua automation | Cheat Engine (Lua API in `celua.txt`; Code Filter; Ultimap) |
| Debugging, tracing, breakpoints | x64dbg |
| Static analysis, decompiling, scripting, diffing | **Ghidra** (free: Version Tracking, BSim, headless, PyGhidra); IDA Free/Pro; Binary Ninja |
| Function matching across builds | BinDiff, Diaphora, ghidriff |
| Struct reconstruction | ReClass.NET, Cheat Engine *Dissect structures*, Ghidra's structure editor |
| Disassembling at runtime | Zydis (C/C++), Capstone |
| Hooking | MinHook (exposed by Nexus), Detours |
| PE inspection | PE-bear, CFF Explorer, `dumpbin /headers` (MSVC) |
| Coverage diffing | DynamoRIO `drcov` + Lighthouse |

---

## 11. Pitfalls and good habits

- **Anti-cheat and online games:** reading game memory is always at your own risk. Never write to
  game memory, patch code or automate input in online play. Use writes and patches only in
  single-player games.
- **Racy reads:** the game thread changes memory while you read it. Wrap reads in SEH and check that
  the values make sense. Never trust a single read of a pointer chain blindly.
- **Signatures inside inlined or templated code** break unpredictably. Prefer stable "manager"
  functions.
- **Don't wildcard everything:** a pattern made mostly of `??` matches many places or the wrong one.
  Always check uniqueness and the resolved value.
- **Document each target:** what it is, how you found it, the anchor used, and the expected
  instruction shape. Your future self after a big patch will need it.
- **Keep old builds and your annotated database.** This one bears repeating.

---

## Glossary

- **AOB**: "array of bytes", i.e. a byte signature or pattern, usually with wildcards.
- **ASLR**: Address Space Layout Randomization. Modules load at random base addresses.
- **RVA**: relative virtual address, an offset from the module base. Stable for a given build.
- **RIP-relative**: x64 addressing relative to the next instruction. Used for globals and strings.
- **ModRM / disp8 / disp32**: parts of an x86 instruction that encode its operands and displacement.
- **TEB / TLS**: Thread Environment Block / thread-local storage, per-thread data reached through `gs:`.
- **RTTI**: run-time type information. Class names and hierarchy stored by the compiler.
- **vtable**: table of virtual function pointers. Its address identifies a C++ class.
- **Code cave / AOB injection**: Cheat Engine technique that redirects code, located by signature.
- **Version Tracking / BSim**: Ghidra features for matching functions across binaries.

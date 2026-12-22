# How the game stores buffs

**Private:** this file contains offsets and signatures. It stays in the private repository (plan Phase 8).

**Status: hypothesis.** Everything here comes from reading the code of build **211934**. Nothing has been confirmed in
the running game yet; that is Phase 3. Addresses are RVAs (offsets from the image base) in that build.

## 1. The path

```text
root: selection context (fixed object in the exe)
 |- +0x3A0 -> your character
 |- +0x388 -> character context (for the attitude cache)
 |- +0x2B8 -> target agent while spectating; wins over the next one when set
 `- +0x298 -> locked target agent

agent      +0x08 type: 0 = character          +0x0C agent ID
           +0x10 -> character + 0x48 (type 0 only)
character  +0x178 flags, bit 4 = ready        +0xD0 -> buff manager
manager    +0x20 capacity   +0x24 count       +0x28 -> entries
entry      0x18 bytes: +0x08 -> buff          +0x10 hash, 0 = free slot
buff       +0x08 effect ID  +0x10 -> skill    +0x40 duration  +0x44 start  +0x4C active
skill      +0x28 effect ID  +0x50 icon        +0x58 type (1 = buff)  +0x60 -> buff info
buff info  +0x04 flags      +0x0C stacking    +0x18 category
```

- **Your buffs:** root, `+0x3A0`, `+0xD0`, then walk the entries.
- **Target buffs:** root, `+0x2B8` or else `+0x298`, agent type 0, `[+0x10] - 0x48`, `+0xD0`, then the same walk.

There is **one buff object per stack**. The effect bar fills itself by walking this same map, for you and for the target
(`0x3B7E30`).

Backup route to the character context, if the root ever breaks: the game thread's thread-local block `+0x10` is the game
context, and its `+0x98` is the character context, which holds your character at `+0x98`.

## 2. Evidence

Each row is one instruction from build 211934 that uses the offset. Every offset appears as a byte in the instruction.

### Root and target

| What | Offset | RVA | Bytes | Instruction |
| --- | --- | --- | --- | --- |
| root object | `0x28C6D10` | `0x110CC20` | `48 8D 05 E9 A0 7B 01` | `lea rax, [root]` (the getter) |
| target while spectating | `+0x2B8` | `0x110EEF0` | `48 8B 81 B8 02 00 00` | `mov rax, [rcx+0x2B8]` |
| locked target | `+0x298` | `0x110EEFC` | `48 8B 81 98 02 00 00` | `mov rax, [rcx+0x298]` |
| your character | `+0x3A0` | `0x110E5C7` | `48 39 87 A0 03 00 00` | `cmp [rdi+0x3A0], rax` |
| character context | `+0x388` | `0x110E5B7` | `48 8B 8F 88 03 00 00` | `mov rcx, [rdi+0x388]` |

The destructor at `0x1109DA0` names these fields in its assertions: `m_lockedSelection`, `m_lockedSpectateSelection`,
`m_registeredControlledCharacter`, `m_registeredCharContext`.

### Agent and character

| What | Offset | RVA | Bytes | Instruction |
| --- | --- | --- | --- | --- |
| agent type | `+0x08` | `0x11E8270` | `83 79 08 00` | `cmp dword [rcx+8], 0` |
| agent ID | `+0x0C` | `0x11C5E5F` | `8B 5F 0C` | `mov ebx, [rdi+0xC]` |
| agent's object | `+0x10` | `0x11E8276` | `48 8B 49 10` | `mov rcx, [rcx+0x10]` |
| object to character | `-0x48` | `0x11E827F` | `48 8D 51 B8` | `lea rdx, [rcx-0x48]` |
| character flags | `+0x178` | `0x11E828C` | `8B 8A 78 01 00 00` | `mov ecx, [rdx+0x178]`, then bit 4 is tested |
| buff manager | `+0xD0` | `0x11E41BA` | `48 89 87 D0 00 00 00` | `mov [rdi+0xD0], rax` (constructor) |

### Buff manager and its map

| What | Offset | RVA | Bytes | Instruction |
| --- | --- | --- | --- | --- |
| capacity | `+0x20` | `0x12D4FA9` | `8B 49 20` | `mov ecx, [rcx+0x20]` |
| count | `+0x24` | `0x12D56A3` | `83 79 24 00` | `cmp dword [rcx+0x24], 0` |
| entries | `+0x28` | `0x12D4FA0` | `48 8B 41 28` | `mov rax, [rcx+0x28]` |
| entry size | `0x18` | `0x12D4FFA` | `48 83 C0 18` | `add rax, 0x18` |
| entry's buff | `+0x08` | `0x12D4FF0` | `48 8B 48 08` | `mov rcx, [rax+8]` |
| entry in use | `+0x10` | `0x12D4FB9` | `83 78 10 00` | `cmp dword [rax+0x10], 0` |

### Buff object

0x78 bytes, constructor at `0x12D3AF0`.

| What | Offset | RVA | Bytes | Instruction |
| --- | --- | --- | --- | --- |
| effect ID | `+0x08` | `0x12D3B30` | `44 89 51 08` | `mov [rcx+8], r10d` |
| skill definition | `+0x10` | `0x12D3C5B` | `48 89 43 10` | `mov [rbx+0x10], rax` |
| instance ID (map key) | `+0x18` | `0x12D3C63` | `89 43 18` | `mov [rbx+0x18], eax` |
| back pointer to the manager | `+0x20` | `0x12D3C53` | `4C 89 63 20` | `mov [rbx+0x20], r12` |
| duration, ms | `+0x40` | `0x12D3C6A` | `89 43 40` | `mov [rbx+0x40], eax` |
| start time, ms | `+0x44` | `0x12D3C7C` | `89 43 44` | `mov [rbx+0x44], eax`, right after the clock call |
| active | `+0x4C` | `0x12D3C90` | `89 43 4C` | `mov [rbx+0x4C], eax` |

`+0x28` is a weak reference to the source agent and `+0x48` a value from the server message whose meaning is unknown.
The back pointer is a cheap sanity check: it must equal the manager we came from.

### Skill definition and buff info

| What | Offset | RVA | Bytes | Instruction |
| --- | --- | --- | --- | --- |
| skill: effect ID | `+0x28` | `0x12D3B22` | `44 8B 50 28` | `mov r10d, [rax+0x28]` |
| skill: icon | `+0x50` | `0x3B86E1` | `48 8B 70 50` | `mov rsi, [rax+0x50]` |
| skill: type | `+0x58` | `0x3B86BF` | `83 78 58 01` | `cmp dword [rax+0x58], 1` |
| skill: buff info | `+0x60` | `0x3B86C5` | `48 8B 78 60` | `mov rdi, [rax+0x60]` |
| info: flags, hidden bit | `+0x04`, `0x1000` | `0x3B86FC` | `F7 47 04 00 10 00 00` | `test dword [rdi+4], 0x1000` |
| info: stacking type | `+0x0C` | `0x3B5766` | `8B 40 0C` | `mov eax, [rax+0xC]` |
| info: category | `+0x18` | `0x3B86CE` | `8B 57 18` | `mov edx, [rdi+0x18]` |

### Attitude cache

In the character context, indexed by agent ID. Only valid when the agent's bit is set.

| What | Offset | RVA | Bytes | Instruction |
| --- | --- | --- | --- | --- |
| "known" bits | `+0x530` | `0x11C5E74` | `48 8B 95 30 05 00 00` | `mov rdx, [rbp+0x530]` |
| number of 32-bit words | `+0x53C` | `0x11C5E62` | `4C 8D AD 3C 05 00 00` | `lea r13, [rbp+0x53C]` |
| values, one byte each | `+0x550` | `0x11C5E9B` | `48 8B 85 50 05 00 00` | `mov rax, [rbp+0x550]` |
| number of values | `+0x55C` | `0x11C5E88` | `48 8D 85 5C 05 00 00` | `lea rax, [rbp+0x55C]` |

## 3. Rules the reader must copy

**Time.** The clock is `timeGetTime()` in milliseconds (`0x9CFF20`). It uses an override function instead if a pointer is
set; the only direct code reference to that pointer reads it. The clock wraps every 49.7 days, so subtract as unsigned.

- Active stack: `max(0, start + duration - now)`. Inactive stack: it is waiting, and `duration` is what it will have.
- Stacking types 1 and 3 (stacks queue up): time left on the first stack plus the full `duration` of the others.
- All other types: the longest time left of any stack.
- Types 0, 2 and 4 show a stack number in the effect bar; 1, 3 and 5 don't.

**Visibility.** The map also holds effects the game never shows. To stay within "visible data only", report a buff only if:

1. the skill type is 1 and the buff info pointer is set;
2. the icon is set;
3. the hidden bit is clear;
4. on anyone but you: the category isn't in the mask `0x542A0` (5, 7, 9, 14, 16, 18). The game applies this mask only in
   some situations; the reader should always apply it, so it never shows more than the game.

**Categories.** 2 is conditions (counted in a field the code calls `conditionCount`). 0 is *probably* boons.

**Attitude.** 0 to 3; the game treats 1 and 2 as attackable. The likely names (friendly, hostile, indifferent, neutral)
are a guess.

## 4. Signatures

One per line: `name | RVA in 211934 | pattern`. `??` matches any byte. `<name:1>` and `<name:4>` read an offset of 1 or 4
bytes, `<name:rip>` a RIP-relative address, `<name:call>` a call target. Values with the same name must agree within a
build, which is how the reader notices a bad match.

```signatures
root.direct        | 0x111101B | 48 8B 05 ?? ?? ?? ?? 48 8D 0D <root:rip> FF 90 88 00 00 00 EB 1F 48 8B C6 EB 1A
root.viaAttitude   | 0x11C671E | 83 F8 01 75 28 E8 <rootGetter:call> 48 8B 08 48 8B 91 00 01 00 00 48 8B C8 FF D2 48 85 C0 74 0F 48 3B E8
root.viaFrame      | 0x03BCB24 | 8B D8 E8 <rootGetter:call> 48 8B 77 48 48 8B 08 48 8B 51 70 48 8B C8 FF D2 48 8B C8 85 DB
target.getter      | 0x110EEF0 | 48 8B 81 <targetSpectate:4> 48 85 C0 75 07 48 8B 81 <targetLocked:4> C3
target.locked      | 0x11150AF | 48 8B B9 <targetLocked:4> 33 DB 48 8B F1 48 85 FF 75 0C 48 8B B9 ?? ?? ?? ?? 48 85 FF 74 ?? 48 8B 89 <charContext:4> 48 8B D7
target.spectate    | 0x111347E | 48 3B BB <targetSpectate:4> 75 0E 48 8B 03 33 D2 48 8B CB FF 90 ?? ?? ?? ?? 48 8B 83 ?? ?? ?? ?? 48 3B F8 75 ??
self.ready         | 0x110BD36 | 48 8B 01 48 8B D9 FF 50 10 85 C0 74 15 48 83 BB <selfCharacter:4> 00
self.compare       | 0x110E5B7 | 48 8B 8F <charContext:4> 48 8B 01 FF 90 ?? ?? ?? ?? 48 39 87 <selfCharacter:4> 74 ?? 83 7B 08 0A
agent.toCharacter  | 0x11E8270 | 83 79 <agentType:1> 00 75 27 48 8B 49 <agentObject:1> 33 C0 48 85 C9 48 8D 51 <objectAdjust:1> 48 0F 44 D0 48 85 D2 74 11 8B 8A <charFlags:4> C0 E9 04 F6 C1 01
agent.inAttitude   | 0x11C5F5E | 48 8B 47 <agentObject:1> 33 C9 48 85 C0 48 8D 78 <objectAdjust:1> 48 0F 44 F9 48 85 FF 74 0D 8B 87 <charFlags:4> C0 E8 04 A8 01 75 19
agent.type         | 0x11C5EB1 | 8B 4F <agentType:1> 4C 89 64 24 68 4C 89 74 24 70 4C 89 7C 24 78 85 C9 0F 84
agent.id           | 0x110E5D0 | 83 7B <agentType:1> 0A 0F 85 ?? ?? ?? ?? E8 ?? ?? ?? ?? 8B 53 <agentId:1> 48 8B 08 4C 8B 41 10 48 8B C8 41 FF D0 48 85 C0 0F 84 ?? ?? ?? ?? 48 8B 08 48 8B 91
manager.create     | 0x11E41B0 | 41 FF D0 48 8B 8F ?? ?? ?? ?? 48 89 87 <charManager:4> 48 8B 01 FF 90 ?? ?? ?? ?? 8B C8 33 D2 E8
manager.destroy    | 0x11E4CDC | 48 8B 8F <charManager:4> 48 85 C9 74 0D 48 8B 01 FF 50 08 4C 89 AF <charManager:4> 48 8D 15 ?? ?? ?? ?? 48 8D 8F ?? ?? ?? ?? E8
map.deactivate     | 0x12D56A3 | 83 79 <mapCount:1> 00 41 8B F0 48 8B F9 74 4B 4C 8D 44 24 30 48 83 C1 <mapCapacity:1> 48 8D 54 24 38 E8 ?? ?? ?? ?? 8B D0 48 8B 47 <mapEntries:1> 4C 8D 0C 52 4A 8B 54 C8 <entryBuff:1>
map.activate       | 0x12D50FB | 83 79 <mapCount:1> 00 41 8B E8 48 8B F9 0F 84 ?? ?? ?? ?? 4C 8D 44 24 40 48 89 74 24 50 48 8D 54 24 48 48 83 C1 <mapCapacity:1> E8 ?? ?? ?? ?? 8B D0 48 8B 47 <mapEntries:1> 4C 8D 0C 52 4A 8B 74 C8 <entryBuff:1>
map.walk           | 0x12D4FA0 | 48 8B 41 <mapEntries:1> 48 85 C0 74 6B 8B 49 <mapCapacity:1> 4C 8D 04 49 4E 8D 0C C0 49 3B C1 74 5B 83 78 <entryHash:1> 00 75 20 48 8D 48 <entrySize:1>
map.walkCount      | 0x12D4BF0 | 4C 8B 41 <mapEntries:1> 45 33 D2 4D 85 C0 74 79 8B 41 <mapCapacity:1> 48 8D 0C 40 4D 8D 0C C8 4D 3B C1 74 69 45 39 50 <entryHash:1> 75 1D 49 8D 40 <entrySize:1>
buff.walkValue     | 0x12D4FF0 | 48 8B 48 <entryBuff:1> 48 39 51 <buffSkill:1> 74 1D 48 83 C0 <entrySize:1> 49 3B C1 73 0F 83 78 <entryHash:1> 00
buff.createId      | 0x12D3B1F | 48 8B D9 44 8B 50 <skillEffectId:1> 48 8D 05 ?? ?? ?? ?? 48 89 01 44 89 51 <buffEffectId:1>
buff.createFields  | 0x12D3C53 | 4C 89 63 <buffManager:1> 48 8B 45 00 48 89 43 <buffSkill:1> 8B 44 24 70 89 43 <buffInstance:1> 8B 44 24 78 89 43 <buffDuration:1> E8
buff.createTimes   | 0x12D3C7C | 89 43 <buffStart:1> 8B 84 24 80 00 00 00 89 43 ?? 8B 84 24 88 00 00 00 89 43 <buffActive:1> 48 8B C3
buff.activateRead  | 0x12D5137 | 8B 5E <buffDuration:1> 2B DD 4C 89 74 24 58 45 33 F6 39 6E <buffDuration:1> 41 0F 46 DE E8 ?? ?? ?? ?? 8B E8 44 39 76 <buffActive:1>
buff.activateWrite | 0x12D5171 | C7 46 <buffActive:1> 01 00 00 00 48 8D 56 <buffSkill:1> 8B CD 2B CB 3B EB 41 0F 46 CE 89 4E <buffStart:1>
skill.id           | 0x03B8125 | 8B 58 <skillEffectId:1> 8B D3 E8 ?? ?? ?? ?? 4C 8B F8 48 85 C0 75 1B
skill.visible      | 0x03B86BF | 83 78 <skillType:1> 01 75 06 48 8B 78 <skillInfo:1> EB 03 48 8B FB 8B 57 <infoCategory:1> 8B 89 ?? ?? ?? ?? 0F A3 D1 48 89 74 24 30 72 3C 48 8B 70 <skillIcon:1>
skill.slot         | 0x03B585F | 44 8B 48 <skillType:1> 41 83 F9 01 75 06 48 8B 50 <skillInfo:1> EB 03 48 8B D1 44 8B 42 <infoCategory:1> 45 85 C0 74 43 41 83 F8 02 74 32 41 83 F9 01 75 04 48 8B 48 <skillInfo:1> 8B 41 <infoFlags:1>
skill.icon         | 0x03B44F5 | 48 8B 43 <skillIcon:1> 4C 8D 25 ?? ?? ?? ?? 48 8B 4C 24 70 48 85 C0
info.hidden        | 0x03B86FC | F7 47 <infoFlags:1> <hiddenBit:4> 75 18 48 85 F6 0F 95 C3
info.othersMask    | 0x03B7E8A | 81 8D ?? ?? ?? ?? <othersMask:4> EB 0A 81 A5
info.stackingTime  | 0x03B5766 | 8B 40 <infoStacking:1> 48 8D 73 1C 44 8B 16 FF C8 A9 FD FF FF FF
info.stackingText  | 0x03B4987 | 48 63 47 <infoStacking:1> 83 F8 05 0F 87 ?? ?? ?? ?? 48 8D 15
attitude.read      | 0x11C5E5F | 8B 5F <agentId:1> 4C 8D AD <attitudeWords:4> 8B F3 C1 EE 05 41 3B 75 00 73 3D 48 8B 95 <attitudeBits:4> 8B CB 83 E1 1F 8B 04 B2 0F A3 C8 73 29 48 8D 85 <attitudeCount:4> 89 5C 24 60 3B 18 0F 83 ?? ?? ?? ?? 48 8B 85 <attitudeValues:4> 0F B6 04 18
attitude.reset     | 0x11C3D24 | 41 8B 96 <attitudeWords:4> 49 8B 8E <attitudeBits:4> 48 C1 E2 02 E8
attitude.free      | 0x11C361E | 74 19 41 B8 ?? ?? ?? ?? 48 8D 15 ?? ?? ?? ?? 48 8D 0D ?? ?? ?? ?? E8 ?? ?? ?? ?? 48 8B 8B <attitudeValues:4> 48 85 C9 74 0A 45 33 C0 33 D2 E8 ?? ?? ?? ?? 48 89 AB <attitudeValues:4> 48 89 AB ?? ?? ?? ?? 48 8B 8B <attitudeBits:4> 48 85 C9 74 0A 45 33 C0 33 D2 E8 ?? ?? ?? ?? 48 8D 8B
clock.now          | 0x09CFF20 | 48 8B 05 <clockOverride:rip> 48 85 C0 74 03 48 FF E0 48 FF 25
```

### Check results

Checked 2026-12-22 on all three archived builds: every evidence byte above matches build 211934, and each of the 36
signatures matches **exactly once in every build**. "Signatures" is how many independent ones read the value.

| Value | Signatures | 210914 | 211604 | 211934 |
| --- | --- | --- | --- | --- |
| `root` | 3 | `0x28AFB40` | `0x28C6D10` | `0x28C6D10` |
| `targetSpectate` | 2 | `0x2B8` | `0x2B8` | `0x2B8` |
| `targetLocked` | 2 | `0x298` | `0x298` | `0x298` |
| `charContext` | 2 | `0x388` | `0x388` | `0x388` |
| `selfCharacter` | 2 | `0x3A0` | `0x3A0` | `0x3A0` |
| `agentType` | 3 | `0x8` | `0x8` | `0x8` |
| `agentObject` | 2 | `0x10` | `0x10` | `0x10` |
| `objectAdjust` | 2 | `-0x48` | `-0x48` | `-0x48` |
| `charFlags` | 2 | `0x178` | `0x178` | `0x178` |
| `agentId` | 2 | `0xC` | `0xC` | `0xC` |
| `charManager` | 2 | `0xD0` | `0xD0` | `0xD0` |
| `mapCount` | 2 | `0x24` | `0x24` | `0x24` |
| `mapCapacity` | 4 | `0x20` | `0x20` | `0x20` |
| `mapEntries` | 4 | `0x28` | `0x28` | `0x28` |
| `entryBuff` | 3 | `0x8` | `0x8` | `0x8` |
| `entryHash` | 3 | `0x10` | `0x10` | `0x10` |
| `entrySize` | 3 | `0x18` | `0x18` | `0x18` |
| `buffSkill` | 3 | `0x10` | `0x10` | `0x10` |
| `skillEffectId` | 2 | `0x28` | `0x28` | `0x28` |
| `buffEffectId` | 1 | `0x8` | `0x8` | `0x8` |
| `buffManager` | 1 | `0x20` | `0x20` | `0x20` |
| `buffInstance` | 1 | `0x18` | `0x18` | `0x18` |
| `buffDuration` | 2 | `0x40` | `0x40` | `0x40` |
| `buffStart` | 2 | `0x44` | `0x44` | `0x44` |
| `buffActive` | 3 | `0x4C` | `0x4C` | `0x4C` |
| `skillType` | 2 | `0x58` | `0x58` | `0x58` |
| `skillInfo` | 2 | `0x60` | `0x60` | `0x60` |
| `infoCategory` | 2 | `0x18` | `0x18` | `0x18` |
| `skillIcon` | 2 | `0x50` | `0x50` | `0x50` |
| `infoFlags` | 2 | `0x4` | `0x4` | `0x4` |
| `hiddenBit` | 1 | `0x1000` | `0x1000` | `0x1000` |
| `othersMask` | 1 | `0x542A0` | `0x542A0` | `0x542A0` |
| `infoStacking` | 2 | `0xC` | `0xC` | `0xC` |
| `attitudeWords` | 2 | `0x524` | `0x53C` | `0x53C` |
| `attitudeBits` | 3 | `0x518` | `0x530` | `0x530` |
| `attitudeCount` | 1 | `0x544` | `0x55C` | `0x55C` |
| `attitudeValues` | 2 | `0x538` | `0x550` | `0x550` |
| `clockOverride` | 1 | `0x268B3A0` | `0x26A25B0` | `0x26A25B0` |

What this shows:

- The root moved between builds and all three root signatures followed it. The attitude cache moved too. Everything else
  stayed put in these three builds, which says nothing about the next patch: **always read the offsets, never hard-code them**.
- Values with one signature need care:
  - `buffEffectId`: `skillEffectId` gives the same ID through the skill definition, so it's a fallback and a cross-check;
  - `attitudeCount`: always `+0x0C` after its array pointer, in all three builds;
  - `hiddenBit`: only one place in the whole exe tests it. If `info.hidden` fails, the reader must report "unavailable"
    and show nothing. Without it, hidden effects could be shown;
  - `othersMask`: if it fails, keep using `0x542A0` (it was the same in all three builds);
  - `buffManager`, `buffInstance`: used only for sanity checks; `clockOverride` only to warn if it's ever set.

## 5. To confirm in game (Phase 3)

1. Effect IDs equal the official API's skill IDs (e.g. Stability = 1122).
2. Category 0 is boons; the names of the four attitude values.
3. The target frame shows the locked target only, or also the auto-target (root `+0x70`).
4. Which start time and duration a target's buffs get when it comes into view with them already running.
5. Whether reading from the addon's render callback can catch the map while the game is changing it. Until shown
   otherwise, assume yes: guarded reads, limits on capacity and count, the back-pointer check, and two reads that agree.
6. Training golems are characters (type 0). Gadgets (type 10) reach their buffs by another path that isn't traced; until
   then the reader reports "no target buffs" for them.

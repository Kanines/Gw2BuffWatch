<#
.SYNOPSIS
    Archives a Gw2-64.exe into research\builds\<build ID>_<link date>\ and records it in research\builds\index.md.

.DESCRIPTION
    Plan step 1.1, and step 2 of the patch-day runbook (7.1): keep one copy of every game build, so offline tools
    (Ghidra, bw_sigtest) can work on it and old builds stay available for regression tests.

    - By default it archives the installed game: <GW2_DIR>\Gw2-64.exe. The game folder comes from -GameDir, else the
      GW2_DIR environment variable, else GW2_DIR in your CMakeUserPresets.json. The game folder is only read.
    - Nothing is copied when a build with the same SHA-256 is already archived.
    - The build ID is read from the exe itself. The game contains a tiny function that returns it
      ("mov eax, <build ID>; ret"), found by its code shape. If that ever fails, pass -BuildId: the addon's MumbleLink
      window shows it in game.
    - research\ is git-ignored, so game files never end up in git.

.PARAMETER GameDir
    The Guild Wars 2 folder. Optional, see above.

.PARAMETER Exe
    Archive this exe instead of the installed one (e.g. a copy you saved earlier).

.PARAMETER BuildId
    The build ID, if it can't be read from the exe (or to double-check it: a mismatch is an error).

.EXAMPLE
    .\src\reader\tools\archive-build.ps1
    .\src\reader\tools\archive-build.ps1 -Exe D:\old\Gw2-64.exe -BuildId 210000
#>
[CmdletBinding()]
param(
    [string] $GameDir,
    [string] $Exe,
    [int]    $BuildId = 0
)

$ErrorActionPreference = 'Stop'
$repoRoot   = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
$buildsRoot = Join-Path $repoRoot 'research\builds'
$indexPath  = Join-Path $buildsRoot 'index.md'

# ---- Which exe? ----------------------------------------------------------------------------------------------
function Get-GameDir {
    if ($GameDir) { return $GameDir }
    if ($env:GW2_DIR) { return $env:GW2_DIR }
    $presets = Join-Path $repoRoot 'CMakeUserPresets.json'
    if (Test-Path $presets) {
        foreach ($preset in (Get-Content $presets -Raw | ConvertFrom-Json).configurePresets) {
            $value = $preset.cacheVariables.GW2_DIR
            if ($value -is [psobject] -and $value.value) { $value = $value.value }
            if ($value -and $value -notmatch '[<>]') { return $value }
        }
    }
    throw 'Game folder unknown: pass -GameDir, set GW2_DIR, or put GW2_DIR in CMakeUserPresets.json.'
}

$isInstalled = -not $Exe
if ($isInstalled) {
    $gameDirPath = Get-GameDir
    $Exe = Join-Path $gameDirPath 'Gw2-64.exe'
}
if (-not (Test-Path $Exe -PathType Leaf)) { throw "Not found: $Exe" }
$Exe = (Resolve-Path $Exe).Path

# ---- What is it? ---------------------------------------------------------------------------------------------
$bytes = [IO.File]::ReadAllBytes($Exe)
$pe = [BitConverter]::ToInt32($bytes, 0x3C)
if ([BitConverter]::ToUInt32($bytes, $pe) -ne 0x00004550) { throw "Not a PE file: $Exe" }
if ([BitConverter]::ToUInt16($bytes, $pe + 4) -ne 0x8664) { throw "Not an x64 executable: $Exe" }

# COFF header TimeDateStamp: when the exe was linked. GW2 builds store a real date here (no /Brepro hash).
$linkStamp = [BitConverter]::ToUInt32($bytes, $pe + 8)
$linkTime  = [DateTimeOffset]::FromUnixTimeSeconds($linkStamp).UtcDateTime

# CodeView debug record (RSDS): the PDB "age" goes up with every link of the same PDB, another build fingerprint.
function Get-PdbAge {
    $optionalHeader = $pe + 24
    $sectionTable   = $optionalHeader + [BitConverter]::ToUInt16($bytes, $pe + 20)
    $sectionCount   = [BitConverter]::ToUInt16($bytes, $pe + 6)
    $debugRva       = [BitConverter]::ToUInt32($bytes, $optionalHeader + 112 + 6 * 8)
    $debugSize      = [BitConverter]::ToUInt32($bytes, $optionalHeader + 112 + 6 * 8 + 4)
    for ($i = 0; $i -lt $sectionCount; $i++) {
        $s = $sectionTable + $i * 40
        $va = [BitConverter]::ToUInt32($bytes, $s + 12); $rawSize = [BitConverter]::ToUInt32($bytes, $s + 16)
        $raw = [BitConverter]::ToUInt32($bytes, $s + 20)
        if ($debugRva -ge $va -and $debugRva -lt $va + $rawSize) {
            $debugOffset = $debugRva - $va + $raw
            for ($e = 0; $e -lt $debugSize / 28; $e++) {
                $entry = $debugOffset + $e * 28
                if ([BitConverter]::ToUInt32($bytes, $entry + 12) -eq 2) {          # IMAGE_DEBUG_TYPE_CODEVIEW
                    $cv = [BitConverter]::ToUInt32($bytes, $entry + 24)
                    if ([BitConverter]::ToUInt32($bytes, $cv) -eq 0x53445352) {    # "RSDS"
                        return [BitConverter]::ToUInt32($bytes, $cv + 20)
                    }
                }
            }
        }
    }
    return $null
}
$pdbAge = Get-PdbAge

# Build ID: "lea rax, [rip+x]; ret; 8x int3 padding; mov eax, <build ID>; ret". Bytes are mapped 1:1 to chars
# (Latin-1) so .NET's fast regex engine can search the 40+ MB file.
$text = [Text.Encoding]::GetEncoding(28591).GetString($bytes)
$pattern = '\x48\x8D\x05[\s\S]{4}\xC3\xCC{8}\xB8([\s\S]{4})\xC3'
$values = foreach ($m in [regex]::Matches($text, $pattern)) {
    $value = [BitConverter]::ToInt32([byte[]][char[]]$m.Groups[1].Value, 0)
    if ($value -ge 100000 -and $value -le 9999999) { $value }      # plausible build IDs only
}
$candidates = @($values | Sort-Object -Unique)
$text = $null

$detected = if ($candidates.Count -eq 1) { $candidates[0] } else { 0 }
if ($BuildId -and $detected -and $BuildId -ne $detected) {
    throw "-BuildId $BuildId does not match the build ID found in the exe ($detected)."
}
$build = if ($BuildId) { $BuildId } else { $detected }
if (-not $build) {
    throw ("Could not read the build ID from the exe ($($candidates.Count) candidates). " +
           'Pass -BuildId (the addon''s MumbleLink window shows it in game).')
}
$source = if ($detected) { 'exe' } else { '-BuildId' }

# Cross-check with the build Nexus fetched from ArenaNet at the last game start (only meaningful for the installed exe).
if ($isInstalled) {
    $nexusSettings = Join-Path $gameDirPath 'addons\Nexus\Settings.json'
    if (Test-Path $nexusSettings) {
        $nexusBuild = (Get-Content $nexusSettings -Raw | ConvertFrom-Json).LastGameBuild
        if ($nexusBuild -eq $build) { $source += ', matches Nexus' }
        elseif ($nexusBuild) { Write-Warning "Nexus last saw build $nexusBuild (at the last game start); the exe says $build." }
    }
}

$hash   = (Get-FileHash $Exe -Algorithm SHA256).Hash
$folder = '{0}_{1:yyyy-MM-dd}' -f $build, $linkTime
$target = Join-Path (Join-Path $buildsRoot $folder) 'Gw2-64.exe'

"Build $build, linked $('{0:yyyy-MM-dd HH:mm:ss}' -f $linkTime) UTC, PDB age $pdbAge, SHA-256 $hash"

# ---- Archive it ----------------------------------------------------------------------------------------------
$existing = Get-ChildItem $buildsRoot -Filter 'Gw2-64.exe' -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -ne $Exe -and (Get-FileHash $_.FullName -Algorithm SHA256).Hash -eq $hash } |
    Select-Object -First 1
if ($Exe -eq $target) {
    "Already in place: research\builds\$folder"
} elseif ($existing) {
    "Already archived: $($existing.FullName.Substring($repoRoot.Length + 1))"
    $folder = Split-Path -Leaf (Split-Path -Parent $existing.FullName)
} else {
    New-Item -ItemType Directory -Force (Split-Path -Parent $target) | Out-Null
    Copy-Item $Exe $target
    if ((Get-FileHash $target -Algorithm SHA256).Hash -ne $hash) { throw "Copy verification failed: $target" }
    "Archived to research\builds\$folder"
}

# ---- Record it -----------------------------------------------------------------------------------------------
if (-not (Test-Path $indexPath)) {
    @(
        '# Archived game builds'
        ''
        'One folder per game build: `<build ID>_<link date>\Gw2-64.exe`, written by `src/reader/tools/archive-build.ps1`.'
        'This folder is git-ignored: game files must never be committed.'
        ''
        '- **Build ID**: the number MumbleLink reports in game. Read from the exe (a function that returns it); "matches'
        '  Nexus" means it equals the build Nexus fetched from ArenaNet at the last game start.'
        '- **Link date**: the PE header timestamp (UTC). The file version resource is always 1.0.0.1, so it is useless.'
        '- **PDB age**: from the debug directory; it goes up with every link of the game''s PDB.'
        ''
        '| Build ID | Link date (UTC) | Folder | SHA-256 | Size (bytes) | PDB age | Archived | Build ID source |'
        '| --- | --- | --- | --- | --- | --- | --- | --- |'
    ) | Set-Content $indexPath -Encoding UTF8
}
if (Select-String -Path $indexPath -Pattern $hash -SimpleMatch -Quiet) {
    'Already in index.md'
} else {
    $row = '| {0} | {1:yyyy-MM-dd HH:mm:ss} | `{2}` | `{3}` | {4} | {5} | {6:yyyy-MM-dd} | {7} |' -f `
        $build, $linkTime, $folder, $hash, $bytes.Length, $pdbAge, (Get-Date), $source
    Add-Content $indexPath $row -Encoding UTF8
    'Added to research\builds\index.md'
}

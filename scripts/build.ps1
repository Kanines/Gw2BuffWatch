<#
.SYNOPSIS
    Configure and build GW2BuffWatch from any PowerShell (no Developer Prompt needed).

.DESCRIPTION
    Finds Visual Studio with the C++ workload via vswhere, enters its x64 developer environment
    (MSVC, CMake, Ninja), then runs the CMake configure and build presets.

.PARAMETER Preset
    Configure/build preset name, e.g. x64-debug (default), x64-release, or a local-* preset
    from your own CMakeUserPresets.json.

.PARAMETER Clean
    Delete the preset's build folder first (build/<Preset>).

.PARAMETER Deploy
    After building, install the addon into <GW2_DIR>\addons\ (the "deploy" target). Safe while the game
    runs: Nexus hot-reloads the addon. GW2_DIR comes from your CMakeUserPresets.json (use a local-* preset)
    or the GW2_DIR environment variable.

.EXAMPLE
    .\scripts\build.ps1
    .\scripts\build.ps1 -Preset x64-release -Clean
    .\scripts\build.ps1 -Preset local-debug -Deploy
#>
[CmdletBinding()]
param(
    [string] $Preset = 'x64-debug',
    [switch] $Clean,
    [switch] $Deploy
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

# ---- Locate Visual Studio (C++ x64 tools) -------------------------------------------------
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (-not (Test-Path $vswhere)) { throw "vswhere.exe not found. Is Visual Studio installed?" }
$cppTools = 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64'
# Prefer a full IDE install (the one you open the project in), fall back to Build Tools.
$ideProducts = 'Microsoft.VisualStudio.Product.Enterprise', 'Microsoft.VisualStudio.Product.Professional', 'Microsoft.VisualStudio.Product.Community'
$vsPath = & $vswhere -latest -products $ideProducts -requires $cppTools -property installationPath
if (-not $vsPath) { $vsPath = & $vswhere -latest -products * -requires $cppTools -property installationPath }
if (-not $vsPath) { throw "No Visual Studio with the 'Desktop development with C++' workload found." }
Write-Host ("Using: " + (& $vswhere -path $vsPath -property displayName)) -ForegroundColor Cyan

# ---- Enter the x64 developer environment (once per PowerShell session) ---------------------
if (-not $env:VSCMD_VER -or $env:VSCMD_ARG_TGT_ARCH -ne 'x64') {
    # VS's own environment scripts call vswhere.exe by name, so make it findable.
    $env:PATH = (Split-Path $vswhere) + ';' + $env:PATH
    Import-Module (Join-Path $vsPath 'Common7\Tools\Microsoft.VisualStudio.DevShell.dll')
    Enter-VsDevShell -VsInstallPath $vsPath -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64' | Out-Null
}

# ---- Configure and build ------------------------------------------------------------------
Push-Location $repoRoot
try {
    if ($Clean) {
        $buildDir = Join-Path $repoRoot "build\$Preset"
        if (Test-Path $buildDir) { Remove-Item -Recurse -Force $buildDir }
    }
    cmake --preset $Preset
    if ($LASTEXITCODE -ne 0) { throw "CMake configure failed (preset '$Preset')." }
    cmake --build --preset $Preset
    if ($LASTEXITCODE -ne 0) { throw "Build failed (preset '$Preset')." }
    Write-Host "Build OK: build\$Preset\bin" -ForegroundColor Green
    if ($Deploy) {
        cmake --build --preset $Preset --target deploy
        if ($LASTEXITCODE -ne 0) { throw "Deploy failed (preset '$Preset')." }
        Write-Host "Deploy OK" -ForegroundColor Green
    }
}
finally {
    Pop-Location
}

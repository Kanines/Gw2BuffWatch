<#
.SYNOPSIS
    Runs one of the Ghidra scripts in scripts\ on an analysed build, headless and read-only. Plan steps 1.3 / 1.4.

.DESCRIPTION
    - Opens /<build ID>/Gw2-64.exe in the Ghidra project research\ghidra\Gw2 (made by analyze-build.ps1) with
      -readOnly and -noanalysis: the project is never changed, and nothing is re-analysed.
    - Script arguments are passed through. Relative paths among them (anything containing \ or /) are made absolute
      first, because Ghidra runs with a different working folder.
    - A run counts as successful when no error is logged and the script printed "<Script>: done" as its last step.
    - Takes about a minute plus the script's own time: Ghidra has to start and open the 580 MB program.
    - Don't open the project in the Ghidra GUI while this runs (Ghidra locks it). Shared plumbing: BwGhidra.psm1.

.PARAMETER Script
    Script name without .java: ListStringXrefs, DecompileFunctions or MakeSignature (see scripts\*.java for their
    arguments).

.PARAMETER ScriptArgs
    Arguments for the script.

.PARAMETER Build
    Build ID. Default: the newest archived build.

.PARAMETER GhidraDir
    The Ghidra install folder. Default: the GHIDRA_INSTALL_DIR environment variable.

.EXAMPLE
    .\src\reader\ghidra\run-script.ps1 ListStringXrefs research\anchors\buffs.txt research\xrefs\211604
    .\src\reader\ghidra\run-script.ps1 DecompileFunctions research\decomp\seeds.txt research\decomp\211604 1
    .\src\reader\ghidra\run-script.ps1 MakeSignature research\sigs\wanted.txt research\sigs\211604.md
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)] [string] $Script,
    [Parameter(Position = 1, ValueFromRemainingArguments)] [string[]] $ScriptArgs = @(),
    [int]    $Build = 0,
    [string] $GhidraDir = $env:GHIDRA_INSTALL_DIR,
    [string] $MaxMem = '16G'
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'BwGhidra.psm1') -Force

$paths = Get-BwPaths
$scriptFile = Join-Path $paths.Scripts "$Script.java"
if (-not (Test-Path $scriptFile)) { throw "No such Ghidra script: $scriptFile" }
$target = Get-BwBuild $Build

$passed = foreach ($arg in $ScriptArgs) {
    if ($arg -match '[\\/]') { $arg = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($arg) }
    "`"$arg`""
}
$arguments = @(
    '-process', 'Gw2-64.exe', '-readOnly', '-noanalysis',
    '-scriptPath', "`"$($paths.Scripts)`"", '-postScript', "$Script.java"
) + @($passed)

"Running $Script on build $($target.Id). Started $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')."
$run = Invoke-BwHeadless -GhidraDir $GhidraDir -ProjectFolder $target.Id -LogName "script_$($Script)_$($target.Id)" `
    -Arguments $arguments -MaxMem $MaxMem

# The script's own output (println), without Ghidra's log prefixes.
$run.ScriptLog -split "`r?`n" | Where-Object { $_ -match "$Script\.java> " } | ForEach-Object { '  ' + ($_ -replace "^.*$Script\.java> ", '').TrimEnd() }

$failures = @($run.Failures)
if ($run.Log -match 'REPORT: .*(No program|not found|Could not)') { $failures += 'the program /' + $target.Id + '/Gw2-64.exe was not found (run analyze-build.ps1 first)' }
if (-not $run.ScriptLog.Contains("${Script}: done")) { $failures += "$Script did not finish" }

'Finished after {0:mm\:ss} (exit code {1}). Logs: {2}, research\ghidra\logs\script_{3}_{4}.script.log' -f `
    $run.Elapsed, $run.ExitCode, $run.LogPath, $Script, $target.Id
if ($failures) { throw ("$Script FAILED on build {0}: {1}." -f $target.Id, ($failures -join '; ')) }

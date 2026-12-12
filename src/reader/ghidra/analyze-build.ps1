<#
.SYNOPSIS
    Imports an archived game build into the Ghidra project research\ghidra\Gw2 and runs Ghidra's auto-analysis
    headless (no GUI). Plan step 1.2; step 5 of the patch-day runbook (7.1).

.DESCRIPTION
    - Input: research\builds\<build ID>_<link date>\Gw2-64.exe, written by src\reader\tools\archive-build.ps1.
    - Output: the program /<build ID>/Gw2-64.exe inside the Ghidra project research\ghidra\Gw2 (one folder per build,
      so Version Tracking can compare builds later), and logs in research\ghidra\logs\. research\ is git-ignored.
    - Ghidra's headless default heap is 2 GB, which runs out on this 40+ MB executable. The run gets 16 GB through
      GHIDRA_HEADLESS_MAXMEM (Ghidra's own override, no change to the Ghidra install), for this run only.
    - The pre-script scripts\BwPreAnalysis.java switches off the "Create Address Tables" analyzer, which runs out of
      memory on this executable even with a 16 GB heap.
    - The analysis takes about 10 minutes (build 211604: 574 s on a 16-thread machine). Don't open the project in
      the Ghidra GUI meanwhile: Ghidra locks it.
    - Ghidra's exit code is 0 even when it aborts, so success is decided from the log: both "Analysis succeeded" and
      "Save succeeded", and no abort or out-of-memory error. Shared plumbing: BwGhidra.psm1.

.PARAMETER Build
    Build ID to analyse. Default: the newest archived build.

.PARAMETER GhidraDir
    The Ghidra install folder. Default: the GHIDRA_INSTALL_DIR environment variable.

.PARAMETER MaxMem
    Java heap for this run. Default 16G.

.PARAMETER Overwrite
    Replace the program if this build was already imported (re-runs the whole analysis).

.EXAMPLE
    .\src\reader\ghidra\analyze-build.ps1 -GhidraDir <GHIDRA_DIR>
    .\src\reader\ghidra\analyze-build.ps1 -Build 211604 -Overwrite
#>
[CmdletBinding()]
param(
    [int]    $Build = 0,
    [string] $GhidraDir = $env:GHIDRA_INSTALL_DIR,
    [string] $MaxMem = '16G',
    [switch] $Overwrite
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'BwGhidra.psm1') -Force

$target = Get-BwBuild $Build
$arguments = @(
    '-import', "`"$($target.Exe)`"",
    '-scriptPath', "`"$((Get-BwPaths).Scripts)`"", '-preScript', 'BwPreAnalysis.java'
)
if ($Overwrite) { $arguments += '-overwrite' }

"Analysing build $($target.Id) (research\builds\$($target.Folder)) with a $MaxMem heap. Started $(Get-Date -Format 'yyyy-MM-dd HH:mm')."
$run = Invoke-BwHeadless -GhidraDir $GhidraDir -ProjectFolder $target.Id -LogName "analyze_$($target.Id)" `
    -Arguments $arguments -MaxMem $MaxMem

# ---- Judge the result from the log -----------------------------------------------------------------------------
$failures = @($run.Failures) + @(
    'REPORT: Import failed', 'REPORT: Save failed', 'REPORT: Analysis timed out', 'REPORT: Discarded file import',
    'REPORT: Found conflicting program file' | Where-Object { $run.Log.Contains($_) })
if (-not $run.ScriptLog.Contains('BwPreAnalysis: disabled')) { $failures += 'the pre-script BwPreAnalysis.java did not run' }
$ok = $run.Log.Contains('REPORT: Analysis succeeded for file') -and $run.Log.Contains('REPORT: Save succeeded for')

'Finished after {0:hh\:mm\:ss} (exit code {1}). Log: {2}' -f $run.Elapsed, $run.ExitCode, $run.LogPath
if ($failures -or -not $ok) {
    if ($run.Log.Contains('REPORT: Found conflicting program file')) { 'Build already imported: use -Overwrite to analyse it again.' }
    throw ('Ghidra analysis FAILED for build {0}: {1}.' -f $target.Id,
           $(if ($failures) { $failures -join '; ' } else { 'no "Analysis succeeded" / "Save succeeded" in the log' }))
}
"OK: /$($target.Id)/Gw2-64.exe analysed and saved in research\ghidra\$((Get-BwPaths).Project).gpr"

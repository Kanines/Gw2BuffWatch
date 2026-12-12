# Shared plumbing for running Ghidra headless on the project research\ghidra\Gw2.
# Used by analyze-build.ps1 (import + auto-analysis) and run-script.ps1 (run one of scripts\*.java on a build).

$script:Paths = [pscustomobject]@{
    Repo    = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
    Scripts = Join-Path $PSScriptRoot 'scripts'
    Project = 'Gw2'
}
$script:Paths | Add-Member Builds (Join-Path $script:Paths.Repo 'research\builds')
$script:Paths | Add-Member Ghidra (Join-Path $script:Paths.Repo 'research\ghidra')
$script:Paths | Add-Member Logs   (Join-Path $script:Paths.Repo 'research\ghidra\logs')

function Get-BwPaths { $script:Paths }

# The analyzeHeadless launcher of a Ghidra install (-GhidraDir, or the GHIDRA_INSTALL_DIR environment variable).
function Get-BwHeadless([string] $GhidraDir) {
    if (-not $GhidraDir) { throw 'Ghidra folder unknown: pass -GhidraDir or set the GHIDRA_INSTALL_DIR environment variable.' }
    $headless = Join-Path $GhidraDir 'support\analyzeHeadless.bat'
    if (-not (Test-Path $headless)) { throw "Not a Ghidra folder (no support\analyzeHeadless.bat): $GhidraDir" }
    $headless
}

# An archived build: research\builds\<build ID>_<link date>\Gw2-64.exe. Build 0 = the newest one.
function Get-BwBuild([int] $Build = 0) {
    $archived = Get-ChildItem $script:Paths.Builds -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^(\d+)_\d{4}-\d{2}-\d{2}$' -and (Test-Path (Join-Path $_.FullName 'Gw2-64.exe')) } |
        Sort-Object { [int]($_.Name -split '_')[0] }
    if (-not $archived) { throw 'No archived builds in research\builds. Run src\reader\tools\archive-build.ps1 first.' }
    $folder = if ($Build) { $archived | Where-Object { $_.Name -like "${Build}_*" } | Select-Object -Last 1 }
              else { $archived | Select-Object -Last 1 }
    if (-not $folder) { throw "Build $Build is not archived in research\builds." }
    [pscustomobject]@{
        Id     = [int]($folder.Name -split '_')[0]
        Folder = $folder.Name
        Exe    = Join-Path $folder.FullName 'Gw2-64.exe'
    }
}

# Runs analyzeHeadless on the project with the given arguments (project location/name are added here, as are
# -log and -scriptlog). Returns the exit code, duration and the text of both logs. Ghidra's exit code is 0 even when
# it aborts, so callers must judge the result from the logs; Failures already lists the generic error markers.
function Invoke-BwHeadless {
    param(
        [Parameter(Mandatory)] [string]   $GhidraDir,
        [Parameter(Mandatory)] [string]   $ProjectFolder,   # folder inside the project, e.g. "211604"
        [Parameter(Mandatory)] [string]   $LogName,         # e.g. "analyze_211604" -> logs\analyze_211604.log
        [Parameter(Mandatory)] [string[]] $Arguments,
        [string] $MaxMem = '16G'
    )
    $headless = Get-BwHeadless $GhidraDir
    $paths = $script:Paths

    # Ghidra keeps <project>.lock (and .lock~) while the project is open. A run that was killed leaves them behind.
    $lock = Join-Path $paths.Ghidra "$($paths.Project).lock"
    if (Test-Path $lock) {
        $ghidraRunning = Get-CimInstance Win32_Process -Filter "Name='java.exe' OR Name='javaw.exe'" |
            Where-Object { $_.CommandLine -match 'ghidra' }
        if ($ghidraRunning) {
            throw "The Ghidra project is locked ($($paths.Project).lock) and Ghidra is running: close it, or wait for the other run to finish."
        }
        Remove-Item $lock, "$lock~" -Force -ErrorAction SilentlyContinue
        Write-Host 'Removed a stale project lock left by an interrupted run (no Ghidra process is running).'
    }

    New-Item -ItemType Directory -Force $paths.Logs | Out-Null
    $log       = Join-Path $paths.Logs "$LogName.log"
    $scriptLog = Join-Path $paths.Logs "$LogName.script.log"
    $stdout    = Join-Path $paths.Logs "$LogName.stdout.txt"
    $stderr    = Join-Path $paths.Logs "$LogName.stderr.txt"

    # Ghidra appends to an existing log, and the verdict reads the whole log: keep earlier runs' logs under a
    # timestamped name, e.g. analyze_211604.20261212-171950.log.
    foreach ($file in $log, $scriptLog, $stdout, $stderr) {
        if (Test-Path $file) {
            $stamp = (Get-Item $file).LastWriteTime.ToString('yyyyMMdd-HHmmss')
            Rename-Item $file ('{0}.{1}{2}' -f [IO.Path]::GetFileNameWithoutExtension($file), $stamp, [IO.Path]::GetExtension($file))
        }
    }

    $allArguments = @("`"$($paths.Ghidra)`"", "$($paths.Project)/$ProjectFolder") + $Arguments +
                    @('-log', "`"$log`"", '-scriptlog', "`"$scriptLog`"")

    $savedEnv = @{ Mem = $env:GHIDRA_HEADLESS_MAXMEM; Opts = $env:GHIDRA_HEADLESS_JAVA_OPTIONS }
    try {
        $env:GHIDRA_HEADLESS_MAXMEM = $MaxMem
        # The launcher limits garbage collection to 2 threads (meant for many parallel instances); one big run
        # benefits from more. The JVM uses the last value given.
        $env:GHIDRA_HEADLESS_JAVA_OPTIONS = '-XX:ParallelGCThreads=8 -XX:CICompilerCount=4'
        $timer = [Diagnostics.Stopwatch]::StartNew()
        $process = Start-Process -FilePath $headless -ArgumentList $allArguments -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput $stdout -RedirectStandardError $stderr
        $timer.Stop()
    } finally {
        $env:GHIDRA_HEADLESS_MAXMEM = $savedEnv.Mem
        $env:GHIDRA_HEADLESS_JAVA_OPTIONS = $savedEnv.Opts
    }

    # "$(...)": Get-Content -Raw returns $null (not '') for an empty file, e.g. a script log when no script ran.
    $logText    = if (Test-Path $log) { "$(Get-Content $log -Raw)" } else { '' }
    $scriptText = if (Test-Path $scriptLog) { "$(Get-Content $scriptLog -Raw)" } else { '' }
    $failures = @('OutOfMemoryError', 'Abort due to Headless analyzer error', 'REPORT SCRIPT ERROR') |
        Where-Object { $logText.Contains($_) -or $scriptText.Contains($_) }

    [pscustomobject]@{
        ExitCode  = $process.ExitCode
        Elapsed   = $timer.Elapsed
        Log       = $logText
        ScriptLog = $scriptText
        LogPath   = "research\ghidra\logs\$LogName.log"
        Failures  = @($failures)
    }
}

Export-ModuleMember -Function Get-BwPaths, Get-BwHeadless, Get-BwBuild, Invoke-BwHeadless

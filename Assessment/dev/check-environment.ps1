<#
.SYNOPSIS
Checks the local Relic Rush development tools using the untouched course samples.
.EXAMPLE
pwsh -NoProfile -File ./dev/check-environment.ps1
.EXAMPLE
pwsh -NoProfile -File ./dev/check-environment.ps1 -SwiplPath 'C:/tools/swipl/bin/swipl.exe' -PyperplanPath 'C:/tools/venv/Scripts/pyperplan.exe'
#>
[CmdletBinding()]
param(
    [string] $SwiplPath = 'swipl',
    [string] $PyperplanPath = 'pyperplan'
)

$ErrorActionPreference = 'Stop'

function Find-Tool([string] $Name, [string] $ParameterName) {
    $tool = Get-Command -Name $Name -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($null -eq $tool) {
        Write-Warning "Cannot find '$Name'. Put it on PATH or pass -$ParameterName."
        return
    }
    $tool.Source
}

$swipl = Find-Tool $SwiplPath 'SwiplPath'
$pyperplan = Find-Tool $PyperplanPath 'PyperplanPath'
if (-not $swipl -or -not $pyperplan) {
    exit 1
}

& $swipl --version
if ($LASTEXITCODE -ne 0) {
    throw 'SWI-Prolog did not start successfully.'
}

$root = Split-Path -Parent $PSScriptRoot
$samples = @('pyperplan_runner.pl', 'domain.1.pddl', 'problem.1.pddl')
foreach ($sample in $samples) {
    if (-not (Test-Path -LiteralPath (Join-Path $root $sample) -PathType Leaf)) {
        throw "Course sample missing: $sample"
    }
}

# Pyperplan writes a .soln file beside the problem. Use a fresh directory on every run.
$scratch = Join-Path ([System.IO.Path]::GetTempPath()) ('relic-rush-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
try {
    foreach ($sample in $samples) {
        Copy-Item -LiteralPath (Join-Path $root $sample) -Destination $scratch
    }

    Push-Location -LiteralPath $scratch
    try {
        $goal = "current_prolog_flag(argv, [Planner]), run_pyperplan_soln(Planner, 'domain.1.pddl', 'problem.1.pddl', Plan), Plan = [_|_], maplist(writeln, Plan)"
        & $swipl -q -f none -s pyperplan_runner.pl -g $goal -t halt -- $pyperplan
        if ($LASTEXITCODE -ne 0) {
            throw 'The course planner sample did not produce a non-empty plan.'
        }
    } finally {
        Pop-Location
    }
} finally {
    foreach ($file in ($samples + 'problem.1.pddl.soln')) {
        $path = Join-Path $scratch $file
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            Remove-Item -LiteralPath $path
        }
    }
    if (-not (Get-ChildItem -LiteralPath $scratch -Force)) {
        Remove-Item -LiteralPath $scratch
    }
}

Write-Output 'PASS: SWI-Prolog invoked Pyperplan and parsed the course sample plan.'

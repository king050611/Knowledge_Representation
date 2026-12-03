<#
.SYNOPSIS
Runs the existing fixed scenarios and seeded 1v1 trials before V2.4 changes.
.DESCRIPTION
Local development utility. Keep it outside the assessment submission.
.EXAMPLE
./dev/check-v24-baseline.ps1 -SwiplPath 'C:/tools/swipl/bin/swipl.exe'
#>
[CmdletBinding()]
param(
    [string] $SwiplPath = 'swipl',
    [string] $PythonPath = 'python',
    [ValidateSet('classic', 'dungeon')]
    [string] $Profile = 'dungeon',
    [ValidateRange(1, 2147483647)]
    [int] $Seeds = 10
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$swipl = (Get-Command $SwiplPath -CommandType Application | Select-Object -First 1).Source
$python = (Get-Command $PythonPath -CommandType Application | Select-Object -First 1).Source
$suites = @(Get-ChildItem -LiteralPath (Join-Path $root 'tests') -Filter 'test_*.pl' -File |
    Sort-Object Name)
if (-not $suites) {
    throw 'No PlUnit suites found under tests/.'
}

$suiteArgs = @('-q', '-f', 'none')
foreach ($suite in $suites) {
    $suiteArgs += '-s', $suite.FullName
}
$suiteArgs += '-g', 'run_tests', '-t', 'halt'

Write-Host "Fixed scenarios and regression tests ($($suites.Count) suites)"
& $swipl @suiteArgs
if ($LASTEXITCODE -ne 0) {
    throw "PlUnit failed with exit code $LASTEXITCODE."
}

Write-Host "Seeded 1v1 baseline ($Profile, BFS, seeds 1–$Seeds per opponent)"
$trials = Join-Path $root 'tests/agent_trials.py'
& $python -B $trials --project $root --swipl $swipl --profile $Profile --audit --seeds $Seeds
if ($LASTEXITCODE -ne 0) {
    throw "Seeded trials failed with exit code $LASTEXITCODE."
}

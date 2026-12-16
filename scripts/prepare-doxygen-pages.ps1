[CmdletBinding()]
param(
    [string]$DoxygenOutputDirectory,
    [string]$OutputDirectory,
    [string]$WarningReportDirectory,
    [string]$DoxygenExecutable = "doxygen"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot ".."))

if (-not $DoxygenOutputDirectory) {
    $DoxygenOutputDirectory = Join-Path $repoRoot "build/doxygen"
}

if (-not $OutputDirectory) {
    $OutputDirectory = Join-Path $repoRoot "build/pages"
}

if (-not $WarningReportDirectory) {
    $WarningReportDirectory = Join-Path $repoRoot "doc"
}

$devices = @(Get-ChildItem -LiteralPath $DoxygenOutputDirectory -Directory |
    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName "html/index.html") } |
    Select-Object -ExpandProperty Name)

if ($devices.Count -eq 0) {
    throw "No Doxygen HTML output found under $DoxygenOutputDirectory (expected <Device>/html/index.html)"
}

if (Test-Path -LiteralPath $OutputDirectory) {
    Remove-Item -LiteralPath $OutputDirectory -Recurse -Force
}

node (Join-Path $PSScriptRoot "merge-device-manuals.mjs") --source $DoxygenOutputDirectory --output $OutputDirectory
if ($LASTEXITCODE -ne 0) {
    throw "Merging device manuals failed with exit code $LASTEXITCODE"
}

& (Join-Path $PSScriptRoot "add-release-versions.ps1") -SiteDirectory $OutputDirectory -DoxygenExecutable $DoxygenExecutable

foreach ($device in $devices) {
    $reportPath = Join-Path $WarningReportDirectory "doxygen-warnings-report-$device.md"
    if (Test-Path -LiteralPath $reportPath) {
        Copy-Item -LiteralPath $reportPath -Destination (Join-Path $OutputDirectory (Split-Path -Leaf $reportPath)) -Force
    }
}

Write-Host "Prepared GitHub Pages artifact at $OutputDirectory"
Write-Host "Devices: $($devices -join ', ')"

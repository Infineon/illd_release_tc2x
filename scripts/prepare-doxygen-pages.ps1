[CmdletBinding()]
param(
    [string]$DoxygenOutputDirectory,
    [string]$OutputDirectory,
    [string]$WarningReportPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot ".."))

function Copy-DirectoryContent {
    param(
        [Parameter(Mandatory = $true)][string]$SourceDirectory,
        [Parameter(Mandatory = $true)][string]$DestinationDirectory
    )

    New-Item -ItemType Directory -Force -Path $DestinationDirectory | Out-Null
    Get-ChildItem -LiteralPath $SourceDirectory -Force | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination $DestinationDirectory -Recurse -Force
    }
}

function Get-ReleaseVersion {
    # Same source as build-doxygen.ps1, so the page version and folder name always agree
    $headerPath = Get-ChildItem -LiteralPath (Join-Path $repoRoot "src") -Recurse -Filter "IfxLldVersion.h" -File -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
    if ($headerPath) {
        $major    = (Select-String -LiteralPath $headerPath -Pattern "IFX_LLD_VERSION_MAJOR\s+(\d+)" | Select-Object -First 1).Matches[0].Groups[1].Value
        $minor    = (Select-String -LiteralPath $headerPath -Pattern "IFX_LLD_VERSION_MINOR\s+(\d+)" | Select-Object -First 1).Matches[0].Groups[1].Value
        $revision = (Select-String -LiteralPath $headerPath -Pattern "IFX_LLD_VERSION_REVISION\s+(\d+)" | Select-Object -First 1).Matches[0].Groups[1].Value
        return "V$major.$minor.$revision"
    }

    $readmePath = Join-Path $repoRoot "README.md"
    if (Test-Path -LiteralPath $readmePath) {
        $versionMatch = Select-String -LiteralPath $readmePath -Pattern "iLLD Release version\s+(\S+)" | Select-Object -First 1
        if ($versionMatch) {
            return $versionMatch.Matches[0].Groups[1].Value
        }
    }

    return "V1.22.0"
}

function Get-VersionSlug {
    param([Parameter(Mandatory = $true)][string]$Version)

    $slug = $Version.ToLowerInvariant() -replace "[^a-z0-9.-]+", "-"
    return $slug.Trim("-".ToCharArray())
}

function Write-VersionManifest {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Version,
        [Parameter(Mandatory = $true)][string]$VersionSlug,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$RelativePrefix,
        # Device folder appended to each version path, e.g. "TC29B/"
        [AllowEmptyString()][string]$Subpath = ""
    )

    $manifest = [ordered]@{
        current = $Version
        versions = @(
            [ordered]@{
                label = "Latest"
                version = "latest"
                path = "$($RelativePrefix)latest/$Subpath"
            },
            [ordered]@{
                label = $Version
                version = $Version
                path = "$($RelativePrefix)$VersionSlug/$Subpath"
            }
        )
    }

    $manifest | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $Path -Encoding utf8
}

function Write-DeviceIndex {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string[]]$Devices,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$LinkPrefix,
        [Parameter(Mandatory = $true)][string]$Version
    )

    $links = ($Devices | ForEach-Object { "    <li><a href=`"$LinkPrefix$_/`">$_</a></li>" }) -join "`n"
    $html = @"
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>iLLD_TC2x Documentation</title>
</head>
<body>
  <h1>iLLD_TC2x Documentation</h1>
  <p>iLLD release $Version. Select a device:</p>
  <ul>
$links
  </ul>
</body>
</html>
"@

    Set-Content -LiteralPath $Path -Value $html -Encoding utf8
}

if (-not $DoxygenOutputDirectory) {
    $DoxygenOutputDirectory = Join-Path $repoRoot "build/doxygen"
}

if (-not $OutputDirectory) {
    $OutputDirectory = Join-Path $repoRoot "build/pages"
}

if (-not $WarningReportPath) {
    $WarningReportPath = Join-Path $repoRoot "doc/doxygen-warnings-report.md"
}

$deviceHtmlDirectories = @(Get-ChildItem -LiteralPath $DoxygenOutputDirectory -Directory -ErrorAction SilentlyContinue |
    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName "html/index.html") } |
    Sort-Object Name)

if ($deviceHtmlDirectories.Count -eq 0) {
    throw "No per-device Doxygen HTML (<device>/html/index.html) found under $DoxygenOutputDirectory"
}

if (Test-Path -LiteralPath $OutputDirectory) {
    Remove-Item -LiteralPath $OutputDirectory -Recurse -Force
}

$version = Get-ReleaseVersion
$versionSlug = Get-VersionSlug $version
$latestDirectory = Join-Path $OutputDirectory "latest"
$versionDirectory = Join-Path $OutputDirectory $versionSlug

$devices = @($deviceHtmlDirectories | ForEach-Object { $_.Name })

foreach ($deviceDirectory in $deviceHtmlDirectories) {
    $deviceName = $deviceDirectory.Name
    $htmlDirectory = Join-Path $deviceDirectory.FullName "html"
    $latestDeviceDirectory = Join-Path $latestDirectory $deviceName
    $versionDeviceDirectory = Join-Path $versionDirectory $deviceName

    Copy-DirectoryContent -SourceDirectory $htmlDirectory -DestinationDirectory $latestDeviceDirectory
    Copy-DirectoryContent -SourceDirectory $htmlDirectory -DestinationDirectory $versionDeviceDirectory

    # Device pages sit two levels below the Pages root (<version>/<device>/)
    Write-VersionManifest -Path (Join-Path $latestDeviceDirectory "versions.json") -Version $version -VersionSlug $versionSlug -RelativePrefix "../../" -Subpath "$deviceName/"
    Write-VersionManifest -Path (Join-Path $versionDeviceDirectory "versions.json") -Version $version -VersionSlug $versionSlug -RelativePrefix "../../" -Subpath "$deviceName/"
}

Write-VersionManifest -Path (Join-Path $OutputDirectory "versions.json") -Version $version -VersionSlug $versionSlug -RelativePrefix ""

if (Test-Path -LiteralPath $WarningReportPath) {
    Copy-Item -LiteralPath $WarningReportPath -Destination (Join-Path $OutputDirectory "doxygen-warnings-report.md") -Force
}

# Device chooser at the site root and inside each version folder
Write-DeviceIndex -Path (Join-Path $OutputDirectory "index.html") -Devices $devices -LinkPrefix "latest/" -Version $version
Write-DeviceIndex -Path (Join-Path $latestDirectory "index.html") -Devices $devices -LinkPrefix "" -Version $version
Write-DeviceIndex -Path (Join-Path $versionDirectory "index.html") -Devices $devices -LinkPrefix "" -Version $version
New-Item -ItemType File -Force -Path (Join-Path $OutputDirectory ".nojekyll") | Out-Null

Write-Host "Prepared GitHub Pages artifact at $OutputDirectory"
Write-Host "Latest documentation: $latestDirectory"
Write-Host "Versioned documentation: $versionDirectory"

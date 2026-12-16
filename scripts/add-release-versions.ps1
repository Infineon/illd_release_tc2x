[CmdletBinding()]
param([Parameter(Mandatory)][string]$SiteDirectory, [string]$DoxygenExecutable = 'doxygen', [long]$MaximumSiteBytes = 990000000)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot
$site = [IO.Path]::GetFullPath($SiteDirectory)
$devices = @(Get-ChildItem (Join-Path $site 'assets') -Directory | Select-Object -ExpandProperty Name)
if ($devices.Count -eq 0) { throw "No merged device manuals found under $site" }
$label = [regex]::Match((Get-Content (Join-Path $site "$($devices[0])_index.html") -Raw), 'data-current-version="([^"]+)"').Groups[1].Value
if ($label -notmatch '^V\d+\.\d+\.\d+$') { throw "Invalid current release: $label" }
$current = [version]$label.Substring(1)
$releases = @([pscustomobject]@{Version=$current; Directory=$site; Devices=$devices})
foreach ($device in $devices) {
    $entry = Get-Content (Join-Path $site "${device}_index.html") -Raw
    if (!$entry.Contains("data-current-version=`"$label`"")) { throw "Incorrect current manual for $device" }
}
if ((git -C $repo rev-parse --is-shallow-repository) -eq 'true') {
    # Default CI checkouts are shallow and omit tags; older manuals are rebuilt from them.
    git -C $repo fetch --quiet --depth=1 --tags origin
    if ($LASTEXITCODE) { Write-Warning 'Could not fetch release tags; publishing the current release only' }
}
$tags = @{}
foreach ($tag in (git -C $repo tag --list)) {
    if ($tag -match '^v(\d+)\.(\d+)\.(\d+)$' -or $tag -match '_TC2_V(\d+)_(\d+)_(\d+)$') {
        $tags[[version]"$($Matches[1]).$($Matches[2]).$($Matches[3])"] = $tag
    }
}
if ($LASTEXITCODE) { throw 'Could not enumerate release tags' }
$size = [long](Get-ChildItem $site -File | Measure-Object Length -Sum).Sum + [long](Get-ChildItem (Join-Path $site 'assets') -File -Recurse | Measure-Object Length -Sum).Sum
if ($size -gt $MaximumSiteBytes) { throw 'Current manual exceeds the Pages size budget' }
foreach ($version in ($tags.Keys | Sort-Object -Descending)) {
    if ($version -eq $current) { continue }
    $work = (New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ("tc2x-um-" + [guid]::NewGuid()))).FullName
    try {
        $archive = Join-Path $work 'source.tar'
        git -C $repo archive -o $archive $tags[$version] -- src README.md
        if ($LASTEXITCODE) { throw "Cannot export $($tags[$version])" }
        tar -xf $archive -C $work
        if ($LASTEXITCODE) { throw "Cannot extract $archive" }
        Copy-Item (Join-Path $repo 'Doxyfile') $work
        Copy-Item $PSScriptRoot $work -Recurse
        $null = New-Item -ItemType Directory (Join-Path $work 'doc')
        Copy-Item (Join-Path $repo 'doc/doxygen') (Join-Path $work 'doc') -Recurse
        $raw = Join-Path $work 'build/doxygen'
        $built = Join-Path $work 'build/pages'
        & (Join-Path $work 'scripts/build-doxygen.ps1') -OutputDirectory $raw -DisableGraphs -DoxygenExecutable $DoxygenExecutable
        node (Join-Path $work 'scripts/merge-device-manuals.mjs') --source $raw --output $built
        if ($LASTEXITCODE) { throw "Failed to package V$version" }
        $available = @(Get-ChildItem (Join-Path $built 'assets') -Directory | Select-Object -ExpandProperty Name)
        foreach ($device in $available) {
            if (!(Get-Content (Join-Path $built "${device}_index.html") -Raw).Contains("data-current-version=`"V$version`"")) { throw "Release tag/header mismatch: V$version $device" }
        }
        $bytes = (Get-ChildItem $built -File -Recurse | Measure-Object Length -Sum).Sum
        if ($size + $bytes -gt $MaximumSiteBytes) { Write-Warning "Omitting V$version and older tags: Pages size budget"; break }
        $dest = Join-Path $site "v$version"
        if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
        Move-Item $built $dest
        $size += $bytes
        $releases += [pscustomobject]@{Version=$version; Directory=$dest; Devices=$available}
    } finally { Remove-Item $work -Recurse -Force }
}

function Write-EntryRedirect($folder, $name, $target) {
    $null = [IO.Directory]::CreateDirectory($folder)
    [IO.File]::WriteAllText((Join-Path $folder $name), "<!doctype html><meta charset=utf-8><title>TC2xx User Manual</title><script>location.replace('$target'+location.search+location.hash)</script><noscript><meta http-equiv=refresh content='0;url=$target'></noscript><a href='$target'>Open manual</a>")
}
$ordered = @($releases | Sort-Object Version -Descending)
$latest = $ordered[0]
foreach ($name in (@('index.html') + @($devices | ForEach-Object { "${_}_index.html" }))) {
    Write-EntryRedirect (Join-Path $site "v$current") $name "../$name"
}
foreach ($name in (@('index.html') + @($latest.Devices | ForEach-Object { "${_}_index.html" }))) {
    Write-EntryRedirect (Join-Path $site 'latest') $name "../v$($latest.Version)/$name"
}
$selectorSource = Get-Content (Join-Path $repo 'doc/doxygen/version-selector.js') -Raw
foreach ($release in $releases) {
    $prefix = if ($release.Version -eq $current) { '' } else { '../' }
    foreach ($device in $release.Devices) {
        $entry = "${device}_index.html"
        $choices = @(if ($latest.Devices -contains $device) { @{label='Latest'; version='latest'; path="${prefix}latest/$entry"} })
        foreach ($other in $ordered) {
            if ($other.Devices -contains $device) { $choices += @{label="V$($other.Version)"; version="V$($other.Version)"; path="${prefix}v$($other.Version)/$entry"} }
        }
        $assetDirectory = Join-Path $release.Directory "assets/$device"
        $manifest = @{current="V$($release.Version)"; versions=$choices} | ConvertTo-Json -Depth 4
        Set-Content (Join-Path $assetDirectory 'versions.json') $manifest
        # Embedded so the menu also works from file://, where fetching versions.json is blocked.
        $compact = $manifest | ConvertFrom-Json | ConvertTo-Json -Depth 4 -Compress
        [IO.File]::WriteAllText((Join-Path $assetDirectory 'version-selector.js'), "document.currentScript.versionManifest = $compact;`n$selectorSource")
    }
}
Write-Host "Published versions in local artifact: $($ordered.Version -join ', ')"

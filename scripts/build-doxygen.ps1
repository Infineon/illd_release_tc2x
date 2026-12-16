[CmdletBinding()]
param(
    [string[]]$Device,
    [string]$ToolsDocPath,
    [string]$OutputDirectory,
    [string]$WarningReportDirectory,
    [string]$DoxygenExecutable = "doxygen",
    [switch]$DisableGraphs,
    [switch]$Clean
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot ".."))

function ConvertTo-DoxygenPath {
    param([Parameter(Mandatory = $true)][string]$Path)

    return ([System.IO.Path]::GetFullPath($Path) -replace "\\", "/")
}

function Join-DoxygenPathList {
    param([Parameter(Mandatory = $true)][string[]]$Paths)

    return (($Paths | ForEach-Object { ConvertTo-DoxygenPath $_ }) -join " ")
}

function ConvertTo-ReportPath {
    param([Parameter(Mandatory = $true)][string]$Path)

    if ([System.IO.Path]::IsPathRooted($Path)) {
        try {
            return ([System.IO.Path]::GetRelativePath($repoRoot, [System.IO.Path]::GetFullPath($Path)) -replace "\\", "/")
        }
        catch {
            return ($Path -replace "\\", "/")
        }
    }

    return ($Path -replace "\\", "/")
}

function ConvertTo-MarkdownCell {
    param([AllowNull()][string]$Text)

    if (-not $Text) {
        return ""
    }

    $cleanText = $Text -replace "`r?`n", " "
    return $cleanText.Replace("|", "\|")
}

function Get-DoxygenWarningSuggestion {
    param([Parameter(Mandatory = $true)][string]$Message)

    switch -Regex ($Message) {
        "found documented return type for .+ that does not return anything" {
            return "Remove or rewrite the return-value documentation for this void function, or change the function signature if a return value is intended."
        }
        "multiple use of section label '.+' while adding section" {
            return "Make section labels unique across the TC2xx documentation, for example by prefixing labels with the device or module name."
        }
        "Found non-existing group '.+' for the command '.+'" {
            return "Create the referenced Doxygen group with \defgroup or \addtogroup, or update the command to use an existing group id."
        }
        "Found unknown command '.+'" {
            return "Replace the unsupported Doxygen command with a supported command or define it as an alias in the Doxygen configuration."
        }
        "Unsupported xml/html tag .+ found" {
            return "Escape the tag-like text or replace it with supported HTML/Doxygen markup."
        }
        "Found recursive @copybrief or @copydoc relation" {
            return "Break the recursive @copybrief/@copydoc chain by pointing to a concrete documented symbol or writing the brief text directly."
        }
        "end of file while inside a group" {
            return "Add the missing group-closing command near the end of the file, usually @} or \} depending on the surrounding comment style."
        }
        "unbalanced grouping commands" {
            return "Balance Doxygen group open and close commands in this file; check nearby \defgroup, \addtogroup, @{, and @} usage."
        }
        "Refusing to add group .+ to itself" {
            return "Remove the self-referencing group membership or move the nested content into a distinct child group."
        }
        "argument '.+' of command @param is not found in the argument list" {
            return "Rename or remove the @param entry so it matches the function signature exactly."
        }
        "image file .+ is not found in IMAGE_PATH" {
            return "Add the image to doc/doxygen/common/images or update IMAGE_PATH/image references to the correct location."
        }
        "explicit link request to '.+' could not be resolved" {
            return "Correct the explicit link target, add the missing Doxygen anchor/group, or remove the link if the target is not generated."
        }
        "unable to resolve reference to '.+' for \\ref command" {
            return "Correct the \ref target, add the missing anchor/group, or include the file that defines the referenced item."
        }
        default {
            return "Inspect the nearby Doxygen comment and align the command, link target, or documented API contract with the generated symbol."
        }
    }
}

function New-DoxygenWarningReport {
    param(
        [Parameter(Mandatory = $true)][string]$LogPath,
        [Parameter(Mandatory = $true)][string]$ReportPath,
        [Parameter(Mandatory = $true)][string]$Version
    )

    $warnings = @()
    if (Test-Path -LiteralPath $LogPath) {
        foreach ($warningLine in (Get-Content -LiteralPath $LogPath)) {
            if ($warningLine -notmatch "warning:") {
                continue
            }

            if ($warningLine -match "^(?<file>.+?):(?<line>\d+):\s*(?:warning:\s*)?(?<message>.*)$") {
                $warningMessage = $Matches.message.Trim()
                $warnings += [pscustomobject]@{
                    File       = ConvertTo-ReportPath $Matches.file
                    Line       = $Matches.line
                    Message    = $warningMessage
                    Suggestion = Get-DoxygenWarningSuggestion $warningMessage
                }
            }
            else {
                $warnings += [pscustomobject]@{
                    File       = ""
                    Line       = ""
                    Message    = $warningLine.Trim()
                    Suggestion = Get-DoxygenWarningSuggestion $warningLine
                }
            }
        }
    }

    $reportLines = @(
        "# Doxygen Warning Report",
        "",
        "Generated by ``scripts/build-doxygen.ps1`` from the repository-local Doxygen configuration.",
        "",
        "- iLLD version: ``$Version``",
        "- Warning log: ``$(ConvertTo-ReportPath $LogPath)``",
        "- Total warnings: ``$($warnings.Count)``",
        "",
        "## Summary",
        ""
    )

    if ($warnings.Count -eq 0) {
        $reportLines += "No Doxygen warnings were reported."
    }
    else {
        $reportLines += "| Count | Suggested fix |"
        $reportLines += "| ---: | --- |"

        foreach ($group in ($warnings | Group-Object Suggestion | Sort-Object Count -Descending)) {
            $reportLines += "| $($group.Count) | $(ConvertTo-MarkdownCell $group.Name) |"
        }

        $reportLines += ""
        $reportLines += "## All Warnings"
        $reportLines += ""
        $reportLines += "| # | File | Line | Warning | Suggested fix |"
        $reportLines += "| ---: | --- | ---: | --- | --- |"

        $warningIndex = 0
        foreach ($warning in $warnings) {
            $warningIndex++
            $reportLines += "| $warningIndex | $(ConvertTo-MarkdownCell $warning.File) | $(ConvertTo-MarkdownCell $warning.Line) | $(ConvertTo-MarkdownCell $warning.Message) | $(ConvertTo-MarkdownCell $warning.Suggestion) |"
        }
    }

    New-Item -ItemType Directory -Force -Path ([System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($ReportPath))) | Out-Null
    Set-Content -LiteralPath $ReportPath -Value $reportLines -Encoding utf8
}

if (-not $ToolsDocPath) {
    $repoToolsDocPath = Join-Path $repoRoot "doc"

    if (Test-Path -LiteralPath (Join-Path $repoToolsDocPath "doxygen/iLLD_Aurix.cfg")) {
        $ToolsDocPath = $repoToolsDocPath
    }
    else {
        throw "Could not find repository-local Doxygen tooling at doc/doxygen/iLLD_Aurix.cfg."
    }
}

$toolsDoxygenPath = Join-Path $ToolsDocPath "doxygen"
$sharedConfigPath = Join-Path $toolsDoxygenPath "iLLD_Aurix.cfg"

if (-not (Test-Path -LiteralPath $sharedConfigPath)) {
    throw "Doxygen config not found: $sharedConfigPath"
}

if (-not $OutputDirectory) {
    $OutputDirectory = Join-Path $repoRoot "build/doxygen"
}

if (-not $WarningReportDirectory) {
    $WarningReportDirectory = Join-Path $repoRoot "doc"
}

# TC2x layout: src/<Device>/BaseSw/{iLLD/<Device>, Infra, Service}, one package per device
$srcPath = Join-Path $repoRoot "src"
$available = @(Get-ChildItem -LiteralPath $srcPath -Directory |
    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName "BaseSw/iLLD/$($_.Name)") } |
    Select-Object -ExpandProperty Name)

if ($available.Count -eq 0) {
    throw "No device packages found under $srcPath"
}

$devices = $available
if ($Device) {
    $devices = @(foreach ($name in $Device) {
        $match = $available | Where-Object { $_ -ieq $name } | Select-Object -First 1
        if (-not $match) {
            throw "Device '$name' not found. Available: $($available -join ', ')"
        }
        $match
    })
}

function Get-DeviceVersion {
    param([Parameter(Mandatory = $true)][string]$LldPath)

    $versionHeaderPath = Join-Path $LldPath "Tricore/IfxLldVersion.h"
    if (Test-Path -LiteralPath $versionHeaderPath) {
        $text = [System.IO.File]::ReadAllText($versionHeaderPath)
        $parts = foreach ($key in "MAJOR", "MINOR", "REVISION") {
            if ($text -match "IFX_LLD_VERSION_$key\s+(\d+)") { $Matches[1] } else { "0" }
        }
        return "V" + ($parts -join ".")
    }

    $readmePath = Join-Path $repoRoot "README.md"
    if (Test-Path -LiteralPath $readmePath) {
        $versionMatch = Select-String -LiteralPath $readmePath -Pattern "iLLD Release version:?\s*(V[\d.]+)" | Select-Object -First 1
        if ($versionMatch) {
            return $versionMatch.Matches[0].Groups[1].Value
        }
    }

    return "V0.0.0"
}

$haveDot = (-not $DisableGraphs) -and [bool](Get-Command dot -ErrorAction SilentlyContinue)
$doxyfilePath = Join-Path $repoRoot "Doxyfile"
$noise = "obsolete|ALIASES|To avoid this warning|CLASS_GRAPH"
$built = @()

foreach ($dev in $devices) {
    $librariesPath = Join-Path $srcPath "$dev/BaseSw"
    $lldPath       = Join-Path $librariesPath "iLLD/$dev"
    $infraPath     = Join-Path $librariesPath "Infra"
    $servicePath   = Join-Path $librariesPath "Service"
    $version       = Get-DeviceVersion -LldPath $lldPath

    $deviceOutput = Join-Path $OutputDirectory $dev
    $warningLog   = Join-Path $deviceOutput "doxygen-warnings.log"
    $reportPath   = Join-Path $WarningReportDirectory "doxygen-warnings-report-$dev.md"

    if ($Clean -and (Test-Path -LiteralPath $deviceOutput)) {
        Remove-Item -LiteralPath $deviceOutput -Recurse -Force
    }

    New-Item -ItemType Directory -Force -Path $deviceOutput | Out-Null

    $env:CFG_PATH              = ConvertTo-DoxygenPath $toolsDoxygenPath
    $env:ILLD_COMMON_FILES     = ConvertTo-DoxygenPath ([System.IO.Path]::Combine($toolsDoxygenPath, "common"))
    $env:ILLD_DOXYGEN_DST      = ConvertTo-DoxygenPath $deviceOutput
    $env:ILLD_DOXYGEN_WARN_LOG = ConvertTo-DoxygenPath $warningLog
    $env:ILLD_DUT_SRC_FILES    = Join-DoxygenPathList @($lldPath)
    $env:ILLD_EXCLUDE_DIR      = ""
    $env:ILLD_EXCLUDE_PATTERN  = "*/.git/* */build/* */_Reg/* */_RegInternal/* */Sfr/* */_PinMap/*"
    $env:ILLD_HAVE_DOT         = if ($haveDot) { "YES" } else { "NO" }
    $env:ILLD_INFRA            = if (Test-Path -LiteralPath $infraPath)   { Join-DoxygenPathList @($infraPath) }   else { "" }
    $env:ILLD_LOGO             = ConvertTo-DoxygenPath ([System.IO.Path]::Combine($toolsDoxygenPath, "common", "images", "infineon_logo.png"))
    $env:ILLD_SRVSW            = if (Test-Path -LiteralPath $servicePath) { Join-DoxygenPathList @($servicePath) } else { "" }
    $env:ILLD_SSW              = ""
    $env:ILLD_STRIP_PATH       = ConvertTo-DoxygenPath $librariesPath
    $env:ILLD_VERSION          = $version
    $env:VERIF_DUT             = $dev
    $env:VERIF_LLD             = ConvertTo-DoxygenPath $lldPath

    Write-Host "Generating Doxygen documentation for $dev iLLD $version (Graphviz dot: $env:ILLD_HAVE_DOT)"

    # The Doxyfile uses a repo-relative @INCLUDE, so run from the repo root.
    Push-Location $repoRoot
    try {
        & $DoxygenExecutable $doxyfilePath 2>&1 |
            ForEach-Object { "$_" } |
            Where-Object { $_ -match "error" -and $_ -notmatch $noise } |
            ForEach-Object { Write-Host $_ }
        $doxygenExitCode = $LASTEXITCODE
    }
    finally {
        Pop-Location
    }

    if ($doxygenExitCode -ne 0) {
        throw "Doxygen failed for $dev with exit code $doxygenExitCode"
    }

    $htmlIndexPath = [System.IO.Path]::Combine($deviceOutput, "html", "index.html")
    if (-not (Test-Path -LiteralPath $htmlIndexPath)) {
        throw "Doxygen completed but no HTML index was found at $htmlIndexPath"
    }

    New-DoxygenWarningReport -LogPath $warningLog -ReportPath $reportPath -Version $version

    $built += $htmlIndexPath
}

Write-Host ""
Write-Host "Doxygen HTML generated:"
$built | ForEach-Object { Write-Host "  $_" }
Write-Host "Doxygen warning reports generated in $WarningReportDirectory"

#requires -Version 5.1
<#
.SYNOPSIS
Builds the mod and packages only the release assets into a GitHub-release zip.

.DESCRIPTION
The zip contains a top-level ChunkBEMapFix-<version>/ folder with:
  - ChunkBEMapFix-<version>-forge-1.20.1.jar
  - README.md, LICENSE, CHANGELOG.md, docs/
  - SHA256SUMS.txt (sha256 of the jar)
It intentionally does NOT contain source files or build intermediates.
#>
[CmdletBinding()]
param(
    [string]$Libraries = "",
    [string]$JdkHome = "",
    [string]$Version = "1.0.1",
    [string]$MinecraftVersion = "1.20.1",
    [string]$ForgeVersion = "47.4.10",
    [switch]$SkipBuild
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.IO.Compression

$projectRoot = Split-Path -Parent $PSScriptRoot
if (-not $SkipBuild) {
    & (Join-Path $PSScriptRoot "build.ps1") -Libraries $Libraries -JdkHome $JdkHome -Version $Version -MinecraftVersion $MinecraftVersion -ForgeVersion $ForgeVersion
}

$jarName = "ChunkBEMapFix-$Version-forge-$MinecraftVersion.jar"
$jarPath = Join-Path $projectRoot "dist\$jarName"
if (-not (Test-Path -LiteralPath $jarPath -PathType Leaf)) {
    throw "Built jar not found: $jarPath"
}

$stageName = "ChunkBEMapFix-$Version"
$releaseRoot = Join-Path $projectRoot "build\release"
$stage = Join-Path $releaseRoot $stageName
if (Test-Path -LiteralPath $releaseRoot) {
    Remove-Item -LiteralPath $releaseRoot -Recurse -Force
}
New-Item -ItemType Directory -Path $stage -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $stage "docs") -Force | Out-Null

Copy-Item -LiteralPath $jarPath -Destination (Join-Path $stage $jarName)
foreach ($file in @("README.md", "LICENSE", "CHANGELOG.md")) {
    Copy-Item -LiteralPath (Join-Path $projectRoot $file) -Destination (Join-Path $stage $file)
}
Copy-Item -Path (Join-Path $projectRoot "docs\*") -Destination (Join-Path $stage "docs") -Recurse -Force

$sha = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $stage $jarName)).Hash.ToLowerInvariant()
[IO.File]::WriteAllText(
    (Join-Path $stage "SHA256SUMS.txt"),
    "$sha  $jarName`n",
    [Text.Encoding]::ASCII
)

# Pin timestamps and sort entries. Write the archive entry names ourselves with
# forward slashes: Windows PowerShell 5.1's CreateFromDirectory writes backslash
# separators, which are not portable to some archive tools on Linux/macOS.
$fixed = [DateTimeOffset]::Parse("2026-01-01T00:00:00Z").UtcDateTime
Get-ChildItem -LiteralPath $stage -Recurse -Force | ForEach-Object {
    $_.LastWriteTimeUtc = $fixed
}

$zipPath = Join-Path $projectRoot "dist\ChunkBEMapFix-$Version-release.zip"
if (Test-Path -LiteralPath $zipPath) {
    Remove-Item -LiteralPath $zipPath -Force
}
$stageFull = (Resolve-Path -LiteralPath $stage).Path.TrimEnd('\', '/') + '\'
$zipStream = [IO.File]::Open($zipPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
try {
    $archive = New-Object IO.Compression.ZipArchive($zipStream, [IO.Compression.ZipArchiveMode]::Create, $false)
    try {
        $files = Get-ChildItem -LiteralPath $stage -Recurse -File | Sort-Object FullName
        foreach ($file in $files) {
            $relative = $file.FullName.Substring($stageFull.Length).Replace('\', '/')
            $entryName = "$stageName/$relative"
            $entry = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                $archive,
                $file.FullName,
                $entryName,
                [IO.Compression.CompressionLevel]::Optimal
            )
            # CreateEntryFromFile copies the file's already-pinned timestamp.
            # (Setting ZipArchiveEntry.LastWriteTime after opening an entry for
            # writing is not allowed in .NET Framework's Create mode.)
        }
    }
    finally {
        if ($null -ne $archive) { $archive.Dispose() }
    }
}
finally {
    $zipStream.Dispose()
}

$zipSha = (Get-FileHash -Algorithm SHA256 -LiteralPath $zipPath).Hash.ToLowerInvariant()
Write-Host ""
Write-Host "Release stage: $stage"
Write-Host "Release zip  : $zipPath"
Write-Host "Release SHA-256: $zipSha"

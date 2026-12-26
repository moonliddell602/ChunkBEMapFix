#requires -Version 5.1
<#
.SYNOPSIS
Builds the ChunkBEMapFix Forge 1.20.1 mod jar from source.

.DESCRIPTION
Compiles against the exact production SRG jar that a Forge 1.20.1 client
already downloads into its libraries folder. No network access, Gradle
distribution or Forge MCP setup is needed.

.PARAMETER Libraries
Minecraft launcher "libraries" directory containing net/minecraft/client
and net/minecraftforge. Defaults to $env:MC_LIBRARIES, then
%APPDATA%\.minecraft\libraries.

.PARAMETER JdkHome
JDK 17 home. Defaults to $env:JAVA_HOME, then javac/jar on PATH.

.PARAMETER Version
Mod version written into the jar name and manifest. Keep in sync with
src/main/resources/META-INF/mods.toml.

.PARAMETER MinecraftVersion
Minecraft version written into the jar name. Defaults to 1.20.1.

.PARAMETER ForgeVersion
Forge version whose libraries are used for compilation. Defaults to 47.4.10.
#>
[CmdletBinding()]
param(
    [string]$Libraries = "",
    [string]$JdkHome = "",
    [string]$Version = "1.0.1",
    [string]$MinecraftVersion = "1.20.1",
    [string]$ForgeVersion = "47.4.10",
    [switch]$SkipVerify
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$projectRoot = Split-Path -Parent $PSScriptRoot

if ([string]::IsNullOrWhiteSpace($Libraries)) {
    if (-not [string]::IsNullOrWhiteSpace($env:MC_LIBRARIES)) {
        $Libraries = $env:MC_LIBRARIES
    }
    elseif (-not [string]::IsNullOrWhiteSpace($env:APPDATA)) {
        $Libraries = Join-Path $env:APPDATA ".minecraft\libraries"
    }
    else {
        throw "Pass -Libraries <Minecraft libraries folder>."
    }
}
if (-not (Test-Path -LiteralPath $Libraries -PathType Container)) {
    throw "Minecraft libraries folder not found: $Libraries"
}
$libRoot = (Resolve-Path -LiteralPath $Libraries).Path

function Resolve-JdkTool {
    param([Parameter(Mandatory = $true)][string]$Name)

    $candidates = @()
    foreach ($jdkCandidateHome in @($JdkHome, $env:JAVA_HOME)) {
        if (-not [string]::IsNullOrWhiteSpace($jdkCandidateHome)) {
            $candidates += (Join-Path (Join-Path $jdkCandidateHome "bin") "$Name.exe")
            $candidates += (Join-Path (Join-Path $jdkCandidateHome "bin") $Name)
        }
    }
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if ($null -ne $cmd) {
        $candidates += $cmd.Source
    }
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return $candidate
        }
    }
    throw "Cannot find $Name. Install JDK 17 or pass -JdkHome <JDK 17 home>."
}

$javac = Resolve-JdkTool -Name "javac"
$jarTool = Resolve-JdkTool -Name "jar"
$javaVersionText = ((& $javac -version 2>&1) | Out-String).Trim()
if ($LASTEXITCODE -ne 0) {
    throw "javac -version failed: $javaVersionText"
}
if ($javaVersionText -notmatch '^javac 17\.') {
    throw "JDK 17 is required, found: $javaVersionText"
}
Write-Host "Using $javaVersionText"

# Exact libraries used by the tested Forge 1.20.1 production client.
# Update these patterns only after re-testing against the new libraries.
$libraryPatterns = @(
    "net\minecraft\client\1.20.1-*\client-1.20.1-*-srg.jar",
    "net\minecraftforge\forge\1.20.1-$ForgeVersion\forge-1.20.1-$ForgeVersion-universal.jar",
    "net\minecraftforge\javafmllanguage\1.20.1-$ForgeVersion\javafmllanguage-1.20.1-$ForgeVersion.jar",
    "net\minecraftforge\fmlcore\1.20.1-$ForgeVersion\fmlcore-1.20.1-$ForgeVersion.jar",
    "org\spongepowered\mixin\0.8.5\mixin-0.8.5.jar",
    "com\google\guava\guava\31.0.1-jre\guava-31.0.1-jre.jar",
    "com\mojang\logging\1.1.1\logging-1.1.1.jar",
    "org\slf4j\slf4j-api\2.0.*\slf4j-api-2.0.*.jar"
)

$resolvedJars = @()
foreach ($pattern in $libraryPatterns) {
    $found = @(
        Get-ChildItem -Path (Join-Path $libRoot $pattern) -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notmatch '-(sources|javadoc)\.jar$' } |
            Sort-Object FullName
    )
    if ($found.Count -eq 0) {
        throw "Missing library matching '$pattern' under $libRoot. Point -Libraries at a Forge 1.20.1 libraries folder."
    }
    # If several patch versions exist, take the lexicographically last one.
    $picked = $found[-1].FullName
    $resolvedJars += $picked
    Write-Host "  lib: $picked"
}

$buildDir = Join-Path $projectRoot "build"
$classesDir = Join-Path $buildDir "classes"
if (Test-Path -LiteralPath $buildDir) {
    Remove-Item -LiteralPath $buildDir -Recurse -Force
}
New-Item -ItemType Directory -Path $classesDir -Force | Out-Null

# Resources are packaged verbatim at the jar root.
Copy-Item -Path (Join-Path $projectRoot "src\main\resources\*") -Destination $classesDir -Recurse -Force

$javaFiles = @(
    Get-ChildItem -LiteralPath (Join-Path $projectRoot "src\main\java") -Recurse -File -Filter "*.java" |
        Sort-Object FullName |
        ForEach-Object { $_.FullName }
)
if ($javaFiles.Count -eq 0) {
    throw "No Java source files found."
}

$classpath = $resolvedJars -join [IO.Path]::PathSeparator
[IO.File]::WriteAllText(
    (Join-Path $buildDir "compile-classpath.txt"),
    $classpath + [Environment]::NewLine,
    [Text.UTF8Encoding]::new($false)
)

Write-Host "Compiling $($javaFiles.Count) Java source file(s) for Java 17..."
& $javac --release 17 -parameters -proc:none -encoding UTF-8 -d $classesDir -cp $classpath @javaFiles
if ($LASTEXITCODE -ne 0) {
    throw "javac failed with exit code $LASTEXITCODE"
}

# Manifest must end with a newline and every line must stay under 72 bytes.
$manifestLines = @(
    "Manifest-Version: 1.0",
    "Specification-Title: chunkbemapfix",
    "Specification-Vendor: ChunkBEMapFix contributors",
    "Specification-Version: $Version",
    "Implementation-Title: ChunkBEMapFix",
    "Implementation-Version: $Version",
    "Implementation-Vendor: ChunkBEMapFix contributors",
    "MixinConfigs: chunkbemapfix.mixins.json"
)
$manifestPath = Join-Path $buildDir "MANIFEST.MF"
[IO.File]::WriteAllText(
    $manifestPath,
    (($manifestLines -join "`r`n") + "`r`n"),
    [Text.Encoding]::ASCII
)

$distDir = Join-Path $projectRoot "dist"
New-Item -ItemType Directory -Path $distDir -Force | Out-Null
$jarName = "ChunkBEMapFix-$Version-forge-$MinecraftVersion.jar"
$jarPath = Join-Path $distDir $jarName
if (Test-Path -LiteralPath $jarPath) {
    Remove-Item -LiteralPath $jarPath -Force
}

# --date pins every entry timestamp so repeated clean builds are byte-identical.
# -proc:none disables annotation processors: the mixin uses SRG names directly
# and intentionally has no refmap.
$fixedDate = "2026-01-01T00:00:00Z"
& $jarTool --create --file $jarPath --manifest $manifestPath "--date=$fixedDate" -C $classesDir .
if ($LASTEXITCODE -ne 0) {
    throw "jar failed with exit code $LASTEXITCODE"
}

if (-not $SkipVerify) {
    & (Join-Path $PSScriptRoot "verify.ps1") -Jar $jarPath -ExpectedVersion $Version
}

$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $jarPath).Hash.ToLowerInvariant()
Write-Host ""
Write-Host "Built: $jarPath"
Write-Host "SHA-256: $hash"

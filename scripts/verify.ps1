#requires -Version 5.1
<#
.SYNOPSIS
Validates the contents and metadata of a built ChunkBEMapFix jar.

.DESCRIPTION
Checks the exact entry list, manifest, mods.toml fields, mixin config JSON,
pack.mcmeta (pack_format 15 and a non-empty description), class file major
version (Java 17 = 61), required Mixin constant-pool entries, and optionally a
supplied SHA-256 digest. This is a static jar verification; the Forge runtime
injection test is documented in docs/VERIFICATION.md.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Jar,

    [string]$ExpectedVersion = "1.0.1",

    [string]$ExpectedSha256 = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.IO.Compression.FileSystem

$jarPath = (Resolve-Path -LiteralPath $Jar).Path
$actualSha = (Get-FileHash -Algorithm SHA256 -LiteralPath $jarPath).Hash.ToLowerInvariant()
if (-not [string]::IsNullOrWhiteSpace($ExpectedSha256)) {
    $wanted = $ExpectedSha256.Trim().ToLowerInvariant()
    if ($actualSha -ne $wanted) {
        throw "SHA-256 mismatch for $jarPath`: expected $wanted, got $actualSha"
    }
}

$entries = @{}
$zip = [IO.Compression.ZipFile]::OpenRead($jarPath)
try {
    foreach ($entry in $zip.Entries) {
        if ($entry.FullName.EndsWith("/")) {
            continue
        }
        $stream = $entry.Open()
        $memory = [IO.MemoryStream]::new()
        try {
            $stream.CopyTo($memory)
            $entries[$entry.FullName] = $memory.ToArray()
        }
        finally {
            $stream.Dispose()
            $memory.Dispose()
        }
    }
}
finally {
    $zip.Dispose()
}

$expectedEntries = @(
    "META-INF/MANIFEST.MF",
    "META-INF/mods.toml",
    "chunkbemapfix.mixins.json",
    "pack.mcmeta",
    "dev/chunkbemapfix/ChunkBEMapFix.class",
    "dev/chunkbemapfix/mixin/ChunkAccessMixin.class"
)
foreach ($name in $expectedEntries) {
    if (-not $entries.ContainsKey($name)) {
        throw "Jar is missing required entry: $name"
    }
}
foreach ($name in $entries.Keys) {
    if ($expectedEntries -notcontains $name) {
        throw "Unexpected entry in jar: $name"
    }
}

$utf8 = [Text.Encoding]::UTF8
$manifest = $utf8.GetString($entries["META-INF/MANIFEST.MF"])
$manifestNeedles = @(
    "Manifest-Version: 1.0",
    "Implementation-Title: ChunkBEMapFix",
    "Implementation-Version: $ExpectedVersion",
    "MixinConfigs: chunkbemapfix.mixins.json"
)
foreach ($needle in $manifestNeedles) {
    if ($manifest.IndexOf($needle, [StringComparison]::Ordinal) -lt 0) {
        throw "Manifest missing expected attribute: $needle"
    }
}

$toml = $utf8.GetString($entries["META-INF/mods.toml"])
$tomlPatterns = @(
    'modLoader\s*=\s*"javafml"',
    'loaderVersion\s*=\s*"\[47,\)"',
    'license\s*=\s*"MIT"',
    'modId\s*=\s*"chunkbemapfix"',
    ('version\s*=\s*"' + [regex]::Escape($ExpectedVersion) + '"'),
    'displayName\s*=\s*"Chunk BE Map Fix"',
    'modId\s*=\s*"forge"',
    'versionRange\s*=\s*"\[47,\)"',
    'modId\s*=\s*"minecraft"',
    'versionRange\s*=\s*"\[1\.20\.1,1\.20\.2\)"'
)
foreach ($pattern in $tomlPatterns) {
    if ($toml -notmatch $pattern) {
        throw "mods.toml failed validation pattern: $pattern"
    }
}
if ($toml -match 'example\.invalid|Local build') {
    throw "mods.toml still contains placeholder metadata."
}

$packJson = $utf8.GetString($entries["pack.mcmeta"])
try {
    $pack = $packJson | ConvertFrom-Json
}
catch {
    throw "pack.mcmeta is not valid JSON: $($_.Exception.Message)"
}
$packProperty = $pack.PSObject.Properties["pack"]
if ($null -eq $packProperty) {
    throw "pack.mcmeta is missing the top-level pack object."
}
$packSection = $packProperty.Value
$formatProperty = $packSection.PSObject.Properties["pack_format"]
$descriptionProperty = $packSection.PSObject.Properties["description"]
if ($null -eq $formatProperty -or $null -eq $descriptionProperty) {
    throw "pack.mcmeta must define pack.pack_format and pack.description."
}
if ([int]$formatProperty.Value -ne 15) {
    throw "pack.mcmeta pack_format must be 15 for Minecraft 1.20.1, got $($formatProperty.Value)."
}
if ($descriptionProperty.Value -isnot [string] -or [string]::IsNullOrWhiteSpace([string]$descriptionProperty.Value)) {
    throw "pack.mcmeta pack.description must be a non-empty string."
}

$mixinsJson = $utf8.GetString($entries["chunkbemapfix.mixins.json"])
$mixins = $mixinsJson | ConvertFrom-Json
if ($mixins.required -ne $true) { throw "Mixin config must be required=true." }
if ($mixins.minVersion -ne "0.8") { throw "Mixin config minVersion must be 0.8." }
if ($mixins.package -ne "dev.chunkbemapfix.mixin") { throw "Unexpected mixin package." }
if ($mixins.compatibilityLevel -ne "JAVA_17") { throw "Mixin compatibilityLevel must be JAVA_17." }
$mixinsList = @($mixins.mixins)
if ($mixinsList.Count -ne 1 -or $mixinsList[0] -ne "ChunkAccessMixin") {
    throw "Mixin config must list exactly ChunkAccessMixin."
}
if ($mixins.injectors.defaultRequire -ne 1) {
    throw "Mixin config injectors.defaultRequire must be 1."
}

function Assert-ClassVersion {
    param(
        [Parameter(Mandatory = $true)][byte[]]$Bytes,
        [Parameter(Mandatory = $true)][string]$Name
    )
    if ($Bytes.Length -lt 8 -or $Bytes[0] -ne 0xCA -or $Bytes[1] -ne 0xFE -or $Bytes[2] -ne 0xBA -or $Bytes[3] -ne 0xBE) {
        throw "$Name is not a JVM class file."
    }
    $major = ([int]$Bytes[6] -shl 8) -bor [int]$Bytes[7]
    if ($major -ne 61) {
        throw "$Name has class major version $major, expected 61 (Java 17)."
    }
}

$mainClass = $entries["dev/chunkbemapfix/ChunkBEMapFix.class"]
$mixinClass = $entries["dev/chunkbemapfix/mixin/ChunkAccessMixin.class"]
Assert-ClassVersion -Bytes $mainClass -Name "ChunkBEMapFix.class"
Assert-ClassVersion -Bytes $mixinClass -Name "ChunkAccessMixin.class"

$mainAscii = [Text.Encoding]::ASCII.GetString($mainClass)
foreach ($token in @("dev/chunkbemapfix/ChunkBEMapFix", "chunkbemapfix", "Lnet/minecraftforge/fml/common/Mod;")) {
    if ($mainAscii.IndexOf($token, [StringComparison]::Ordinal) -lt 0) {
        throw "ChunkBEMapFix.class missing expected token: $token"
    }
}

$mixinAscii = [Text.Encoding]::ASCII.GetString($mixinClass)
$mixinTokens = @(
    "net/minecraft/world/level/chunk/ChunkAccess",
    "Lorg/spongepowered/asm/mixin/Mixin;",
    "Lorg/spongepowered/asm/mixin/injection/Inject;",
    'chunkbemapfix$useConcurrentMaps',
    "f_187609_",
    "f_187610_",
    "java/util/concurrent/ConcurrentHashMap"
)
foreach ($token in $mixinTokens) {
    if ($mixinAscii.IndexOf($token, [StringComparison]::Ordinal) -lt 0) {
        throw "ChunkAccessMixin.class missing expected token: $token"
    }
}

Write-Host "VERIFIED: $jarPath"
Write-Host "  entries  : $($entries.Count) (manifest, mods.toml, mixin config, pack.mcmeta, 2 classes)"
Write-Host "  metadata : modId=chunkbemapfix version=$ExpectedVersion license=MIT"
Write-Host "  resource : pack_format=15 description=$($descriptionProperty.Value)"
Write-Host "  classes  : Java 17 major version 61; Mixin/Inject SRG tokens present"
Write-Host "  SHA-256  : $actualSha"

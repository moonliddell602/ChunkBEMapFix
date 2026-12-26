# Changelog

## [1.0.1] - 2026-12-27

### Fixed

- Added `pack.mcmeta` (`pack.pack_format` 15) at the jar root. Forge 1.20.1 now accepts the mod file as a mod resource pack and no longer emits the `fml.modloading.brokenresources` warning ("failed to load a valid ResourcePackInfo") seen when loading 1.0.0.
- No Mixin or Java changes; the two compiled classes are byte-for-byte identical to 1.0.0. Replace the 1.0.0 jar with 1.0.1 instead of keeping both.

### Changed

- `scripts/build.ps1`, `scripts/package-release.ps1` and `scripts/verify.ps1` now default to 1.0.1; `mods.toml` was bumped to match.
- `scripts/verify.ps1` now requires `pack.mcmeta` and validates its JSON, `pack.pack_format` 15 and non-empty description.
- `scripts/package-release.ps1 -SkipBuild` now explicitly loads `System.IO.Compression`, so repackaging an existing jar works without a prior in-process build.

### Verification summary

- Clean build SHA-256: `b5298a3f5e36255381171171ce06175bf50c67a7028757b1144d72a94d26cf34` (3342 bytes).
- Direct call to Forge 1.20.1 `Pack.m_245429_` with `PathPackResources`: 1.0.0 returns `null` for `CLIENT_RESOURCES` and `SERVER_DATA` (triggering `Missing metadata in pack`), while 1.0.1 returns a non-null `Pack` for both.
- `scripts/verify.ps1` passes with six file entries including `pack.mcmeta`.

## [1.0.0] - 2026-12-27

### Added

- First release target for Minecraft 1.20.1 / Forge 47.x (client and server).
- `ChunkAccessMixin` replaces `ChunkAccess.f_187609_` (pending block-entity NBT map) and `ChunkAccess.f_187610_` (block-entity map) with `ConcurrentHashMap` copies at constructor return.
- Mod metadata, Mixin configuration, MIT license and contributor-safe metadata (no placeholder issue URL).
- Reproducible build script using only the local JDK 17 and existing Minecraft/Forge libraries: `scripts/build.ps1`.
- Structural/hash verification script: `scripts/verify.ps1`.
- Release packaging script that produces a jar-only runtime package with docs and checksums: `scripts/package-release.ps1`.
- Crash analysis and verification notes under `docs/`.

### Security / compatibility notes

- Mitigation for concurrent access to the two `ChunkAccess` maps. Not a root-cause repair of asynchronous world-generation code and not a guarantee against every thread-related chunk failure.
- Does not modify the DeceasedCraft instance, worlds, configs or mod list automatically. Remove the jar to uninstall.

### Verification summary

- Clean build SHA-256 (reproduced twice): `b902094086b659d60a63e414fd716e44a7039aad1e7a85bdc353a5fe586377d0`.
- Jar entries, manifest `MixinConfigs`, `mods.toml`, Mixin JSON and Java 17 class files checked by `scripts/verify.ps1`.
- Isolated Forge bootstrap on Java 17 confirmed the final jar loads and the exported `ChunkAccess` class contains the injected constructor handler with two `new ConcurrentHashMap(Map)` calls.
- Full in-game world loading and long-running stress testing remain for the user's real instance; see `docs/VERIFICATION.md`.

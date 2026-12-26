# Changelog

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

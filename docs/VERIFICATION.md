# 校验与验证记录

- 版本：ChunkBEMapFix 1.0.1
- 日期：2026-12-27（UTC+8）
- 目标：Minecraft 1.20.1 / Forge 47.x

## 结果总览

| 检查 | 方法 | 结果 |
| --- | --- | --- |
| 从源码编译 | JDK 17 `javac --release 17 -parameters` 编译两个 Java 类 | 通过 |
| 确定性构建 | 连续两次干净构建并比较 jar 哈希 | 通过，字节一致 |
| Jar 结构 | `scripts/verify.ps1` 检查条目、MANIFEST、mods.toml、Mixin JSON、`pack.mcmeta`、class major | 通过 |
| Forge 资源包元数据解析 | 对解出的 jar 根目录直接调用 Forge 1.20.1 `PathPackResources` + `Pack.m_245429_`（客户端/服务端两种 `PackType`） | 通过：1.0.1 两种类型均返回非空 `Pack`；1.0.0 对照返回 `null` |
| Forge 引导加载 + Mixin 织入 | 1.0.0 构建上隔离临时目录、`-Dmixin.debug.export=true` 后反汇编导出类；1.0.1 的两个 class 与 1.0.0 字节一致 | 通过：导出类含注入方法与两次 `ConcurrentHashMap` 构造 |
| 完整启动并进入世界 | 真实整合包实例中启动、跑图、复现原崩溃 | **未完成**（本机缺少配套服务端 SRG 的临时服务器冒烟测试在早期因无关的 `ItemStack` 递归中止） |
| 长时间压力测试 | 世界加载、FastChunkGen 压力、内存/TPS 观测 | **未执行** |

## 构建环境

- Windows PowerShell 5.1.26100.8115（脚本通过 `#requires -Version 5.1`，未使用 PowerShell 7 专有语法）
- JDK：`D:\Android\openjdk\jdk-17.0.8.101-hotspot`（`javac 17.0.8.1`）
- Minecraft libraries：`D:\GAMES\Minecraft\Minecraft\.minecraft\libraries`
  - Minecraft client SRG：`net/minecraft/client/1.20.1-20230612.114412/client-1.20.1-20230612.114412-srg.jar`
  - Forge：`net/minecraftforge/forge/1.20.1-47.4.10`（universal jar）
  - `javafmllanguage` / `fmlcore`：`1.20.1-47.4.10`
  - Mixin：`org/spongepowered/mixin/0.8.5`
  - Guava：`31.0.1-jre`
  - Mojang logging：`1.1.1`
  - SLF4J API：`2.0.9`

编译类路径记录在构建输出 `build/compile-classpath.txt` 中（构建目录，不进入 Git）。

## 构建命令与 SHA-256

```powershell
& 'D:\所有下载\ChunkBEMapFix\scripts\build.ps1' `
  -Libraries 'D:\GAMES\Minecraft\Minecraft\.minecraft\libraries' `
  -JdkHome 'D:\Android\openjdk\jdk-17.0.8.101-hotspot' `
  -Version '1.0.1' -MinecraftVersion '1.20.1'
```

输出：

```text
Built: D:\所有下载\ChunkBEMapFix\dist\ChunkBEMapFix-1.0.1-forge-1.20.1.jar
SHA-256: b5298a3f5e36255381171171ce06175bf50c67a7028757b1144d72a94d26cf34
```

随后重新执行一次干净构建（`-SkipVerify`），两次结果：

```text
first : B5298A3F5E36255381171171CE06175BF50C67A7028757B1144D72A94D26CF34
second: B5298A3F5E36255381171171CE06175BF50C67A7028757B1144D72A94D26CF34
identical: True
```

最终 `dist/ChunkBEMapFix-1.0.1-forge-1.20.1.jar` 大小为 3342 字节（未压缩的普通文件大小以实际文件为准）。

### Jar 条目

```text
META-INF/MANIFEST.MF
META-INF/mods.toml
chunkbemapfix.mixins.json
pack.mcmeta
dev/chunkbemapfix/ChunkBEMapFix.class
dev/chunkbemapfix/mixin/ChunkAccessMixin.class
```

另含对应目录条目；无意外的源码、临时文件或额外类。

### 元数据与字节码检查

`scripts/verify.ps1` 验证（全部通过）：

- Manifest：`Implementation-Title: ChunkBEMapFix`、`Implementation-Version: 1.0.1`、`MixinConfigs: chunkbemapfix.mixins.json`
- `META-INF/mods.toml`：`modLoader="javafml"`、`loaderVersion="[47,)"`、`license="MIT"`、`modId="chunkbemapfix"`、`version="1.0.1"`、`displayName="Chunk BE Map Fix"`、Forge `[47,)` side BOTH、Minecraft `[1.20.1,1.20.2)` side BOTH；无 `example.invalid` / `Local build` 占位
- `pack.mcmeta`：合法 JSON，`pack.pack_format = 15`，`pack.description = "ChunkBEMapFix resources"`（非空）
- `chunkbemapfix.mixins.json`：`required=true`、`minVersion=0.8`、`package=dev.chunkbemapfix.mixin`、`compatibilityLevel=JAVA_17`、`mixins=[ChunkAccessMixin]`、`injectors.defaultRequire=1`
- `ChunkBEMapFix.class` 与 `ChunkAccessMixin.class`：class 文件魔数 `CAFEBABE`，major version 61（Java 17）
- `ChunkAccessMixin.class` 常量池/字节码引用了 `net/minecraft/world/level/chunk/ChunkAccess`、Mixin `@Mixin`/`@Inject`、处理器名 `chunkbemapfix$useConcurrentMaps`、两个 SRG 字段名 `f_187609_` / `f_187610_` 和 `java/util/concurrent/ConcurrentHashMap`

## Forge 引导 + Mixin 织入冒烟测试

### 目的与局限

目的：确认 **1.0.0 的 b902… jar** 不只是静态结构正确，还能被 Forge 1.20.1 的 Forge 引导链实际接受、加载 Mixin 配置，并把处理器织入 `ChunkAccess.<init>`。1.0.1 没有改 Java 源码：对比 jar 内条目后，两个 class 文件及 `chunkbemapfix.mixins.json` 与 1.0.0 的 SHA-256 完全相同，因此这部分结果继续适用；1.0.1 新增的 `pack.mcmeta` 则用下面的独立 Forge Pack 解析测试验证。

这不是一个可玩的服务端：

- 机器上没有完整安装的服务端；临时 `cbmf_libroot` 中 Minecraft 的 `net/minecraft/server/...-srg.jar` 是用本机已有的 `client-...-srg.jar` 顶替、`server-extra` 用 client-extra 顶替的。
- 在临时目录的 `mods` 只放了本模组最终 jar；从 DeceasedCraft 启动参数模板里移除了整合包自身的 `DeceasedCraft.jar` 与 `forge-...-client.jar`，将 `-DlibraryDirectory` / module path / classpath 指向临时库树，并追加 `-Dmixin.debug.export=true`。
- JVM 为 JDK 17（`jdk-17.0.8.101-hotspot\bin\java.exe`），工作目录为 `%TEMP%\cbmf_server_test`。

### 结果

进程约 30.7 秒后退出，退出前在启动早期报：

```text
Exception in thread "main" java.lang.RuntimeException: java.lang.reflect.InvocationTargetException
Caused by: java.lang.StackOverflowError
    at TRANSFORMER/minecraft@1.20.1/net.minecraft.world.item.ItemStack.m_41720_(ItemStack.java:236)
    at TRANSFORMER/minecraft@1.20.1/net.minecraft.world.item.ItemStack.m_41619_(ItemStack.java:205)
    ...
```

该栈是 `ItemStack` 两个方法互相递归，由“用客户端 SRG 冒充服务端运行环境”的临时拼装导致，与待验证的两份崩溃（`HashMap` 并发修改）无关；因此**没有启动到真实世界，也不能算集成通关**。

但在这之前 Mixin 已经完成加载/转换并可检查：

- 导出文件存在：`%TEMP%\cbmf_server_test\.mixin.out\class\net\minecraft\world\level\chunk\ChunkAccess.class`
- 用同一 JDK 的 `javap -p -c` 反汇编导出类，`ChunkAccess.<init>` 中出现：

```text
185: invokespecial #182 // Method handler$zza000$chunkbemapfix$useConcurrentMaps:(Lorg/spongepowered/asm/mixin/injection/callback/CallbackInfo;)V
```

- 导出的类中处理器方法存在：

```text
private void handler$zza000$chunkbemapfix$useConcurrentMaps(org.spongepowered.asm.mixin.injection.callback.CallbackInfo);
```

- 处理器字节码中有两次 `new ConcurrentHashMap(Map)`（分别对应 `f_187609_` 与 `f_187610_` 的复制）：

```text
9:  invokespecial #817 // Method java/util/concurrent/ConcurrentHashMap."<init>":(Ljava/util/Map;)V
24: invokespecial #817 // Method java/util/concurrent/ConcurrentHashMap."<init>":(Ljava/util/Map;)V
```

导出仅在设置 `-Dmixin.debug.export=true` 的临时测试中产生，不影响正式 jar 内容；测试所用 1.0.0 jar 的哈希是 `b902094086b659d60a63e414fd716e44a7039aad1e7a85bdc353a5fe586377d0`。

## 1.0.1：Forge 资源包元数据解析（`ResourcePackInfo` 警告修复）

### 背景

用户把 1.0.0 放入 DeceasedCraft 的 `mods` 后，Forge 加载界面提示“文件 Mod File: …\ChunkBEMapFix-1.0.0-forge-1.20.1.jar 未能加载有效的 ResourcePackInfo”，顶部显示“模组加载警告 加载时出现9个警告”。

反编译 `forge-1.20.1-47.4.10-universal.jar` 的 `net.minecraftforge.client.loading.ClientModLoader` 与 `net.minecraftforge.server.ServerLifecycleHooks`：两者都调用 `Pack.m_245429_(String, Component, boolean, Pack.ResourcesSupplier, PackType, Pack.Position, PackSource)`；返回 `null` 时添加 `fml.modloading.brokenresources` 警告（语言文本即 “File {2} failed to load a valid ResourcePackInfo”）。`ClientModLoader` 使用 `PackType.CLIENT_RESOURCES`，`ServerLifecycleHooks` 使用 `PackType.SERVER_DATA`。`Pack.m_245429_` 会读取资源包的 `pack.mcmeta`，1.0.0 jar 根目录缺少该文件，因此返回 `null`。

### 修复与对照验证

1.0.1 在 `src/main/resources/pack.mcmeta` 添加：

```json
{
    "pack": {
        "description": "ChunkBEMapFix resources",
        "pack_format": 15
    }
}
```

验证方法：把 1.0.0 与 1.0.1 的 jar 分别解压到临时目录，再用 JDK 17 运行独立测试程序。测试程序对解压目录构造 Forge 的 `PathPackResources`，并通过 `ResourcesSupplier` 调用 Forge 自己的 `Pack.m_245429_`，对 `PackType.CLIENT_RESOURCES` 与 `PackType.SERVER_DATA` 各调用一次（设置临时 `WorldVersion` 使 `PackCompatibility` 可计算）。这与 `ClientModLoader` / `ServerLifecycleHooks` 为每个模组文件生成 `Pack` 的调用路径和参数一致。

1.0.0 对照输出（退出码 2，复现警告原因）：

```text
[main/WARN]: Missing metadata in pack mod/chunkbemapfix
CLIENT_RESOURCES => NULL (Forge would warn)
[main/WARN]: Missing metadata in pack mod/chunkbemapfix
SERVER_DATA => NULL (Forge would warn)
```

1.0.1 输出（退出码 0）：

```text
CLIENT_RESOURCES => OK (non-null Pack)
SERVER_DATA => OK (non-null Pack)
```

另外确认 1.0.1 的 `ChunkBEMapFix.class`、`ChunkAccessMixin.class`、`chunkbemapfix.mixins.json` 与 1.0.0 同名条目内容哈希一致；jar 仅新增 `pack.mcmeta`，以及 manifest / `mods.toml` 的版本字符串从 1.0.0 变为 1.0.1。

局限：这是对 Forge 实际解析函数的定向运行时验证，不是重新把 1.0.1 放进游戏完整启动到世界；真实客户端的模组警告是否清零仍以用户重新启动后的界面为准。

## 尚未验证，以及建议的用户侧验收

1. **真实实例启动**：将本模组放入一个备份过的 DeceasedCraft 副本，确认 Forge 日志出现 `chunkbemapfix` 加载记录，世界能正常进入。
2. **原崩溃复现**：在多线程区块生成/快速跑图的同样场景下，观察是否还出现 `HashMap.keysToArray` 越界或 `ClonedChunkSection.copyBlockEntities` 的 `ConcurrentModificationException`。
3. **稳定性**：持续游玩 30–60 分钟、跨维度/新区块生成、观察方块实体是否正常保存；留意是否出现新的 `NullPointerException` 或方块实体数据异常。
4. **对照排查**：若仍崩溃，按 [CRASH_ANALYSIS.md](CRASH_ANALYSIS.md) 的建议备份后单独禁用 `FastChunkGen` 或其它异步区块优化模组做 A/B，且保留最新 `crash-reports` 与 `logs/latest.log`。

本模组没有自动改动用户的 DeceasedCraft 实例、存档、配置或 mods 目录。

# ChunkBEMapFix

一个面向 **Minecraft 1.20.1 / Forge 47.x** 的极小 Mixin 补丁模组（客户端与服务端通用）。

它把 `ChunkAccess` 里两个普通的 `HashMap` 换成 `ConcurrentHashMap`，用来缓解异步/多线程区块逻辑与主线程同时访问方块实体表时出现的 `ConcurrentModificationException` 和 `HashMap.keysToArray` 越界崩溃。

> 这是**并发安全缓解补丁**，不是对异步区块代码的根因修复。请先读完[适用范围与限制](#适用范围与限制)。
>
> **1.0.1 更新**：在 jar 根目录补上 `pack.mcmeta`（`pack_format` 15），修复 Forge 启动时提示“未能加载有效的 ResourcePackInfo”（`fml.modloading.brokenresources`）的模组加载警告。Mixin 修复逻辑与 1.0.0 相同。

## 针对的崩溃

本模组针对 DeceasedCraft 整合包 2026-12-27 的两份崩溃报告：

| 报告 | 报错 | 关键栈 |
| --- | --- | --- |
| `crash-2026-12-27_03.32.26-server.txt` | `java.lang.ArrayIndexOutOfBoundsException: Index 14 out of bounds for length 14` | `HashMap.keysToArray` ← `ImmutableList.copyOf` ← `LevelChunk.m_62812_(LevelChunk.java:514)` ← `ChunkMap.m_214959_` |
| `crash-2026-12-27_03.43.06-client.txt` | `java.util.ConcurrentModificationException` | `HashMap$HashIterator.nextNode` ← `ClonedChunkSection.copyBlockEntities(ClonedChunkSection.java:167)`（Emberbium）← 渲染线程重建区块 |

两份报告的触发点不同，但都落在 `net.minecraft.world.level.chunk.ChunkAccess` 里的两个 `Map` 上：

- `f_187609_`：`Map<BlockPos, CompoundTag>`，待处理方块实体 NBT（`pendingBlockEntities`），服务端崩溃点对它做 `ImmutableList.copyOf(keySet())`。
- `f_187610_`：`Map<BlockPos, BlockEntity>`，区块方块实体表（`blockEntities`），客户端渲染线程复制区块内容时遍历它。

在 Forge 1.20.1 的 SRG 字节码中，`ChunkAccess.<init>` 用 `Maps.newHashMap()`（底层是 `java.util.HashMap`）初始化这两个字段。`HashMap` 不是线程安全的：一边被结构性修改、一边被迭代或转数组，就可能抛 `ConcurrentModificationException`，或者内部状态不一致后在 `keysToArray` 抛出 `ArrayIndexOutOfBoundsException`。

服务端崩溃报告的 “Suspected Mod” 列出了 `FastChunkGen 0.47`，但那是崩溃报告根据栈帧给出的怀疑项，**没有在源码层证明具体写入者**。本补丁只处理“共享表本身不是线程安全容器”这一环，不依赖定位哪一行代码写入了它。

详细分析见 [docs/CRASH_ANALYSIS.md](docs/CRASH_ANALYSIS.md)。

## 做了什么

源码只有两个类：

- `dev.chunkbemapfix.ChunkBEMapFix`：带 `@Mod("chunkbemapfix")` 的入口，只打印一条加载日志。
- `dev.chunkbemapfix.mixin.ChunkAccessMixin`：在 `ChunkAccess.<init>` 返回时，把 `f_187609_`、`f_187610_` 分别替换成由原表内容复制的 `ConcurrentHashMap`。

核心逻辑：

```java
@Mixin(ChunkAccess.class)
public abstract class ChunkAccessMixin {
    @Shadow @Final @Mutable
    protected Map<BlockPos, CompoundTag> f_187609_;

    @Shadow @Final @Mutable
    protected Map<BlockPos, BlockEntity> f_187610_;

    @Inject(method = "<init>", at = @At("RETURN"))
    private void chunkbemapfix$useConcurrentMaps(CallbackInfo ci) {
        this.f_187609_ = new ConcurrentHashMap<>(this.f_187609_);
        this.f_187610_ = new ConcurrentHashMap<>(this.f_187610_);
    }
}
```

为什么换 `ConcurrentHashMap`：它的迭代器是弱一致（weakly consistent）的，不会因为并发修改而抛 `ConcurrentModificationException`，`keySet().toArray()` 等遍历视图也不会出现 `HashMap` 那种 fail-fast 越界；读操作大部分无锁。这两个字段在 `ChunkAccess` 构造器返回时还是空的（或刚初始化），此时复制最安全。

## 适用范围与限制

- 面向 **Minecraft 1.20.1 + Forge 47.x**（编译目标 Forge 47.4.10，SRG 命名），`side="BOTH"`。不适用于 NeoForge、Fabric 或其它 Minecraft 版本。
- 只替换 `ChunkAccess` 的两个 `Map` 容器。**没有修复**其它异步代码中的竞态、列表/集合并发问题、方块实体逻辑本身的 check-then-act 竞争；也不保证消除同一批线程问题造成的方块实体丢失、重复或世界数据不一致。
- `ConcurrentHashMap` 迭代是弱一致的：可能看到也可能看不到并发进行中的更新。如果某个调用方依赖“迭代期间完全静止的快照”，语义会与 `HashMap` 不同（但 `HashMap` 在这种用法下本身就会崩）。
- `ConcurrentHashMap` 不接受 `null` 键/值；原版这两个表的正常写入不会放 `null`，若有第三方模组故意往这两个表塞 `null`，会抛 `NullPointerException`。
- 若问题仍出现，可以把 `FastChunkGen`（或其它异步区块优化模组）作为排查变量：备份世界后单独禁用它对照测试。临时卸载本模组只会让地图实现恢复为原版 `HashMap`，不改变存档格式。
- 这是小范围静态与启动期验证过的补丁，**没有在你的真实整合包里做过长时间跑图和区块压力测试**。先备份世界，在副本上验证。

## 安装

1. 关闭 Minecraft（单人：先退出世界；服务器：停服并备份世界目录）。
2. 把 `ChunkBEMapFix-1.0.1-forge-1.20.1.jar` 放进对应 Forge 1.20.1 实例（或服务端）的 `mods` 文件夹。客户端和服务端都用同一个 jar。
   如果之前装过 1.0.0，请先移走旧的 `ChunkBEMapFix-1.0.0-forge-1.20.1.jar`，只保留 1.0.1，避免同一模组出现两份。
3. 启动。无需配置、无需额外依赖模组；Forge 的 Mixin 会自动加载。
4. 启动日志可搜索 `chunkbemapfix`。若设置 `-Dmixin.debug.export=true`，可在 `.mixin.out` 中看到改写后的 `ChunkAccess` 类用于诊断。

**卸载**：移除该 jar 即可，无存档结构变化，无配置残留。

## 从源码构建

### 前置条件

- Windows PowerShell 5.1 或 PowerShell 7
- JDK 17（`javac` / `jar`；例如 Eclipse Temurin 17 或 Oracle JDK 17）
- 本机已经下载过 **Minecraft 1.20.1** 与 **Forge 47.4.10** 的 `libraries` 目录（官方启动器 / Prism 等的 libraries 均可；脚本直接使用生产 SRG jar，不需要 Gradle、ForgeGradle、MCP 配置或联网下载）
- PowerShell 7 的 `pwsh` 也可以运行脚本；Windows PowerShell 5.1 已实际验证。

### 构建与校验

在仓库根目录执行（按本机路径替换 `-Libraries` 和 `-JdkHome`）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\build.ps1 `
  -Libraries "$env:APPDATA\.minecraft\libraries" `
  -JdkHome "C:\Program Files\Java\jdk-17" `
  -Version 1.0.1 -MinecraftVersion 1.20.1 -ForgeVersion 47.4.10
```

产物：`dist\ChunkBEMapFix-1.0.1-forge-1.20.1.jar`。脚本会自动调用 `scripts/verify.ps1` 检查 jar 条目、清单、`mods.toml`、Mixin JSON 和 class 版本（Java 17，major 61）。

单独复验固定哈希：

```powershell
.\scripts\verify.ps1 `
  -Jar .\dist\ChunkBEMapFix-1.0.1-forge-1.20.1.jar `
  -ExpectedVersion 1.0.1 `
  -ExpectedSha256 b5298a3f5e36255381171171ce06175bf50c67a7028757b1144d72a94d26cf34
```

注意：`src/main/resources/META-INF/mods.toml` 中的 `version="1.0.1"` 目前是静态文本；发新版本时需同时修改它和构建命令的 `-Version`，否则 `verify.ps1` 会因版本不一致而失败。

### 生成 Release 压缩包

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\package-release.ps1 `
  -Libraries "$env:APPDATA\.minecraft\libraries" `
  -JdkHome "C:\Program Files\Java\jdk-17"
```

产物：`dist\ChunkBEMapFix-1.0.1-release.zip`，顶层目录 `ChunkBEMapFix-1.0.1/`，包含：

```text
ChunkBEMapFix-1.0.1/
├─ ChunkBEMapFix-1.0.1-forge-1.20.1.jar
├─ SHA256SUMS.txt
├─ README.md
├─ LICENSE
├─ CHANGELOG.md
└─ docs/
   ├─ CRASH_ANALYSIS.md
   └─ VERIFICATION.md
```

Release 包**不含源码和构建中间文件**；源码以仓库逐文件形式单独维护。

## 仓库结构

```text
ChunkBEMapFix/
├─ .editorconfig
├─ .gitattributes
├─ .gitignore
├─ LICENSE                     MIT
├─ README.md
├─ CHANGELOG.md
├─ src/
│  └─ main/
│     ├─ java/dev/chunkbemapfix/
│     │  ├─ ChunkBEMapFix.java
│     │  └─ mixin/ChunkAccessMixin.java
│     └─ resources/
│        ├─ META-INF/mods.toml
│        ├─ pack.mcmeta
│        └─ chunkbemapfix.mixins.json
├─ scripts/
│  ├─ build.ps1               确定性构建（javac + jar）
│  ├─ verify.ps1              结构与哈希校验
│  └─ package-release.ps1     组装 release 资产 zip
└─ docs/
   ├─ CRASH_ANALYSIS.md       两份崩溃报告的根因分析与补丁边界
   └─ VERIFICATION.md         已执行的自校验、构建复现与启动冒烟记录
```

`build/`、`dist/` 和 `*.jar` 已列入 `.gitignore`，不进入 Git 历史；Release 资产也不要提交到默认分支，作为 GitHub Release 附件上传即可。

## 上传到 GitHub / Git 仓库

如果当前目录已经是初始化并提交好的仓库，只需添加远端并推送：

```bash
git remote add origin <你的仓库地址>
git push -u origin main
git push origin v1.0.1
```

如果从源码压缩包重新开始：

```bash
git init -b main
git add .
git commit -m "ChunkBEMapFix 1.0.1"
git tag -a v1.0.1 -m "ChunkBEMapFix 1.0.1"
git remote add origin <你的仓库地址>
git push -u origin main
git push origin v1.0.1
```

然后在托管平台的 Releases 页面新建 `v1.0.1`，上传 `dist/ChunkBEMapFix-1.0.1-release.zip`（或直接上传 release 目录中的 jar 与说明文件），把本次源码提交作为版本对应点即可。

## 已验证与未验证

已做：

- 两次干净构建得到完全相同的 SHA-256：`b5298a3f5e36255381171171ce06175bf50c67a7028757b1144d72a94d26cf34`。
- `scripts/verify.ps1` 检查 jar 条目、清单、元数据、Mixin 配置、Java 17 字节码全部通过。
- 隔离临时目录启动 Forge 引导流程，最终 jar 被加载；Mixin 导出类中确认 `ChunkAccess.<init>` 调用了补丁处理器，且两个 `Map` 改为 `ConcurrentHashMap`。
- 1.0.1 的 `pack.mcmeta` 直接经 Forge 1.20.1 自己的 `Pack.m_245429_` / `PathPackResources` 解析：客户端资源与服务端数据均返回非空 `Pack`；没有该文件的 1.0.0 对两者均返回 `null`，复现了原警告的触发条件。1.0.1 的两个 class 与已验证的 1.0.0 字节一致。

未做 / 未能在这台机器完成：

- 完整进入单人世界并进行长时间跑图、FastChunkGen 压力测试或复现原崩溃。临时服务端冒烟测试在启动早期因本地缺少正式服务端 SRG 映射（借用客户端 SRG 替代）触发 `ItemStack` 递归 `StackOverflowError` 而中止，该错误与本次两个崩溃无关，详见 [docs/VERIFICATION.md](docs/VERIFICATION.md)。
- 未把你的 DeceasedCraft 实例或 `mods` 目录做任何安装改动。

## License

[MIT](LICENSE) © ChunkBEMapFix contributors

# 崩溃分析：ChunkAccess 方块实体表并发访问

## 输入与结论

分析的两份日志来自 DeceasedCraft（Minecraft 1.20.1、Forge 47.x）：

- `crash-2026-12-27_03.32.26-server.txt`：`Description: Exception ticking world`，`ArrayIndexOutOfBoundsException: Index 14 out of bounds for length 14`。
- `crash-2026-12-27_03.43.06-client.txt`：`Description: Unexpected error`，`ConcurrentModificationException: null`。

两份崩溃的**共同关键结构**是 `ChunkAccess` 的两个普通 `HashMap` 被跨线程并发访问；触发点在服务端与客户端各不相同。采用“原地把两个表换成 `ConcurrentHashMap`”的小型 Mixin 补丁，对两条路径同时生效。

## 报告 A：服务端 `keysToArray` 越界

关键栈（从崩溃报告顶部抄录）：

```text
java.lang.ArrayIndexOutOfBoundsException: Index 14 out of bounds for length 14
    at java.util.HashMap.keysToArray(HashMap.java:958)
    at java.util.HashMap$KeySet.toArray(HashMap.java:1001)
    at com.google.common.collect.ImmutableList.copyOf(ImmutableList.java:265)
    at net.minecraft.world.level.chunk.LevelChunk.m_62812_(LevelChunk.java:514)
    at net.minecraft.server.level.ChunkMap.m_214959_(ChunkMap.java:747)
    at com.mojang.datafixers.util.Either$Left.ifLeft(Either.java:43)
    ...
    at net.minecraft.server.MinecraftServer.m_129961_(MinecraftServer.java:13857)
```

报告里的 `Suspected Mod` 为 `FastChunkGen (fastchunkgen), Version: 0.47`，其 Mixin 为 `MixinMinecraftServer`，目标 `net.minecraft.server.MinecraftServer`。这是崩溃报告依据栈帧提供的怀疑对象；日志没有给出真正写入 `ChunkAccess` 表的源码位置，因此**不能把 FastChunkGen 当作已证实根因**。

### 字节码核对

用 JDK 17 `javap` 检查 Forge 1.20.1 SRG 包：

- `net.minecraft.world.level.chunk.ChunkAccess` 声明
  - `protected final java.util.Map<net.minecraft.core.BlockPos, net.minecraft.nbt.CompoundTag> f_187609_;`
  - `protected final java.util.Map<net.minecraft.core.BlockPos, net.minecraft.world.level.block.entity.BlockEntity> f_187610_;`
- `ChunkAccess.<init>` 中：
  - `invokestatic com/google/common/collect/Maps.newHashMap:()Ljava/util/HashMap;` 后 `putfield f_187609_`
  - 同样再 `putfield f_187610_`
  - 也就是说运行时这两个字段实际持有 `java.util.HashMap`。
- `LevelChunk.m_62812_` 的字节码中确实有 `getfield f_187609_` 然后取 `keySet()`、`ImmutableList.copyOf` 的路径，对应崩溃行。

`HashMap` 的 `keySet().toArray()` 依赖遍历内部节点数组与 `size`；另一个线程同时插入或扩容会破坏这两者的一致性。报错是 `Index 14 out of bounds for length 14`，属于并发修改撞上 fail-fast 检查/内部数组长度变化后的典型崩法。

## 报告 B：客户端渲染线程遍历时被修改

```text
java.util.ConcurrentModificationException: null
    at java.util.HashMap$HashIterator.nextNode(HashMap.java:1605)
    at java.util.HashMap$EntryIterator.next(HashMap.java:1638)
    at java.util.HashMap$EntryIterator.next(HashMap.java:1636)
    at me.jellysquid.mods.sodium.client.world.cloned.ClonedChunkSection.copyBlockEntities(ClonedChunkSection.java:167)
    at me.jellysquid.mods.sodium.client.world.cloned.ClonedChunkSection.<init>(ClonedChunkSection.java:76)
    at me.jellysquid.mods.sodium.client.world.cloned.ClonedChunkSectionCache.clone(ClonedChunkSectionCache.java:71)
    ...
    at me.jellysquid.mods.sodium.client.world.WorldSlice.prepare(WorldSlice.java:143)
    at net.minecraft.client.renderer.LevelRenderer.m_194338_(LevelRenderer.java:37729)
```

线程名为 `Render thread`；报告列出的模组包括 `Emberbium (embeddium), Version: 0.3.32-beta.124+mc1.20.1` 和 `DeceasedCraftSharp`。

Emberbium（Sodium 分支）的 `ClonedChunkSection.copyBlockEntities` 遍历 `LevelChunk.getBlockEntities()` 返回的 `Map`（实际由 `ChunkAccess.f_187610_` 持有）。迭代器读到 `modCount` 与预期不符时抛 `ConcurrentModificationException`。`HashMap` 的迭代器 fail-fast 只是检测冲突，并不会让并发访问变安全。

## 补丁设计与为什么选它

### 备选方案

1. **修改异步写入方**：把所有区块表写入改回服务器主线程或加锁。这是根因修复，但要修改 FastChunkGen / 其他优化模组的注入逻辑，范围不可控，且本机没有那份源码/构建环境。
2. **给每个读者加同步并包装写入方**：需要同时改所有读写路径，遗漏一处就没有意义；跨模组无法保证覆盖。
3. **把表换成线程安全实现**：两个字段都是由 `ChunkAccess.<init>` 创建、通过字段读出 `Map` 接口。只改容器实现，所有现有调用方原样工作，读路径无需逐个改造。选择它。

### 实施

`ChunkAccessMixin`（`@Mixin(ChunkAccess.class)`）用 `@Shadow @Final @Mutable` 暴露：

- `protected Map<BlockPos, CompoundTag> f_187609_;`
- `protected Map<BlockPos, BlockEntity> f_187610_;`

在 `@Inject(method = "<init>", at = @At("RETURN"))` 的处理器中：

```java
this.f_187609_ = new ConcurrentHashMap<>(this.f_187609_);
this.f_187610_ = new ConcurrentHashMap<>(this.f_187610_);
```

在构造器返回时替换，此时没有其他线程能拿到该对象，复制不会与并发修改赛跑。字段的声明类型是 `Map`，替换实现不需要改任何调用点的描述符；`ConcurrentHashMap` 允许存放 `BlockPos` / NBT / `BlockEntity` 这些非空引用。

`ConcurrentHashMap` 的视图迭代器是弱一致快照语义：迭代过程中其他线程的更新可见可不见，但不会抛 `ConcurrentModificationException`；`keySet().toArray()` 也不会读到不一致的数组长度。它消除了这两处崩溃所需的“迭代期间结构性修改”失败模式。

### 为什么不只修一个表

服务端崩在 `f_187609_`（待处理 NBT 表），客户端崩在 `f_187610_`（方块实体表）。二者在同一构造器里初始化，使用相同非线程安全实现，且正常世界加载流程会同时使用。只改一个会留下另一个已知崩溃面，因此两个都换。

## 边界、风险与未覆盖项

- **缓解而不是根因修复**：本补丁没有让异步区块写入线程停止并行写世界。如果某个模组绕过 `LevelChunk` 的主线程约束修改其它非线程安全结构，仍可能崩在别处。
- **弱一致迭代**：遍历期间可能读到混合的新旧内容，不保证看到某一时刻的完整快照。对当前崩溃点的 `copyBlockEntities` / `ImmutableList.copyOf(keySet())` 而言，这比直接崩溃安全；但若其他模组代码假设读迭代绝对静止且任意更新都可见，语义会有差异。
- **null 限制**：`HashMap` 允许 `null` 键/值，`ConcurrentHashMap` 不允许。原版这两个表的正常用法不放 `null`；如果第三方模组往这两个表写入 `null` 键/值，会改抛 `NullPointerException`（未在真实整合包观察到）。
- **不覆盖别的竞态**：方块实体本身的 `setChanged`、NBT 读写、区块内其它列表/集合的并发访问，以及生成器逻辑层面的数据竞争/重复放置，都不是本补丁的范围。
- **兼容性**：只针对 Minecraft 1.20.1 + Forge 47.x 的 SRG 名；不适用于 NeoForge/Fabric 或其它版本。若别的模组也 Mixin 到 `ChunkAccess.<init>` 并假定字段是 `HashMap`，理论上可能冲突，但保持 `Map` 类型可降低风险。本机没有遍历所有可能组合的模组测试。

## 排查建议

如果装有本模组后仍出现同源日志或其它世界异常：

1. 保留最新 `crash-reports` 与 `logs/latest.log`，先确认是否还是 `ChunkAccess` 两个 Map 的报错。
2. 备份世界后，把 `FastChunkGen` 或其它异步/并行区块优化模组作为分组变量禁用来对照；一次只改一个变量。
3. 若疑点回到本模组，可在 Forge 启动参数加 `-Dmixin.debug.export=true`，查看 `.mixin.out` 中导出的 `ChunkAccess` 是否包含 `new ConcurrentHashMap`。移除 jar 即可恢复原版行为。

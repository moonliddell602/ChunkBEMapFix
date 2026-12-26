// SPDX-License-Identifier: MIT
package dev.chunkbemapfix.mixin;

import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

import net.minecraft.core.BlockPos;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.world.level.block.entity.BlockEntity;
import net.minecraft.world.level.chunk.ChunkAccess;
import org.spongepowered.asm.mixin.Final;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.Mutable;
import org.spongepowered.asm.mixin.Shadow;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;

/**
 * Replaces the two non-thread-safe HashMaps that ChunkAccess creates in its
 * constructor with ConcurrentHashMaps.
 *
 * <p>f_187609_ = pendingBlockEntities : Map&lt;BlockPos, CompoundTag&gt;</p>
 * <p>f_187610_ = blockEntities        : Map&lt;BlockPos, BlockEntity&gt;</p>
 *
 * <p>These are the SRG runtime names used inside the Forge 1.20.1 production
 * runtime. The mixin deliberately carries no refmap, so these names are used
 * verbatim at runtime. It targets the production SRG namespace; it is not a
 * ForgeGradle development-namespace source tree.</p>
 */
@Mixin(ChunkAccess.class)
public abstract class ChunkAccessMixin {

    @Shadow
    @Final
    @Mutable
    protected Map<BlockPos, CompoundTag> f_187609_;

    @Shadow
    @Final
    @Mutable
    protected Map<BlockPos, BlockEntity> f_187610_;

    @Inject(method = "<init>", at = @At("RETURN"))
    private void chunkbemapfix$useConcurrentMaps(CallbackInfo ci) {
        this.f_187609_ = new ConcurrentHashMap<>(this.f_187609_);
        this.f_187610_ = new ConcurrentHashMap<>(this.f_187610_);
    }
}

// SPDX-License-Identifier: MIT
package dev.chunkbemapfix;

import com.mojang.logging.LogUtils;
import net.minecraftforge.fml.common.Mod;
import org.slf4j.Logger;

/**
 * Mod entry point. The actual fix lives in the common Mixin
 * {@code dev.chunkbemapfix.mixin.ChunkAccessMixin}.
 */
@Mod(ChunkBEMapFix.MOD_ID)
public final class ChunkBEMapFix {
    public static final String MOD_ID = "chunkbemapfix";
    private static final Logger LOGGER = LogUtils.getLogger();

    public ChunkBEMapFix() {
        LOGGER.info("[chunkbemapfix] Loaded: ChunkAccess block-entity maps now use ConcurrentHashMap.");
    }
}

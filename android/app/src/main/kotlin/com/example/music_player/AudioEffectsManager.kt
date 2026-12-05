package com.example.music_player

import android.content.Context
import android.content.Intent
import android.media.audiofx.AudioEffect
import android.media.audiofx.BassBoost
import android.media.audiofx.DynamicsProcessing
import android.media.audiofx.Equalizer
import android.media.audiofx.LoudnessEnhancer
import android.media.audiofx.Virtualizer
import android.os.Build
import android.provider.Settings
import java.util.UUID
import kotlin.math.abs
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Native Android DSP engine bound directly to ExoPlayer's audioSessionId.
 *
 * Uses [DynamicsProcessing] on API 28+ (5/10-band EQ, preamp/headroom,
 * low-shelf bass boost, anti-clipping limiter, L/R balance) with automatic
 * fallback (or user-selected compatibility mode) to universal Android
 * [Equalizer] + [BassBoost] + [LoudnessEnhancer] + [Virtualizer].
 */
class AudioEffectsManager(private val context: Context) {
    private var sessionId: Int = 0
    private var lastConfig: Map<String, Any?>? = null
    private var activeEngine: String = "none"
    private var lastError: String? = null

    // API 28+ DynamicsProcessing
    private var dynamicsProcessing: DynamicsProcessing? = null
    private var dpBandCount: Int = 0
    private var dpSupportedByHal: Boolean? = null

    // Universal Hardware fallback effects
    private var legacyEqualizer: Equalizer? = null
    private var legacyBassBoost: BassBoost? = null
    private var legacyLoudness: LoudnessEnhancer? = null

    // Stereo width (Virtualizer)
    private var virtualizer: Virtualizer? = null

    companion object {
        private const val EFFECT_PRIORITY = 100
        private val UUID_DYNAMICS_PROCESSING =
            UUID.fromString("7261676f-6d75-7369-6364-28e2fd3ac39e")

        private val CUTOFFS_10_BAND = floatArrayOf(
            44f, 88f, 177f, 354f, 707f, 1414f, 2828f, 5657f, 11314f, 20000f
        )
        private val CUTOFFS_5_BAND = floatArrayOf(
            118f, 458f, 1810f, 7100f, 20000f
        )
    }

    private fun isDynamicsProcessingInHal(): Boolean {
        dpSupportedByHal?.let { return it }
        val result = if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            false
        } else {
            try {
                AudioEffect.queryEffects()?.any { it.type == UUID_DYNAMICS_PROCESSING } ?: false
            } catch (_: Throwable) {
                true
            }
        }
        dpSupportedByHal = result
        return result
    }

    fun isSystemMonoEnabled(): Boolean {
        return try {
            Settings.System.getInt(context.contentResolver, "master_mono", 0) == 1
        } catch (_: Throwable) {
            false
        }
    }

    fun setSystemMonoEnabled(enabled: Boolean): Map<String, Any?> {
        // Attempt direct write if WRITE_SETTINGS is granted; otherwise indicate
        // Android's Accessibility Audio Adjustment screen should be opened.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.System.canWrite(context)) {
            try {
                val ok = Settings.System.putInt(
                    context.contentResolver,
                    "master_mono",
                    if (enabled) 1 else 0
                )
                if (ok) {
                    return mapOf("applied" to true, "monoEnabled" to isSystemMonoEnabled())
                }
            } catch (_: Throwable) {}
        }
        return mapOf(
            "applied" to false,
            "needsSystemSettings" to true,
            "monoEnabled" to isSystemMonoEnabled()
        )
    }

    fun openMonoAudioSettings(): Boolean {
        return try {
            val intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
            true
        } catch (_: Throwable) {
            false
        }
    }

    fun getCapabilities(): Map<String, Any> {
        val supportsDp = isDynamicsProcessingInHal()
        return mapOf(
            "supported" to true,
            "supportsDynamicsProcessing" to supportsDp,
            "supports10Band" to supportsDp,
            "supportsLimiter" to supportsDp,
            "supportsBalance" to supportsDp,
            "supportsVirtualizer" to true,
            "systemMonoEnabled" to isSystemMonoEnabled(),
            "activeEngine" to activeEngine,
            "sessionId" to sessionId,
            "apiLevel" to Build.VERSION.SDK_INT
        )
    }

    fun attachSession(newSessionId: Int): Map<String, Any?> {
        if (newSessionId <= 0) {
            return statusMap(applied = false, error = "No active audio session")
        }
        if (sessionId == newSessionId && (dynamicsProcessing != null || legacyEqualizer != null)) {
            return lastConfig?.let { applyProfile(it) } ?: statusMap(applied = true)
        }
        releaseEffects()
        sessionId = newSessionId
        return lastConfig?.let { applyProfile(it) } ?: statusMap(applied = true)
    }

    fun applyProfile(config: Map<String, Any?>): Map<String, Any?> {
        lastConfig = config
        if (sessionId <= 0) {
            activeEngine = "none"
            return statusMap(applied = false, error = "Play a track to attach audio session")
        }

        val enabled = (config["enabled"] as? Boolean) ?: false
        val forceCompat = (config["useCompatibilityEngine"] as? Boolean) ?: false
        val monoEnabled = (config["monoEnabled"] as? Boolean) ?: false
        val bandCount = ((config["bandCount"] as? Number)?.toInt() ?: 10).let {
            if (it == 5) 5 else 10
        }
        val rawBands = (config["bandGainsDb"] as? List<*>)
            ?.mapNotNull { (it as? Number)?.toFloat() }
            ?: List(bandCount) { 0f }
        val preampDb = ((config["preampDb"] as? Number)?.toFloat() ?: 0f).coerceIn(-12f, 12f)
        val autoHeadroom = (config["autoHeadroom"] as? Boolean) ?: true
        val limiterEnabled = (config["limiterEnabled"] as? Boolean) ?: true
        val bassBoost = ((config["bassBoost"] as? Number)?.toFloat() ?: 0f).coerceIn(0f, 1f)
        val bassFreqHz = ((config["bassFrequencyHz"] as? Number)?.toFloat() ?: 80f).coerceIn(40f, 150f)
        val virtStrength = if (monoEnabled) {
            0f
        } else {
            ((config["virtualizer"] as? Number)?.toFloat() ?: 0f).coerceIn(0f, 1f)
        }
        val balance = ((config["balance"] as? Number)?.toFloat() ?: 0f).coerceIn(-1f, 1f)

        var applied = false
        lastError = null

        val tryDp = !forceCompat &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            isDynamicsProcessingInHal()

        if (tryDp) {
            try {
                releaseLegacyEffectsOnly()
                val ok = applyDynamicsProcessing(
                    enabled = enabled,
                    bandCount = bandCount,
                    bandGainsDb = rawBands,
                    preampDb = preampDb,
                    autoHeadroom = autoHeadroom,
                    limiterEnabled = limiterEnabled,
                    bassBoost = bassBoost,
                    bassFreqHz = bassFreqHz,
                    balance = balance
                )
                if (ok) {
                    activeEngine = "dynamicsProcessing"
                    applied = true
                }
            } catch (e: Throwable) {
                lastError = "DP fallback: ${e.message ?: e.javaClass.simpleName}"
                releaseDynamicsProcessingOnly()
            }
        } else {
            releaseDynamicsProcessingOnly()
        }

        if (!applied) {
            try {
                applyLegacyEffects(
                    enabled = enabled,
                    bandGainsDb = rawBands,
                    preampDb = preampDb,
                    bassBoost = bassBoost
                )
                activeEngine = "legacyEqualizer"
                applied = true
            } catch (e: Throwable) {
                activeEngine = "none"
                lastError = e.message ?: e.javaClass.simpleName
            }
        }

        applyVirtualizer(enabled = enabled && virtStrength > 0.01f, strength = virtStrength)
        return statusMap(applied = applied, error = lastError)
    }

    private fun statusMap(applied: Boolean, error: String? = null): Map<String, Any?> {
        return mapOf(
            "applied" to applied,
            "engine" to activeEngine,
            "sessionId" to sessionId,
            "systemMonoEnabled" to isSystemMonoEnabled(),
            "error" to error
        )
    }

    private fun applyDynamicsProcessing(
        enabled: Boolean,
        bandCount: Int,
        bandGainsDb: List<Float>,
        preampDb: Float,
        autoHeadroom: Boolean,
        limiterEnabled: Boolean,
        bassBoost: Float,
        bassFreqHz: Float,
        balance: Float
    ): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return false

        if (dynamicsProcessing == null || dpBandCount != bandCount) {
            releaseDynamicsProcessingOnly()

            val cfg = DynamicsProcessing.Config.Builder(
                DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
                2,
                true,
                bandCount,
                false,
                0,
                true,
                1,
                true
            ).build()
            val instance = DynamicsProcessing(EFFECT_PRIORITY, sessionId, cfg)
            if (!instance.hasControl()) {
                instance.release()
                return false
            }
            dynamicsProcessing = instance
            dpBandCount = bandCount
        }

        val dp = dynamicsProcessing ?: return false
        if (!dp.hasControl()) {
            releaseDynamicsProcessingOnly()
            return false
        }
        if (!enabled) {
            dp.enabled = false
            return true
        }

        dp.enabled = true

        val cutoffs = if (bandCount == 5) CUTOFFS_5_BAND else CUTOFFS_10_BAND
        var maxPositiveGain = 0f
        val preEq = DynamicsProcessing.Eq(true, true, bandCount)
        for (i in 0 until bandCount) {
            val gain = (bandGainsDb.getOrNull(i) ?: 0f).coerceIn(-15f, 15f)
            if (gain > maxPositiveGain) maxPositiveGain = gain
            val band = DynamicsProcessing.EqBand(true, cutoffs[i], gain)
            preEq.setBand(i, band)
            dp.setPreEqBandAllChannelsTo(i, band)
        }
        dp.setPreEqAllChannelsTo(preEq)

        // Post-EQ low-shelf bass boost (0..+9 dB)
        val bassGainDb = bassBoost * 9.0f
        val postBand = DynamicsProcessing.EqBand(bassGainDb > 0.05f, bassFreqHz, bassGainDb)
        val postEq = DynamicsProcessing.Eq(true, bassGainDb > 0.05f, 1)
        postEq.setBand(0, postBand)
        dp.setPostEqBandAllChannelsTo(0, postBand)
        dp.setPostEqAllChannelsTo(postEq)

        // Gentle proportional auto-headroom so boosts stay punchy while avoiding clipping
        val peakBoost = maxPositiveGain + bassGainDb
        val excess = peakBoost - 3.0f
        val headroomDb = if (autoHeadroom && excess > 0f) -min(excess * 0.5f, 6f) else 0f
        val baseInputGain = (preampDb + headroomDb).coerceIn(-24f, 15f)

        // Per-channel Left/Right stereo balance
        val absBal = abs(balance)
        val attenDb = if (absBal >= 0.98f) -60f else -36f * absBal
        val leftGain = baseInputGain + if (balance > 0f) attenDb else 0f
        val rightGain = baseInputGain + if (balance < 0f) attenDb else 0f
        dp.setInputGainbyChannel(0, leftGain)
        dp.setInputGainbyChannel(1, rightGain)

        // Soft-knee anti-clipping limiter
        val limiter = DynamicsProcessing.Limiter(
            true,
            limiterEnabled,
            0,
            1.0f,
            60.0f,
            10.0f,
            -0.5f,
            0.0f
        )
        dp.setLimiterAllChannelsTo(limiter)
        dp.enabled = true
        return true
    }

    private fun applyLegacyEffects(
        enabled: Boolean,
        bandGainsDb: List<Float>,
        preampDb: Float,
        bassBoost: Float
    ) {
        if (legacyEqualizer == null) {
            legacyEqualizer = Equalizer(EFFECT_PRIORITY, sessionId)
        }
        val eq = legacyEqualizer
        if (eq != null) {
            eq.enabled = enabled
            if (enabled) {
                val nBands = eq.numberOfBands.toInt()
                val range = eq.bandLevelRange
                val minMb = range[0].toInt()
                val maxMb = range[1].toInt()
                for (i in 0 until nBands) {
                    val srcIdx = if (bandGainsDb.isEmpty()) 0 else {
                        ((i.toFloat() / nBands) * bandGainsDb.size).toInt()
                            .coerceIn(0, bandGainsDb.lastIndex)
                    }
                    val gainMb = (bandGainsDb.getOrElse(srcIdx) { 0f } * 100f)
                        .roundToInt()
                        .coerceIn(minMb, maxMb)
                    eq.setBandLevel(i.toShort(), gainMb.toShort())
                }
            }
        }

        try {
            if (legacyBassBoost == null) {
                legacyBassBoost = BassBoost(EFFECT_PRIORITY, sessionId)
            }
            legacyBassBoost?.let { bb ->
                if (enabled && bassBoost > 0.01f) {
                    bb.enabled = true
                    bb.setStrength((bassBoost * 1000f).roundToInt().coerceIn(0, 1000).toShort())
                } else {
                    bb.enabled = false
                }
            }
        } catch (_: Throwable) {}

        try {
            if (legacyLoudness == null) {
                legacyLoudness = LoudnessEnhancer(sessionId)
            }
            legacyLoudness?.let { le ->
                if (enabled && preampDb > 0.1f) {
                    le.setTargetGain((preampDb * 100f).roundToInt().coerceIn(0, 1500))
                    le.enabled = true
                } else {
                    le.enabled = false
                }
            }
        } catch (_: Throwable) {}
    }

    private fun applyVirtualizer(enabled: Boolean, strength: Float) {
        try {
            if (!enabled) {
                virtualizer?.enabled = false
                return
            }
            if (virtualizer == null) {
                virtualizer = Virtualizer(EFFECT_PRIORITY, sessionId)
            }
            virtualizer?.let { v ->
                if (v.strengthSupported) {
                    v.setStrength((strength * 1000f).roundToInt().coerceIn(0, 1000).toShort())
                }
                v.enabled = true
            }
        } catch (_: Throwable) {}
    }

    private fun releaseDynamicsProcessingOnly() {
        try { dynamicsProcessing?.release() } catch (_: Throwable) {}
        dynamicsProcessing = null
        dpBandCount = 0
    }

    private fun releaseLegacyEffectsOnly() {
        try { legacyEqualizer?.release() } catch (_: Throwable) {}
        try { legacyBassBoost?.release() } catch (_: Throwable) {}
        try { legacyLoudness?.release() } catch (_: Throwable) {}
        legacyEqualizer = null
        legacyBassBoost = null
        legacyLoudness = null
    }

    fun releaseEffects() {
        releaseDynamicsProcessingOnly()
        releaseLegacyEffectsOnly()
        try { virtualizer?.release() } catch (_: Throwable) {}
        virtualizer = null
        activeEngine = "none"
    }

    fun release() {
        releaseEffects()
        sessionId = 0
    }
}

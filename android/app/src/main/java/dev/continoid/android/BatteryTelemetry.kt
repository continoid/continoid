package dev.continoid.android

import android.content.Context
import android.content.Intent
import android.os.BatteryManager
import android.os.Build

internal const val BATTERY_DETAILS_FEATURE_KEY = "battery_details_draft1"

/**
 * Pure-Android battery telemetry for the optional `battery_details_draft1` fields on
 * `battery.update` (docs/protocol.md). Requires no permissions beyond the sticky battery
 * broadcast and public BatteryManager properties.
 */
data class BatteryDetails(
    val plugged: Boolean? = null,
    val source: String? = null,
    val currentMa: Int? = null,
    val voltageMv: Int? = null,
    val powerMw: Int? = null,
    val chargerMw: Int? = null,
    val tempDeciC: Int? = null,
    val timeToFullMin: Int? = null,
    val timeToEmptyMin: Int? = null,
)

internal object BatteryTelemetryMath {
    private val invertedMilliAmpVendors = setOf("realme", "oppo", "oneplus")

    /**
     * Converts `BATTERY_PROPERTY_CURRENT_NOW` into net milliamps entering the battery (+ = charging,
     * - = discharging). Handles vendors that report mA with inverted polarity (realme/OPPO/OnePlus)
     * as well as standard Android µA reporting.
     */
    fun normaliseCurrentMa(raw: Int?, manufacturer: String?): Int? {
        if (raw == null || raw == Int.MIN_VALUE || raw == 0) return null
        val brand = manufacturer.orEmpty().lowercase()
        val isInvertedVendor = invertedMilliAmpVendors.any { brand.contains(it) }
        val ma = when {
            isInvertedVendor && kotlin.math.abs(raw) < 20_000 -> -raw
            kotlin.math.abs(raw) >= 20_000 -> raw / 1_000
            else -> raw
        }
        return ma.takeIf { it in -20_000..20_000 && it != 0 }
    }

    /** Instantaneous charging power in mW while plugged, or null if not charging/unavailable. */
    fun powerMw(netMa: Int?, voltageMv: Int?): Int? {
        if (netMa == null || voltageMv == null || netMa <= 0 || voltageMv <= 0) return null
        val mw = (netMa.toLong() * voltageMv.toLong()) / 1_000L
        return mw.toInt().takeIf { it in 1..250_000 }
    }

    /** Maximum charger power advertised via sticky extras (`max_charging_current` uA, `max_charging_voltage` uV). */
    fun chargerMw(maxCurrentUa: Int?, maxVoltageUv: Int?): Int? {
        if (maxCurrentUa == null || maxVoltageUv == null || maxCurrentUa <= 0 || maxVoltageUv <= 0) return null
        val mw = (maxCurrentUa.toLong() * maxVoltageUv.toLong()) / 1_000_000_000L
        return mw.toInt().takeIf { it in 1..250_000 }
    }

    /** Estimates minutes until full using charge counter (µAh) and net charging current (mA). */
    fun minutesToFull(level: Int, chargeCounterUah: Long?, netMa: Int?): Int? {
        if (level !in 1..99 || chargeCounterUah == null || chargeCounterUah <= 0L || netMa == null || netMa <= 0) return null
        val totalUah = chargeCounterUah.toDouble() / (level.toDouble() / 100.0)
        val remainingMah = ((totalUah - chargeCounterUah.toDouble()) / 1_000.0).coerceAtLeast(0.0)
        val minutes = (remainingMah / netMa.toDouble() * 60.0).toInt()
        return minutes.takeIf { it in 0..2_880 }
    }

    /** Estimates minutes until empty using charge counter (µAh) and discharging current (mA < 0). */
    fun minutesToEmpty(level: Int, chargeCounterUah: Long?, netMa: Int?): Int? {
        if (level !in 1..100 || chargeCounterUah == null || chargeCounterUah <= 0L || netMa == null || netMa >= 0) return null
        val remainingMah = chargeCounterUah.toDouble() / 1_000.0
        val minutes = (remainingMah / (-netMa).toDouble() * 60.0).toInt()
        return minutes.takeIf { it in 1..10_080 }
    }
}

internal object BatteryTelemetryReader {
    fun current(context: Context, intent: Intent): BatteryDetails {
        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, 100)
        val percent = if (level >= 0 && scale > 0) (level * 100 / scale).coerceIn(0, 100) else -1
        val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, BatteryManager.BATTERY_STATUS_UNKNOWN)
        val pluggedRaw = intent.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0)
        val plugged = pluggedRaw != 0
        val charging = status == BatteryManager.BATTERY_STATUS_CHARGING
        val full = status == BatteryManager.BATTERY_STATUS_FULL || (plugged && percent >= 100)
        val source = when (pluggedRaw) {
            BatteryManager.BATTERY_PLUGGED_AC -> "ac"
            BatteryManager.BATTERY_PLUGGED_USB -> "usb"
            BatteryManager.BATTERY_PLUGGED_WIRELESS -> "wireless"
            BatteryManager.BATTERY_PLUGGED_DOCK -> "dock"
            else -> null
        }

        val bm = context.getSystemService(BatteryManager::class.java)
        val rawNow = runCatching {
            bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CURRENT_NOW)?.takeIf { it != Int.MIN_VALUE && it != 0 }
        }.getOrNull()
        val netMa = BatteryTelemetryMath.normaliseCurrentMa(rawNow, Build.MANUFACTURER)
        val voltageRaw = intent.getIntExtra(BatteryManager.EXTRA_VOLTAGE, -1)
        val voltageMv = voltageRaw.takeIf { it in 2_500..5_000 }
        val chargeCounter = runCatching {
            bm?.getLongProperty(BatteryManager.BATTERY_PROPERTY_CHARGE_COUNTER)?.takeIf { it != Long.MIN_VALUE && it > 0L }
        }.getOrNull()
        val maxCurrentUa = intent.getIntExtra("max_charging_current", -1).takeIf { it > 0 }
        val maxVoltageUv = intent.getIntExtra("max_charging_voltage", -1).takeIf { it > 0 }
        val chargerMw = BatteryTelemetryMath.chargerMw(maxCurrentUa, maxVoltageUv)
        val powerMw = if (plugged && !full) BatteryTelemetryMath.powerMw(netMa, voltageMv) else null
        val tempDeciC = intent.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE)
            .takeIf { it != Int.MIN_VALUE && it in -200..1_000 }
        val sysRemainingMin = if (plugged && !full && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            runCatching {
                bm?.computeChargeTimeRemaining()?.takeIf { it > 0L }?.let { (it / 60_000L).toInt() }
            }.getOrNull()?.takeIf { it in 0..2_880 }
        } else {
            null
        }
        val timeToFullMin = when {
            full || !plugged -> null
            sysRemainingMin != null -> sysRemainingMin
            charging -> BatteryTelemetryMath.minutesToFull(percent, chargeCounter, netMa)
            else -> null
        }
        val timeToEmptyMin = if (!plugged) BatteryTelemetryMath.minutesToEmpty(percent, chargeCounter, netMa) else null

        return BatteryDetails(
            plugged = plugged,
            source = source,
            currentMa = netMa,
            voltageMv = voltageMv,
            powerMw = powerMw,
            chargerMw = chargerMw,
            tempDeciC = tempDeciC,
            timeToFullMin = timeToFullMin,
            timeToEmptyMin = timeToEmptyMin,
        )
    }
}

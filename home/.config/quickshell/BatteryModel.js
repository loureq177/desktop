.pragma library

// Pure power-source status derivation and low-battery warning policy for Battery.qml.
// Combines sysfs charger online state with kernel battery status so EC lag, slow USB-C PD
// negotiation, and mid-charge status flickers never falsely look like discharging or pop
// low-battery alerts while plugged in.

var LOW_LEVELS = [5, 10];
var LOW_WARN_SETTLE_MS = 4000;

function parseProbe(output) {
	var lines = String(output || "").split("\n");
	return {
		chargerOnline: (lines[0] || "").trim() === "1",
		kernelStatus: (lines[1] || "").trim()
	};
}

// Effective battery status combining kernel battery status with live AC/USB charger online state.
// While a charger is online, a lagging or flickering "Discharging"/"Unknown"/"" kernel status
// is reported as "Charging" while preserving "Full" and battery-care's "Not charging".
// Right after an unplug (unplugSettling), report "Discharging" until the battery EC catches up.
function deriveStatus(kernelStatus, chargerOnline, unplugSettling) {
	var st = String(kernelStatus || "").trim();
	if (chargerOnline) {
		if (st === "Full" || st === "Not charging" || st === "Charging")
			return st;
		return "Charging";
	}
	if (unplugSettling)
		return "Discharging";
	return st;
}

// Tracks the grace window after a charger unplugs while the battery EC still reports its
// pre-unplug status (~2.3 s lag). Stays settled through intermediate "Unknown"/"Not charging"
// blips and clears once the charger returns or the battery reports "Discharging".
function stepUnplugSettle(prevOnline, nextOnline, nextKernelStatus, settling) {
	var st = String(nextKernelStatus || "").trim();
	if (nextOnline || st === "Discharging")
		return { settling: false, timer: "stop" };
	if (prevOnline && !nextOnline)
		return { settling: true, timer: "restart" };
	return { settling: !!settling, timer: "keep" };
}

// Re-arms low-battery thresholds only once charging actually recovers past them, so transient
// USB-C PD dropouts while charging from low % cannot re-trigger already-shown warnings.
function rearmWarnedAt(percent, warnedAt) {
	if (percent > 10)
		return 101;
	if (percent > 5 && warnedAt <= 5)
		return 10;
	return warnedAt;
}

// Returns the threshold (5 or 10) to notify for, or 0 when suppressed.
function pendingLowLevel(present, onBattery, chargerOnline, percent, warnedAt) {
	if (!present || !onBattery || chargerOnline)
		return 0;
	for (var i = 0; i < LOW_LEVELS.length; i++) {
		var level = LOW_LEVELS[i];
		if (percent <= level && level < warnedAt)
			return level;
	}
	return 0;
}

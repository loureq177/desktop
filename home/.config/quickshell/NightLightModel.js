.pragma library

// Pure schedule, ramp, and hyprsunset.conf helpers for Modes.qml.

function padClock(hhmm) {
	var m = String(hhmm !== undefined && hhmm !== null ? hhmm : "").trim().match(/^(\d{1,2}):(\d{1,2})$/);
	if (!m)
		return "";
	var h = parseInt(m[1], 10);
	var min = parseInt(m[2], 10);
	if (h < 0 || h > 23 || min < 0 || min > 59)
		return "";
	return String(h).padStart(2, "0") + ":" + String(min).padStart(2, "0");
}

function secondsOfDay(hhmm) {
	var parts = String(hhmm || "").split(":").map(Number);
	return (parts[0] || 0) * 3600 + (parts[1] || 0) * 60;
}

function kelvinFor(percent, weakest, strongest) {
	var k = weakest - percent / 100 * (weakest - strongest);
	return Math.max(strongest, Math.min(weakest, Math.round(k / 100) * 100));
}

// Milliseconds until the next scheduled night-light ramp trigger (always > 0).
function nextRampMs(now, nightStart, dayStart, rampSec) {
	var sec = now.getHours() * 3600 + now.getMinutes() * 60 + now.getSeconds();
	var ms = now.getMilliseconds();
	var nightAt = (secondsOfDay(nightStart) - rampSec + 86400) % 86400;
	var dayAt = (secondsOfDay(dayStart) - rampSec + 86400) % 86400;
	var toNight = ((nightAt - sec + 86400) % 86400) * 1000 - ms;
	var toDay = ((dayAt - sec + 86400) % 86400) * 1000 - ms;
	if (toNight <= 0)
		toNight += 86400000;
	if (toDay <= 0)
		toDay += 86400000;
	return Math.min(toNight, toDay);
}

function isNightWindow(now, nightStart, dayStart, rampSec) {
	var sec = now.getHours() * 3600 + now.getMinutes() * 60 + now.getSeconds();
	var nightAt = (secondsOfDay(nightStart) - rampSec + 86400) % 86400;
	var dayAt = (secondsOfDay(dayStart) - rampSec + 86400) % 86400;
	return nightAt < dayAt ? (sec >= nightAt && sec < dayAt) : (sec >= nightAt || sec < dayAt);
}

function rampKelvin(from, to, elapsedMs, durationMs) {
	var t = Math.max(0, Math.min(1, elapsedMs / Math.max(1, durationMs)));
	var eased = t * t * (3 - 2 * t);
	return { done: t >= 1, kelvin: t >= 1 ? to : Math.round(from + (to - from) * eased) };
}

function formatConfig(dayStart, nightStart, kelvin) {
	return "max-gamma = 150\n\n"
		+ "profile {\n    time = " + dayStart + "\n    identity = true\n}\n\n"
		+ "profile {\n    time = " + nightStart + "\n    temperature = " + kelvin + "\n}\n";
}

function parseConfig(text) {
	var out = { kelvin: null, dayStart: "", nightStart: "" };
	var found = /temperature\s*=\s*(\d+)/.exec(text);
	if (found)
		out.kelvin = parseInt(found[1], 10);
	var profiles = text.match(/profile\s*\{[^}]*\}/g) || [];
	for (var i = 0; i < profiles.length; i++) {
		var p = profiles[i];
		var time = /time\s*=\s*([0-9]{1,2}:[0-9]{2})/.exec(p);
		if (!time)
			continue;
		if (/identity\s*=\s*true/.test(p))
			out.dayStart = padClock(time[1]);
		else
			out.nightStart = padClock(time[1]);
	}
	return out;
}

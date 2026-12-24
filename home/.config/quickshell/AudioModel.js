.pragma library

// Pure stream classification & sustained-audio qualification rules for Audio.qml.
// Separates real media/games/calls from transient app notification sounds (e.g. Electron/Chromium
// chimes played without media.role="notification" that linger corked or silent in PipeWire).

var IGNORED_ROLES = {
	event: true,
	notification: true,
	alert: true,
	test: true,
	accessibility: true
};

var MEDIA_ROLES = {
	music: true,
	video: true,
	movie: true,
	game: true,
	communication: true,
	phone: true,
	production: true
};

var IGNORED_NAME_RE = /^(pw-play|canberra|libcanberra|quickshell|record_mix|paplay|aplay|speech-dispatcher|spd-say|espeak|orca)|loopback/i;
var IGNORED_MEDIA_NAME_RE = /^(notification|alert|event|bell|chime|ding|ring|sound[- ]?effect|ui[- ]?sound|system[- ]?sound)\b/i;
var MIC_IGNORED_RE = /^pw-record$|^quickshell|^echo[-_]cancel|^effect_input\.|loopback/i;

// Per-stream cube-root peak threshold (~-78 dB linear) to ignore silent WebAudio contexts and
// faint chime decay tails, continuous audible hold before admitting unlabeled non-MPRIS streams,
// and short silence grace bridging natural pauses between spoken words or musical beats.
var AUDIBLE_PEAK_THRESHOLD = 0.05;
var QUALIFY_MS = 2200;
var SILENCE_GRACE_MS = 350;

function streamProps(node) {
	return (node && node.properties) ? node.properties : ({});
}

// Streams excluded unconditionally: system/UI sound players, recording loopbacks, and explicit
// event/notification/alert/test roles.
function isHardIgnored(node) {
	if (!node || !node.audio || !node.isStream || !node.isSink)
		return true;
	var props = streamProps(node);
	var name = String(node.name || "");
	var app = String(props["application.name"] || "");
	var bin = String(props["application.process.binary"] || "");
	var role = String(props["media.role"] || "").toLowerCase();
	var mediaName = String(props["media.name"] || "").trim();
	if (IGNORED_ROLES[role])
		return true;
	if (mediaName !== "" && IGNORED_MEDIA_NAME_RE.test(mediaName))
		return true;
	return IGNORED_NAME_RE.test(name) || IGNORED_NAME_RE.test(app) || IGNORED_NAME_RE.test(bin);
}

// Explicit media/game/call role set by the app or WirePlumber.
function hasIntrinsicMediaRole(node) {
	var role = String(streamProps(node)["media.role"] || "").toLowerCase();
	return !!MEDIA_ROLES[role];
}

// True when a playback stream is linked to a real output sink (not a capture/monitor stream such
// as record_mix or Quickshell's own PwNodePeakMonitor).
function isRealSinkLink(link, streamIds) {
	if (!link || !link.source || !streamIds[link.source.id])
		return false;
	var target = link.target;
	return !!(target && target.isSink && !target.isStream && target.name !== "record_mix");
}

// Active non-system microphone capture stream nodes (voice calls).
function micCaptureNodes(linkGroups) {
	var out = [];
	for (var i = 0; i < (linkGroups || []).length; i++) {
		var target = linkGroups[i] ? linkGroups[i].target : null;
		if (target && target.isStream && !MIC_IGNORED_RE.test(String(target.name || "")))
			out.push(target);
	}
	return out;
}

// Builds a lookup of active non-system microphone capture apps (PIDs and normalized app/binary
// names) so voice-call playback streams qualify immediately even before anyone speaks.
function collectMicKeys(nodes) {
	var pids = {};
	var names = {};
	for (var i = 0; i < (nodes || []).length; i++) {
		var target = nodes[i];
		if (!target)
			continue;
		var props = streamProps(target);
		var pid = String(props["application.process.id"] || "").trim();
		var app = String(props["application.name"] || "").trim().toLowerCase();
		var bin = String(props["application.process.binary"] || "").trim().toLowerCase();
		if (pid !== "")
			pids[pid] = true;
		if (app !== "")
			names[app] = true;
		if (bin !== "")
			names[bin] = true;
	}
	return { pids: pids, names: names };
}

function matchesMicKeys(node, micKeys) {
	if (!node || !micKeys)
		return false;
	var props = streamProps(node);
	var pid = String(props["application.process.id"] || "").trim();
	if (pid !== "" && micKeys.pids[pid])
		return true;
	var app = String(props["application.name"] || "").trim().toLowerCase();
	var bin = String(props["application.process.binary"] || "").trim().toLowerCase();
	return (app !== "" && !!micKeys.names[app]) || (bin !== "" && !!micKeys.names[bin]);
}

// True when a ready, non-ignored playback stream should be surfaced in Sound & Bar:
// either it carries an explicit media/game/call role, matches an active MPRIS player, belongs to
// an app actively capturing the microphone (call), or has proven sustained audible playback.
function isQualifiedStream(node, hasMpris, micKeys, qualifiedIds) {
	if (!node || !node.ready || isHardIgnored(node))
		return false;
	if (qualifiedIds && qualifiedIds[node.id])
		return true;
	if (hasIntrinsicMediaRole(node))
		return true;
	if (hasMpris)
		return true;
	if (matchesMicKeys(node, micKeys))
		return true;
	return false;
}

// Keeps only qualified IDs whose PipeWire node still exists, avoiding stale entries if PipeWire
// later recycles a node ID.
function pruneQualifiedIds(qualifiedIds, liveNodes) {
	var live = {};
	for (var i = 0; i < (liveNodes || []).length; i++) {
		if (liveNodes[i])
			live[liveNodes[i].id] = true;
	}
	var next = {};
	var changed = false;
	var keys = Object.keys(qualifiedIds || {});
	for (var j = 0; j < keys.length; j++) {
		var k = keys[j];
		if (live[k])
			next[k] = true;
		else
			changed = true;
	}
	return changed ? next : null;
}

// --- Source window resolution -------------------------------------------------
// Turn whatever MPRIS/PipeWire/desktop-entry metadata we have into stable Hyprland
// window class candidates, track title hints, and PIDs. No machine-specific names.

var GENERIC_MEDIA_NAME_RE = /^(playback|audio ?stream|audio-stream|stream|media|app|application|unknown|untitled|alsa plug-in.*)$/i;
var GENERIC_ID_SUFFIX_RE = /^(client|app|application|desktop|launcher)$/;

function tokenBase(raw) {
	var s = String(raw == null ? "" : raw).trim().toLowerCase();
	if (s === "")
		return "";
	if ((s.charAt(0) === '"' && s.charAt(s.length - 1) === '"') || (s.charAt(0) === "'" && s.charAt(s.length - 1) === "'"))
		s = s.slice(1, -1).trim();
	if (s.slice(-8) === ".desktop")
		s = s.slice(0, -8);
	var slash = s.lastIndexOf("/");
	if (slash >= 0)
		s = s.slice(slash + 1);
	return s;
}

// Unique lowercase class-like tokens from MPRIS identity/desktopEntry, the resolved
// desktop file (StartupWMClass/Exec), and the PipeWire stream properties.
function sourceTokens(info) {
	var out = [];
	var seen = {};
	function pushBase(s) {
		if (s === "" || seen[s])
			return;
		seen[s] = true;
		out.push(s);
	}
	function push(raw) {
		pushBase(tokenBase(raw));
	}
	function pushId(raw) {
		var s = tokenBase(raw);
		if (s === "")
			return;
		pushBase(s);
		if (s.indexOf(".") >= 0 && !/\s/.test(s)) {
			var parts = s.split(".");
			var last = parts[parts.length - 1];
			if (last.length >= 3 && !GENERIC_ID_SUFFIX_RE.test(last))
				pushBase(last);
		}
	}
	var it = info || {};
	push(it.startupClass);
	push(it.binary);
	push(it.appName);
	pushId(it.desktopEntry);
	pushId(it.desktopId);
	push(it.identity);
	var exec = String(it.execString || "").trim();
	if (exec !== "") {
		var parts = exec.split(/\s+/);
		for (var i = 0; i < parts.length; i++) {
			var part = parts[i].replace(/^["']|["']$/g, "");
			if (part === "" || /^[A-Za-z_][A-Za-z0-9_]*=/.test(part))
				continue;
			var base = tokenBase(part);
			if (base === "env")
				continue;
			if (base === "flatpak") {
				for (var j = i + 1; j < parts.length; j++) {
					var next = parts[j].replace(/^["']|["']$/g, "");
					if (next === "run" || next.charAt(0) === "-")
						continue;
					pushId(next);
					break;
				}
				break;
			}
			if (base !== "" && base.charAt(0) !== "-")
				pushBase(base);
			break;
		}
	}
	return out;
}

// Track titles are the precise hint for choosing the right browser window/tab;
// generic PipeWire media names (Playback, ALSA plug-in…) are skipped.
function sourceTitleHints(trackTitle, props) {
	var out = [];
	var seen = {};
	function push(raw) {
		var s = String(raw == null ? "" : raw).replace(/[\r\n]+/g, " ").trim();
		if (s.length < 3 || GENERIC_MEDIA_NAME_RE.test(s))
			return;
		var key = s.toLowerCase();
		if (seen[key])
			return;
		seen[key] = true;
		out.push(s);
	}
	push(trackTitle);
	if (props)
		push(props["media.name"]);
	return out;
}

// PIDs from the stream (application.process.id) and Chromium-style MPRIS dbus names
// (org.mpris.MediaPlayer2.<app>.instance<PID>).
function sourcePids(dbusName, props) {
	var out = [];
	var seen = {};
	function push(raw) {
		var s = String(raw == null ? "" : raw).trim();
		if (!/^\d+$/.test(s) || s === "0" || seen[s])
			return;
		seen[s] = true;
		out.push(s);
	}
	if (props)
		push(props["application.process.id"]);
	var m = String(dbusName || "").match(/instance(\d+)(?:$|[._])/);
	if (m)
		push(m[1]);
	return out;
}

// Browsers (Chromium forks all register as "chromium") play in tabs of one window, so the window
// alone does not show the source: the active tab has to be the playing one.
var BROWSER_MPRIS_RE = /^org\.mpris\.MediaPlayer2\.(chromium|chrome|google-chrome|firefox|brave|vivaldi|opera|edge|msedge|librewolf|zen|floorp|waterfox|thorium)(?:[._-]|$)/i;

function isBrowserPlayer(dbusName) {
	return BROWSER_MPRIS_RE.test(String(dbusName || ""));
}

// Whether a configured special workspace (`Prefs.specials` entry: player/desktop/app/name/title)
// belongs to a media source. Structured player/desktop ids are authoritative; a plain app
// special matches the app/stream name or resolved tokens (e.g. WhatsApp webapp).
function specialMatches(special, info) {
	if (!special || !info)
		return false;
	var tokens = info.tokens || [];
	function low(raw) {
		return tokenBase(raw);
	}
	var identity = low(info.identity);
	var desktopEntry = low(info.desktopEntry);
	var desktopId = low(info.desktopId);
	var entryId = low(info.entryId);
	var entryName = low(info.entryName);
	var appName = low(info.appName);
	var binary = low(info.binary);
	var streamTitle = low(info.streamTitle);
	var player = low(special.player);
	var desktop = low(special.desktop);
	var app = low(special.app);
	var name = low(special.name);
	var title = low(special.title);

	if (player !== "") {
		var playerHit = identity === player || desktopEntry === player || desktopId === player
			|| tokens.indexOf(player) >= 0
			|| (identity !== "" && identity.indexOf(player) >= 0)
			|| (desktopEntry !== "" && desktopEntry.indexOf(player) >= 0);
		if (!playerHit)
			return false;
	}
	if (desktop !== "") {
		var desktopHit = desktopEntry === desktop || desktopId === desktop || entryId === desktop;
		if (!desktopHit)
			return false;
	}
	if (player !== "" || desktop !== "")
		return true;

	if (app !== "") {
		var appHit = appName === app || entryName === app || identity === app
			|| tokens.indexOf(app) >= 0
			|| (appName !== "" && (appName.indexOf(app) >= 0 || app.indexOf(appName) >= 0));
		return appHit;
	}
	// No structured identity: only exact name/title matches are safe.
	return (streamTitle !== "" && (streamTitle === name || streamTitle === title))
		|| (name !== "" && (appName === name || binary === name))
		|| (title !== "" && (appName === title || entryName === title));
}

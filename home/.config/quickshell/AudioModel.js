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

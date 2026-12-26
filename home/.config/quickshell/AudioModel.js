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
// Dedupe window while a paused player still reports Playing so rapid state bursts do not send
// duplicate pauses, and continuous silence before an active non-MPRIS stream (e.g. a paused game
// keeping its PipeWire link Active) resets as stopped.
var SINGLETON_PAUSE_COOLDOWN_MS = 1000;
var EXTERNAL_SILENCE_MS = 2500;

function streamProps(node) {
	return (node && node.properties) ? node.properties : ({});
}

// Constant-property pre-filter for PwObjectTracker: reads only immutable registry fields
// (audio, isStream, isSink, name) so binding/unbinding never feeds back into the tracked set.
function isTrackablePlaybackStream(node) {
	if (!node || !node.audio || !node.isStream || !node.isSink)
		return false;
	return !IGNORED_NAME_RE.test(String(node.name || ""));
}

// Streams excluded unconditionally: system/UI sound players, recording loopbacks, and explicit
// event/notification/alert/test roles.
function isHardIgnored(node) {
	if (!isTrackablePlaybackStream(node))
		return true;
	var props = streamProps(node);
	var app = String(props["application.name"] || "");
	var bin = String(props["application.process.binary"] || "");
	var role = String(props["media.role"] || "").toLowerCase();
	var mediaName = String(props["media.name"] || "").trim();
	if (IGNORED_ROLES[role])
		return true;
	if (mediaName !== "" && IGNORED_MEDIA_NAME_RE.test(mediaName))
		return true;
	return IGNORED_NAME_RE.test(app) || IGNORED_NAME_RE.test(bin);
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

// Excludes playerctld proxies and system/accessibility utilities from MPRIS lists and
// singleton playback enforcement.
function isIgnoredMprisPlayer(player) {
	if (!player)
		return true;
	var dbusName = String(player.dbusName || "").trim();
	if (dbusName === "" || dbusName.endsWith(".playerctld"))
		return true;
	var identity = String(player.identity || "").trim();
	var desktopEntry = String(player.desktopEntry || "").trim();
	var service = dbusName.replace(/^org\.mpris\.MediaPlayer2\./i, "");
	return (identity !== "" && IGNORED_NAME_RE.test(identity))
		|| (desktopEntry !== "" && IGNORED_NAME_RE.test(desktopEntry))
		|| IGNORED_NAME_RE.test(service);
}

function streamRawTitle(node) {
	var props = streamProps(node);
	return String(props["application.name"] || (node && (node.nickname || node.description || node.name)) || "").trim();
}

function streamMatchesPlayer(node, player) {
	if (!node || !player)
		return false;
	var props = streamProps(node);
	var pid = String(props["application.process.id"] || "").trim();
	var dbusName = String(player.dbusName || "");
	if (pid !== "" && dbusName.endsWith(".instance" + pid))
		return true;
	var title = streamRawTitle(node).toLowerCase();
	var bin = String(props["application.process.binary"] || "").trim().toLowerCase();
	var id = String(player.identity || "").trim().toLowerCase();
	var de = String(player.desktopEntry || "").trim().toLowerCase().replace(/\.desktop$/, "");
	if (title !== "" && id !== "" && (id === title || title.includes(id) || id.includes(title)))
		return true;
	if (bin !== "" && de !== "" && (de === bin || de.includes(bin) || bin.includes(de)))
		return true;
	var service = dbusName.replace(/^org\.mpris\.MediaPlayer2\./i, "").replace(/\.instance\d+$/i, "").toLowerCase();
	return service !== "" && (service === bin || service === title);
}

// Matches a PipeWire playback node to its MPRIS player, prioritizing exact PID instance matches.
function findMprisForStream(node, players) {
	if (!node || !players || players.length === 0)
		return null;
	var props = streamProps(node);
	var pid = String(props["application.process.id"] || "").trim();
	if (pid !== "") {
		for (var i = 0; i < players.length; i++) {
			if (players[i] && String(players[i].dbusName || "").endsWith(".instance" + pid))
				return players[i];
		}
	}
	for (var j = 0; j < players.length; j++) {
		if (streamMatchesPlayer(node, players[j]))
			return players[j];
	}
	return null;
}

function createSingletonState() {
	return {
		initialized: false,
		playingMpris: {},
		playingExternalStreams: {},
		pausedAt: {}
	};
}

function prunePausedAt(pausedAt, prevPlayingMpris, nextPlayingMpris, nowMs) {
	var next = {};
	var keys = Object.keys(pausedAt || {});
	for (var i = 0; i < keys.length; i++) {
		var dbus = keys[i];
		var ts = pausedAt[dbus];
		// Clear as soon as the player stops so restarting it within the window pauses the other player.
		if (prevPlayingMpris[dbus] && nextPlayingMpris[dbus] && nowMs >= ts && nowMs - ts < SINGLETON_PAUSE_COOLDOWN_MS)
			next[dbus] = ts;
	}
	return next;
}

// Enforces singleton media playback across MPRIS players and qualified non-MPRIS PipeWire streams.
// On first call (or while seedOnly is true during startup discovery), records active playback
// without pausing anything. Thereafter, when a newcomer starts playing, returns the other
// already-playing pausable MPRIS players to pause while suppressing duplicate pauses until a slow
// player reports stopped.
function reconcileSingletonPlayback(state, players, externalStreams, nowMs, seedOnly) {
	var prev = state || createSingletonState();
	var prevPlayingMpris = prev.playingMpris || {};
	var now = typeof nowMs === "number" && isFinite(nowMs) ? nowMs : 0;
	var allPlayers = [];
	var playingPlayers = [];
	var nextPlayingMpris = {};

	for (var i = 0; i < (players || []).length; i++) {
		var player = players[i];
		if (!player || isIgnoredMprisPlayer(player))
			continue;
		allPlayers.push(player);
		if (player.isPlaying) {
			playingPlayers.push(player);
			nextPlayingMpris[player.dbusName] = true;
		}
	}

	var nextPlayingExternal = {};
	var newExternalIds = [];
	for (var s = 0; s < (externalStreams || []).length; s++) {
		var node = externalStreams[s];
		if (!node || isHardIgnored(node) || findMprisForStream(node, allPlayers) !== null)
			continue;
		var key = String(node.id);
		nextPlayingExternal[key] = true;
		if (!prev.playingExternalStreams[key])
			newExternalIds.push(key);
	}

	var nextPausedAt = prunePausedAt(prev.pausedAt, prevPlayingMpris, nextPlayingMpris, now);
	if (!prev.initialized || seedOnly) {
		return {
			toPause: [],
			nextState: {
				initialized: true,
				playingMpris: nextPlayingMpris,
				playingExternalStreams: nextPlayingExternal,
				pausedAt: nextPausedAt
			}
		};
	}

	var newMpris = [];
	for (var m = 0; m < playingPlayers.length; m++) {
		var candidate = playingPlayers[m];
		if (!prevPlayingMpris[candidate.dbusName])
			newMpris.push(candidate);
	}

	var toPause = [];
	if (newMpris.length > 0) {
		var winnerDbus = newMpris[0].dbusName;
		for (var a = 0; a < playingPlayers.length; a++) {
			var other = playingPlayers[a];
			if (other.dbusName !== winnerDbus && other.canPause && nextPausedAt[other.dbusName] === undefined) {
				toPause.push(other);
				nextPausedAt[other.dbusName] = now;
			}
		}
	} else if (newExternalIds.length > 0) {
		for (var b = 0; b < playingPlayers.length; b++) {
			var active = playingPlayers[b];
			if (active.canPause && nextPausedAt[active.dbusName] === undefined) {
				toPause.push(active);
				nextPausedAt[active.dbusName] = now;
			}
		}
	}

	return {
		toPause: toPause,
		nextState: {
			initialized: true,
			playingMpris: nextPlayingMpris,
			playingExternalStreams: nextPlayingExternal,
			pausedAt: nextPausedAt
		}
	};
}

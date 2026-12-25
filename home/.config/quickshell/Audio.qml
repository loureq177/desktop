pragma Singleton
import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import QtQuick
import "AudioModel.js" as AudioModel
import "widgets"

// The default output and input. Their `audio` holds the volume (0..1) and
// mute, with real values once the node is `ready`.
Singleton {
	id: root

	readonly property PwNode sink: Pipewire.defaultAudioSink
	readonly property PwNode source: Pipewire.defaultAudioSource
	readonly property bool ready: sink?.ready ?? false
	readonly property bool muted: sink?.audio?.muted ?? false
	// Percent.
	readonly property int volume: Math.round(Math.min(1, sink?.audio?.volume ?? 0) * 100)
	readonly property bool inputMuted: source?.audio?.muted ?? false
	readonly property int inputVolume: Math.round(Math.min(1, source?.audio?.volume ?? 0) * 100)
	// Apps listening to the microphone: a call. Dictation (pw-record) and the recording's loopback aside.
	readonly property var micCaptureNodes: AudioModel.micCaptureNodes(micLinks.linkGroups)
	readonly property var micAppKeys: AudioModel.collectMicKeys(micCaptureNodes)
	readonly property bool micInUse: micCaptureNodes.length > 0
	// Muted from the call's pill: on again once the call ends, so dictation hears it.
	property bool mutedForCall: false
	readonly property string icon: muted ? "volume-x" : volume <= 1 ? "volume" : volume <= 50 ? "volume-1" : "volume-2"
	// How loud the microphone is while dictating, 0..1: from a quiet room (-30 dB) to -6 dB.
	// Quickshell's peak is the sample's cube root, 0.32 and 0.8 here.
	// Updated imperatively (not a declarative binding) so hot-reload teardown of PwNodePeakMonitor
	// never triggers Qt6's dead-context "Unable to assign [undefined] to double" warning.
	property real micLevel: 0
	// Live output level while non-system audio plays, 0..1.
	property real outputLevel: 0
	// Tracks whether non-silent audio is actively reaching the sink (clears ~280 ms after pause
	// instead of waiting 4-5 s for browsers/Spotify to cork their PipeWire stream).
	property bool sinkAudible: false

	function syncMicLevel(): void {
		var p = micPeak && micPeak.enabled ? micPeak.peak : NaN;
		micLevel = isFinite(p) ? Math.max(0, Math.min(1, (p - 0.28) / 0.52)) : 0;
	}

	function syncOutputLevel(): void {
		var p = sinkPeak ? sinkPeak.peak : NaN;
		outputLevel = playing && !muted && isFinite(p) ? Math.max(0, Math.min(1, (p - 0.08) / 0.72)) : 0;
	}

	onPlayingChanged: syncOutputLevel()
	onMutedChanged: {
		if (muted) {
			silenceHold.stop();
			sinkAudible = false;
		}
		syncOutputLevel();
	}

	// A key pressed past 0 or 100: the OSD bounces that way.
	signal atLimit(int direction)
	// Media transport key pressed (play, pause, next, previous): drives Media OSD.
	signal mediaTriggered(string action, string label)

	function playClick(): void {
		if (!root.muted)
			Quickshell.execDetached(["pw-play", "/usr/share/sounds/freedesktop/stereo/audio-volume-change.oga"]);
	}

	function step(delta: int): void {
		if (!sink?.audio)
			return;
		var edge = (delta > 0 && volume >= 100) || (delta < 0 && volume <= 0);
		if (edge) {
			atLimit(Math.sign(delta));
			return;
		}
		sink.audio.volume = Math.max(0, Math.min(100, volume + delta)) / 100;
		playClick();
	}

	function setVolume(percent: real): void {
		if (!sink?.audio)
			return;
		sink.audio.volume = Math.max(0, Math.min(100, Math.round(percent))) / 100;
		volumeSound.restart();
	}

	function toggleMute(): void {
		if (!sink?.audio)
			return;
		sink.audio.muted = !sink.audio.muted;
		volumeSound.restart();
	}

	function setInputVolume(percent: real): void {
		if (source?.audio)
			source.audio.volume = Math.max(0, Math.min(100, Math.round(percent))) / 100;
	}

	function toggleInputMute(): void {
		if (source?.audio)
			source.audio.muted = !source.audio.muted;
	}

	function setCallMute(on: bool): void {
		mutedForCall = on;
		if (inputMuted !== on)
			toggleInputMute();
	}

	function toggleCallMute(): void {
		setCallMute(!inputMuted);
	}

	onMicInUseChanged: {
		if (micInUse)
			callEnd.stop();
		else if (mutedForCall)
			callEnd.restart();
	}

	// An app may close its stream and open another: the call ends after a pause.
	Timer {
		id: callEnd
		interval: 3000
		onTriggered: {
			if (root.mutedForCall && root.inputMuted)
				root.toggleInputMute();
			root.mutedForCall = false;
		}
	}

	PwNodeLinkTracker {
		id: micLinks
		node: root.source
	}

	// The output or the input, by the node's id.
	function choose(id: int): void {
		var node = (Pipewire.nodes.values ?? []).find(n => n.id === id);
		if (!node)
			return;
		if (node.isSink)
			Pipewire.preferredDefaultAudioSink = node;
		else
			Pipewire.preferredDefaultAudioSource = node;
	}

	// Playback client streams selected solely on immutable registry fields so PwObjectTracker
	// binds each stream once and never unbinds/rebinds when bound properties populate.
	readonly property var trackedStreams: (Pipewire.nodes.values ?? []).filter(n => AudioModel.isTrackablePlaybackStream(n))

	// All non-ignored playback client streams (after bound PipeWire properties are inspected).
	readonly property var rawStreams: (root.trackedStreams ?? []).filter(n => !AudioModel.isHardIgnored(n))

	// Links from tracked playback streams to real output sinks (excludes record_mix & peak monitors).
	// Keyed on trackedStreams (not rawStreams) so PwObjectTracker never depends on bound properties.
	readonly property var trackedStreamLinks: {
		var ids = {};
		for (var s of (root.trackedStreams ?? []))
			ids[s.id] = true;
		return (Pipewire.links.values ?? []).filter(l => AudioModel.isRealSinkLink(l, ids));
	}

	// Stream IDs that proved sustained audible playback (so unlabeled non-MPRIS apps like games
	// or mpv stay listed even when later paused, while brief notification chimes never enter).
	property var qualifiedStreamIds: ({})

	function markStreamQualified(id: int): void {
		if (qualifiedStreamIds[id])
			return;
		var next = Object.assign({}, qualifiedStreamIds);
		next[id] = true;
		qualifiedStreamIds = next;
	}

	onRawStreamsChanged: {
		var pruned = AudioModel.pruneQualifiedIds(qualifiedStreamIds, rawStreams);
		if (pruned !== null)
			qualifiedStreamIds = pruned;
	}

	// True when the stream's MPRIS player represents real media (playing or has a track title),
	// not an idle browser MPRIS stub that only advertises canPlay=true.
	function hasActiveMpris(node: var): bool {
		var p = mprisFor(node);
		return !!p && (p.isPlaying || String(p.trackTitle || "").trim() !== "");
	}

	// Qualified playback client streams: explicit media/game/call roles, active MPRIS players,
	// voice-call apps capturing the mic, or unlabeled streams that proved sustained audible output.
	readonly property var streams: (root.rawStreams ?? []).filter(n =>
		AudioModel.isQualifiedStream(n, root.hasActiveMpris(n), root.micAppKeys, root.qualifiedStreamIds)
	).sort((a, b) => streamTitle(a).localeCompare(streamTitle(b)) || a.id - b.id)

	// Unlabeled non-MPRIS streams currently linked Active to a real sink; monitored briefly so
	// real media/games qualify after sustained audio while short notification chimes are dropped.
	readonly property var candidateStreams: {
		var activeIds = {};
		for (var l of (root.trackedStreamLinks ?? [])) {
			if (l.state === PwLinkState.Active && l.source)
				activeIds[l.source.id] = true;
		}
		return (root.rawStreams ?? []).filter(n =>
			n.ready
			&& activeIds[n.id]
			&& !(n.audio?.muted ?? false)
			&& !AudioModel.isQualifiedStream(n, root.hasActiveMpris(n), root.micAppKeys, root.qualifiedStreamIds)
		);
	}

	// Links from qualified playback streams to real output sinks.
	readonly property var streamLinks: {
		var ids = {};
		for (var s of (root.streams ?? []))
			ids[s.id] = true;
		return (root.trackedStreamLinks ?? []).filter(l => l.source && ids[l.source.id]);
	}

	// Non-system playback streams with an Active PipeWire link and not per-app muted.
	readonly property var linkActiveStreams: {
		var activeIds = {};
		for (var l of (root.streamLinks ?? [])) {
			if (l.state === PwLinkState.Active && l.source)
				activeIds[l.source.id] = true;
		}
		return (root.streams ?? []).filter(n => activeIds[n.id] && !(n.audio?.muted ?? false));
	}

	// Recency counter per MPRIS dbusName so pausing a player preserves MRU order instead of
	// snapping back to alphabetical order.
	property var playerLastActive: ({})
	property int playerSeq: 0

	function touchPlayer(dbusName: string): void {
		if (!dbusName)
			return;
		playerSeq += 1;
		var next = Object.assign({}, playerLastActive);
		next[dbusName] = playerSeq;
		playerLastActive = next;
	}

	// All active/usable MPRIS players (excluding playerctld, ignored system utilities, and idle
	// empty browser shells with PlaybackStatus=Stopped, CanPlay=false, and no track title),
	// playing first, then MRU.
	readonly property var mprisPlayers: (Mpris.players.values ?? [])
		.filter(p => p && !AudioModel.isIgnoredMprisPlayer(p)
			&& (p.isPlaying || p.canPlay || String(p.trackTitle || "").trim() !== ""))
		.sort((a, b) => (b.isPlaying ? 1 : 0) - (a.isPlaying ? 1 : 0)
			|| (root.playerLastActive[b.dbusName] ?? 0) - (root.playerLastActive[a.dbusName] ?? 0)
			|| String(a.identity || "").localeCompare(String(b.identity || "")))

	// Non-MPRIS qualified streams with an Active PipeWire link and not per-app muted.
	readonly property var externalActiveStreams: (root.linkActiveStreams ?? []).filter(n => !root.mprisFor(n))

	// IDs of non-MPRIS active streams currently producing audible audio so silent lingering
	// Active links (e.g. paused games) do not falsely pause MPRIS playback.
	property var audibleExternalStreamIds: ({})
	property var singletonState: AudioModel.createSingletonState()
	property bool singletonReady: false

	function setExternalStreamAudible(id: int, audible: bool): void {
		if (id < 0)
			return;
		if (!!audibleExternalStreamIds[id] === audible)
			return;
		var next = Object.assign({}, audibleExternalStreamIds);
		if (audible)
			next[id] = true;
		else
			delete next[id];
		audibleExternalStreamIds = next;
		reconcileSingletonPlayback();
	}

	onExternalActiveStreamsChanged: {
		var pruned = AudioModel.pruneQualifiedIds(audibleExternalStreamIds, externalActiveStreams);
		if (pruned !== null) {
			audibleExternalStreamIds = pruned;
			reconcileSingletonPlayback();
		}
	}

	onMprisPlayersChanged: reconcileSingletonPlayback()

	function reconcileSingletonPlayback(): void {
		var audibleExternal = (root.externalActiveStreams ?? []).filter(n => !!root.audibleExternalStreamIds[n.id]);
		var result = AudioModel.reconcileSingletonPlayback(
			root.singletonState,
			root.mprisPlayers,
			audibleExternal,
			Date.now(),
			!root.singletonReady
		);
		root.singletonState = result.nextState;
		for (var i = 0; i < result.toPause.length; i++) {
			var p = result.toPause[i];
			if (p && p.canPause && p.isPlaying)
				p.pause();
		}
	}

	// Seed already-playing media while D-Bus/PipeWire finish initial discovery on startup/reload.
	Timer {
		id: singletonStartupTimer
		interval: 1000
		running: true
		onTriggered: {
			root.singletonReady = true;
			root.reconcileSingletonPlayback();
		}
	}

	// Playback streams truly producing sound right now: combines PipeWire Active links with
	// live sink peak detection and MPRIS state so pausing clears the bar in ~280 ms while
	// multi-tab playback stays live even when Chromium's single MPRIS player reports Paused.
	readonly property var playingStreams: {
		var anyMprisPlaying = mprisPlayers.some(p => p.isPlaying);
		return linkActiveStreams.filter(n => {
			var p = mprisFor(n);
			if (root.muted)
				return p ? p.isPlaying : false;
			if (root.sinkAudible) {
				if (p && !p.isPlaying && anyMprisPlaying && streamPeers(n).length === 1)
					return false;
				return true;
			}
			return p ? p.isPlaying : false;
		});
	}
	readonly property bool playing: (playingStreams ?? []).length > 0

	// Mini icons for every actively playing stream (up to 3) so concurrent sources show multiple icons.
	readonly property var playingIcons: playingStreams.slice(0, 3).map(s => ({
		id: s.id,
		icon: streamIcon(s)
	}))

	function playerIcon(player: var): string {
		if (!player)
			return "";
		var de = String(player.desktopEntry || "").toLowerCase();
		var id = String(player.identity || "").toLowerCase();
		var entry = (DesktopEntries.applications.values ?? []).find(e => {
			var eid = (e.id || "").toLowerCase();
			var name = (e.name || "").toLowerCase();
			return (de !== "" && (eid === de || eid.endsWith("." + de)))
				|| (id !== "" && (name === id || eid === id || eid.endsWith("." + id)));
		});
		if (entry?.icon)
			return Commands.iconSource(entry.icon);
		var sp = Prefs.specials.find(s => {
			var p = String(s.player || "").toLowerCase();
			var t = String(s.title || "").toLowerCase();
			return (p !== "" && (id.includes(p) || de.includes(p))) || (t !== "" && t === id);
		});
		return sp?.appIcon ? Commands.iconSource(sp.appIcon) : "";
	}

	// Sibling streams belonging to the same app (handles multi-tab browsers & helper PIDs).
	function streamPeers(node: var): var {
		if (!node)
			return [];
		var app = streamTitle(node).toLowerCase();
		return root.streams.filter(s => streamTitle(s).toLowerCase() === app);
	}

	function isStreamPlaying(node: var): bool {
		return !!node && playingStreams.some(s => s.id === node.id);
	}

	function togglePrimaryPlayback(): void {
		var live = mprisPlayers.find(p => p.isPlaying);
		var p = live ?? null;
		if (!p) {
			for (var s of playingStreams) {
				var m = mprisFor(s);
				if (m) {
					p = m;
					break;
				}
			}
		}
		p = p ?? mprisPlayers[0] ?? null;
		if (p && p.canTogglePlaying)
			p.togglePlaying();
		else
			toggleMute();
	}

	CommandRunner {
		id: mprisPidRunner
		mode: "replace"
	}

	function focusStream(node: var): void {
		if (!node)
			return;
		var props = node.properties ?? ({});
		var bin = String(props["application.process.binary"] || "");
		var app = streamTitle(node);
		var sp = Prefs.specials.find(s => {
			var n = String(s.name || "").toLowerCase();
			var t = String(s.title || "").toLowerCase();
			var p = String(s.player || "").toLowerCase();
			var a = app.toLowerCase();
			var b = bin.toLowerCase();
			return (p !== "" && (a.includes(p) || b.includes(p)))
				|| (t !== "" && t === a)
				|| (n !== "" && (a === n || b === n));
		});
		if (sp) {
			Hypr.showSpecial(sp.name);
			return;
		}
		var pid = String(props["application.process.id"] || "").trim();
		var title = mprisFor(node)?.trackTitle || streamSubtitle(node);
		if (/^\d+$/.test(pid) && pid !== "0")
			Hypr.focusPid(pid, title);
		else
			Hypr.focusApp(bin !== "" ? bin : app, title);
	}

	function focusPlayer(player: var): void {
		if (!player)
			return;
		var id = String(player.identity || "").toLowerCase();
		var de = String(player.desktopEntry || "").toLowerCase().replace(/\.desktop$/, "");
		var sp = Prefs.specials.find(s => {
			var p = String(s.player || "").toLowerCase();
			var sd = String(s.desktop || "").toLowerCase().replace(/\.desktop$/, "");
			return (sd !== "" && de === sd) || (p !== "" && (id.includes(p) || de.includes(p)));
		});
		if (sp) {
			Hypr.showSpecial(sp.name);
			return;
		}
		if (!player.dbusName)
			return;
		var title = String(player.trackTitle || "");
		mprisPidRunner.run([
			"busctl", "--user", "call",
			"org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
			"GetConnectionUnixProcessID", "s", String(player.dbusName),
		], {
			done: (code, out) => {
				var m = code === 0 && out.match(/\b(\d+)\b/);
				if (m)
					Hypr.focusPid(m[1], title);
			},
		});
	}

	function streamTitle(node: var): string {
		var props = node?.properties ?? ({});
		return String(props["application.name"] || node?.nickname || node?.description || node?.name || "App");
	}

	function mprisFor(node: var): var {
		return AudioModel.findMprisForStream(node, mprisPlayers);
	}

	function streamSubtitle(node: var): string {
		var props = node?.properties ?? ({});
		var media = String(props["media.name"] || "").trim();
		var title = streamTitle(node);
		if (media !== ""
			&& media.toLowerCase() !== title.toLowerCase()
			&& !/^(playback|audiostream|audio-stream|alsa plug-in.*)$/i.test(media))
			return media;
		// Multiple generic streams from the same browser/app (e.g. 2 YouTube tabs): don't lie
		// by copying Chromium's single MPRIS title onto every tab — label each tab distinctly.
		var peers = streamPeers(node);
		if (peers.length > 1) {
			var idx = peers.findIndex(s => s.id === node.id);
			var bin = String(props["application.process.binary"] || "").toLowerCase();
			var browser = /chrom|helium|firefox|zen|brave|vivaldi|opera|edge|epiphany/i.test(title + " " + bin);
			return (browser ? "Tab " : "Stream ") + (idx >= 0 ? idx + 1 : 1);
		}
		var player = mprisFor(node);
		if (!player)
			return "";
		var track = String(player.trackTitle || "").trim();
		var artist = String(player.trackArtist || "").trim();
		if (track === "")
			return "";
		return artist !== "" && !track.toLowerCase().includes(artist.toLowerCase()) ? artist + " – " + track : track;
	}

	function streamIcon(node: var): string {
		var props = node?.properties ?? ({});
		var iconName = String(props["application.icon-name"] || "").trim();
		if (iconName !== "") {
			var resolved = Quickshell.iconPath(iconName, true);
			if (resolved !== "")
				return resolved;
		}
		var bin = String(props["application.process.binary"] || "").toLowerCase();
		var app = streamTitle(node).toLowerCase();
		var mprisDe = String(mprisFor(node)?.desktopEntry || "").toLowerCase();
		var entry = (DesktopEntries.applications.values ?? []).find(e => {
			var id = (e.id || "").toLowerCase();
			var name = (e.name || "").toLowerCase();
			return (bin !== "" && (id === bin || id.endsWith("." + bin)))
				|| (mprisDe !== "" && (id === mprisDe || id.endsWith("." + mprisDe)))
				|| name === app;
		});
		return entry?.icon ? Commands.iconSource(entry.icon) : "";
	}

	function streamVolume(node: var): int {
		return Math.round(Math.min(1, node?.audio?.volume ?? 0) * 100);
	}

	function setStreamVolume(node: var, percent: real): void {
		if (node?.audio)
			node.audio.volume = Math.max(0, Math.min(100, Math.round(percent))) / 100;
	}

	function toggleStreamMute(node: var): void {
		if (node?.audio)
			node.audio.muted = !node.audio.muted;
	}

	// PipeWire port availability & universal icon metadata (active port type, form-factor, USB UAC).
	property var deviceMeta: ({})
	readonly property string deviceNodesKey: (Pipewire.nodes.values ?? [])
		.filter(n => n.audio && !n.isStream && n.name !== "record_mix")
		.map(n => n.id + ":" + n.name)
		.sort()
		.join("|")

	onDeviceNodesKeyChanged: {
		if (deviceNodesKey !== "")
			deviceMetaTimer.restart();
	}
	Component.onCompleted: refreshDevices()

	function refreshDevices(): void {
		deviceMetaProc.run(["python3", Quickshell.env("HOME") + "/.local/lib/dotfiles/audio-devices.py"]);
	}

	Timer {
		id: deviceMetaTimer
		interval: 150
		onTriggered: root.refreshDevices()
	}

	CommandRunner {
		id: deviceMetaProc
		mode: "replace"
		onFinished: (code, out) => {
			if (code !== 0 || out.trim() === "")
				return;
			try {
				var parsed = JSON.parse(out);
				if (parsed && typeof parsed === "object" && !Array.isArray(parsed))
					root.deviceMeta = parsed;
			} catch (e) {}
		}
	}

	// Track MPRIS playback transitions so MRU ordering and singleton playback stay accurate
	// even while Sound is closed.
	Variants {
		model: Mpris.players.values

		QtObject {
			required property var modelData
			readonly property bool playing: modelData?.isPlaying ?? false
			onPlayingChanged: {
				if (modelData?.dbusName)
					root.touchPlayer(modelData.dbusName);
				root.reconcileSingletonPlayback();
			}
			Component.onCompleted: {
				if (modelData?.isPlaying && modelData?.dbusName)
					root.touchPlayer(modelData.dbusName);
				root.reconcileSingletonPlayback();
			}
		}
	}

	// What can be chosen: { label, value, icon }. Hides devices whose active port is explicitly
	// unplugged ("not available"), unless currently selected as the default sink/source.
	function devices(sinks: bool): var {
		var currentId = sinks ? root.sink?.id : root.source?.id;
		return (Pipewire.nodes.values ?? [])
			.filter(n => {
				if (!n.audio || n.isStream || n.isSink !== sinks || n.name === "record_mix")
					return false;
				if (n.id === currentId)
					return true;
				var meta = root.deviceMeta[n.name];
				return !meta || meta.available !== false;
			})
			.map(n => {
				var meta = root.deviceMeta[n.name];
				return {
					label: n.description || n.nickname || n.name,
					value: n.id,
					icon: meta?.icon || (sinks ? "speaker" : "mic")
				};
			});
	}

	PwObjectTracker {
		objects: [root.sink, root.source].concat(root.trackedStreams ?? [], root.trackedStreamLinks ?? [], root.micCaptureNodes ?? []).filter(n => n)
	}

	// Monitor only unqualified active-link streams until they either sustain audible audio for
	// QUALIFY_MS (and get promoted to root.streams) or go silent/corked (notification chime).
	Variants {
		model: root.candidateStreams

		QtObject {
			id: cand
			required property PwNode modelData
			readonly property int streamId: modelData?.id ?? -1

			readonly property PwNodePeakMonitor peakMonitor: PwNodePeakMonitor {
				node: cand.modelData
				enabled: cand.modelData !== null
				onPeakChanged: {
					if (peak > AudioModel.AUDIBLE_PEAK_THRESHOLD) {
						cand.silenceGrace.stop();
						if (!cand.qualifyTimer.running)
							cand.qualifyTimer.start();
					} else if (cand.qualifyTimer.running && !cand.silenceGrace.running) {
						cand.silenceGrace.start();
					}
				}
			}

			readonly property Timer qualifyTimer: Timer {
				interval: AudioModel.QUALIFY_MS
				onTriggered: {
					if (cand.streamId >= 0 && cand.peakMonitor.peak > AudioModel.AUDIBLE_PEAK_THRESHOLD)
						root.markStreamQualified(cand.streamId);
				}
			}

			readonly property Timer silenceGrace: Timer {
				interval: AudioModel.SILENCE_GRACE_MS
				onTriggered: {
					if (!(cand.peakMonitor.peak > AudioModel.AUDIBLE_PEAK_THRESHOLD))
						cand.qualifyTimer.stop();
				}
			}
		}
	}

	// Monitor non-MPRIS qualified active streams so genuinely audible non-MPRIS media/games
	// pause playing MPRIS players without false pauses from silent lingering Active links.
	Variants {
		model: root.externalActiveStreams

		QtObject {
			id: ext
			required property PwNode modelData
			readonly property int streamId: modelData?.id ?? -1

			readonly property PwNodePeakMonitor peakMonitor: PwNodePeakMonitor {
				node: ext.modelData
				enabled: ext.modelData !== null
				onPeakChanged: {
					if (peak > AudioModel.AUDIBLE_PEAK_THRESHOLD) {
						ext.silenceTimer.stop();
						root.setExternalStreamAudible(ext.streamId, true);
					} else if (root.audibleExternalStreamIds[ext.streamId] && !ext.silenceTimer.running) {
						ext.silenceTimer.start();
					}
				}
			}

			readonly property Timer silenceTimer: Timer {
				interval: AudioModel.EXTERNAL_SILENCE_MS
				onTriggered: {
					if (!(ext.peakMonitor.peak > AudioModel.AUDIBLE_PEAK_THRESHOLD))
						root.setExternalStreamAudible(ext.streamId, false);
				}
			}
		}
	}

	// A stream of its own on the source: active while dictating or while Sound is open (for the live mic meter).
	PwNodePeakMonitor {
		id: micPeak
		node: root.source
		enabled: Modes.dictation === "recording" || (Panels.active === "actions" && Panels.mode === "sound" && !root.inputMuted)
		onPeakChanged: root.syncMicLevel()
		onEnabledChanged: root.syncMicLevel()
	}

	// Sink monitor: enabled while any non-system link is Active and unmuted.
	// Drives both the bar's green equalizer and fast ~280 ms silence/pause detection.
	PwNodePeakMonitor {
		id: sinkPeak
		node: root.sink
		enabled: (root.linkActiveStreams ?? []).length > 0 && !root.muted
		onEnabledChanged: root.syncOutputLevel()
		onPeakChanged: {
			root.syncOutputLevel();
			if (peak > 0.002) {
				root.sinkAudible = true;
				silenceHold.restart();
			} else if (root.sinkAudible && !silenceHold.running) {
				silenceHold.restart();
			}
		}
	}

	onLinkActiveStreamsChanged: {
		if (linkActiveStreams.length === 0 || root.muted) {
			silenceHold.stop();
			sinkAudible = false;
		} else if (sinkPeak.peak > 0.002) {
			sinkAudible = true;
			silenceHold.restart();
		}
	}

	Timer {
		id: silenceHold
		interval: 280
		onTriggered: {
			if (sinkPeak.peak <= 0.002)
				root.sinkAudible = false;
		}
	}

	// One click once a drag settles; the keys click each step via step().
	Timer {
		id: volumeSound
		interval: 120
		onTriggered: root.playClick()
	}

	function mediaLabelFor(player: var): string {
		if (!player)
			return "";
		var title = String(player.trackTitle || "").trim();
		if (title !== "")
			return title;
		return String(player.identity || "").trim();
	}

	function mediaControl(action: string): void {
		var players = mprisPlayers;
		var p = action === "pause"
			? (players.find(x => x.isPlaying) ?? null)
			: (players[0] ?? null);
		if (!p)
			return;
		var shownAction = action;
		if (action === "play-pause") {
			if (!p.canTogglePlaying)
				return;
			shownAction = p.isPlaying ? "pause" : "play";
			p.togglePlaying();
		} else if (action === "play") {
			if (p.isPlaying || !p.canPlay)
				return;
			p.play();
		} else if (action === "pause") {
			if (!p.isPlaying || !p.canPause)
				return;
			p.pause();
		} else if (action === "next") {
			if (!p.canGoNext)
				return;
			p.next();
		} else if (action === "previous") {
			if (!p.canGoPrevious)
				return;
			p.previous();
		} else {
			return;
		}
		touchPlayer(p.dbusName);
		if (action === "next" || action === "previous") {
			mediaOsdDelay.action = shownAction;
			mediaOsdDelay.dbusName = p.dbusName;
			mediaOsdDelay.restart();
		} else {
			mediaOsdDelay.stop();
			mediaTriggered(shownAction, mediaLabelFor(p));
		}
	}

	// Brief settle after Next/Prev so MPRIS reports the new track title in the OSD.
	Timer {
		id: mediaOsdDelay
		property string action: ""
		property string dbusName: ""
		interval: 180
		onTriggered: {
			var p = root.mprisPlayers.find(x => x.dbusName === dbusName) ?? root.mprisPlayers[0] ?? null;
			root.mediaTriggered(action, root.mediaLabelFor(p));
		}
	}

	// What the media keys press (binds.lua): zero process forks on repeat.
	Variants {
		model: [
			{ name: "volume-up", delta: 2 },
			{ name: "volume-down", delta: -2 },
			{ name: "volume-up-fine", delta: 1 },
			{ name: "volume-down-fine", delta: -1 },
			{ name: "volume-mute", mute: "sink" },
			{ name: "mic-mute", mute: "source" },
			{ name: "media-play-pause", media: "play-pause" },
			{ name: "media-play", media: "play" },
			{ name: "media-pause", media: "pause" },
			{ name: "media-next", media: "next" },
			{ name: "media-prev", media: "previous" }
		]

		GlobalShortcut {
			required property var modelData
			appid: "shell"
			name: modelData.name
			onPressed: {
				if (modelData.media) {
					root.mediaControl(modelData.media);
				} else if (modelData.mute === "sink") {
					root.toggleMute();
				} else if (modelData.mute === "source") {
					root.toggleInputMute();
					root.playClick();
				} else {
					root.step(modelData.delta);
				}
			}
		}
	}
}

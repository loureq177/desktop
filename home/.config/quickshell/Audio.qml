pragma Singleton
import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import QtQuick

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
	readonly property bool micInUse: micLinks.linkGroups.some(g => g.target?.isStream && !/^pw-record$|^quickshell|loopback/i.test(g.target.name))
	// Muted from the call's pill: on again once the call ends, so dictation hears it.
	property bool mutedForCall: false
	readonly property string icon: muted ? "volume-x" : volume <= 1 ? "volume" : volume <= 50 ? "volume-1" : "volume-2"
	// How loud the microphone is while dictating, 0..1: from a quiet room (-30 dB) to -6 dB.
	// Quickshell's peak is the sample's cube root, 0.32 and 0.8 here.
	readonly property real micLevel: Math.max(0, Math.min(1, (micPeak.peak - 0.32) / 0.48))
	// Live output level while non-system audio plays, 0..1.
	readonly property real outputLevel: playing && !muted ? Math.max(0, Math.min(1, (sinkPeak.peak - 0.12) / 0.72)) : 0

	// A key pressed past 0 or 100: the OSD bounces that way.
	signal atLimit(int direction)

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

	function toggleCallMute(): void {
		mutedForCall = !inputMuted;
		toggleInputMute();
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
		var node = Pipewire.nodes.values.find(n => n.id === id);
		if (!node)
			return;
		if (node.isSink)
			Pipewire.preferredDefaultAudioSink = node;
		else
			Pipewire.preferredDefaultAudioSource = node;
	}

	// Active playback client streams (Spotify, browsers, games, ...), excluding UI sounds & recording loopbacks.
	readonly property var streams: Pipewire.nodes.values.filter(n => {
		if (!n.audio || !n.isStream || !n.isSink)
			return false;
		var props = n.properties ?? ({});
		var name = String(n.name || "");
		var app = String(props["application.name"] || "");
		var bin = String(props["application.process.binary"] || "");
		var role = String(props["media.role"] || "").toLowerCase();
		if (role === "event" || role === "notification" || role === "alert")
			return false;
		var ignored = /^(pw-play|canberra|libcanberra|quickshell|record_mix|paplay|aplay|speech-dispatcher)|loopback/i;
		if (ignored.test(name) || ignored.test(app) || ignored.test(bin))
			return false;
		return true;
	}).sort((a, b) => streamTitle(a).localeCompare(streamTitle(b)) || a.id - b.id)

	// Links from non-system playback streams to real sinks (tracked so PipeWire reports live state).
	readonly property var streamLinks: {
		var ids = {};
		for (var s of root.streams)
			ids[s.id] = true;
		return Pipewire.links.values.filter(l => l.source && ids[l.source.id] && l.target?.name !== "record_mix");
	}

	// Playback streams actively streaming to a real output sink (not paused/corked, not per-app muted).
	readonly property var playingStreams: {
		var activeIds = {};
		for (var l of root.streamLinks) {
			if (l.state === PwLinkState.Active && l.source)
				activeIds[l.source.id] = true;
		}
		return root.streams.filter(n => activeIds[n.id] && !(n.audio?.muted ?? false));
	}
	readonly property bool playing: playingStreams.length > 0

	// All MPRIS players (excluding playerctld), with actively playing ones first.
	readonly property var mprisPlayers: (Mpris.players.values ?? [])
		.filter(p => p && !String(p.dbusName || "").endsWith(".playerctld"))
		.sort((a, b) => (b.isPlaying ? 1 : 0) - (a.isPlaying ? 1 : 0)
			|| String(a.identity || "").localeCompare(String(b.identity || "")))

	// Most relevant MPRIS player: an actively playing one, one matching an active stream, or first available.
	readonly property var primaryPlayer: {
		var live = mprisPlayers.find(p => p.isPlaying);
		if (live)
			return live;
		for (var s of playingStreams) {
			var m = mprisFor(s);
			if (m)
				return m;
		}
		return mprisPlayers[0] ?? null;
	}

	// Compact bar label: playing track title if MPRIS provides one, otherwise playing stream subtitle or app name.
	readonly property string nowPlayingTitle: {
		if (!playing)
			return "";
		var p = primaryPlayer;
		if (p && p.isPlaying) {
			var track = String(p.trackTitle || "").trim();
			if (track !== "")
				return track;
		}
		var first = playingStreams[0];
		if (!first)
			return "";
		var sub = streamSubtitle(first);
		return sub !== "" ? sub : streamTitle(first);
	}

	function isStreamPlaying(node: var): bool {
		return !!node && playingStreams.some(s => s.id === node.id);
	}

	function togglePrimaryPlayback(): void {
		var p = primaryPlayer;
		if (p && p.canTogglePlaying)
			p.togglePlaying();
		else
			toggleMute();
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
		if (sp)
			Hypr.showSpecial(sp.name);
		else
			Hypr.focusApp(bin !== "" ? bin : app, streamSubtitle(node));
	}

	function streamTitle(node: var): string {
		var props = node?.properties ?? ({});
		return String(props["application.name"] || node?.nickname || node?.description || node?.name || "App");
	}

	function mprisFor(node: var): var {
		var props = node?.properties ?? ({});
		var title = streamTitle(node).toLowerCase();
		var bin = String(props["application.process.binary"] || "").toLowerCase();
		var pid = String(props["application.process.id"] || "");
		var players = (Mpris.players.values ?? []).filter(p => p && !String(p.dbusName || "").endsWith(".playerctld"));
		if (pid !== "") {
			var byPid = players.find(p => String(p.dbusName || "").endsWith(".instance" + pid));
			if (byPid)
				return byPid;
		}
		return players.find(p => {
			var id = String(p.identity || "").toLowerCase();
			var de = String(p.desktopEntry || "").toLowerCase();
			return (id !== "" && (id === title || title.includes(id) || id.includes(title)))
				|| (bin !== "" && de !== "" && (de === bin || de.includes(bin) || bin.includes(de)));
		}) ?? null;
	}

	function streamSubtitle(node: var): string {
		var props = node?.properties ?? ({});
		var media = String(props["media.name"] || "").trim();
		var title = streamTitle(node);
		if (media !== ""
			&& media.toLowerCase() !== title.toLowerCase()
			&& !/^(playback|audiostream|audio-stream|alsa plug-in.*)$/i.test(media))
			return media;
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
		var entry = (DesktopEntries.applications.values ?? []).find(e => {
			var id = (e.id || "").toLowerCase();
			var name = (e.name || "").toLowerCase();
			return (bin !== "" && (id === bin || id.endsWith("." + bin))) || name === app;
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

	// What can be chosen: { label, value }.
	function devices(sinks: bool): var {
		return Pipewire.nodes.values.filter(n => n.audio && !n.isStream && n.isSink === sinks && n.name !== "record_mix").map(n => ({ label: n.description || n.nickname || n.name, value: n.id }));
	}

	PwObjectTracker {
		objects: [root.sink, root.source].concat(root.streams, root.streamLinks).filter(n => n)
	}

	// A stream of its own on the source: only while dictation holds one open anyway.
	PwNodePeakMonitor {
		id: micPeak
		node: root.source
		enabled: Modes.dictation === "recording"
	}

	// Sink monitor for the bar's equalizer: only enabled while non-system audio is actively playing.
	PwNodePeakMonitor {
		id: sinkPeak
		node: root.sink
		enabled: root.playing && !root.muted
	}

	// One click once a drag settles; the keys click each step via step().
	Timer {
		id: volumeSound
		interval: 120
		onTriggered: root.playClick()
	}

	// What the media keys press (binds.lua): zero process forks on repeat.
	Variants {
		model: [
			{ name: "volume-up", delta: 2 },
			{ name: "volume-down", delta: -2 },
			{ name: "volume-up-fine", delta: 1 },
			{ name: "volume-down-fine", delta: -1 },
			{ name: "volume-mute", mute: "sink" },
			{ name: "mic-mute", mute: "source" }
		]

		GlobalShortcut {
			required property var modelData
			appid: "shell"
			name: modelData.name
			onPressed: {
				if (modelData.mute === "sink") {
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

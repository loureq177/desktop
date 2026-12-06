pragma Singleton
import Quickshell
import Quickshell.Hyprland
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
	readonly property bool micInUse: micLinks.linkGroups.some(g => g.target?.isStream && !/^pw-record$|loopback/.test(g.target.name))
	// Muted from the call's pill: on again once the call ends, so dictation hears it.
	property bool mutedForCall: false
	readonly property string icon: muted ? "volume-x" : volume <= 1 ? "volume" : volume <= 50 ? "volume-1" : "volume-2"
	// How loud the microphone is while dictating, 0..1: from a quiet room (-30 dB) to -6 dB.
	// Quickshell's peak is the sample's cube root, 0.32 and 0.8 here.
	readonly property real micLevel: Math.max(0, Math.min(1, (micPeak.peak - 0.32) / 0.48))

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

	// What can be chosen: { label, value }.
	function devices(sinks: bool): var {
		return Pipewire.nodes.values.filter(n => n.audio && !n.isStream && n.isSink === sinks).map(n => ({ label: n.description || n.nickname || n.name, value: n.id }));
	}

	PwObjectTracker {
		objects: [root.sink, root.source].filter(n => n)
	}

	// A stream of its own on the source: only while dictation holds one open anyway.
	PwNodePeakMonitor {
		id: micPeak
		node: root.source
		enabled: Modes.dictation === "recording"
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

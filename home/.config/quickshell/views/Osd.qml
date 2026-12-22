import ".."
import "../widgets"
import Quickshell
import Quickshell.Wayland
import QtQuick
import QtQuick.Effects

// What just changed, a line in the middle of the bar. It opens from there and takes the
// timer's place for the moment. Over a fullscreen window there is no bar: it comes on glass.
PanelWindow {
	id: win

	property string kind: ""
	property int value: 0
	property bool muted: false
	property bool shown: false
	property real revealed: 0
	// A fresh window's first frame comes late: the growth waits for it, or it starts a third grown.
	property bool drawn: false
	property string killName: ""
	property string mediaAction: ""
	property string mediaLabel: ""
	readonly property bool open: shown && drawn

	readonly property string icon: kind === "brightness" ? "sun"
		: kind === "mic" ? (muted ? "mic-off" : "mic")
		: kind === "media" ? (mediaAction === "pause" ? "pause" : mediaAction === "next" ? "skip-forward" : mediaAction === "previous" ? "skip-back" : "play")
		: kind === "wallpaper" ? "image"
		: kind === "timer" ? "timer"
		: kind === "focus" ? (Modes.focus ? "bell-off" : "bell")
		: kind === "kill" ? "circle-x"
		: muted ? "volume-x" : Audio.icon
	readonly property color tone: muted || (kind === "media" && mediaAction === "pause") ? Theme.textDim
		: kind === "focus" && Modes.focus ? Theme.warning
		: kind === "kill" ? Theme.critical
		: Theme.accentBlue
	readonly property bool hasLevel: kind === "volume" || kind === "brightness" || kind === "timer"
	readonly property bool fixedNumeric: kind === "volume" || kind === "brightness"
	readonly property string labelText: fixedNumeric ? (muted ? "Muted" : value + "%")
		: kind === "media" ? (mediaLabel !== "" ? mediaLabel : mediaAction === "pause" ? "Paused" : mediaAction === "next" ? "Next" : mediaAction === "previous" ? "Previous" : "Playing")
		: kind === "timer" ? Modes.timerText(Modes.timerLeft)
		: kind === "focus" ? (!Modes.focus ? "Focus off" : Modes.focusUntil > 0 ? "Focus until " + Modes.clockText(Modes.focusUntil) : "Focus")
		: kind === "kill" ? (Keybinds.prose(Keybinds.chordFor("Windows: Kill window")) || "Press") + " again to kill " + killName + ", all its windows"
		: kind === "mic" ? (muted ? "Muted" : "On")
		: kind === "wallpaper" ? Theme.wallpaperName
		: ""

	// Actions has sliders for both, Sound shows Now Playing live, and LookView previews wallpapers live.
	function show(newKind, newValue, newMuted) {
		if ((newKind === "volume" || newKind === "brightness") && Panels.active === "actions")
			return;
		if (newKind === "media" && Panels.active === "actions" && Panels.mode === "sound")
			return;
		if (newKind === "wallpaper" && Panels.active === "look")
			return;
		// Where it appears stays put while it is up and fading.
		if (!shown)
			screen = Panels.screen;
		kind = newKind;
		if (newValue !== undefined)
			value = newValue;
		muted = newMuted === true;
		shown = true;
		hideTimer.restart();
	}

	onShownChanged: Panels.osdScreen = shown ? (screen?.name ?? "") : ""

	visible: shown || revealed > 0
	onVisibleChanged: {
		if (!visible)
			drawn = false;
	}
	// In as the drawers come in, out as the bar's pills go.
	onOpenChanged: {
		reveal.stop();
		reveal.to = open ? 1 : 0;
		reveal.easing.type = open ? Easing.BezierSpline : Easing.OutCubic;
		reveal.start();
	}
	color: "transparent"
	exclusionMode: ExclusionMode.Ignore
	exclusiveZone: 0
	// It only shows: clicks go through to what is under it.
	mask: Region {}

	WlrLayershell.layer: WlrLayer.Overlay
	WlrLayershell.namespace: "quickshell"

	screen: Panels.screen

	Connections {
		target: Panels
		function onScreenChanged() {
			if (!win.shown || !Panels.hasScreen(win.screen))
				win.screen = Panels.screen;
		}
	}

	readonly property bool barBottom: Prefs.values.barPosition === "bottom"

	anchors {
		top: !barBottom
		bottom: barBottom
		left: true
		right: true
	}

	readonly property bool overFullscreen: Hypr.fullscreenOn(win.screen)
	implicitHeight: Theme.barHeight + Theme.barMarginY + (overFullscreen ? 24 : 0)

	readonly property bool animating: reveal.running || nudge.running
	onAnimatingChanged: System.boostGpu("osd", animating)
	Component.onDestruction: System.boostGpu("osd", false)

	NumberAnimation {
		id: reveal
		target: win
		property: "revealed"
		duration: Theme.animNormal
		easing.bezierCurve: Theme.easeOutQuint
	}

	Connections {
		target: face.Window.window
		enabled: win.visible && !win.drawn
		function onFrameSwapped() {
			win.drawn = true;
		}
	}

	Timer {
		id: hideTimer
		interval: win.kind === "timer" ? 3000 : win.kind === "focus" || win.kind === "kill" ? 2500 : win.kind === "media" ? 1800 : 1200
		onTriggered: win.shown = false
	}

	// Pushed past 0 or 100: the line nudges that way and springs back.
	function bounce(newKind, newValue, newMuted, direction): void {
		show(newKind, newValue, newMuted);
		if (!shown || nudge.running)
			return;
		nudgeOut.to = 8 * direction;
		nudge.start();
	}

	SequentialAnimation {
		id: nudge
		NumberAnimation { id: nudgeOut; target: shift; property: "x"; duration: 70; easing.type: Easing.OutQuad }
		NumberAnimation { target: shift; property: "x"; to: 0; duration: 320; easing.type: Easing.OutBack; easing.overshoot: 3 }
	}

	RectangularShadow {
		visible: win.overFullscreen
		x: face.x
		y: face.y
		width: face.width
		height: face.height
		scale: face.scale
		opacity: face.opacity
		radius: Theme.roundingElement
		offset.y: 6
		blur: 20
		color: Theme.alpha(Theme.shadow, 0.42)
	}

	Item {
		id: face
		anchors.horizontalCenter: parent.horizontalCenter
		y: win.barBottom ? parent.height - height - Theme.barMarginY : Theme.barMarginY
		transform: Translate { id: shift }
		width: (line.width + 2 * Theme.paddingCard) * win.revealed
		height: Theme.barHeight
		scale: win.overFullscreen ? 0.94 + 0.06 * win.revealed : 1
		opacity: win.revealed
		clip: win.revealed < 1

		Squircle {
			visible: win.overFullscreen
			anchors.fill: parent
			radius: Theme.roundingElement
			color: Theme.surface
			borderColor: Theme.border
			borderWidth: Theme.borderSize
		}

		Row {
			id: line
			anchors.centerIn: parent
			height: parent.height
			spacing: 10
			layer.enabled: true
			layer.effect: Halo {}

			LineIcon {
				anchors.verticalCenter: parent.verticalCenter
				name: win.icon
				color: win.tone
			}

			Level {
				anchors.verticalCenter: parent.verticalCenter
				visible: win.hasLevel
				height: win.kind === "timer" ? 6 : 4
				radius: height / 2
				value: win.kind === "timer" ? Modes.timerFraction : win.value / 100
				fill: win.tone
			}

			// Fixed width for numeric levels so 9% -> 10% -> "Muted" never shifts the bar.
			StyledText {
				anchors.verticalCenter: parent.verticalCenter
				readonly property int cap: win.kind === "kill" ? 640 : win.kind === "media" ? 320 : win.kind === "wallpaper" ? 300 : 0
				width: win.fixedNumeric ? Math.round(50 * Theme.fontSizeBar / 15) : cap > 0 ? Math.min(implicitWidth, cap) : implicitWidth
				horizontalAlignment: win.fixedNumeric ? Text.AlignRight : Text.AlignLeft
				elide: win.kind === "media" ? Text.ElideRight : cap > 0 ? Text.ElideMiddle : Text.ElideNone
				textFormat: Text.PlainText
				text: win.labelText
				tabular: win.hasLevel
				font.bold: true
				font.pixelSize: Theme.fontSizeBar
			}
		}
	}

	// Whatever changed the volume: keys, Actions, another mixer. A node
	// that is not ready yet is only filling in its values, not changing.
	Connections {
		target: Audio.sink?.audio ?? null
		function onVolumeChanged() { win.showVolume(); }
		function onMutedChanged() { win.showVolume(); }
	}

	Connections {
		target: Audio.source?.audio ?? null
		function onMutedChanged() {
			if (Audio.source?.ready && Audio.source?.audio)
				win.show("mic", undefined, Audio.source?.audio?.muted ?? false);
		}
	}

	function showVolume(): void {
		if (Audio.ready)
			win.show("volume", Audio.volume, Audio.muted);
	}

	Connections {
		target: Audio
		function onAtLimit(direction) {
			if (Audio.ready)
				win.bounce("volume", Audio.volume, Audio.muted, direction);
		}
		function onMediaTriggered(action, label) {
			win.mediaAction = action;
			win.mediaLabel = label;
			win.show("media");
		}
	}

	Connections {
		target: Theme
		function onWallpaperSwitched() { win.show("wallpaper"); }
	}

	Connections {
		target: Modes
		function onTimerMoment() {
			if (Hypr.fullscreenOn(Panels.screen))
				win.show("timer");
		}
	}

	Connections {
		target: Modes
		function onFocusChanged() {
			if (Panels.active !== "actions")
				win.show("focus");
		}
		function onFocusUntilChanged() {
			if (Modes.focus && Panels.active !== "actions")
				win.show("focus");
		}
	}

	Connections {
		target: Hypr
		function onKillPrompt(appName) {
			win.killName = appName;
			win.show("kill");
		}
		function onKillCleared() {
			if (win.kind === "kill")
				win.shown = false;
		}
	}

	Connections {
		target: Brightness
		function onAdjusted() { win.show("brightness", Brightness.percent); }
		function onAtLimit(direction) { win.bounce("brightness", Brightness.percent, false, direction); }
	}
}

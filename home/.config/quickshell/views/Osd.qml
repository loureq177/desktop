import ".."
import "../widgets"
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import QtQuick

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
	readonly property bool open: shown && drawn

	readonly property string icon: kind === "brightness" ? "sun"
		: kind === "mic" ? (muted ? "mic-off" : "mic")
		: kind === "wallpaper" ? "image"
		: kind === "timer" ? "timer"
		: kind === "focus" ? (Notifications.dnd ? "bell-off" : "bell")
		: kind === "kill" ? "circle-x"
		: muted ? "volume-x" : Audio.icon
	readonly property color tone: muted ? Theme.textDim : kind === "focus" && Notifications.dnd ? Theme.warning : kind === "kill" ? Theme.critical : Theme.accentBlue

	readonly property string wallpaperName: Wallpaper.path.replace(/^.*\//, "").replace(/\.[^.]*$/, "")

	// Actions has sliders for both, which show the change already.
	function show(newKind, newValue, newMuted) {
		if ((newKind === "volume" || newKind === "brightness") && Panels.active === "actions")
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

	onShownChanged: Bars.osdScreen = shown ? (screen?.name ?? "") : ""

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

	anchors {
		top: true
		left: true
		right: true
	}
	margins.top: Theme.barMarginY

	implicitHeight: Theme.barHeight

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
		interval: win.kind === "timer" ? 3000 : win.kind === "focus" || win.kind === "kill" ? 2500 : 1200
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

	Rectangle {
		id: face
		anchors.centerIn: parent
		transform: Translate { id: shift }
		width: (line.width + 2 * Theme.paddingCard) * win.revealed
		height: parent.height
		opacity: win.revealed
		clip: win.revealed < 1
		color: Hypr.fullscreenOn(win.screen) ? Theme.surface : "transparent"
		radius: Theme.roundingElement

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
				visible: win.kind === "volume" || win.kind === "brightness" || win.kind === "timer"
				height: win.kind === "timer" ? 6 : 4
				radius: height / 2
				value: win.kind === "timer" ? Modes.timerFraction : win.value / 100
				fill: win.tone
			}

			// A fixed room: the line does not shift between 9% and 10%, or to "Muted".
			StyledText {
				anchors.verticalCenter: parent.verticalCenter
				visible: win.kind === "volume" || win.kind === "brightness"
				width: 50
				horizontalAlignment: Text.AlignRight
				text: win.muted ? "Muted" : win.value + "%"
				mono: true
				font.bold: true
				font.pixelSize: Theme.fontSizeBar
			}

			StyledText {
				anchors.verticalCenter: parent.verticalCenter
				visible: win.kind === "timer"
				text: Modes.timerText(Modes.timerLeft)
				mono: true
				font.bold: true
				font.pixelSize: Theme.fontSizeBar
			}

			StyledText {
				anchors.verticalCenter: parent.verticalCenter
				visible: win.kind === "focus"
				text: !Notifications.dnd ? "Focus off"
					: Notifications.dndUntil > 0 ? "Focus until " + Notifications.clockText(Notifications.dndUntil) : "Focus"
				font.bold: true
				font.pixelSize: Theme.fontSizeBar
			}

			StyledText {
				anchors.verticalCenter: parent.verticalCenter
				visible: win.kind === "kill"
				width: Math.min(implicitWidth, 640)
				elide: Text.ElideMiddle
				textFormat: Text.PlainText
				text: (Keybinds.prose(Keybinds.chordFor("Windows: Kill window")) || "Press") + " again to kill " + win.killName + ", all its windows"
				font.bold: true
				font.pixelSize: Theme.fontSizeBar
			}

			StyledText {
				anchors.verticalCenter: parent.verticalCenter
				visible: win.kind === "mic"
				text: win.muted ? "Muted" : "On"
				font.bold: true
				font.pixelSize: Theme.fontSizeBar
			}

			StyledText {
				anchors.verticalCenter: parent.verticalCenter
				visible: win.kind === "wallpaper"
				width: Math.min(implicitWidth, 300)
				elide: Text.ElideMiddle
				textFormat: Text.PlainText
				text: win.wallpaperName
				font.bold: true
				font.pixelSize: Theme.fontSizeBar
			}
		}
	}

	// Whatever changed the volume: keys, Actions, another mixer. A node
	// that is not ready yet is only filling in its values, not changing.
	Connections {
		target: Audio.sink?.audio ?? null
		function onVolumeChanged() {
			win.showVolume();
		}
		function onMutedChanged() {
			win.showVolume();
		}
	}

	Connections {
		target: Audio.source?.audio ?? null
		function onMutedChanged() {
			if (Audio.source.ready)
				win.show("mic", undefined, Audio.source.audio.muted);
		}
	}

	function showVolume(): void {
		if (Audio.ready)
			win.show("volume", Audio.volume, Audio.muted);
	}

	// The keys say only which way (binds.lua); a change shows by itself, the edge here.
	GlobalShortcut {
		appid: "shell"
		name: "volume-up"
		onPressed: {
			if (Audio.ready && Audio.volume >= 100)
				win.bounce("volume", Audio.volume, Audio.muted, 1);
		}
	}

	GlobalShortcut {
		appid: "shell"
		name: "volume-down"
		onPressed: {
			if (Audio.ready && Audio.volume <= 0)
				win.bounce("volume", Audio.volume, Audio.muted, -1);
		}
	}

	Connections {
		target: Wallpaper
		function onSwitched() {
			win.show("wallpaper");
		}
	}

	// Over a fullscreen window there is no bar to count on: the timer comes up as it starts
	// and with a minute to go.
	Connections {
		target: Modes
		function onTimerMoment() {
			if (Hypr.fullscreenOn(Panels.screen))
				win.show("timer");
		}
	}

	// Picked in Actions it shows there already; from elsewhere, or ending on its own, here.
	Connections {
		target: Notifications
		function onDndChanged() {
			if (Panels.active !== "actions")
				win.show("focus");
		}
		function onDndUntilChanged() {
			if (Notifications.dnd && Panels.active !== "actions")
				win.show("focus");
		}
	}

	// SUPER + SHIFT + Q kills the window's process, every window of it (a browser's web apps
	// too): the first press says so, a second one while it is up does it.
	property string killArmed: ""
	property string killName: ""

	GlobalShortcut {
		appid: "shell"
		name: "kill-window"
		onPressed: {
			var w = Hyprland.activeToplevel;
			if (!w)
				return;
			if (win.killArmed === w.address && win.shown && win.kind === "kill") {
				win.killArmed = "";
				win.shown = false;
				Hypr.dispatch("hl.dsp.window.kill()");
				return;
			}
			// The app id from Wayland: lastIpcObject is empty until a refresh, and a lookup of ""
			// returns some app (Ansys, closing the calculator).
			var cls = w.wayland?.appId || w.lastIpcObject?.class || "";
			win.killName = (cls !== "" ? DesktopEntries.heuristicLookup(cls)?.name : "") || w.title || cls;
			win.killArmed = w.address;
			win.show("kill");
		}
	}

	// The brightness keys.
	Connections {
		target: Brightness
		function onAdjusted() {
			win.show("brightness", Brightness.percent);
		}
		function onAtLimit(direction) {
			win.bounce("brightness", Brightness.percent, false, direction);
		}
	}
}

import ".."
import Quickshell
import Quickshell.Wayland
import QtQuick

// A window of the panels. Closed, it stays mapped as one clear pixel: opening only resizes it,
// 10 ms against 140 to make a surface. Over a fullscreen window it goes.
PanelWindow {
	id: root

	// What it holds is on screen, or on its way in or out.
	property bool open: false
	// For the contents: they keep their layout while the window is a pixel.
	readonly property int fullWidth: screen?.width ?? 0
	readonly property int fullHeight: screen?.height ?? 0

	// Panels.screen, where it waits: its own `screen` would loop, as mapping sets that.
	readonly property bool covered: Hypr.fullscreenOn(Panels.screen)
	// Back once the bar has slid in: mapping these surfaces holds the shell up for ~80 ms.
	property bool away: covered
	onCoveredChanged: {
		if (covered)
			away = true;
		else
			comeBack.restart();
	}
	visible: open || !away
	// Under the bar, so it stays what the pointer is on; over a fullscreen window the bar is gone.
	WlrLayershell.layer: covered ? WlrLayer.Overlay : WlrLayer.Top
	color: "transparent"
	exclusionMode: ExclusionMode.Ignore
	exclusiveZone: 0
	implicitWidth: 1
	implicitHeight: 1
	mask: open && WlrLayershell.keyboardFocus !== WlrKeyboardFocus.None ? null : clickThrough

	screen: Panels.screen

	anchors {
		top: true
		left: true
		bottom: root.open
		right: root.open
	}

	Region {
		id: clickThrough
	}

	// Closed, it waits on the monitor with the focus.
	onOpenChanged: {
		Panels.windowsShown += open ? 1 : -1;
		if (!open)
			screen = Panels.screen;
		pointerFollows.interval = open ? Theme.animNormal : 40;
		pointerFollows.restart();
	}

	Timer {
		id: comeBack
		interval: Theme.animNormal + 100
		onTriggered: root.away = root.covered
	}

	// A resting pointer stays with the surface it was on, though another now lies under it:
	// the next click would go nowhere. Every panel grows and shrinks here, so all are covered.
	Timer {
		id: pointerFollows
		interval: 40
		onTriggered: Hypr.refreshPointer()
	}

	Component.onDestruction: {
		if (open)
			Panels.windowsShown -= 1;
	}

	// Optional dim backdrop behind panel content (used by drawers and modals).
	property real backdropOpacity: 0
	property bool backdropEnabled: false
	signal backdropPressed()

	Rectangle {
		z: -1
		width: root.fullWidth
		height: root.fullHeight
		visible: root.backdropOpacity > 0
		// Gone while the brightness changes: the level shows undimmed.
		property real lift: Brightness.adjusting ? 0 : 1
		color: Theme.backdropColor
		opacity: root.backdropOpacity * lift

		Behavior on lift {
			NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic }
		}

		MouseArea {
			anchors.fill: parent
			enabled: root.backdropEnabled
			onPressed: root.backdropPressed()
		}
	}

	Connections {
		target: Panels
		function onScreenChanged() {
			if (!root.open || !Panels.hasScreen(root.screen))
				root.screen = Panels.screen;
		}
	}
}

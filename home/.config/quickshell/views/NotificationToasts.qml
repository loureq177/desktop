import ".."
import "../widgets"
import Quickshell
import Quickshell.Wayland
import QtQuick

// The newest notifications, under the right end of the bar, while no panel
// is open: a panel that opens puts them away for good.
PanelWindow {
	id: win

	readonly property bool shown: Notifications.toasts.count > 0 && Panels.active === ""
	readonly property int offscreen: Theme.drawerWidth + Theme.panelMargin
	property int slide: offscreen

	visible: shown || slideOut.running
	color: "transparent"
	exclusionMode: ExclusionMode.Ignore
	exclusiveZone: 0

	WlrLayershell.layer: WlrLayer.Overlay
	WlrLayershell.namespace: "quickshell"

	screen: Panels.screen

	anchors {
		top: true
		bottom: true
		left: true
		right: true
	}

	mask: Region {
		item: win.shown ? stack : null
	}

	Connections {
		target: Panels
		function onActiveChanged() {
			if (Panels.active !== "")
				Notifications.toasts.clear();
		}
	}

	// Taken when they come in, kept while they leave.
	onShownChanged: {
		if (shown)
			screen = Panels.screen;
		slideIn.stop();
		slideOut.stop();
		if (shown)
			slideIn.start();
		else if (Panels.active !== "")
			// A panel opens, maybe a drawer into the same spot: leave at once.
			win.slide = win.offscreen;
		else
			slideOut.start();
	}

	NumberAnimation {
		id: slideIn
		target: win
		property: "slide"
		to: 0
		duration: Theme.animNormal
		easing.type: Easing.BezierSpline
		easing.bezierCurve: Theme.easeOutQuint
	}

	NumberAnimation {
		id: slideOut
		target: win
		property: "slide"
		to: win.offscreen
		duration: Theme.animNormal
		easing.type: Easing.InCubic
	}

	ListView {
		id: stack
		x: win.width - width - Theme.panelMargin + win.slide
		y: Theme.panelTop
		width: Theme.drawerWidth
		height: contentHeight
		interactive: false
		spacing: 8
		model: Notifications.toasts

		delegate: NotificationCard {
			id: card
			// Pushed past the fourth by a newer one (Notifications.showToast()).
			required property bool overflow
			// 0 to 1 as an overflowed card sinks away under the others.
			property real sink: 0

			width: stack.width
			isToast: true
			onHoveredChanged: Notifications.holdToast(nid, hovered)
			onActivated: Notifications.activate(nid)
			onDismissed: Notifications.dismiss(nid)

			transform: [glide.shift, sinkScale, sinkDrop]
			readonly property Scale sinkScale: Scale {
				origin.x: card.width / 2
				origin.y: card.height
				xScale: 1 - 0.12 * card.sink
				yScale: 1 - 0.12 * card.sink
			}
			readonly property Translate sinkDrop: Translate {
				y: 24 * card.sink
			}

			Glide {
				id: glide
				view: stack
			}

			// Not view transitions: an `add` one stops the view placing the card, a `remove` one
			// is skipped for the top card (the view's bounds move first).
			Component.onCompleted: enter.start()
			ParallelAnimation {
				id: enter
				NumberAnimation { target: card; property: "opacity"; from: 0; to: 1; duration: Theme.animNormal; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
				NumberAnimation { target: card; property: "x"; from: 60; to: 0; duration: Theme.animNormal; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
			}

			// Kept in its place till it has gone: then the others glide into it.
			ListView.onRemove: {
				enter.stop();
				card.ListView.delayRemove = true;
				(card.overflow ? sinkAway : slideAway).start();
			}
			ParallelAnimation {
				id: slideAway
				NumberAnimation { target: card; property: "opacity"; to: 0; duration: Theme.animFast; easing.type: Easing.OutQuad }
				NumberAnimation { target: card; property: "x"; to: 60; duration: Theme.animFast; easing.type: Easing.OutQuad }
				onFinished: card.ListView.delayRemove = false
			}
			ParallelAnimation {
				id: sinkAway
				NumberAnimation { target: card; property: "opacity"; to: 0; duration: Theme.animNormal; easing.type: Easing.OutCubic }
				NumberAnimation { target: card; property: "sink"; to: 1; duration: Theme.animNormal; easing.type: Easing.OutCubic }
				onFinished: card.ListView.delayRemove = false
			}
		}
		// The others glide (Glide), not a displaced transition: that stops following a card's
		// height, and a picture's comes late, so the cards ended up on top of each other.
	}
}

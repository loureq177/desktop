import ".."
import QtQuick
import QtQuick.Effects

// A card sliding in from the right under the bar while Panels has `name` open; replaced
// by another, it fades in place. Esc or Q puts it away.
FocusScope {
	id: root

	required property string name
	property int cardWidth: Theme.drawerWidth
	// The body's height; the card stops growing at maxHeight, at 680 px unless tall.
	property int contentHeight: maxHeight
	property bool tall: false
	readonly property int maxHeight: Math.min(tall ? height : 680, height - Theme.panelTop - Theme.panelMargin)
	readonly property bool shown: Panels.active === name
	// 0 off screen, 1 in place.
	property real progress: 0
	property bool handoff: false
	// From the card at rest until it is gone: for what would stutter the slide.
	readonly property bool settled: shown ? progress >= 1 && !anim.running : visible
	default property alias body: bodySlot.data

	// Also when it is opened again on another mode.
	signal opened(string mode)

	// Well past the edge: the exit curve covers its last third in a frame or
	// two, so the card has to be gone before that or it visibly stops short.
	readonly property real offscreen: (cardWidth + Theme.panelMargin) * 1.6
	readonly property real offset: handoff ? 0 : (1 - progress) * offscreen

	anchors.fill: parent
	visible: progress > 0
	enabled: shown

	onShownChanged: {
		anim.stop();
		if (shown) {
			handoff = false;
			forceActiveFocus();
		} else {
			handoff = Panels.active !== "" && Panels.drawers.includes(Panels.active);
		}
		anim.to = shown ? 1 : 0;
		anim.duration = handoff ? Theme.animFast : Theme.animNormal;
		anim.easing.type = shown ? Easing.BezierSpline : handoff ? Easing.OutCubic : Easing.InCubic;
		anim.start();
	}

	Connections {
		target: Panels
		function onOpened(name, mode) {
			if (name === root.name)
				root.opened(mode);
		}
	}

	Keys.onPressed: event => {
		if (event.key === Qt.Key_Escape || event.key === Qt.Key_Q) {
			Panels.close(root.name);
			event.accepted = true;
		}
	}

	NumberAnimation {
		id: anim
		target: root
		property: "progress"
		easing.bezierCurve: Theme.easeOutQuint
		onRunningChanged: System.boostGpu("drawer " + root.name, running)
	}
	Component.onDestruction: {
		System.boostGpu("drawer " + root.name, false);
		System.boostGpu("drawer-h " + root.name, false);
	}

	RectangularShadow {
		x: cardRect.x
		y: cardRect.y
		width: cardRect.width
		height: cardRect.height - Math.max(0, cardRect.y + cardRect.height + offset.y + blur - parent.height)
		opacity: cardRect.opacity
		visible: cardRect.visible
		radius: Theme.roundingShown
		offset.y: 8
		blur: 32
		color: Theme.alpha(Theme.shadow, 0.45)
	}

	Rectangle {
		id: cardRect

		x: parent.width - width - Theme.panelMargin + root.offset
		y: Prefs.values.barPosition === "bottom" ? parent.height - Theme.panelTop - height : Theme.panelTop
		width: Math.min(root.cardWidth, parent.width - Theme.panelMargin * 2)
		height: Math.min(root.maxHeight, root.contentHeight + Theme.paddingCard * 2)
		opacity: root.handoff ? root.progress : 1
		color: "transparent"
		clip: true

		// The windows' corners, not a circle's.
		Squircle {
			anchors.fill: parent
			z: -1
			color: Theme.surface
			borderColor: Theme.border
			borderWidth: Theme.borderSize
		}

		Behavior on height {
			NumberAnimation {
				duration: Theme.animNormal
				easing.type: Easing.BezierSpline
				easing.bezierCurve: Theme.easeOutQuint
				onRunningChanged: System.boostGpu("drawer-h " + root.name, running)
			}
		}

		// Clicks on the card stay on it, not on the dim behind.
		MouseArea {
			anchors.fill: parent
			hoverEnabled: true
		}

		// Laid out at the height the card goes to: it reveals the body, never squeezes it.
		Item {
			id: bodySlot
			x: Theme.paddingCard
			y: Theme.paddingCard
			width: cardRect.width - 2 * Theme.paddingCard
			height: Math.min(root.maxHeight, root.contentHeight + Theme.paddingCard * 2) - 2 * Theme.paddingCard
		}
	}
}

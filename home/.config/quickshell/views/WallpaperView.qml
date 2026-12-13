import ".."
import Quickshell
import Quickshell.Wayland
import QtQuick

// Two images per screen: the new wallpaper decodes hidden, then blooms radially over the old one.
Variants {
	model: Quickshell.screens

	PanelWindow {
		id: win

		required property var modelData
		property Image front: first
		readonly property Image back: front === first ? second : first
		// What the screen shows or is about to show.
		property string target: ""
		property real fadeOpacity: 0

		screen: modelData
		color: Theme.bgMain
		WlrLayershell.layer: WlrLayer.Background
		WlrLayershell.namespace: "wallpaper"
		exclusionMode: ExclusionMode.Ignore
		// No input: a surface under the cursor keeps the keyboard on a special just hidden.
		mask: Region {}

		anchors {
			top: true
			bottom: true
			left: true
			right: true
		}

		function show(): void {
			if (Theme.wallpaperUrl === "" || Theme.wallpaperUrl === target)
				return;
			if (fade.running) {
				fade.stop();
				settle();
			}
			target = Theme.wallpaperUrl;
			back.source = target;
			if (back.status === Image.Ready)
				reveal();
		}

		function reveal(): void {
			// Nothing to reveal over on the first load.
			if (front.status !== Image.Ready) {
				settle();
				return;
			}
			fadeOpacity = 0;
			fade.restart();
		}

		function settle(): void {
			var old = front;
			front = back;
			fadeOpacity = 0;
			old.source = "";
		}

		Component.onCompleted: show()

		Connections {
			target: Theme
			function onWallpaperUrlChanged() {
				win.show();
			}
		}

		component Layer: Image {
			id: layerImg
			anchors.fill: parent
			z: win.front === this ? 0 : 1
			readonly property bool revealing: win.back === this && fade.running
			opacity: win.front === this || revealing ? 1 : 0
			fillMode: Image.PreserveAspectCrop
			sourceSize: Theme.wallpaperDecodeSize(win.modelData)
			asynchronous: true
			retainWhileLoading: true
			layer.enabled: revealing
			layer.samplerName: "source"
			layer.effect: ShaderEffect {
				property real progress: win.fadeOpacity
				property real aspect: win.height > 0 ? win.width / win.height : 1.777
				property point origin: Theme.wallpaperRevealOrigin
				fragmentShader: Qt.resolvedUrl("../shaders/reveal.frag.qsb")
			}
			onStatusChanged: {
				if (status === Image.Ready && win.back === layerImg)
					win.reveal();
			}
		}

		Layer {
			id: first
		}

		Layer {
			id: second
		}

		// Darkens the top edge so the bar reads on a bright wallpaper; eased, so no line shows
		// where it ends.
		Rectangle {
			anchors {
				top: parent.top
				left: parent.left
				right: parent.right
			}
			height: 120
			z: 2
			gradient: Gradient {
				GradientStop { position: 0.0; color: Theme.alpha(Theme.scrimColor, 0.34) }
				GradientStop { position: 0.25; color: Theme.alpha(Theme.scrimColor, 0.24) }
				GradientStop { position: 0.5; color: Theme.alpha(Theme.scrimColor, 0.115) }
				GradientStop { position: 0.75; color: Theme.alpha(Theme.scrimColor, 0.035) }
				GradientStop { position: 1.0; color: "transparent" }
			}
		}

		// Focus: the plain background, nothing to look at; lifted while previewing themes/wallpapers.
		Rectangle {
			anchors.fill: parent
			z: 3
			color: Theme.bgDeep
			opacity: Modes.focusWallpaper && Panels.active !== "look" ? 1 : 0

			Behavior on opacity {
				NumberAnimation { duration: Theme.animNormal * 2; easing.type: Easing.InOutSine }
			}
		}

		NumberAnimation {
			id: fade
			target: win
			property: "fadeOpacity"
			from: 0
			to: 1
			duration: Math.round(Theme.animNormal * 1.4)
			easing.type: Easing.BezierSpline
			easing.bezierCurve: Theme.easeOutQuint
			onFinished: win.settle()
		}
	}
}

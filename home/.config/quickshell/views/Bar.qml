import ".."
import "../widgets"
import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.Mpris
import Quickshell.Services.SystemTray
import Quickshell.Wayland
import Quickshell.Widgets
import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Shapes

PanelWindow {
	id: bar

	required property var modelData
	readonly property string screenName: modelData?.name ?? ""

	screen: modelData
	color: "transparent"
	// Overlay under fullscreen too: Hyprland fades a top layer in and out there, over the slide.
	// Mapped, its space stays reserved, so leaving fullscreen is one move.
	WlrLayershell.layer: WlrLayer.Overlay
	WlrLayershell.namespace: "quickshell"

	// Quickshell's own id of the focused one is right, and at once.
	readonly property int activeWorkspaceId: Hyprland.monitorFor(modelData)?.activeWorkspace?.id ?? -1
	// Over a fullscreen window only while Panels.peekScreen brings it; it slides down from the edge.
	readonly property bool overFullscreen: Hypr.fullscreenOn(modelData)
	readonly property bool peeking: overFullscreen && Panels.peekScreen === screenName
	// The bar slides up off the screen and back, as Hyprland moves the window (windows, easeOutQuint).
	property real shown: !overFullscreen || peeking ? 1 : 0
	Behavior on shown {
		NumberAnimation {
			duration: Theme.animNormal
			easing.type: Easing.BezierSpline
			easing.bezierCurve: Theme.easeOutQuint
			onRunningChanged: System.boostGpu("bar " + bar.screenName, running)
		}
	}
	Component.onDestruction: System.boostGpu("bar " + bar.screenName, false)
	// A window alone fills the screen below the bar (look.lua). The bar stays on the wallpaper;
	// in Focus it sits on a band joined to the window.
	readonly property bool lone: Theme.fillSingle && Hypr.loneOn(modelData) && Modes.focusWallpaper
	// The band stays solid while the bar slides: over the lone window, and back over a fullscreen one.
	property bool peekBand: false
	onPeekingChanged: {
		if (peeking) {
			peekBand = true;
			// A resting pointer gets no enter as the strip grows under it (StandbyWindow's rule).
			pointerFollows.restart();
		}
	}
	Timer {
		id: pointerFollows
		interval: 40
		onTriggered: Hypr.refreshPointer()
	}
	onShownChanged: {
		if (shown === 0)
			peekBand = false;
	}
	onOverFullscreenChanged: {
		if (!overFullscreen && Panels.peekScreen === screenName)
			Panels.peekScreen = "";
		if (!overFullscreen)
			peekBand = false;
	}

	readonly property bool bottom: Prefs.values.barPosition === "bottom"

	anchors {
		top: !bar.bottom
		bottom: bar.bottom
		left: true
		right: true
	}

	// Only the strip takes input. Over a fullscreen or lone window the margin below too, for the
	// band, and the band's rounded corners into the lone window.
	readonly property int cornerExtent: Math.ceil(Theme.roundingShown)
	implicitHeight: Theme.barMarginY * (overFullscreen || lone ? 2 : 1) + Theme.barHeight + (lone ? cornerExtent : 0)
	mask: Region {
		item: strip

		Region {
			item: peekArea
		}

		Region {
			item: wheelZone
		}
	}
	exclusionMode: ExclusionMode.Normal
	exclusiveZone: Theme.barMarginY + Theme.barHeight - Theme.barGapTrim

	readonly property string visibleSpecial: Hypr.visibleSpecialOn(modelData)
	// Joined first so the list only changes when the set of specials does.
	readonly property string specialsKey: Hypr.specials
		.filter(n => Prefs.findSpecial(n)?.inBar !== false)
		.sort()
		.join("\n")

	// A click on a module puts the open panel away, unless it is the module's own
	// (`except`).
	function leavePanels(except: string): void {
		if (Panels.active !== "" && Panels.active !== except)
			Panels.close();
	}

	function playerFor(special: string): var {
		return Mpris.players.values.find(p => ((p?.desktopEntry ?? "") + " " + (p?.identity ?? "")).toLowerCase().includes(special)) ?? null;
	}

	Leaving {
		id: workspaceDots
		values: Hypr.workspaces.filter(w => w.monitor === bar.screenName).map(w => w.id)
	}

	Leaving {
		id: specialIcons
		values: bar.specialsKey !== "" ? bar.specialsKey.split("\n") : []
	}

	// The name of the special under the pointer, beside the row: said in the row, it would
	// push the next icon from under the pointer.
	property string specialHint: ""
	property string lastSpecialHint: ""
	onSpecialHintChanged: {
		if (specialHint !== "")
			lastSpecialHint = specialHint;
	}

	// Colours: blue is on screen or wants attention, green running, dim off; readouts
	// are textMain, the workspaces textDim.

	// The bar has no background of its own, so hover is a tint rather than a solid fill.
	readonly property color hoverColor: Theme.raisedBg

	component Leaving: Item {
		id: leavingRoot
		property var values: []
		property var shown: []
		visible: false
		onValuesChanged: {
			var gone = shown.filter(v => !values.includes(v));
			shown = gone.concat(values).sort((a, b) => a < b ? -1 : a > b ? 1 : 0);
			prune.restart();
		}
		Timer {
			id: prune
			interval: Theme.animFast + 50
			onTriggered: leavingRoot.shown = leavingRoot.values
		}
	}

	component Lit: Item {
		id: litRoot
		property bool lit: false
		property color rest: Theme.textMain
		property color towards: Theme.textMain
		property bool halo: false
		property real level: lit ? 1 : 0
		default property alias content: holder.data
		readonly property bool dim: Qt.colorEqual(rest, Theme.textDim)
		readonly property real ratio: QsWindow.window?.devicePixelRatio ?? Screen.devicePixelRatio
		readonly property size textureSize: width > 0 && height > 0
			? Qt.size(Math.ceil(width * ratio), Math.ceil(height * ratio))
			: Qt.size(0, 0)
		width: holder.childrenRect.width + 4
		height: holder.childrenRect.height + 4
		Behavior on level { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
		Item {
			id: holder
			x: 2
			y: 2
			width: childrenRect.width
			height: childrenRect.height
		}
		layer.enabled: true
		layer.smooth: true
		layer.textureSize: litRoot.textureSize
		layer.samplerName: "source"
		layer.effect: ShaderEffect {
			property real lift: litRoot.level * (litRoot.dim ? 1 : 0.35)
			property color towards: litRoot.dim ? litRoot.towards : Theme.textStrong
			fragmentShader: Qt.resolvedUrl("../shaders/lit.frag.qsb")
			layer.enabled: litRoot.halo
			layer.smooth: true
			layer.textureSize: litRoot.textureSize
			layer.effect: Halo {}
		}
	}

	component BatteryIcon: Image {
		id: batRoot
		property color color: Battery.color
		readonly property real ratio: QsWindow.window?.devicePixelRatio ?? Screen.devicePixelRatio
		// Plugged in and held at the conservation cap (not actively charging).
		readonly property bool careHeld: Battery.plugged && Modes.batteryCare && !Battery.charging
		// Balanced bolt and shield centered at (15.5, 8) inside the 29x13 body.
		readonly property string boltPath: "M17.1 0.7 L11.3 8.6 H15.1 L13.9 15.3 L19.7 7.4 H15.9 Z"
		readonly property string shieldPath: "M15.5 2.0 C17.3 3.2 19.3 3.7 20.4 3.9 V8.2 C20.4 11.4 18.2 13.3 15.5 14.3 C12.8 13.3 10.6 11.4 10.6 8.2 V3.9 C11.7 3.7 13.7 3.2 15.5 2.0 Z"
		visible: Battery.present
		width: 34
		height: 16
		fillMode: Image.PreserveAspectFit
		smooth: true
		mipmap: true
		sourceSize: Qt.size(Math.ceil(width * ratio), Math.ceil(height * ratio))
		source: {
			var c = String(batRoot.color);
			var fillW = (24.2 * Math.max(0, Math.min(100, Battery.percent)) / 100).toFixed(2);
			var crit = Battery.critical
				? '<rect x="2.8" y="3.3" width="25.4" height="9.4" rx="1.6" fill="' + Theme.critical + '" fill-opacity="0.35"/>'
				: "";
			var fill = Battery.percent > 0
				? '<rect x="3.4" y="3.9" width="' + fillW + '" height="8.2" rx="1.3" fill="' + c + '"/>'
				: "";
			var body = crit
				+ '<rect x="1" y="1.5" width="29" height="13" rx="3.2" fill="none" stroke="' + c + '" stroke-width="1.5"/>'
				+ fill
				+ '<rect x="31.8" y="5.5" width="2.2" height="5" rx="1" fill="' + c + '"/>';
			var badgePath = batRoot.careHeld ? batRoot.shieldPath : batRoot.boltPath;
			var svg = Battery.plugged
				? '<defs><mask id="b" maskUnits="userSpaceOnUse" x="0" y="0" width="34" height="16">'
					+ '<rect width="34" height="16" fill="white"/>'
					+ '<path d="' + badgePath + '" fill="black" stroke="black" stroke-width="2.2" stroke-linejoin="round" stroke-linecap="round"/>'
					+ '</mask></defs>'
					+ '<g mask="url(#b)">' + body + '</g>'
					+ '<path d="' + badgePath + '" fill="' + c + '"/>'
				: body;
			return "data:image/svg+xml;utf8," + encodeURIComponent(
				'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 34 16">' + svg + '</svg>');
		}
	}

	component BarTip: PopupWindow {
		id: tipWin
		required property Item target
		property bool shown: false
		property string text: ""
		property bool up: false
		property real targetWidth: 0
		Binding on targetWidth { value: tipWin.target.width; when: tipWin.shown; restoreMode: Binding.RestoreNone }
		anchor.item: target
		anchor.rect.x: 0
		anchor.rect.y: bar.bottom ? -6 : target.height + 6
		anchor.rect.width: targetWidth
		anchor.rect.height: 1
		anchor.edges: bar.bottom ? Edges.Bottom : Edges.Top
		anchor.gravity: bar.bottom ? Edges.Top : Edges.Bottom
		color: "transparent"
		implicitWidth: tipCard.width
		implicitHeight: tipCard.height
		mask: Region {}
		visible: up || tipCard.opacity > 0
		onShownChanged: {
			if (shown)
				tipDelay.restart();
			else {
				tipDelay.stop();
				up = false;
			}
		}
		Timer { id: tipDelay; interval: 200; onTriggered: tipWin.up = true }
		Rectangle {
			id: tipCard
			width: tipLabel.implicitWidth + 20
			height: tipLabel.implicitHeight + 16
			color: Theme.surface
			border.color: Theme.border
			border.width: Theme.borderSize > 1 ? 1 : Theme.borderSize
			radius: Theme.roundingElement
			opacity: tipWin.up ? 1 : 0
			Behavior on opacity { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
			StyledText { id: tipLabel; anchors.centerIn: parent; text: tipWin.text; font.pixelSize: Theme.fontSizeSmall }
		}
	}

	component MonoIcon: IconImage {
		id: monoRoot
		property bool colored: false
		property color tint: Theme.textMain
		readonly property real ratio: QsWindow.window?.devicePixelRatio ?? Screen.devicePixelRatio
		anchors.verticalCenter: parent.verticalCenter
		implicitSize: 16
		mipmap: true
		backer.smooth: true
		backer.sourceSize: actualSize > 0
			? Qt.size(Math.ceil(actualSize * ratio), Math.ceil(actualSize * ratio))
			: Qt.size(0, 0)
		layer.enabled: !colored
		layer.smooth: true
		layer.textureSize: width > 0 && height > 0
			? Qt.size(Math.ceil(width * ratio), Math.ceil(height * ratio))
			: Qt.size(0, 0)
		layer.effect: MultiEffect {
			saturation: -1.0
			colorization: 1.0
			colorizationColor: monoRoot.tint
		}
	}

	component Pill: Rectangle {
		id: pill

		property string icon: ""
		property string value: ""
		property color textColor: Theme.textMain
		property bool isActive: false
		property color tone: Theme.accentBlue
		property string panel: ""
		property bool custom: false
		property bool interactive: true
		property bool shown: true
		property int iconDay: 0
		property int inset: 7
		property bool edgeLeft: false
		property bool edgeRight: false
		// Optional hover hint shown beside the special icons.
		property string hoverHint: ""
		readonly property bool hovered: pillArea.containsMouse
		readonly property bool wanted: shown && (icon !== "" || value !== "" || custom)
		property real revealed: 0
		default property alias content: pillRow.data
		signal activated()
		signal rightClicked()
		signal released()

		onHoveredChanged: {
			if (hoverHint === "")
				return;
			if (hovered)
				bar.specialHint = hoverHint;
			else if (bar.specialHint === hoverHint)
				bar.specialHint = "";
		}
		onHoverHintChanged: {
			if (hovered && hoverHint !== "")
				bar.specialHint = hoverHint;
		}
		Component.onDestruction: {
			if (hoverHint !== "" && bar.specialHint === hoverHint)
				bar.specialHint = "";
		}

		Layout.alignment: Qt.AlignVCenter
		implicitHeight: Theme.barHeight
		implicitWidth: (pillRow.implicitWidth + inset * 2) * revealed
		visible: revealed > 0
		opacity: revealed
		clip: revealed < 1
		color: isActive ? Theme.tint(tone) : (hovered ? bar.hoverColor : "transparent")
		radius: Theme.roundingElement

		Component.onCompleted: revealed = Qt.binding(() => wanted ? 1 : 0)

		Behavior on revealed { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
		Behavior on color { ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

		Press {
			id: pillPress
			target: pillFace
		}

		Lit {
			id: pillFace
			anchors.centerIn: parent
			halo: true
			lit: pill.hovered
			rest: pill.textColor

			Row {
				id: pillRow
				spacing: pill.custom ? 10 : 6

				LineIcon {
					anchors.verticalCenter: parent.verticalCenter
					name: pill.icon
					day: pill.iconDay
					color: pill.textColor
				}

				StyledText {
					anchors.verticalCenter: parent.verticalCenter
					visible: pill.value !== ""
					text: pill.value
					tabular: true
					font.pixelSize: Theme.fontSizeBar
					font.bold: true
					color: pill.textColor
				}
			}
		}

		MouseArea {
			id: pillArea
			anchors {
				fill: parent
				topMargin: bar.bottom ? 0 : -Theme.barMarginY
				bottomMargin: bar.bottom ? -Theme.barMarginY : 0
				leftMargin: pill.edgeLeft ? -Theme.barMarginX : 0
				rightMargin: pill.edgeRight ? -Theme.barMarginX : 0
			}
			enabled: pill.interactive
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			acceptedButtons: Qt.LeftButton | Qt.RightButton
			onPressed: mouse => {
				pillPress.restart();
				if (pill.panel === "" || mouse.button !== Qt.LeftButton)
					bar.leavePanels(pill.panel);
				if (mouse.button === Qt.RightButton)
					pill.rightClicked();
				else
					pill.activated();
			}
			onClicked: mouse => {
				if (mouse.button === Qt.LeftButton)
					pill.released();
			}
		}
	}

	// The pointer gone from it for a moment, and no panel on screen, a closing one either: away again.
	HoverHandler {
		id: peekHover
	}

	Timer {
		interval: 200
		running: bar.peeking && !peekHover.hovered && Panels.active === "" && Panels.windowsShown === 0
		onTriggered: Panels.peekScreen = ""
	}

	// The whole height takes the pointer while it is back: the edge above the strip too.
	Item {
		id: peekArea
		width: parent.width
		height: bar.peeking ? parent.height : 0
	}

	// The wheel steps along the monitor's workspaces from the whole band, the screen's edge and
	// sides too: a pointer thrown at the top has nothing to stop on but the edge. Clicking any
	// empty area of the bar (including the top edge) closes panels first, or hides a special.
	Item {
		id: wheelZone
		y: bar.bottom ? parent.height - height : 0
		width: parent.width
		height: bar.overFullscreen && !bar.peeking ? 0 : Theme.barMarginY + Theme.barHeight

		MouseArea {
			anchors.fill: parent
			enabled: Panels.active !== "" || bar.visibleSpecial !== ""
			property bool hides: false
			onPressed: {
				hides = Panels.active === "";
				Panels.close();
			}
			onReleased: {
				if (hides && bar.visibleSpecial !== "")
					Hypr.toggleSpecial(bar.visibleSpecial, bar.screenName);
			}
		}

		WheelSteps {
			enabled: !bar.overFullscreen
			onStepped: delta => Hypr.stepWorkspace(delta > 0 ? "right" : "left", bar.screenName)
		}
	}

	TrayMenu {
		id: trayMenu
	}

	// One shared tooltip popup for bar modules and tray pills.
	property Item trayHovered: null
	property Item lastTipTarget: system
	property string lastTipText: ""
	readonly property Item activeTipTarget: trayHovered && !trayMenu.visible ? trayHovered
		: launcherPill.hovered && Prefs.values.barLauncher && Panels.active !== "launcher" ? launcherPill
		: recPill.hovered && Modes.recording && !(Panels.active === "actions" && Panels.mode === "record") ? recPill
		: callPill.hovered && Modes.inCall ? callPill
		: audioPill.hovered && Audio.playing && !(Panels.active === "actions" && Panels.mode === "sound") ? audioPill
		: weatherPill.hovered && Weather.current !== null && Prefs.values.weather && Panels.active !== "weather" ? weatherPill
		: awakePill.hovered && Modes.awake ? awakePill
		: debugPill.hovered && Modes.debug ? debugPill
		: btPill.hovered && System.btConnected.length > 0 && Panels.active !== "actions" ? btPill
		: system.hovered && Panels.active !== "actions" ? system
		: null
	readonly property string activeTipText: activeTipTarget === launcherPill
		? (Keybinds.chordFor("Essential: Launcher") ? "Launcher · " + Keybinds.prose(Keybinds.chordFor("Essential: Launcher")) : "Launcher")
		: activeTipTarget === recPill
		? "Recording · click for controls · right-click to stop"
		: activeTipTarget === callPill
		? [Audio.micInUse ? (Audio.inputMuted ? "Mic muted · click to unmute" : "Mic active · click to mute") : "", Modes.camera ? "Camera active" : "", Modes.sharing ? "Screen shared" : ""].filter(t => t !== "").join("\n")
		: activeTipTarget === audioPill
		? Audio.playingStreams.map(n => {
			var title = Audio.streamTitle(n);
			var sub = Audio.streamSubtitle(n);
			return sub !== "" ? title + " · " + sub : title;
		}).concat(Audio.muted ? ["Muted"] : []).join("\n")
		: activeTipTarget === weatherPill
		? [Weather.location, Weather.current?.feelsLike ? "Feels like " + Weather.current.feelsLike : ""].filter(t => t !== "").join(" · ") || "Weather"
		: activeTipTarget === awakePill
		? "Keep awake · click to turn off"
		: activeTipTarget === debugPill
		? "Debug mode · " + (Modes.debugCount === 0 ? "no errors" : Modes.debugErrors + " errors, " + Modes.debugWarnings + " warnings") + " · click: log · right-click: clear"
		: activeTipTarget === btPill
		? System.btConnected.map(d => {
			var pct = System.btBattery(d);
			return System.btName(d) + (pct >= 0 ? " · " + pct + "%" : "");
		}).join("\n")
		: activeTipTarget === system
			? (Battery.present
				? [Battery.summary, [Modes.awake ? "Keep awake" : "", Modes.batteryCare ? "Battery care" : ""].filter(t => t !== "").join(" · ")].filter(t => t !== "").join("\n")
				: [System.wiredUp && !System.wifiUp ? "Ethernet" : System.wifi ? System.wifiStatus : (System.online ? "Ethernet" : "Disconnected"), Modes.awake ? "Keep awake" : ""].filter(t => t !== "").join(" · "))
		: activeTipTarget === trayHovered && trayHovered?.modelData
			? (trayHovered.modelData.tooltipTitle || trayHovered.modelData.title || trayHovered.modelData.id || "")
		: ""
	onActiveTipTargetChanged: {
		if (activeTipTarget)
			lastTipTarget = activeTipTarget;
	}
	onActiveTipTextChanged: {
		if (activeTipText !== "")
			lastTipText = activeTipText;
	}

	BarTip {
		target: bar.lastTipTarget
		shown: bar.activeTipTarget !== null
		text: bar.lastTipText
	}

	// The bar on a solid band, as much above it as below: joined to a lone window in Focus, and
	// over a fullscreen one, where a bright video hides it otherwise. Solid while it slides.
	property real bandFade: lone ? 1 : 0
	Behavior on bandFade {
		NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic }
	}
	// Focus paints the wallpaper bgMain, which the windows share: a band of the deeper
	// bgDeep keeps the bar apart.
	property color bandColor: Modes.focusWallpaper ? Theme.bgDeep : Theme.bgMain
	Behavior on bandColor {
		ColorAnimation { duration: Theme.animNormal * 2; easing.type: Easing.InOutSine }
	}
	readonly property int bandHeight: Theme.barMarginY * 2 + Theme.barHeight

	// Slides off as far as the window grows, so its edge stays on the window's. Back at once on
	// leaving fullscreen: Hyprland moves the window before the shell hears of it.
	Item {
		width: parent.width
		height: bar.bandHeight + bar.cornerExtent
		y: bar.overFullscreen ? (bar.bottom ? 1 : -1) * (1 - bar.shown) * bar.bandHeight : 0
		opacity: bar.peekBand ? 1 : bar.bandFade
		visible: opacity > 0

		Rectangle {
			y: bar.bottom ? bar.cornerExtent : 0
			width: parent.width
			height: bar.bandHeight
			color: bar.bandColor
		}

		// Concave squircle corners matching Hyprland's outer window border (roundingShown + power).
		Repeater {
			model: bar.lone && !bar.peekBand && Theme.roundingShown > 0 ? 2 : 0

			Shape {
				id: corner
				required property int index
				readonly property real r: Theme.roundingShown
				readonly property real power: Theme.ui.rounding.power ?? 2
				readonly property real k: r * (1 - (8 * Math.pow(2, -1 / Math.max(1, power)) - 4) / 3)
				readonly property bool leftSide: index === 0

				x: leftSide ? 0 : parent.width - width
				y: bar.bottom ? 0 : bar.bandHeight
				width: bar.cornerExtent
				height: bar.cornerExtent
				opacity: bar.shown
				preferredRendererType: Shape.CurveRenderer
				transform: Scale {
					yScale: bar.bottom ? -1 : 1
					origin.y: bar.cornerExtent / 2
				}

				ShapePath {
					fillColor: bar.bandColor
					strokeColor: "transparent"
					strokeWidth: 0
					startX: corner.leftSide ? 0 : corner.width
					startY: 0

					PathLine {
						x: corner.leftSide ? 0 : corner.width - corner.r
						y: corner.leftSide ? corner.r : 0
					}
					PathCubic {
						x: corner.leftSide ? corner.r : corner.width
						y: corner.leftSide ? 0 : corner.r
						control1X: corner.leftSide ? 0 : corner.width - corner.k
						control1Y: corner.leftSide ? corner.k : 0
						control2X: corner.leftSide ? corner.k : corner.width
						control2Y: corner.leftSide ? 0 : corner.k
					}
					PathLine {
						x: corner.leftSide ? 0 : corner.width
						y: 0
					}
				}
			}
		}
	}

	Item {
		id: strip
		readonly property real ratio: QsWindow.window?.devicePixelRatio ?? Screen.devicePixelRatio
		function layerTexSize(w: real, h: real): size {
			return w > 0 && h > 0 ? Qt.size(Math.ceil(w * ratio), Math.ceil(h * ratio)) : Qt.size(0, 0);
		}
		x: Theme.barMarginX
		y: bar.bottom
			? parent.height - Theme.barHeight - Theme.barMarginY + (1 - bar.shown) * bar.bandHeight
			: Theme.barMarginY - (1 - bar.shown) * bar.bandHeight
		width: parent.width - Theme.barMarginX * 2
		height: Theme.barHeight

		RowLayout {
			anchors.left: parent.left
			anchors.verticalCenter: parent.verticalCenter
			spacing: 6

			Pill {
				id: launcherPill
				shown: Prefs.values.barLauncher
				edgeLeft: true
				icon: "search"
				textColor: isActive ? Theme.accentBlue : Theme.textMain
				isActive: Panels.active === "launcher"
				panel: "launcher"
				onActivated: Panels.toggle("launcher", "apps")
			}

			Row {
				visible: Prefs.values.barWorkspaces
				Layout.alignment: Qt.AlignVCenter
				Layout.preferredHeight: Theme.barHeight
				layer.enabled: true
				layer.smooth: true
				layer.textureSize: strip.layerTexSize(width, height)
				layer.effect: Halo {}

				Repeater {
					model: ScriptModel {
						values: workspaceDots.shown
					}

					delegate: Item {
						id: wsButton
						required property int index
						required property int modelData
						readonly property bool active: bar.activeWorkspaceId === modelData
						readonly property bool wanted: workspaceDots.values.includes(modelData)
						property real revealed: 0

						height: Theme.barHeight
						width: (wsDot.width + 10) * revealed
						opacity: revealed

						Component.onCompleted: revealed = Qt.binding(() => wanted ? 1 : 0)

						Behavior on revealed {
							NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
						}

						Rectangle {
							id: wsDot
							anchors.centerIn: parent
							width: wsButton.active ? 26 : 8
							height: 8
							radius: 4
							color: wsButton.active ? Theme.accentBlue : (wsArea.containsMouse ? Theme.textMain : Theme.textDim)

							Behavior on width {
								NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic }
							}
							Behavior on color {
								ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
							}
						}

						Press {
							id: wsPress
							target: wsDot
						}

						MouseArea {
							id: wsArea
							anchors {
								fill: parent
								topMargin: bar.bottom ? 0 : -Theme.barMarginY
								bottomMargin: bar.bottom ? -Theme.barMarginY : 0
								leftMargin: !Prefs.values.barLauncher && wsButton.index === 0 ? -Theme.barMarginX : 0
							}
							hoverEnabled: true
							cursorShape: Qt.PointingHandCursor
							onPressed: wsPress.restart()
							onClicked: {
								bar.leavePanels("");
								Hypr.focusWorkspace(wsButton.modelData);
							}
						}
					}
				}
			}

			// The activity special, with the memory's number once it is high; the other open
			// specials follow it, side by side. Actions always has the number.
			Row {
				visible: Prefs.values.barSpecials
				Layout.alignment: Qt.AlignVCenter

				Pill {
					readonly property bool high: System.memoryPercent > 70

					shown: high || Hypr.specials.includes("activity")
					edgeLeft: !Prefs.values.barLauncher && !Prefs.values.barWorkspaces
					interactive: Prefs.findSpecial("activity") !== null
					icon: "memory-stick"
					value: high ? System.memoryPercent + "%" : ""
					isActive: bar.visibleSpecial === "activity"
					textColor: System.memoryPercent >= 90 ? Theme.critical
						: System.memoryPercent >= 75 ? Theme.warning
						: isActive ? Theme.accentBlue : Theme.textDim
					onReleased: Hypr.toggleSpecial("activity", bar.screenName)
					onRightClicked: Hypr.closeSpecial("activity")
					hoverHint: Prefs.findSpecial("activity")?.title ?? "Activity Monitor"
				}

				// The app's mark (LineIcons.brands), as the tray shows its apps:
				// blue while it is on screen, green while it plays something.
				Repeater {
					model: ScriptModel {
						values: specialIcons.shown
					}

					delegate: Pill {
						id: specialPill
						required property string modelData
						readonly property var special: Prefs.findSpecial(modelData)
						readonly property var player: special?.player ? bar.playerFor(special.player) : null

						// An app of your own has no mark: its theme icon, in the bar's colour.
						readonly property string themeIcon: icon === "" && special?.appIcon !== "web-browser" ? Quickshell.iconPath(special?.appIcon ?? "", true) : ""

						icon: special?.icon ?? ""
						iconDay: Panels.now.getDate()
						custom: themeIcon !== ""
						shown: specialIcons.values.includes(modelData)
						value: icon === "" && themeIcon === "" ? modelData.charAt(0).toUpperCase() : ""
						isActive: modelData === bar.visibleSpecial
						textColor: isActive ? Theme.accentBlue : (player?.isPlaying ? Theme.accentGreen : Theme.textDim)
						hoverHint: player?.trackTitle ? [player.trackArtist, player.trackTitle].filter(t => t).join(" – ") : special?.title ?? modelData
						onReleased: Hypr.toggleSpecial(modelData, bar.screenName)
						onRightClicked: Hypr.closeSpecial(modelData)

						MonoIcon {
							visible: specialPill.themeIcon !== ""
							source: specialPill.themeIcon
							tint: specialPill.textColor
						}
					}
				}
			}

			StyledText {
				id: hintText
				Layout.alignment: Qt.AlignVCenter
				Layout.leftMargin: 2
				Layout.maximumWidth: 360
				visible: opacity > 0
				text: bar.lastSpecialHint
				font.pixelSize: Theme.fontSizeBar
				font.bold: true
				color: Theme.textMain
				elide: Text.ElideRight
				opacity: bar.specialHint !== "" ? 1 : 0
				layer.enabled: true
				layer.smooth: true
				layer.textureSize: strip.layerTexSize(width, height)
				layer.effect: Halo {}
				transform: Translate {
					x: (hintText.opacity - 1) * 6
				}

				Behavior on opacity {
					NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
				}
			}
		}

		Confirm {
			id: timerStopConfirm
		}

		// The timer's time left, as the OSD draws a level; the OSD or dictation takes its place.
		// Click twice (or right-click) to stop the timer.
		BarCountdown {
			wanted: Modes.timerLeft > 0 && Modes.dictation === "" && Panels.osdScreen !== bar.screenName
			barBottom: bar.bottom
			secondsLeft: Modes.timerLeft
			total: Modes.timerEnd - Modes.timerStart
			icon: "timer"
			tone: Theme.accentBlue
			armed: timerStopConfirm.armed !== ""
			overrideText: armed ? "Click again to stop" : ""
			onActivated: {
				if (timerStopConfirm.ask("timer", true))
					Commands.script("timer stop");
			}
			onRightClicked: Commands.script("timer stop")
		}

		// Focus that ends on its own counts down there too, while the timer & dictation are off.
		// Click opens Focus controls; right-click turns Focus off.
		BarCountdown {
			wanted: Modes.focusLeft > 0 && Modes.timerLeft === 0 && Modes.dictation === "" && Panels.osdScreen !== bar.screenName
			barBottom: bar.bottom
			secondsLeft: Modes.focusLeft
			total: (Modes.focusUntil - Modes.focusFrom) / 1000
			icon: "bell-off"
			tone: Theme.warning
			onActivated: Panels.toggle("actions", "focus")
			onRightClicked: Modes.focus = false
		}

		// Centered dictation recording timeline: live voice waves enter from the right and
		// glide continuously leftward while recording; orbiting dots while transcribing.
		Pill {
			id: dictationPill
			readonly property bool listening: Modes.dictation === "recording"

			anchors.centerIn: parent
			shown: Modes.dictation !== "" && Panels.osdScreen !== bar.screenName
			custom: true
			inset: 14
			textColor: listening ? Theme.critical : Theme.textMain
			tone: listening ? Theme.critical : Theme.accentBlue
			isActive: true
			interactive: listening
			onActivated: Commands.script("dictation stop")
			onRightClicked: Commands.script("dictation cancel")

			Item {
				anchors.verticalCenter: parent.verticalCenter
				implicitWidth: listeningWave.visible ? listeningWave.implicitWidth : writing.implicitWidth
				implicitHeight: 16

				Item {
					id: listeningWave
					readonly property int visibleBars: 15
					readonly property real barW: 2.5
					readonly property real barGap: 2.5
					readonly property real pitch: barW + barGap
					property real scrollX: 0

					anchors.centerIn: parent
					implicitWidth: visibleBars * pitch - barGap
					width: implicitWidth
					height: 16
					visible: dictationPill.listening
					clip: true

					Connections {
						target: Modes
						function onDictationWaveTickChanged() {
							if (!dictationPill.listening || Modes.dictationWaveTick <= 0)
								return;
							waveScroll.stop();
							listeningWave.scrollX = 0;
							waveScroll.start();
						}
					}

					NumberAnimation {
						id: waveScroll
						target: listeningWave
						property: "scrollX"
						from: 0
						to: -listeningWave.pitch
						duration: 50
						easing.type: Easing.Linear
					}

					Row {
						x: listeningWave.scrollX
						anchors.verticalCenter: parent.verticalCenter
						height: 16
						spacing: listeningWave.barGap

						Repeater {
							model: listeningWave.visibleBars + 1

							Rectangle {
								required property int index
								readonly property real sampleVal: index < Modes.dictationWave.length
									? Modes.dictationWave[index]
									: 0
								readonly property real cx: index * listeningWave.pitch + listeningWave.scrollX + listeningWave.barW / 2
								readonly property real edgeAlpha: Math.min(1, Math.max(0, Math.min(cx / 12, (listeningWave.width - cx) / 6)))

								anchors.verticalCenter: parent.verticalCenter
								width: listeningWave.barW
								height: Math.max(3, Math.min(16, 3 + 13 * sampleVal))
								radius: width / 2
								opacity: edgeAlpha
								color: dictationPill.textColor
							}
						}
					}
				}

				// Writing it out: the dots slide onto a ring and orbit with a tail, blue to purple.
				Item {
					id: writing
					property real t: 0
					property real into: 0
					readonly property color start: Theme.critical
					readonly property color blue: Theme.accentBlue
					readonly property color purple: Theme.accentPurple

					function mix(a, b, k) {
						return Qt.rgba(a.r + (b.r - a.r) * k, a.g + (b.g - a.g) * k, a.b + (b.b - a.b) * k, 1);
					}

					anchors.fill: parent
					implicitWidth: 22
					visible: !dictationPill.listening && Modes.dictation !== ""

					NumberAnimation on into {
						running: writing.visible
						from: 0
						to: 1
						duration: 170
						easing.type: Easing.OutCubic
					}

					// 40.8 s: a whole number of turns (0.85 s) and of colour sweeps (2.4 s).
					NumberAnimation on t {
						running: writing.visible
						from: 0
						to: 40.8
						duration: 40800
						loops: Animation.Infinite
					}

					Repeater {
						model: 12

						Rectangle {
							required property int index
							readonly property int dot: index % 3
							readonly property int tail: Math.floor(index / 3)
							readonly property real e: writing.into
							readonly property real a: 2 * Math.PI * (writing.t / 0.85 - tail * 0.035 + dot / 3) - Math.PI / 2
							readonly property real sweep: 0.5 - 0.5 * Math.cos(2 * Math.PI * (dot / 3 + writing.t / 2.4))

							x: writing.width / 2 + (1 - e) * (dot - 1) * 7 + e * 5 * Math.cos(a) - width / 2
							y: writing.height / 2 + e * 5 * Math.sin(a) - height / 2
							z: -tail
							width: tail === 0 ? 3.6 : 3.2 - tail * 0.5
							height: width
							radius: width / 2
							visible: tail === 0 || e >= 0.6
							opacity: tail === 0 ? 1 : 0.45 - tail * 0.1
							color: writing.mix(writing.start, writing.mix(writing.blue, writing.purple, sweep), e)
						}
					}
				}
			}
		}

		// What comes and goes stands first: the row grows to the left, so the rest stays put.
		// A hair apart: two tinted pills side by side stay two.
		RowLayout {
			anchors.right: parent.right
			anchors.verticalCenter: parent.verticalCenter
			spacing: 2

			// The tray apps that have something to show (Discord, Steam), in the bar's colour;
			// click as the app does, right-click for its menu.
			Repeater {
				model: ScriptModel {
					values: Prefs.values.barTray ? SystemTray.items.values.filter(i => i.status !== Status.Passive) : []
				}

				delegate: Pill {
					id: trayPill
					required property SystemTrayItem modelData

					custom: true
					onHoveredChanged: {
						if (hovered)
							bar.trayHovered = trayPill;
						else if (bar.trayHovered === trayPill)
							bar.trayHovered = null;
					}
					Component.onDestruction: {
						if (bar.trayHovered === trayPill)
							bar.trayHovered = null;
						if (bar.lastTipTarget === trayPill)
							bar.lastTipTarget = system;
					}
					onActivated: modelData.onlyMenu ? showMenu() : modelData.activate()
					onRightClicked: modelData.hasMenu ? showMenu() : modelData.secondaryActivate()

					function showMenu(): void {
						trayMenu.open(trayPill, modelData.menu);
					}

					MonoIcon {
						source: trayPill.modelData ? trayPill.modelData.icon : ""
						colored: trayPill.hovered || trayPill.modelData?.status === Status.NeedsAttention
					}
				}
			}

			Pill {
				id: recPill
				shown: Modes.recording
				custom: true
				textColor: Theme.critical
				tone: Theme.critical
				isActive: true
				panel: "actions"
				onActivated: Panels.toggle("actions", "record")
				onRightClicked: Modes.stopRecording()

				Rectangle {
					id: recDot
					anchors.verticalCenter: parent.verticalCenter
					width: 7
					height: 7
					radius: 3.5
					color: Theme.critical

					SequentialAnimation on opacity {
						running: Modes.recording && bar.shown > 0
						loops: Animation.Infinite
						NumberAnimation { from: 1.0; to: 0.35; duration: 750; easing.type: Easing.InOutSine }
						NumberAnimation { from: 0.35; to: 1.0; duration: 750; easing.type: Easing.InOutSine }
					}
				}

				StyledText {
					anchors.verticalCenter: parent.verticalCenter
					text: "REC"
					font.pixelSize: Theme.fontSizeBar
					font.bold: true
					color: Theme.critical
				}
			}

			// A call: the microphone, red while it is on, a click mutes it for every app; the camera and the screen while shared.
			Pill {
				id: callPill
				readonly property bool live: Audio.micInUse && !Audio.inputMuted
				shown: Modes.inCall
				custom: true
				isActive: live || Modes.camera || Modes.sharing
				tone: live ? Theme.critical : Theme.accentPurple
				interactive: Audio.micInUse
				onActivated: Audio.toggleCallMute()

				LineIcon {
					anchors.verticalCenter: parent.verticalCenter
					visible: Audio.micInUse
					name: Audio.inputMuted ? "mic-off" : "mic"
					color: callPill.live ? Theme.critical : Theme.textDim
				}

				LineIcon {
					anchors.verticalCenter: parent.verticalCenter
					visible: Modes.camera
					name: "webcam"
					color: Theme.accentPurple
				}

				LineIcon {
					anchors.verticalCenter: parent.verticalCenter
					visible: Modes.sharing
					name: "screen-share"
					color: Theme.accentPurple
				}
			}

			// Active non-system audio: mini source app icon(s) + wider 5-bar reactive green equalizer.
			// Left-click opens the unified Sound & Media menu; right-click plays/pauses (or mutes).
			Pill {
				id: audioPill
				readonly property bool soundOpen: Panels.active === "actions" && Panels.mode === "sound"
				readonly property int extraSources: Math.max(0, Audio.playingStreams.length - Audio.playingIcons.length)
				property real idlePhase: 0
				property real smoothLevel: Audio.outputLevel
				Behavior on smoothLevel {
					NumberAnimation { duration: 75; easing.type: Easing.OutCubic }
				}

				shown: Prefs.values.barAudio && Audio.playing
				custom: true
				inset: 8
				isActive: soundOpen
				tone: Theme.accentBlue
				textColor: soundOpen ? Theme.accentBlue : (Audio.muted ? Theme.textDim : Theme.accentGreen)
				panel: "actions"
				onActivated: Panels.toggle("actions", "sound")
				onRightClicked: Audio.togglePrimaryPlayback()

				NumberAnimation on idlePhase {
					running: audioPill.shown && !Audio.muted && bar.shown > 0
					from: 0
					to: Math.PI * 2
					duration: 1350
					loops: Animation.Infinite
				}

				Row {
					anchors.verticalCenter: parent.verticalCenter
					spacing: 6

					Row {
						anchors.verticalCenter: parent.verticalCenter
						spacing: 4

						Repeater {
							model: Audio.playingIcons

							delegate: Item {
								id: srcBadge
								required property var modelData
								anchors.verticalCenter: parent.verticalCenter
								width: 15
								height: 15

								IconImage {
									anchors.centerIn: parent
									visible: srcBadge.modelData.icon !== ""
									implicitSize: 15
									mipmap: true
									backer.smooth: true
									backer.sourceSize: actualSize > 0
										? Qt.size(Math.ceil(actualSize * strip.ratio), Math.ceil(actualSize * strip.ratio))
										: Qt.size(0, 0)
									source: srcBadge.modelData.icon
									asynchronous: true
								}

								LineIcon {
									anchors.centerIn: parent
									visible: srcBadge.modelData.icon === ""
									name: "music"
									size: 14
									color: audioPill.textColor
								}
							}
						}

						StyledText {
							anchors.verticalCenter: parent.verticalCenter
							visible: audioPill.extraSources > 0
							text: "+" + audioPill.extraSources
							tabular: true
							font.pixelSize: Theme.fontSizeTiny
							font.bold: true
							color: Theme.textDim
						}
					}

					LineIcon {
						anchors.verticalCenter: parent.verticalCenter
						visible: Audio.muted
						name: "volume-x"
						size: 15
						color: audioPill.textColor
					}

					// Wider 5-bar reactive green equalizer inside fixed 15px height so Lit's FBO stays steady.
					Row {
						anchors.verticalCenter: parent.verticalCenter
						height: 15
						visible: !Audio.muted
						spacing: 2.2

						Repeater {
							model: 5

							Rectangle {
								required property int index
								readonly property var shape: [0.55, 0.88, 1.0, 0.84, 0.58]
								readonly property real env: shape[index]
								readonly property real breath: 0.5 + 0.5 * Math.sin(audioPill.idlePhase + index * 1.15)
								readonly property real baseH: 3 + env * 2.5
								readonly property real reach: 3.5 + env * 5
								readonly property real energy: Math.max(breath * 0.34, audioPill.smoothLevel * (0.68 + 0.32 * breath) * env)

								anchors.verticalCenter: parent.verticalCenter
								width: 2.8
								height: Math.max(3, Math.min(14, baseH + reach * energy))
								radius: 1.4
								color: audioPill.textColor

								Behavior on color {
									ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
								}
							}
						}
					}
				}
			}

			Pill {
				id: weatherPill
				shown: Weather.current !== null && Prefs.values.weather
				icon: Weather.current?.icon ?? ""
				value: Weather.current ? Weather.current.tempNum + "°" : ""
				isActive: Panels.active === "weather"
				panel: "weather"
				onActivated: Panels.toggle("weather")
			}

			Pill {
				id: awakePill
				shown: Modes.awake
				icon: "coffee"
				onActivated: Commands.run("awake")
			}

			Pill {
				id: debugPill
				shown: Modes.debug
				icon: "bug"
				value: Modes.debugCount > 0 ? String(Modes.debugCount) : ""
				textColor: Modes.debugErrors > 0 ? Theme.critical : Modes.debugWarnings > 0 ? Theme.warning : Theme.textDim
				onActivated: Commands.run("debug-log")
				onRightClicked: Commands.run("debug-clear")
			}

			Pill {
				id: btPill
				shown: Prefs.values.barBluetooth && System.btConnected.length > 0
				icon: System.btIcon
				isActive: Panels.active === "actions" && Panels.mode === "bluetooth"
				panel: "actions"
				onActivated: Panels.toggle("actions", "bluetooth")
			}

			Pill {
				id: system
				readonly property bool actionsOpenHere: Panels.active === "actions"
					&& (Panels.mode === "" || Panels.mode === "main")
					&& bar.screenName === (Panels.screen?.name ?? "")
				readonly property bool showBatteryIcon: Battery.present && Prefs.values.batteryIcon
				readonly property bool showBatteryPercent: Battery.present && (Prefs.values.batteryPercent || actionsOpenHere)
				readonly property bool showBattery: showBatteryIcon || showBatteryPercent
				custom: true
				isActive: Panels.active === "actions" && Panels.mode !== "bluetooth"
					&& !(Modes.recording && Panels.mode === "record")
					&& !(audioPill.shown && Panels.mode === "sound")
				panel: "actions"
				onActivated: Panels.active === "actions" && (Panels.mode === "bluetooth" || (Modes.recording && Panels.mode === "record") || (audioPill.shown && Panels.mode === "sound")) ? Panels.open("actions") : Panels.toggle("actions")

				// Only when down; online, only with no battery indicator to open Actions by.
				LineIcon {
					anchors.verticalCenter: parent.verticalCenter
					visible: !System.online || !system.showBattery
					name: System.netIcon
					color: System.online ? Theme.textMain : Theme.textDim
				}

				Row {
					id: batteryRow
					readonly property color tint: Battery.color
					anchors.verticalCenter: parent.verticalCenter
					visible: system.showBattery

					Item {
						id: chargeBolt
						property real revealed: !system.showBatteryIcon && system.showBatteryPercent && Battery.plugged ? 1 : 0
						anchors.verticalCenter: parent.verticalCenter
						width: (boltIcon.width + 4) * revealed
						height: boltIcon.height
						visible: revealed > 0
						opacity: revealed
						clip: true

						Behavior on revealed {
							NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic }
						}

						LineIcon {
							id: boltIcon
							readonly property bool careHeld: Modes.batteryCare && !Battery.charging
							name: careHeld ? "shield" : "zap"
							size: 14
							color: batteryRow.tint
						}
					}

					// Expands to the left of the battery icon, matching how the date expands left of the clock.
					Item {
						id: batteryNumber
						property real revealed: system.showBatteryPercent ? 1 : 0
						anchors.verticalCenter: parent.verticalCenter
						width: (batteryText.implicitWidth + 6 * batteryIconWrap.revealed) * revealed
						height: batteryText.implicitHeight
						visible: revealed > 0
						opacity: revealed
						clip: true

						Behavior on revealed {
							NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic }
						}

						StyledText {
							id: batteryText
							text: Battery.percent + "%"
							tabular: true
							font.pixelSize: Theme.fontSizeBar
							font.bold: true
							color: batteryRow.tint
						}
					}

					Item {
						id: batteryIconWrap
						property real revealed: system.showBatteryIcon ? 1 : 0
						anchors.verticalCenter: parent.verticalCenter
						width: batteryIcon.width * revealed
						height: batteryIcon.height
						visible: revealed > 0
						opacity: revealed
						clip: true

						Behavior on revealed {
							NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic }
						}

						BatteryIcon {
							id: batteryIcon
							color: batteryRow.tint
						}
					}
				}
			}

			// The date and the time, and the notifications behind a click, as on a Mac. A blue dot at
			// the time's corner while notifications wait; hidden in Focus so it never distracts.
			Pill {
				id: clock
				readonly property int count: Notifications.history.count
				readonly property bool notifOpenHere: Panels.active === "notifications" && bar.screenName === (Panels.screen?.name ?? "")
				readonly property bool showDate: Prefs.values.clockDate !== "off" || notifOpenHere
				readonly property bool showWeekday: Prefs.values.clockDate === "full" || notifOpenHere
				property int seen: 0

				custom: true
				edgeRight: true
				// Room for the dot on the right, the same on the left: the text stays centred.
				inset: 14
				isActive: Panels.active === "notifications"
				panel: "notifications"
				onActivated: Panels.toggle("notifications")
				onCountChanged: {
					if (count > seen && !Modes.quiet)
						arrived.restart();
					seen = count;
				}
				Component.onCompleted: seen = count

				Row {
					anchors.verticalCenter: parent.verticalCenter
					spacing: 0

					Item {
						id: weekdayWrap
						property real revealed: clock.showWeekday ? 1 : 0
						anchors.verticalCenter: parent.verticalCenter
						width: (weekdayText.implicitWidth + 5) * revealed
						height: weekdayText.implicitHeight
						visible: revealed > 0
						opacity: revealed
						clip: true

						Behavior on revealed {
							NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic }
						}

						StyledText {
							id: weekdayText
							text: Panels.now.toLocaleDateString(Qt.locale(), "ddd")
							font.bold: true
							font.pixelSize: Theme.fontSizeBar
						}
					}

					Item {
						id: dayWrap
						property real revealed: clock.showDate ? 1 : 0
						anchors.verticalCenter: parent.verticalCenter
						width: (dayText.implicitWidth + 10) * revealed
						height: dayText.implicitHeight
						visible: revealed > 0
						opacity: revealed
						clip: true

						Behavior on revealed {
							NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic }
						}

						StyledText {
							id: dayText
							text: Panels.now.toLocaleDateString(Qt.locale(), "d MMM")
							font.bold: true
							font.pixelSize: Theme.fontSizeBar
						}
					}

					StyledText {
						id: time
						anchors.verticalCenter: parent.verticalCenter
						text: Qt.formatDateTime(Panels.now, Prefs.values.clockSeconds ? "hh:mm:ss" : "hh:mm")
						tabular: true
						font.bold: true
						font.pixelSize: Theme.fontSizeBar
					}
				}

				// In the pill's margin, out of the row, whose light is cut to what the row holds.
				Rectangle {
					id: mark
					readonly property bool kept: clock.count > 0

					parent: clock
					x: clock.width - clock.inset + 5
					y: (clock.height - time.implicitHeight) / 2 + 3
					width: 6
					height: 6
					radius: 3
					visible: kept && !Modes.quiet
					color: Theme.accentBlue

					// Pops once as one comes in.
					SequentialAnimation {
						id: arrived
						NumberAnimation { target: mark; property: "scale"; to: 1.8; duration: Theme.animFast; easing.type: Easing.OutCubic }
						NumberAnimation { target: mark; property: "scale"; to: 1; duration: Theme.animNormal; easing.type: Easing.InOutSine }
					}
				}
			}
		}
	}
}

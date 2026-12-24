import "../.."
import "../../widgets"
import "../../widgets/Input.js" as ListNav
import "."
import Quickshell.Widgets
import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Layouts

// Unified Sound & Media view with full keyboard reachability across inline player switcher,
// time scrubber, transport buttons, per-app sliders, output volume & devices, and input volume & devices.
SubViewPage {
	id: root

	showHeader: false
	showToggle: false
	spacing: 6
	fillHeight: true

	// Track selected player by D-Bus identity rather than list index so pausing does not snap
	// back to an earlier paused player when the list re-sorts.
	property string selectedDbusName: ""
	property bool lastSelectedPlaying: false
	property real livePosition: 0
	property int navRow: 0
	// 0 = previous, 1 = play/pause, 2 = next on the transport row.
	property int transportCol: 1

	readonly property var players: visible ? Audio.mprisPlayers : []
	readonly property var selectedPlayer: players.find(p => p.dbusName === selectedDbusName) ?? players[0] ?? null
	readonly property int playerIndex: {
		if (!selectedPlayer)
			return 0;
		var i = players.findIndex(p => p.dbusName === selectedPlayer.dbusName);
		return i >= 0 ? i : 0;
	}
	readonly property var streams: visible ? Audio.streams.slice().sort((a, b) =>
		(Audio.isStreamPlaying(b) ? 1 : 0) - (Audio.isStreamPlaying(a) ? 1 : 0)
		|| Audio.streamTitle(a).localeCompare(Audio.streamTitle(b))
		|| a.id - b.id) : []
	readonly property var outputs: visible ? Audio.devices(true) : []
	readonly property var inputs: visible ? Audio.devices(false) : []

	readonly property bool hasPlayers: players.length > 0
	readonly property bool hasPlayerTabs: players.length > 1
	readonly property bool hasProgress: (selectedPlayer?.lengthSupported ?? false) && (selectedPlayer?.length ?? 0) > 0

	// Flat keyboard row indices from top to bottom:
	// [inline player switcher] -> [seek slider] -> [transport] -> [apps] -> [output slider] -> [output devices] -> [input slider] -> [input devices].
	readonly property int tabsRow: hasPlayerTabs ? 0 : -1
	readonly property int seekRow: hasProgress ? (hasPlayerTabs ? 1 : 0) : -1
	readonly property int transportRow: hasPlayers ? (hasPlayerTabs ? 1 : 0) + (hasProgress ? 1 : 0) : -1
	readonly property int appsStart: (hasPlayers ? 1 : 0) + (hasPlayerTabs ? 1 : 0) + (hasProgress ? 1 : 0)
	readonly property int outRow: appsStart + streams.length
	readonly property int outputsStart: outRow + 1
	readonly property int micRow: outputsStart + outputs.length
	readonly property int rowCount: micRow + 1 + inputs.length

	function formatTime(secs: real): string {
		if (!isFinite(secs) || secs < 0)
			return "0:00";
		var s = Math.floor(secs);
		var m = Math.floor(s / 60);
		var rem = s % 60;
		return m + ":" + (rem < 10 ? "0" + rem : String(rem));
	}

	function syncPosition(): void {
		var p = selectedPlayer;
		livePosition = p && p.positionSupported && isFinite(p.position) ? Math.max(0, p.position) : 0;
	}

	function seekTo(sec: real): void {
		var p = selectedPlayer;
		if (!p || !p.canSeek || !p.lengthSupported || p.length <= 0)
			return;
		var clamped = Math.max(0, Math.min(p.length, sec));
		p.position = clamped;
		livePosition = clamped;
	}

	function selectPlayer(dbusName: string): void {
		if (!dbusName)
			return;
		selectedDbusName = dbusName;
		Audio.touchPlayer(dbusName);
		var p = players.find(x => x.dbusName === dbusName);
		lastSelectedPlaying = p?.isPlaying ?? false;
	}

	function stepPlayer(delta: int): void {
		if (players.length < 2)
			return;
		var nextIdx = ((playerIndex + delta) % players.length + players.length) % players.length;
		var target = players[nextIdx];
		if (target)
			selectPlayer(target.dbusName);
	}

	function triggerTransport(col: int): void {
		var p = selectedPlayer;
		if (!p)
			return;
		if (col === 0 && p.canGoPrevious)
			p.previous();
		else if (col === 1 && p.canTogglePlaying)
			p.togglePlaying();
		else if (col === 2 && p.canGoNext)
			p.next();
	}

	// Opens the selected player's window/special (hero background click or O).
	function openHeroSource(): void {
		var p = root.selectedPlayer;
		if (!p)
			return;
		Panels.close("actions");
		Audio.focusPlayer(p);
	}

	function itemForRow(r: int): Item {
		if (r === tabsRow || r === seekRow || r === transportRow)
			return heroCard;
		if (r >= appsStart && r < outRow)
			return appRepeater.itemAt(r - appsStart);
		if (r === outRow)
			return outSlider;
		if (r >= outputsStart && r < micRow)
			return outRepeater.itemAt(r - outputsStart);
		if (r === micRow)
			return micSlider;
		if (r > micRow)
			return inRepeater.itemAt(r - micRow - 1);
		return null;
	}

	function ensureRowVisible(): void {
		if (!visible || soundFlick.contentHeight <= soundFlick.height)
			return;
		var it = itemForRow(navRow);
		if (!it)
			return;
		var top = it.mapToItem(soundBody, 0, 0).y;
		var bottom = top + it.height;
		var cur = soundFlick.contentY;
		if (top < cur)
			soundScroll.glideTo(top, Theme.animFast, false);
		else if (bottom > cur + soundFlick.height)
			soundScroll.glideTo(bottom - soundFlick.height, Theme.animFast, false);
	}

	onNavRowChanged: ensureRowVisible()
	onRowCountChanged: {
		if (navRow >= rowCount)
			navRow = Math.max(0, rowCount - 1);
	}
	onPlayersChanged: {
		if (players.length === 0) {
			selectedDbusName = "";
			lastSelectedPlaying = false;
		} else if (!players.some(p => p.dbusName === selectedDbusName)) {
			selectedDbusName = players[0].dbusName;
			lastSelectedPlaying = players[0].isPlaying;
		}
	}
	onSelectedPlayerChanged: {
		lastSelectedPlaying = selectedPlayer?.isPlaying ?? false;
		syncPosition();
	}

	function pick(i: int, spaceKey: bool): void {
		if (i === tabsRow || i === seekRow) {
			if (selectedPlayer && selectedPlayer.canTogglePlaying)
				selectedPlayer.togglePlaying();
		} else if (i === transportRow) {
			triggerTransport(transportCol);
		} else if (i >= appsStart && i < outRow) {
			var st = streams[i - appsStart];
			if (!st)
				return;
			var p = Audio.streamPeers(st).length === 1 ? Audio.mprisFor(st) : null;
			if (spaceKey && p && p.canTogglePlaying)
				p.togglePlaying();
			else
				Audio.toggleStreamMute(st);
		} else if (i === outRow) {
			Audio.toggleMute();
		} else if (i >= outputsStart && i < micRow) {
			var outDev = outputs[i - outputsStart];
			if (outDev)
				Audio.choose(outDev.value);
		} else if (i === micRow) {
			Audio.toggleInputMute();
		} else if (i > micRow) {
			var inDev = inputs[i - micRow - 1];
			if (inDev)
				Audio.choose(inDev.value);
		}
	}

	onVisibleChanged: {
		if (visible) {
			Audio.refreshDevices();
			selectedDbusName = players[0]?.dbusName ?? "";
			lastSelectedPlaying = selectedPlayer?.isPlaying ?? false;
			transportCol = 1;
			soundFlick.contentY = 0;
			syncPosition();
			Qt.callLater(() => {
				root.navRow = root.hasPlayers ? root.transportRow : root.outRow;
			});
		}
	}

	Connections {
		target: root.selectedPlayer
		ignoreUnknownSignals: true
		function onPositionChanged() { root.syncPosition(); }
		function onTrackTitleChanged() { root.syncPosition(); }
		function onIsPlayingChanged() {
			var p = root.selectedPlayer;
			var nowPlaying = p?.isPlaying ?? false;
			if (root.lastSelectedPlaying && !nowPlaying) {
				// Follow another actively playing source if one exists; otherwise stay on the
				// player the user just paused instead of snapping back to an older paused one.
				var otherPlaying = root.players.find(x => x.isPlaying && x.dbusName !== p?.dbusName);
				if (otherPlaying) {
					root.selectPlayer(otherPlaying.dbusName);
					return;
				}
			}
			root.lastSelectedPlaying = nowPlaying;
		}
	}

	Timer {
		interval: 1000
		running: root.visible && (root.selectedPlayer?.isPlaying ?? false) && (root.selectedPlayer?.positionSupported ?? false)
		repeat: true
		onTriggered: {
			var p = root.selectedPlayer;
			if (!p)
				return;
			var cap = p.lengthSupported && p.length > 0 ? p.length : root.livePosition + 1;
			root.livePosition = Math.min(cap, root.livePosition + 1);
		}
	}

	Keys.onPressed: event => {
		var key = event.key;
		var row = ListNav.step(event, rowCount, navRow);
		var side = key === Qt.Key_H || key === Qt.Key_Left ? -1 : key === Qt.Key_L || key === Qt.Key_Right ? 1 : 0;
		if (row >= 0) {
			navRow = row;
		} else if (side !== 0) {
			if (navRow === tabsRow) {
				stepPlayer(side);
			} else if (navRow === seekRow) {
				var stepSec = (event.modifiers & Qt.ShiftModifier) ? 15 : 5;
				seekTo(livePosition + stepSec * side);
			} else if (navRow === transportRow) {
				transportCol = Math.max(0, Math.min(2, transportCol + side));
			} else if (navRow >= appsStart && navRow < outRow) {
				var st = streams[navRow - appsStart];
				if (st)
					Audio.setStreamVolume(st, Audio.streamVolume(st) + 2 * side);
			} else if (navRow === outRow) {
				Audio.setVolume(Audio.volume + 2 * side);
			} else if (navRow === micRow) {
				Audio.setInputVolume(Audio.inputVolume + 2 * side);
			} else {
				return;
			}
		} else if (key === Qt.Key_Space) {
			event.isAutoRepeat || pick(navRow, true);
		} else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
			event.isAutoRepeat || pick(navRow, false);
		} else if (key === Qt.Key_O && navRow >= 0 && navRow < appsStart) {
			if (!event.isAutoRepeat && root.selectedPlayer)
				root.openHeroSource();
		} else if (key === Qt.Key_O && navRow >= appsStart && navRow < outRow) {
			if (!event.isAutoRepeat && streams[navRow - appsStart]) {
				Panels.close("actions");
				Audio.focusStream(streams[navRow - appsStart]);
			}
		} else if (key === Qt.Key_P || key === Qt.Key_BracketLeft) {
			if (!event.isAutoRepeat && selectedPlayer && selectedPlayer.canGoPrevious)
				selectedPlayer.previous();
		} else if (key === Qt.Key_N || key === Qt.Key_BracketRight) {
			if (!event.isAutoRepeat && selectedPlayer && selectedPlayer.canGoNext)
				selectedPlayer.next();
		} else if ((key === Qt.Key_Tab || key === Qt.Key_Backtab) && players.length > 1) {
			stepPlayer(key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier) ? -1 : 1);
		} else if (key === Qt.Key_M) {
			event.isAutoRepeat || Audio.toggleInputMute();
		} else if (key === Qt.Key_S) {
			event.isAutoRepeat || Audio.toggleMute();
		} else if (ListNav.back(event)) {
			root.backRequested();
		} else {
			return;
		}
		event.accepted = true;
	}

	component Heading: StyledText {
		Layout.topMargin: 4
		font.pixelSize: Theme.fontSizeTiny
		font.bold: true
		font.letterSpacing: 0.8
		color: Theme.textDim
	}

	component TransportBtn: Rectangle {
		id: tBtn

		property string icon: ""
		property bool primary: false
		property bool active: false
		property bool interactive: true
		property bool focused: false
		signal triggered()

		implicitWidth: primary ? 46 : 40
		implicitHeight: primary ? 46 : 40
		radius: primary ? 23 : Theme.roundingElement
		opacity: interactive ? 1 : 0.35
		scale: focused ? 1.07 : 1.0
		color: primary
			? (active ? (tArea.containsMouse || focused ? Theme.hoverOn(Theme.accentBlue) : Theme.accentBlue)
				: (tArea.containsMouse || focused ? Theme.tintHover(Theme.accentBlue) : Theme.tint(Theme.accentBlue)))
			: (tArea.containsMouse || focused ? Theme.selectionBg : "transparent")
		border.color: focused ? (primary ? Theme.textStrong : Theme.accentBlue)
			: primary ? (active ? "transparent" : Theme.tintBorder(Theme.accentBlue))
			: (tArea.containsMouse ? Theme.tileBorderHover : "transparent")
		border.width: focused ? 2 : Theme.hairline

		Behavior on color { ColorAnimation { duration: Theme.animFast } }
		Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
		Behavior on scale { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

		Press {
			id: tPress
			target: tBtn
			depth: 0.90
		}

		LineIcon {
			anchors.centerIn: parent
			anchors.horizontalCenterOffset: tBtn.icon === "play" ? 1 : 0
			name: tBtn.icon
			size: tBtn.primary ? 21 : 19
			color: tBtn.primary ? (tBtn.active ? Theme.bgMain : Theme.accentBlue) : (tBtn.focused ? Theme.textStrong : Theme.textMain)
		}

		MouseArea {
			id: tArea
			anchors.fill: parent
			enabled: tBtn.interactive
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			onPressed: tPress.restart()
			onClicked: tBtn.triggered()
		}
	}

	component AppRow: Rectangle {
		id: appRow

		required property var modelData
		required property int index
		readonly property int rowIdx: root.appsStart + index
		readonly property bool ready: modelData?.ready ?? false
		readonly property bool muted: modelData?.audio?.muted ?? false
		readonly property bool live: Audio.isStreamPlaying(modelData)
		readonly property int vol: Math.round(Math.min(1, modelData?.audio?.volume ?? 0) * 100)
		readonly property string title: Audio.streamTitle(modelData)
		readonly property string subtitle: Audio.streamSubtitle(modelData)
		readonly property string appIcon: Audio.streamIcon(modelData)
		readonly property var player: Audio.streamPeers(modelData).length === 1 ? Audio.mprisFor(modelData) : null
		readonly property bool selected: root.navRow === rowIdx

		Layout.fillWidth: true
		Layout.preferredHeight: 58
		radius: Theme.roundingElement
		color: Theme.raised
		border.color: live ? Theme.tintBorder(Theme.accentGreen) : Theme.tileBorder
		border.width: Theme.hairline

		Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

		ListHighlight { selected: appRow.selected }
		HoverSelect { onSelected: root.navRow = appRow.rowIdx }

		MouseArea {
			anchors.fill: parent
			onClicked: root.navRow = appRow.rowIdx
		}

		RowLayout {
			anchors.fill: parent
			anchors.leftMargin: 8
			anchors.rightMargin: 10
			spacing: 10
			z: 1

			Rectangle {
				id: muteBadge
				Layout.preferredWidth: 40
				Layout.preferredHeight: 40
				radius: Theme.roundingSubtle
				color: muteArea.containsMouse ? Theme.hoverBg : "transparent"
				border.color: muteArea.containsMouse ? Theme.tileBorderHover : Theme.tileBorder
				border.width: Theme.hairline
				opacity: appRow.ready ? 1.0 : 0.4

				Behavior on color { ColorAnimation { duration: Theme.animFast } }
				Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

				IconImage {
					anchors.centerIn: parent
					visible: appRow.appIcon !== "" && !appRow.muted
					implicitSize: 24
					source: appRow.appIcon
					asynchronous: true
				}

				LineIcon {
					anchors.centerIn: parent
					visible: appRow.appIcon === "" || appRow.muted
					name: appRow.muted ? "volume-x" : appRow.vol <= 1 ? "volume" : appRow.vol <= 50 ? "volume-1" : "volume-2"
					size: 20
					color: appRow.muted ? Theme.textDim : appRow.live ? Theme.accentGreen : Theme.accentBlue
				}

				Rectangle {
					visible: appRow.live && !appRow.muted
					anchors.right: parent.right
					anchors.top: parent.top
					anchors.margins: 4
					width: 6
					height: 6
					radius: 3
					color: Theme.accentGreen
				}

				MouseArea {
					id: muteArea
					anchors.fill: parent
					enabled: appRow.ready
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onClicked: {
						root.navRow = appRow.rowIdx;
						Audio.toggleStreamMute(appRow.modelData);
					}
				}
			}

			ColumnLayout {
				Layout.fillWidth: true
				spacing: 6
				opacity: appRow.ready ? 1.0 : 0.4

				RowLayout {
					Layout.fillWidth: true
					spacing: 6

					StyledText {
						text: appRow.title
						font.pixelSize: Theme.fontSizeSmall
						font.bold: true
						color: focusArea.containsMouse ? Theme.accentBlue : (appRow.muted ? Theme.textDim : Theme.textMain)
						elide: Text.ElideRight
						Layout.maximumWidth: appRow.subtitle !== "" ? 160 : 280

						MouseArea {
							id: focusArea
							anchors.fill: parent
							hoverEnabled: true
							cursorShape: Qt.PointingHandCursor
							onClicked: {
								Panels.close("actions");
								Audio.focusStream(appRow.modelData);
							}
						}
					}

					StyledText {
						visible: appRow.subtitle !== ""
						Layout.fillWidth: true
						text: "· " + appRow.subtitle
						font.pixelSize: Theme.fontSizeTiny
						color: Theme.textDim
						elide: Text.ElideRight
					}

					Item {
						visible: appRow.subtitle === ""
						Layout.fillWidth: true
					}

					StyledText {
						text: !appRow.ready ? "…" : appRow.muted ? "Muted" : appRow.vol + "%"
						tabular: true
						font.pixelSize: Theme.fontSizeSmall
						font.bold: true
						color: appRow.muted ? Theme.textDim : Theme.textMain
					}
				}

				Item {
					id: appSliderHit
					Layout.fillWidth: true
					Layout.preferredHeight: 30
					enabled: appRow.ready

					readonly property real fraction: Math.max(0, Math.min(100, appRow.vol)) / 100

					Rectangle {
						id: appTrack
						anchors.left: parent.left
						anchors.right: parent.right
						anchors.verticalCenter: parent.verticalCenter
						height: appSlideArea.pressed ? 12 : 10
						radius: height / 2
						color: Theme.track
						border.color: appSlideArea.containsMouse || appSlideArea.pressed ? Theme.tileBorderHover : Theme.tileBorder
						border.width: Theme.hairline
						clip: true

						Behavior on height { NumberAnimation { duration: Theme.animFast } }
						Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

						Rectangle {
							anchors.left: parent.left
							anchors.top: parent.top
							anchors.bottom: parent.bottom
							width: parent.width * appSliderHit.fraction
							radius: parent.radius
							color: appRow.muted ? Theme.textDim : appRow.live ? Theme.accentGreen : Theme.accentBlue

							Behavior on width {
								enabled: !appSlideArea.pressed
								NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
							}
							Behavior on color { ColorAnimation { duration: Theme.animFast } }
						}
					}

					Rectangle {
						anchors.verticalCenter: appTrack.verticalCenter
						x: Math.max(0, Math.min(appSliderHit.width - width, appSliderHit.width * appSliderHit.fraction - width / 2))
						width: 15
						height: 15
						radius: 7.5
						scale: appSlideArea.pressed ? 1.18 : appSlideArea.containsMouse ? 1.08 : 1.0
						color: Theme.textStrong
						border.color: appRow.muted ? Theme.textDim : appRow.live ? Theme.accentGreen : Theme.accentBlue
						border.width: 2

						Behavior on x {
							enabled: !appSlideArea.pressed
							NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
						}
						Behavior on scale { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
						Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
					}

					MouseArea {
						id: appSlideArea
						anchors.fill: parent
						anchors.topMargin: -6
						anchors.bottomMargin: -6
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						preventStealing: true
						onPressed: mouse => {
							root.navRow = appRow.rowIdx;
							Audio.setStreamVolume(appRow.modelData, Math.max(0, Math.min(100, mouse.x / appSliderHit.width * 100)));
						}
						onPositionChanged: mouse => {
							if (pressed)
								Audio.setStreamVolume(appRow.modelData, Math.max(0, Math.min(100, mouse.x / appSliderHit.width * 100)));
						}
					}
				}
			}

			// Inline play/pause only when a single stream unambiguously maps to one MPRIS player.
			Rectangle {
				id: rowPlayBtn
				visible: appRow.player !== null && (appRow.player?.canTogglePlaying ?? false)
				Layout.preferredWidth: 40
				Layout.preferredHeight: 40
				radius: 20
				color: rowPlayArea.containsMouse ? Theme.hoverBg : "transparent"
				border.color: rowPlayArea.containsMouse ? Theme.tileBorderHover : Theme.tileBorder
				border.width: Theme.hairline

				Press {
					id: rowPlayPress
					target: rowPlayBtn
					depth: 0.90
				}

				LineIcon {
					anchors.centerIn: parent
					anchors.horizontalCenterOffset: (appRow.player?.isPlaying ?? false) ? 0 : 1
					name: (appRow.player?.isPlaying ?? false) ? "pause" : "play"
					size: 15
					color: (appRow.player?.isPlaying ?? false) ? Theme.accentGreen : Theme.textMain
				}

				MouseArea {
					id: rowPlayArea
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onPressed: rowPlayPress.restart()
					onClicked: appRow.player?.togglePlaying()
				}
			}
		}

		WheelSteps {
			z: 1
			onStepped: delta => {
				if (appRow.ready) {
					root.navRow = appRow.rowIdx;
					Audio.setStreamVolume(appRow.modelData, Math.max(0, Math.min(100, appRow.vol - 2 * delta)));
				}
			}
		}
	}

	component DeviceRow: Rectangle {
		id: dev

		required property var modelData
		required property int index
		property bool sink: false
		property int row: 0
		readonly property bool current: (modelData?.value ?? -1) === (sink ? Audio.sink?.id : Audio.source?.id)

		Layout.fillWidth: true
		Layout.preferredHeight: Theme.rowHeightDrawer
		radius: Theme.roundingElement
		color: current ? Theme.tint(Theme.accentBlue) : Theme.raised
		border.color: current ? Theme.tintBorder(Theme.accentBlue) : Theme.tileBorder
		border.width: Theme.hairline

		Behavior on color { ColorAnimation { duration: Theme.animFast } }
		Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

		ListHighlight { selected: root.navRow === dev.row }
		HoverSelect { onSelected: root.navRow = dev.row }

		MouseArea {
			anchors.fill: parent
			cursorShape: Qt.PointingHandCursor
			onClicked: root.pick(dev.row, false)
		}

		RowLayout {
			anchors.fill: parent
			anchors.leftMargin: 12
			anchors.rightMargin: 12
			spacing: 10

			LineIcon {
				name: dev.modelData?.icon || (dev.sink ? "speaker" : "mic")
				size: 16
				color: dev.current ? Theme.accentBlue : Theme.textDim
			}

			StyledText {
				Layout.fillWidth: true
				text: dev.modelData?.label ?? ""
				font.bold: dev.current
				elide: Text.ElideRight
			}

			LineIcon {
				visible: dev.current
				name: "check"
				color: Theme.accentBlue
			}
		}
	}

	Flickable {
		id: soundFlick
		Layout.fillWidth: true
		Layout.fillHeight: true
		Layout.preferredHeight: soundBody.implicitHeight
		contentWidth: width
		contentHeight: soundBody.implicitHeight
		clip: true
		boundsBehavior: Flickable.StopAtBounds

		WheelScroll {
			id: soundScroll
			flickable: soundFlick
		}

		ScrollBar.vertical: ThinScrollBar {}

		ColumnLayout {
			id: soundBody
			width: soundFlick.width
			spacing: 6

			// --- Now Playing Hero Card (MPRIS) -----------------------------------
			Rectangle {
				id: heroCard
				readonly property var p: root.selectedPlayer
				readonly property bool hasArt: (p?.trackArtUrl ?? "") !== ""
				readonly property real progressRatio: root.hasProgress && p && p.length > 0 ? Math.max(0, Math.min(1, root.livePosition / p.length)) : 0

				visible: root.hasPlayers
				Layout.fillWidth: true
				Layout.preferredHeight: heroInner.implicitHeight + 24
				Layout.bottomMargin: 2
				radius: Theme.roundingElement
				color: Theme.raised
				border.color: heroFocusArea.containsMouse ? Theme.tileBorderHover
					: p?.isPlaying ? Theme.tintBorder(Theme.accentBlue) : Theme.tileBorder
				border.width: Theme.hairline
				clip: true

				Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

				Image {
					id: artWash
					anchors.fill: parent
					source: heroCard.p?.trackArtUrl ?? ""
					fillMode: Image.PreserveAspectCrop
					asynchronous: true
					visible: false
				}

				MultiEffect {
					anchors.fill: parent
					source: artWash
					visible: heroCard.hasArt && artWash.status === Image.Ready
					opacity: 0.17
					blurEnabled: true
					blur: 1.0
					blurMax: 48
					autoPaddingEnabled: false
				}

				// Card background opens the playing source; chip/seek/transport hit areas sit above it.
				MouseArea {
					id: heroFocusArea
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onClicked: root.openHeroSource()
				}

				ColumnLayout {
					id: heroInner
					anchors {
						left: parent.left
						right: parent.right
						top: parent.top
						margins: 12
					}
					spacing: 10

					RowLayout {
						Layout.fillWidth: true
						spacing: 14

						// Generous 84x84 artwork / music glyph frame.
						Rectangle {
							Layout.preferredWidth: 84
							Layout.preferredHeight: 84
							radius: Theme.roundingElement
							color: Theme.raisedBg
							border.color: Theme.tileBorder
							border.width: Theme.hairline
							clip: true

							Image {
								id: artImg
								anchors.fill: parent
								source: heroCard.p?.trackArtUrl ?? ""
								fillMode: Image.PreserveAspectCrop
								asynchronous: true
								visible: status === Image.Ready
							}

							LineIcon {
								anchors.centerIn: parent
								visible: artImg.status !== Image.Ready
								name: "music"
								size: 32
								color: heroCard.p?.isPlaying ? Theme.accentBlue : Theme.textDim
							}
						}

						ColumnLayout {
							Layout.fillWidth: true
							spacing: 5

							// Minimal inline player switcher (Tab or H/L when focused): quiet ghost pills, no heavy tab box.
							Rectangle {
								visible: root.hasPlayerTabs
								Layout.fillWidth: true
								Layout.preferredHeight: 26
								radius: Theme.roundingSubtle
								color: root.navRow === root.tabsRow ? Theme.selectionBg : "transparent"
								border.color: root.navRow === root.tabsRow ? Theme.selectionBorder : "transparent"
								border.width: Theme.hairline

								Behavior on color { ColorAnimation { duration: Theme.animFast } }
								Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

								HoverSelect {
									enabled: root.hasPlayerTabs
									onSelected: root.navRow = root.tabsRow
								}

								Row {
									anchors.verticalCenter: parent.verticalCenter
									anchors.left: parent.left
									anchors.leftMargin: 2
									spacing: 6

									Repeater {
										model: root.players

										delegate: Item {
											id: pChip
											required property var modelData
											required property int index
											readonly property bool active: (modelData?.dbusName ?? "") === (root.selectedPlayer?.dbusName ?? "")
											readonly property bool playing: modelData?.isPlaying ?? false
											readonly property string pIcon: Audio.playerIcon(modelData)

											width: chipRow.implicitWidth + 12
											height: 22

											Rectangle {
												anchors.fill: parent
												radius: 11
												color: pChip.active ? Theme.tint(Theme.accentBlue)
													: chipArea.containsMouse ? Theme.hoverBg : "transparent"
												border.color: pChip.active ? Theme.tintBorder(Theme.accentBlue) : "transparent"
												border.width: Theme.hairline

												Behavior on color { ColorAnimation { duration: Theme.animFast } }
												Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
											}

											Row {
												id: chipRow
												anchors.centerIn: parent
												spacing: 5

												IconImage {
													anchors.verticalCenter: parent.verticalCenter
													visible: pChip.pIcon !== ""
													implicitSize: 13
													source: pChip.pIcon
													asynchronous: true
													opacity: pChip.active || pChip.playing ? 1 : 0.65
												}

												LineIcon {
													anchors.verticalCenter: parent.verticalCenter
													visible: pChip.pIcon === ""
													name: "music"
													size: 12
													color: pChip.active ? Theme.accentBlue : Theme.textDim
												}

												StyledText {
													anchors.verticalCenter: parent.verticalCenter
													text: String(pChip.modelData?.identity || "Player")
													font.pixelSize: Theme.fontSizeTiny
													font.bold: pChip.active
													color: pChip.active ? Theme.textStrong : Theme.textDim
												}

												Rectangle {
													anchors.verticalCenter: parent.verticalCenter
													visible: pChip.playing
													width: 5
													height: 5
													radius: 2.5
													color: Theme.accentGreen
												}
											}

											MouseArea {
												id: chipArea
												anchors.fill: parent
												anchors.topMargin: -6
												anchors.bottomMargin: -6
												hoverEnabled: true
												cursorShape: Qt.PointingHandCursor
												onClicked: {
													root.navRow = root.tabsRow;
													if (pChip.modelData?.dbusName)
														root.selectPlayer(pChip.modelData.dbusName);
												}
											}
										}
									}
								}
							}

							RowLayout {
								visible: !root.hasPlayerTabs
								Layout.fillWidth: true
								spacing: 6

								Rectangle {
									Layout.preferredWidth: 7
									Layout.preferredHeight: 7
									radius: 3.5
									color: heroCard.p?.isPlaying ? Theme.accentGreen : Theme.textMuted
									Behavior on color { ColorAnimation { duration: Theme.animFast } }
								}

								StyledText {
									Layout.fillWidth: true
									text: String(heroCard.p?.identity || "Media").toUpperCase()
									font.pixelSize: Theme.fontSizeTiny
									font.bold: true
									font.letterSpacing: 0.8
									color: heroCard.p?.isPlaying ? Theme.accentGreen : Theme.textDim
									elide: Text.ElideRight
								}
							}

							StyledText {
								Layout.fillWidth: true
								text: String(heroCard.p?.trackTitle || "").trim() || String(heroCard.p?.identity || "Playing")
								font.pixelSize: Theme.fontSizeLarge
								font.bold: true
								color: Theme.textStrong
								elide: Text.ElideRight
							}

							StyledText {
								readonly property string subLine: [heroCard.p?.trackArtist, heroCard.p?.trackAlbum]
									.map(v => String(v || "").trim())
									.filter(v => v !== "")
									.join(" · ")
								visible: subLine !== ""
								Layout.fillWidth: true
								text: subLine
								font.pixelSize: Theme.fontSizeSmall
								color: Theme.textDim
								elide: Text.ElideRight
							}
						}
					}

					// Touch-friendly, keyboard-focusable scrubbable time slider (H/L seeks +/-5s).
					Rectangle {
						id: seekWrap
						visible: root.hasProgress
						Layout.fillWidth: true
						Layout.preferredHeight: seekCol.implicitHeight + 8
						radius: Theme.roundingSubtle
						color: root.navRow === root.seekRow ? Theme.selectionBg : "transparent"
						border.color: root.navRow === root.seekRow ? Theme.selectionBorder : "transparent"
						border.width: Theme.hairline

						Behavior on color { ColorAnimation { duration: Theme.animFast } }
						Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

						HoverSelect {
							enabled: root.hasProgress
							onSelected: root.navRow = root.seekRow
						}

						ColumnLayout {
							id: seekCol
							anchors {
								left: parent.left
								right: parent.right
								verticalCenter: parent.verticalCenter
								leftMargin: 6
								rightMargin: 6
							}
							spacing: 2

							Item {
								id: seekBox
								Layout.fillWidth: true
								Layout.preferredHeight: 40

								Rectangle {
									id: seekTrack
									anchors.left: parent.left
									anchors.right: parent.right
									anchors.verticalCenter: parent.verticalCenter
									height: seekArea.pressed || root.navRow === root.seekRow ? 10 : 8
									radius: height / 2
									color: Theme.track
									clip: true

									Behavior on height { NumberAnimation { duration: Theme.animFast } }

									Rectangle {
										anchors.left: parent.left
										anchors.top: parent.top
										anchors.bottom: parent.bottom
										width: parent.width * heroCard.progressRatio
										radius: parent.radius
										color: Theme.accentBlue

										Behavior on width {
											enabled: !seekArea.pressed
											NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
										}
									}
								}

								Rectangle {
									id: seekThumb
									visible: heroCard.p?.canSeek ?? false
									anchors.verticalCenter: seekTrack.verticalCenter
									x: Math.max(0, Math.min(seekBox.width - width, seekBox.width * heroCard.progressRatio - width / 2))
									width: 16
									height: 16
									radius: 8
									scale: seekArea.pressed ? 1.22 : (seekArea.containsMouse || root.navRow === root.seekRow) ? 1.14 : 1.0
									color: Theme.textStrong
									border.color: Theme.accentBlue
									border.width: 2

									Behavior on x {
										enabled: !seekArea.pressed
										NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
									}
									Behavior on scale { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
								}

								MouseArea {
									id: seekArea
									anchors.fill: parent
									enabled: heroCard.p?.canSeek ?? false
									hoverEnabled: true
									cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
									preventStealing: true
									onPressed: mouse => {
										root.navRow = root.seekRow;
										root.seekTo(mouse.x / seekBox.width * (heroCard.p?.length ?? 0));
									}
									onPositionChanged: mouse => {
										if (pressed)
											root.seekTo(mouse.x / seekBox.width * (heroCard.p?.length ?? 0));
									}
								}
							}

							RowLayout {
								Layout.fillWidth: true

								StyledText {
									text: root.formatTime(root.livePosition)
									tabular: true
									font.pixelSize: Theme.fontSizeTiny
									color: Theme.textDim
								}

								Item { Layout.fillWidth: true }

								StyledText {
									text: root.formatTime(heroCard.p?.length ?? 0)
									tabular: true
									font.pixelSize: Theme.fontSizeTiny
									color: Theme.textDim
								}
							}
						}
					}

					// Touch-friendly, keyboard-focusable playback transport row (H/L picks button, Enter/Space fires).
					Item {
						Layout.fillWidth: true
						Layout.preferredHeight: 48

						HoverSelect {
							enabled: root.hasPlayers
							onSelected: root.navRow = root.transportRow
						}

						Row {
							anchors.centerIn: parent
							spacing: 16

							TransportBtn {
								anchors.verticalCenter: parent.verticalCenter
								icon: "skip-back"
								focused: root.navRow === root.transportRow && root.transportCol === 0
								interactive: heroCard.p?.canGoPrevious ?? false
								onTriggered: {
									root.navRow = root.transportRow;
									root.transportCol = 0;
									heroCard.p?.previous();
								}
							}

							TransportBtn {
								anchors.verticalCenter: parent.verticalCenter
								primary: true
								active: heroCard.p?.isPlaying ?? false
								focused: root.navRow === root.transportRow && root.transportCol === 1
								icon: (heroCard.p?.isPlaying ?? false) ? "pause" : "play"
								interactive: heroCard.p?.canTogglePlaying ?? false
								onTriggered: {
									root.navRow = root.transportRow;
									root.transportCol = 1;
									heroCard.p?.togglePlaying();
								}
							}

							TransportBtn {
								anchors.verticalCenter: parent.verticalCenter
								icon: "skip-forward"
								focused: root.navRow === root.transportRow && root.transportCol === 2
								interactive: heroCard.p?.canGoNext ?? false
								onTriggered: {
									root.navRow = root.transportRow;
									root.transportCol = 2;
									heroCard.p?.next();
								}
							}
						}
					}
				}
			}

			Heading {
				visible: root.streams.length > 0
				text: "APPS"
			}

			Repeater {
				id: appRepeater
				model: root.streams

				AppRow {}
			}

			Rectangle {
				visible: root.streams.length > 0
				Layout.fillWidth: true
				Layout.topMargin: 4
				Layout.bottomMargin: 2
				Layout.preferredHeight: 1
				color: Theme.border
			}

			Heading { text: "OUTPUT" }

			SliderRow {
				id: outSlider
				current: root.navRow === root.outRow
				icon: Audio.icon
				label: Audio.muted ? "Muted" : Audio.volume + "%"
				ready: Audio.ready
				muted: Audio.muted
				value: Audio.volume
				iconInteractive: true
				wheelStep: 2
				key: "S"
				onSelectRequested: root.navRow = root.outRow
				onIconClicked: Audio.toggleMute()
				onScrubbed: v => Audio.setVolume(v)
			}

			Repeater {
				id: outRepeater
				model: root.outputs

				DeviceRow {
					sink: true
					row: root.outputsStart + index
				}
			}

			Rectangle {
				Layout.fillWidth: true
				Layout.topMargin: 4
				Layout.bottomMargin: 2
				Layout.preferredHeight: 1
				color: Theme.border
			}

			Heading { text: "INPUT" }

			SliderRow {
				id: micSlider
				current: root.navRow === root.micRow
				icon: Audio.inputMuted ? "mic-off" : "mic"
				label: Audio.inputMuted ? "Muted" : Audio.inputVolume + "%"
				ready: Audio.source?.ready ?? false
				muted: Audio.inputMuted
				value: Audio.inputVolume
				showMeter: true
				level: root.visible && !Audio.inputMuted ? Audio.micLevel : 0
				iconInteractive: true
				wheelStep: 2
				key: "M"
				onSelectRequested: root.navRow = root.micRow
				onIconClicked: Audio.toggleInputMute()
				onScrubbed: v => Audio.setInputVolume(v)
			}

			Repeater {
				id: inRepeater
				model: root.inputs

				DeviceRow {
					row: root.micRow + 1 + index
				}
			}
		}
	}
}

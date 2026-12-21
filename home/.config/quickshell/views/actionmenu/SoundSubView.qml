import "../.."
import "../../widgets"
import "../../widgets/Input.js" as ListNav
import "."
import Quickshell.Widgets
import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Layouts

// Unified Sound & Media view: Now-Playing MPRIS hero card (artwork, touch-friendly scrub bar,
// transport controls), per-app PipeWire playback levels, master output & devices, and microphone.
SubViewPage {
	id: root

	title: "Sound"
	subtitle: Audio.muted ? "Muted" : ""
	enabledState: !Audio.muted
	toggleKey: "S"
	spacing: 6
	fillHeight: true
	onToggleRequested: Audio.toggleMute()

	property int playerIndex: 0
	property real livePosition: 0
	property int navRow: 0

	readonly property var players: visible ? Audio.mprisPlayers : []
	readonly property var selectedPlayer: players.length > 0 ? players[Math.min(playerIndex, players.length - 1)] : null
	readonly property var streams: visible ? Audio.streams.slice().sort((a, b) =>
		(Audio.isStreamPlaying(b) ? 1 : 0) - (Audio.isStreamPlaying(a) ? 1 : 0)
		|| Audio.streamTitle(a).localeCompare(Audio.streamTitle(b))
		|| a.id - b.id) : []
	readonly property var outputs: visible ? Audio.devices(true) : []
	readonly property var inputs: visible ? Audio.devices(false) : []

	readonly property int masterRow: streams.length
	readonly property int outputsStart: masterRow + 1
	readonly property int micRow: outputsStart + outputs.length
	readonly property int rowCount: streams.length + 1 + outputs.length + 1 + inputs.length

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
		livePosition = p && p.positionSupported ? Math.max(0, p.position) : 0;
	}

	function seekTo(sec: real): void {
		var p = selectedPlayer;
		if (!p || !p.canSeek || !p.lengthSupported || p.length <= 0)
			return;
		var clamped = Math.max(0, Math.min(p.length, sec));
		p.position = clamped;
		livePosition = clamped;
	}

	onRowCountChanged: {
		if (navRow >= rowCount)
			navRow = Math.max(0, rowCount - 1);
	}
	onPlayersChanged: {
		if (playerIndex >= players.length)
			playerIndex = 0;
	}
	onSelectedPlayerChanged: syncPosition()

	function pick(i: int): void {
		if (i < masterRow)
			Audio.toggleStreamMute(streams[i]);
		else if (i === masterRow)
			Audio.toggleMute();
		else if (i < micRow)
			Audio.choose(outputs[i - outputsStart].value);
		else if (i === micRow)
			Audio.toggleInputMute();
		else
			Audio.choose(inputs[i - micRow - 1].value);
	}

	onVisibleChanged: {
		if (visible) {
			playerIndex = 0;
			navRow = 0;
			syncPosition();
		}
	}

	Connections {
		target: root.selectedPlayer
		ignoreUnknownSignals: true
		function onPositionChanged() { root.syncPosition(); }
		function onTrackTitleChanged() { root.syncPosition(); }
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
		} else if (side !== 0 && navRow < masterRow) {
			var st = streams[navRow];
			if (st)
				Audio.setStreamVolume(st, Audio.streamVolume(st) + 2 * side);
		} else if (side !== 0 && navRow === masterRow) {
			Audio.setVolume(Audio.volume + 2 * side);
		} else if (side !== 0 && navRow === micRow) {
			Audio.setInputVolume(Audio.inputVolume + 2 * side);
		} else if (key === Qt.Key_Space) {
			if (!event.isAutoRepeat) {
				if (selectedPlayer && selectedPlayer.canTogglePlaying)
					selectedPlayer.togglePlaying();
				else
					pick(navRow);
			}
		} else if (key === Qt.Key_P || key === Qt.Key_BracketLeft) {
			if (!event.isAutoRepeat && selectedPlayer && selectedPlayer.canGoPrevious)
				selectedPlayer.previous();
		} else if (key === Qt.Key_N || key === Qt.Key_BracketRight) {
			if (!event.isAutoRepeat && selectedPlayer && selectedPlayer.canGoNext)
				selectedPlayer.next();
		} else if (key === Qt.Key_Tab && players.length > 1) {
			playerIndex = (playerIndex + 1) % players.length;
		} else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
			event.isAutoRepeat || pick(navRow);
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
		signal triggered()

		implicitWidth: primary ? 46 : 40
		implicitHeight: primary ? 46 : 40
		radius: primary ? 23 : Theme.roundingElement
		opacity: interactive ? 1 : 0.35
		color: primary
			? (active ? (tArea.containsMouse ? Theme.hoverOn(Theme.accentBlue) : Theme.accentBlue)
				: (tArea.containsMouse ? Theme.tintHover(Theme.accentBlue) : Theme.tint(Theme.accentBlue)))
			: (tArea.containsMouse ? Theme.hoverBg : "transparent")
		border.color: primary
			? (active ? "transparent" : Theme.tintBorder(Theme.accentBlue))
			: (tArea.containsMouse ? Theme.tileBorderHover : "transparent")
		border.width: Theme.hairline

		Behavior on color { ColorAnimation { duration: Theme.animFast } }
		Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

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
			color: tBtn.primary ? (tBtn.active ? Theme.bgMain : Theme.accentBlue) : Theme.textMain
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
		readonly property bool ready: modelData?.ready ?? false
		readonly property bool muted: modelData?.audio?.muted ?? false
		readonly property bool live: Audio.isStreamPlaying(modelData)
		readonly property int vol: Math.round(Math.min(1, modelData?.audio?.volume ?? 0) * 100)
		readonly property string title: Audio.streamTitle(modelData)
		readonly property string subtitle: Audio.streamSubtitle(modelData)
		readonly property string appIcon: Audio.streamIcon(modelData)
		readonly property var player: Audio.streamPeers(modelData).length === 1 ? Audio.mprisFor(modelData) : null
		readonly property bool selected: root.navRow === index

		Layout.fillWidth: true
		Layout.preferredHeight: 58
		radius: Theme.roundingElement
		color: Theme.raised
		border.color: live ? Theme.tintBorder(Theme.accentGreen) : Theme.tileBorder
		border.width: Theme.hairline

		Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

		ListHighlight { selected: appRow.selected }
		HoverSelect { onSelected: root.navRow = appRow.index }

		MouseArea {
			anchors.fill: parent
			onClicked: root.navRow = appRow.index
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
						root.navRow = appRow.index;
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
					Layout.fillWidth: true
					Layout.preferredHeight: 20
					enabled: appRow.ready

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
							width: parent.width * Math.max(0, Math.min(100, appRow.vol)) / 100
							radius: parent.radius
							color: appRow.muted ? Theme.textDim : appRow.live ? Theme.accentGreen : Theme.accentBlue

							Behavior on width {
								enabled: !appSlideArea.pressed
								NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
							}
							Behavior on color { ColorAnimation { duration: Theme.animFast } }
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
								root.navRow = appRow.index;
								Audio.setStreamVolume(appRow.modelData, Math.max(0, Math.min(100, mouse.x / appTrack.width * 100)));
							}
							onPositionChanged: mouse => {
								if (pressed)
									Audio.setStreamVolume(appRow.modelData, Math.max(0, Math.min(100, mouse.x / appTrack.width * 100)));
							}
						}
					}
				}
			}

			// Inline play/pause only when a single stream unambiguously maps to one MPRIS player.
			Rectangle {
				id: rowPlayBtn
				visible: appRow.player !== null && (appRow.player?.canTogglePlaying ?? false)
				Layout.preferredWidth: 34
				Layout.preferredHeight: 34
				radius: 17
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
					onClicked: appRow.player.togglePlaying()
				}
			}
		}

		WheelSteps {
			z: 1
			onStepped: delta => {
				if (appRow.ready) {
					root.navRow = appRow.index;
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
		readonly property bool current: modelData.value === (sink ? Audio.sink?.id : Audio.source?.id)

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
			onClicked: root.pick(dev.row)
		}

		RowLayout {
			anchors.fill: parent
			anchors.leftMargin: 12
			anchors.rightMargin: 12
			spacing: 10

			LineIcon {
				visible: dev.sink
				name: /head|ear|buds|airpod|sony|wh-|wf-/i.test(dev.modelData.label) ? "headphones" : "speaker"
				size: 16
				color: dev.current ? Theme.accentBlue : Theme.textDim
			}

			StyledText {
				Layout.fillWidth: true
				text: dev.modelData.label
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
				readonly property bool hasProgress: (p?.lengthSupported ?? false) && (p?.length ?? 0) > 0
				readonly property real progressRatio: hasProgress ? Math.max(0, Math.min(1, root.livePosition / p.length)) : 0

				visible: p !== null
				Layout.fillWidth: true
				Layout.preferredHeight: heroInner.implicitHeight + 24
				Layout.bottomMargin: 2
				radius: Theme.roundingElement
				color: Theme.raised
				border.color: p?.isPlaying ? Theme.tintBorder(Theme.accentBlue) : Theme.tileBorder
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
							spacing: 4

							RowLayout {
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

								Rectangle {
									visible: root.players.length > 1
									implicitWidth: switchLabel.implicitWidth + 14
									implicitHeight: 24
									radius: 12
									color: switchArea.containsMouse ? Theme.track : Theme.raisedBg
									border.color: Theme.tileBorder
									border.width: Theme.hairline

									StyledText {
										id: switchLabel
										anchors.centerIn: parent
										text: (root.playerIndex + 1) + " / " + root.players.length
										tabular: true
										font.pixelSize: Theme.fontSizeTiny
										color: Theme.textMain
									}

									MouseArea {
										id: switchArea
										anchors.fill: parent
										hoverEnabled: true
										cursorShape: Qt.PointingHandCursor
										onClicked: root.playerIndex = (root.playerIndex + 1) % root.players.length
									}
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

					// Touch-friendly scrubbable time slider (28 px hit target, 8-10 px track, visible thumb).
					ColumnLayout {
						visible: heroCard.hasProgress
						Layout.fillWidth: true
						spacing: 2

						Item {
							id: seekBox
							Layout.fillWidth: true
							Layout.preferredHeight: 28

							Rectangle {
								id: seekTrack
								anchors.left: parent.left
								anchors.right: parent.right
								anchors.verticalCenter: parent.verticalCenter
								height: seekArea.pressed ? 10 : 8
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
								scale: seekArea.pressed ? 1.2 : seekArea.containsMouse ? 1.1 : 1.0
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
								onPressed: mouse => root.seekTo(mouse.x / seekBox.width * (heroCard.p?.length ?? 0))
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

					// Generous touch-friendly playback transport row.
					Row {
						Layout.alignment: Qt.AlignHCenter
						spacing: 16

						TransportBtn {
							anchors.verticalCenter: parent.verticalCenter
							icon: "skip-back"
							interactive: heroCard.p?.canGoPrevious ?? false
							onTriggered: heroCard.p.previous()
						}

						TransportBtn {
							anchors.verticalCenter: parent.verticalCenter
							primary: true
							active: heroCard.p?.isPlaying ?? false
							icon: (heroCard.p?.isPlaying ?? false) ? "pause" : "play"
							interactive: heroCard.p?.canTogglePlaying ?? false
							onTriggered: heroCard.p.togglePlaying()
						}

						TransportBtn {
							anchors.verticalCenter: parent.verticalCenter
							icon: "skip-forward"
							interactive: heroCard.p?.canGoNext ?? false
							onTriggered: heroCard.p.next()
						}
					}
				}
			}

			Heading {
				visible: root.streams.length > 0
				text: "APPS"
			}

			Repeater {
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
				current: root.navRow === root.masterRow
				icon: Audio.icon
				label: Audio.muted ? "Muted" : Audio.volume + "%"
				ready: Audio.ready
				muted: Audio.muted
				value: Audio.volume
				iconInteractive: true
				wheelStep: 2
				onSelectRequested: root.navRow = root.masterRow
				onIconClicked: Audio.toggleMute()
				onScrubbed: v => Audio.setVolume(v)
			}

			Repeater {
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

			Heading { text: "MICROPHONE" }

			SliderRow {
				current: root.navRow === root.micRow
				icon: Audio.inputMuted ? "mic-off" : "mic"
				label: Audio.inputMuted ? "Muted" : Audio.inputVolume + "%"
				ready: Audio.source?.ready ?? false
				muted: Audio.inputMuted
				value: Audio.inputVolume
				iconInteractive: true
				wheelStep: 2
				key: "M"
				onSelectRequested: root.navRow = root.micRow
				onIconClicked: Audio.toggleInputMute()
				onScrubbed: v => Audio.setInputVolume(v)
			}

			Repeater {
				model: root.inputs

				DeviceRow {
					row: root.micRow + 1 + index
				}
			}
		}
	}
}

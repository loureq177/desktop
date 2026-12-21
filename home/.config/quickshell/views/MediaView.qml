import ".."
import "../widgets"
import "../widgets/Input.js" as ListNav
import Quickshell.Widgets
import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Layouts

// Dedicated Media & Audio Sources drawer: MPRIS transport/artwork/scrubbing,
// per-app PipeWire playback controls (mute, volume, play/pause, focus window),
// and quick output device switching.
Drawer {
	id: root

	name: "media"
	cardWidth: 460
	contentHeight: mediaCol.implicitHeight

	property int playerIndex: 0
	property int navRow: 0
	property real livePosition: 0

	readonly property var players: Audio.mprisPlayers
	readonly property var selectedPlayer: players.length > 0 ? players[Math.min(playerIndex, players.length - 1)] : null
	readonly property var sortedStreams: Audio.streams.slice().sort((a, b) =>
		(Audio.isStreamPlaying(b) ? 1 : 0) - (Audio.isStreamPlaying(a) ? 1 : 0)
		|| Audio.streamTitle(a).localeCompare(Audio.streamTitle(b)))
	readonly property var outputs: shown ? Audio.devices(true) : []
	readonly property int outputsStart: sortedStreams.length
	readonly property int rowCount: sortedStreams.length + outputs.length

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

	function activateRow(i: int): void {
		if (i < outputsStart) {
			var st = sortedStreams[i];
			if (st)
				Audio.toggleStreamMute(st);
		} else {
			var dev = outputs[i - outputsStart];
			if (dev)
				Audio.choose(dev.value);
		}
	}

	onOpened: {
		playerIndex = 0;
		navRow = 0;
		syncPosition();
		root.forceActiveFocus();
	}

	onSelectedPlayerChanged: syncPosition()
	onPlayersChanged: {
		if (playerIndex >= players.length)
			playerIndex = 0;
	}
	onRowCountChanged: {
		if (navRow >= rowCount)
			navRow = Math.max(0, rowCount - 1);
	}

	Connections {
		target: root.selectedPlayer
		ignoreUnknownSignals: true
		function onPositionChanged() { root.syncPosition(); }
		function onTrackTitleChanged() { root.syncPosition(); }
	}

	Timer {
		interval: 1000
		running: root.shown && (root.selectedPlayer?.isPlaying ?? false) && (root.selectedPlayer?.positionSupported ?? false)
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
		} else if (side !== 0 && navRow < outputsStart && sortedStreams[navRow]) {
			var st = sortedStreams[navRow];
			Audio.setStreamVolume(st, Audio.streamVolume(st) + 2 * side);
		} else if (key === Qt.Key_Space) {
			if (!event.isAutoRepeat) {
				if (selectedPlayer && selectedPlayer.canTogglePlaying)
					selectedPlayer.togglePlaying();
				else if (navRow < outputsStart && sortedStreams[navRow])
					Audio.toggleStreamMute(sortedStreams[navRow]);
			}
		} else if (key === Qt.Key_P || key === Qt.Key_BracketLeft) {
			if (!event.isAutoRepeat && selectedPlayer && selectedPlayer.canGoPrevious)
				selectedPlayer.previous();
		} else if (key === Qt.Key_N || key === Qt.Key_BracketRight) {
			if (!event.isAutoRepeat && selectedPlayer && selectedPlayer.canGoNext)
				selectedPlayer.next();
		} else if (key === Qt.Key_Tab && players.length > 1) {
			playerIndex = (playerIndex + 1) % players.length;
		} else if (key === Qt.Key_M) {
			event.isAutoRepeat || Audio.toggleMute();
		} else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
			event.isAutoRepeat || activateRow(navRow);
		} else {
			return;
		}
		event.accepted = true;
	}

	component SectionHead: StyledText {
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

		implicitWidth: primary ? 42 : 34
		implicitHeight: primary ? 42 : 34
		radius: primary ? 21 : Theme.roundingElement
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
			size: tBtn.primary ? 19 : 17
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

	Flickable {
		id: flick
		anchors.fill: parent
		contentWidth: width
		contentHeight: mediaCol.implicitHeight
		clip: true
		boundsBehavior: Flickable.StopAtBounds

		WheelScroll {
			flickable: flick
		}

		ScrollBar.vertical: ThinScrollBar {}

		ColumnLayout {
			id: mediaCol
			width: flick.width
			spacing: 10

			// --- Hero Now-Playing MPRIS Card -------------------------------------
			Rectangle {
				id: heroCard
				readonly property var p: root.selectedPlayer
				readonly property bool hasArt: (p?.trackArtUrl ?? "") !== ""
				readonly property bool hasProgress: (p?.lengthSupported ?? false) && (p?.length ?? 0) > 0

				visible: p !== null
				Layout.fillWidth: true
				Layout.preferredHeight: heroInner.implicitHeight + 24
				radius: Theme.roundingElement
				color: Theme.raised
				border.color: p?.isPlaying ? Theme.tintBorder(Theme.accentBlue) : Theme.tileBorder
				border.width: Theme.hairline
				clip: true

				Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

				// Subtle blurred album-art atmospheric wash inside the hero card.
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
					opacity: 0.16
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
					spacing: 12

					RowLayout {
						Layout.fillWidth: true
						spacing: 12

						// Rounded album art or subtle music glyph fallback.
						Rectangle {
							id: artBox
							Layout.preferredWidth: 64
							Layout.preferredHeight: 64
							radius: Theme.roundingSubtle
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
								size: 24
								color: heroCard.p?.isPlaying ? Theme.accentBlue : Theme.textDim
							}
						}

						ColumnLayout {
							Layout.fillWidth: true
							spacing: 3

							RowLayout {
								Layout.fillWidth: true
								spacing: 6

								Rectangle {
									Layout.preferredWidth: 6
									Layout.preferredHeight: 6
									radius: 3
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

								// Player switcher chip when 2+ MPRIS players are active.
								Rectangle {
									visible: root.players.length > 1
									implicitWidth: switchLabel.implicitWidth + 12
									implicitHeight: 20
									radius: 10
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

					// Scrubbable track progress bar.
					ColumnLayout {
						visible: heroCard.hasProgress
						Layout.fillWidth: true
						spacing: 4

						Item {
							Layout.fillWidth: true
							Layout.preferredHeight: 14

							Rectangle {
								id: seekTrack
								anchors.left: parent.left
								anchors.right: parent.right
								anchors.verticalCenter: parent.verticalCenter
								height: seekArea.containsMouse || seekArea.pressed ? 7 : 4
								radius: height / 2
								color: Theme.track
								clip: true

								Behavior on height { NumberAnimation { duration: Theme.animFast } }

								Rectangle {
									anchors.left: parent.left
									anchors.top: parent.top
									anchors.bottom: parent.bottom
									width: parent.width * Math.max(0, Math.min(1, heroCard.hasProgress ? root.livePosition / heroCard.p.length : 0))
									radius: parent.radius
									color: Theme.accentBlue

									Behavior on width {
										enabled: !seekArea.pressed
										NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
									}
								}

								MouseArea {
									id: seekArea
									anchors.fill: parent
									anchors.topMargin: -5
									anchors.bottomMargin: -5
									enabled: heroCard.p?.canSeek ?? false
									hoverEnabled: true
									cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
									preventStealing: true
									onPressed: mouse => root.seekTo(mouse.x / seekTrack.width * (heroCard.p?.length ?? 0))
									onPositionChanged: mouse => {
										if (pressed)
											root.seekTo(mouse.x / seekTrack.width * (heroCard.p?.length ?? 0));
									}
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

					// Centered playback transport buttons.
					Row {
						Layout.alignment: Qt.AlignHCenter
						spacing: 14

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

			// --- Active Audio Sources (all PipeWire playback apps) ---------------
			RowLayout {
				Layout.fillWidth: true
				Layout.topMargin: heroCard.visible ? 2 : 0

				SectionHead { text: "AUDIO SOURCES" }

				Item { Layout.fillWidth: true }

				// Quick master volume / mute chip.
				Rectangle {
					id: masterChip
					implicitWidth: masterRow.implicitWidth + 16
					implicitHeight: 24
					radius: Theme.roundingSubtle
					color: Audio.muted ? Theme.tint(Theme.warning)
						: masterArea.containsMouse ? Theme.track : Theme.raised
					border.color: Audio.muted ? Theme.tintBorder(Theme.warning) : Theme.tileBorder
					border.width: Theme.hairline

					Behavior on color { ColorAnimation { duration: Theme.animFast } }

					Row {
						id: masterRow
						anchors.centerIn: parent
						spacing: 6

						LineIcon {
							anchors.verticalCenter: parent.verticalCenter
							name: Audio.icon
							size: 14
							color: Audio.muted ? Theme.warning : Theme.textMain
						}

						StyledText {
							anchors.verticalCenter: parent.verticalCenter
							text: Audio.muted ? "Muted" : Audio.volume + "%"
							tabular: true
							font.pixelSize: Theme.fontSizeTiny
							font.bold: true
							color: Audio.muted ? Theme.warning : Theme.textMain
						}
					}

					MouseArea {
						id: masterArea
						anchors.fill: parent
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: Audio.toggleMute()
					}
				}
			}

			EmptyState {
				visible: root.sortedStreams.length === 0 && !heroCard.visible
				Layout.fillWidth: true
				icon: "music"
				text: "No audio playing"
			}

			Repeater {
				model: root.sortedStreams

				delegate: Rectangle {
					id: srcRow

					required property var modelData
					required property int index

					readonly property bool ready: modelData?.ready ?? false
					readonly property bool muted: modelData?.audio?.muted ?? false
					readonly property bool live: Audio.isStreamPlaying(modelData)
					readonly property int vol: Math.round(Math.min(1, modelData?.audio?.volume ?? 0) * 100)
					readonly property string title: Audio.streamTitle(modelData)
					readonly property string subtitle: Audio.streamSubtitle(modelData)
					readonly property string appIcon: Audio.streamIcon(modelData)
					readonly property var player: Audio.mprisFor(modelData)
					readonly property bool selected: root.navRow === index

					Layout.fillWidth: true
					Layout.preferredHeight: 60
					radius: Theme.roundingElement
					color: Theme.raised
					border.color: live ? Theme.tintBorder(Theme.accentGreen) : Theme.tileBorder
					border.width: Theme.hairline

					Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

					ListHighlight { selected: srcRow.selected }
					HoverSelect { onSelected: root.navRow = srcRow.index }

					MouseArea {
						anchors.fill: parent
						onClicked: root.navRow = srcRow.index
					}

					RowLayout {
						anchors.fill: parent
						anchors.leftMargin: 8
						anchors.rightMargin: 10
						spacing: 10
						z: 1

						// Mute toggle badge with real app icon and live playing dot.
						Rectangle {
							Layout.preferredWidth: 38
							Layout.preferredHeight: 38
							radius: Theme.roundingSubtle
							color: muteArea.containsMouse ? Theme.hoverBg : "transparent"
							border.color: muteArea.containsMouse ? Theme.tileBorderHover : Theme.tileBorder
							border.width: Theme.hairline
							opacity: srcRow.ready ? 1.0 : 0.4

							Behavior on color { ColorAnimation { duration: Theme.animFast } }

							IconImage {
								anchors.centerIn: parent
								visible: srcRow.appIcon !== "" && !srcRow.muted
								implicitSize: 22
								source: srcRow.appIcon
								asynchronous: true
							}

							LineIcon {
								anchors.centerIn: parent
								visible: srcRow.appIcon === "" || srcRow.muted
								name: srcRow.muted ? "volume-x" : srcRow.vol <= 1 ? "volume" : srcRow.vol <= 50 ? "volume-1" : "volume-2"
								size: 19
								color: srcRow.muted ? Theme.textDim : srcRow.live ? Theme.accentGreen : Theme.accentBlue
							}

							Rectangle {
								visible: srcRow.live && !srcRow.muted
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
								enabled: srcRow.ready
								hoverEnabled: true
								cursorShape: Qt.PointingHandCursor
								onClicked: {
									root.navRow = srcRow.index;
									Audio.toggleStreamMute(srcRow.modelData);
								}
							}
						}

						ColumnLayout {
							Layout.fillWidth: true
							spacing: 6
							opacity: srcRow.ready ? 1.0 : 0.4

							RowLayout {
								Layout.fillWidth: true
								spacing: 6

								// Clicking the app name jumps to its window / special workspace.
								StyledText {
									text: srcRow.title
									font.pixelSize: Theme.fontSizeSmall
									font.bold: true
									color: focusArea.containsMouse ? Theme.accentBlue : (srcRow.muted ? Theme.textDim : Theme.textMain)
									elide: Text.ElideRight
									Layout.maximumWidth: srcRow.subtitle !== "" ? 140 : 220

									MouseArea {
										id: focusArea
										anchors.fill: parent
										hoverEnabled: true
										cursorShape: Qt.PointingHandCursor
										onClicked: {
											Panels.close("media");
											Audio.focusStream(srcRow.modelData);
										}
									}
								}

								StyledText {
									visible: srcRow.subtitle !== ""
									Layout.fillWidth: true
									text: "· " + srcRow.subtitle
									font.pixelSize: Theme.fontSizeTiny
									color: Theme.textDim
									elide: Text.ElideRight
								}

								Item {
									visible: srcRow.subtitle === ""
									Layout.fillWidth: true
								}

								StyledText {
									text: !srcRow.ready ? "…" : srcRow.muted ? "Muted" : srcRow.vol + "%"
									tabular: true
									font.pixelSize: Theme.fontSizeSmall
									font.bold: true
									color: srcRow.muted ? Theme.textDim : Theme.textMain
								}
							}

							Item {
								Layout.fillWidth: true
								Layout.preferredHeight: 14
								enabled: srcRow.ready

								Rectangle {
									id: volTrack
									anchors.left: parent.left
									anchors.right: parent.right
									anchors.verticalCenter: parent.verticalCenter
									height: volArea.pressed ? 10 : 8
									radius: height / 2
									color: Theme.track
									border.color: volArea.containsMouse || volArea.pressed ? Theme.tileBorderHover : Theme.tileBorder
									border.width: Theme.hairline
									clip: true

									Behavior on height { NumberAnimation { duration: Theme.animFast } }

									Rectangle {
										anchors.left: parent.left
										anchors.top: parent.top
										anchors.bottom: parent.bottom
										width: parent.width * Math.max(0, Math.min(100, srcRow.vol)) / 100
										radius: parent.radius
										color: srcRow.muted ? Theme.textDim : srcRow.live ? Theme.accentGreen : Theme.accentBlue

										Behavior on width {
											enabled: !volArea.pressed
											NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
										}
										Behavior on color { ColorAnimation { duration: Theme.animFast } }
									}

									MouseArea {
										id: volArea
										anchors.fill: parent
										anchors.topMargin: -4
										anchors.bottomMargin: -4
										hoverEnabled: true
										cursorShape: Qt.PointingHandCursor
										preventStealing: true
										onPressed: mouse => {
											root.navRow = srcRow.index;
											Audio.setStreamVolume(srcRow.modelData, Math.max(0, Math.min(100, mouse.x / volTrack.width * 100)));
										}
										onPositionChanged: mouse => {
											if (pressed)
												Audio.setStreamVolume(srcRow.modelData, Math.max(0, Math.min(100, mouse.x / volTrack.width * 100)));
										}
									}
								}
							}
						}

						// Per-source inline play/pause when the stream exposes MPRIS.
						Rectangle {
							id: rowPlayBtn
							visible: srcRow.player !== null && (srcRow.player?.canTogglePlaying ?? false)
							Layout.preferredWidth: 30
							Layout.preferredHeight: 30
							radius: 15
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
								name: (srcRow.player?.isPlaying ?? false) ? "pause" : "play"
								size: 14
								color: (srcRow.player?.isPlaying ?? false) ? Theme.accentGreen : Theme.textMain
							}

							MouseArea {
								id: rowPlayArea
								anchors.fill: parent
								hoverEnabled: true
								cursorShape: Qt.PointingHandCursor
								onPressed: rowPlayPress.restart()
								onClicked: srcRow.player.togglePlaying()
							}
						}
					}

					WheelSteps {
						z: 1
						onStepped: delta => {
							if (srcRow.ready) {
								root.navRow = srcRow.index;
								Audio.setStreamVolume(srcRow.modelData, Math.max(0, Math.min(100, srcRow.vol - 2 * delta)));
							}
						}
					}
				}
			}

			// --- Output Device Switcher ------------------------------------------
			Rectangle {
				visible: root.outputs.length > 0
				Layout.fillWidth: true
				Layout.topMargin: 2
				Layout.preferredHeight: 1
				color: Theme.border
			}

			SectionHead {
				visible: root.outputs.length > 0
				text: "OUTPUT"
			}

			Repeater {
				model: root.outputs

				delegate: Rectangle {
					id: outRow

					required property var modelData
					required property int index
					readonly property int rowIdx: root.outputsStart + index
					readonly property bool current: modelData.value === Audio.sink?.id

					Layout.fillWidth: true
					Layout.preferredHeight: Theme.rowHeightDrawer
					radius: Theme.roundingElement
					color: current ? Theme.tint(Theme.accentBlue) : Theme.raised
					border.color: current ? Theme.tintBorder(Theme.accentBlue) : Theme.tileBorder
					border.width: Theme.hairline

					Behavior on color { ColorAnimation { duration: Theme.animFast } }
					Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

					ListHighlight { selected: root.navRow === outRow.rowIdx }
					HoverSelect { onSelected: root.navRow = outRow.rowIdx }

					MouseArea {
						anchors.fill: parent
						cursorShape: Qt.PointingHandCursor
						onClicked: Audio.choose(outRow.modelData.value)
					}

					RowLayout {
						anchors.fill: parent
						anchors.leftMargin: 12
						anchors.rightMargin: 12
						spacing: 10

						LineIcon {
							name: /head|ear|buds|airpod|sony|wh-|wf-/i.test(outRow.modelData.label) ? "headphones" : "speaker"
							size: 16
							color: outRow.current ? Theme.accentBlue : Theme.textDim
						}

						StyledText {
							Layout.fillWidth: true
							text: outRow.modelData.label
							font.bold: outRow.current
							elide: Text.ElideRight
						}

						LineIcon {
							visible: outRow.current
							name: "check"
							color: Theme.accentBlue
						}
					}
				}
			}
		}
	}
}

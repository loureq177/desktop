import ".."
import "../widgets"
import "../widgets/Input.js" as Pointer
import Quickshell.Wayland
import QtQuick
import QtQuick.Effects

// Five floating session tiles (Lock, Suspend, Log out, Reboot, Power off) with
// single-letter hotkeys (L/S/O/R/P) and inline second-press confirmation for destructive actions.
StandbyWindow {
	id: root

	readonly property bool shown: Panels.active === "power"
	property real progress: 0
	property int currentIndex: 0
	readonly property bool animating: openAnim.running

	readonly property var keyMap: ({
		lock: "L",
		suspend: "S",
		logout: "O",
		reboot: "R",
		poweroff: "P"
	})

	readonly property var actions: Commands.all
		.filter(c => c.group === "session" && c.id !== "power")
		.map(c => ({
			id: c.id,
			name: c.name,
			icon: c.icon,
			confirm: c.confirm ?? "",
			key: root.keyMap[c.id] ?? "",
			danger: c.id === "poweroff",
			run: c.run
		}))

	open: !Panels.locked && (shown || progress > 0)
	backdropOpacity: progress
	backdropEnabled: shown
	onBackdropPressed: Panels.close("power")
	WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
	WlrLayershell.namespace: "quickshell"

	onAnimatingChanged: System.boostGpu("power", animating)
	Component.onDestruction: System.boostGpu("power", false)

	onShownChanged: {
		if (shown) {
			screen = Panels.screen;
			currentIndex = 0;
			confirm.reset();
			Pointer.hold(Theme.animNormal);
			stage.forceActiveFocus();
		} else {
			confirm.reset();
		}
		openAnim.stop();
		openAnim.to = shown ? 1 : 0;
		openAnim.duration = shown ? Theme.animNormal : Theme.animFast;
		openAnim.easing.type = shown ? Easing.BezierSpline : Easing.InCubic;
		openAnim.start();
	}

	function step(delta: int): void {
		var n = actions.length;
		if (n === 0)
			return;
		confirm.reset();
		currentIndex = ((currentIndex + delta) % n + n) % n;
	}

	function trigger(index: int, byPointer: bool): void {
		var item = actions[index];
		if (!item)
			return;
		currentIndex = index;
		if (item.confirm !== "" && !confirm.ask(item.id, byPointer))
			return;
		Panels.close("power");
		item.run();
	}

	Connections {
		target: Panels
		function onLockedChanged() {
			if (Panels.locked) {
				openAnim.stop();
				root.progress = 0;
			}
		}
	}

	Confirm {
		id: confirm
	}

	NumberAnimation {
		id: openAnim
		target: root
		property: "progress"
		easing.bezierCurve: Theme.easeOutQuint
	}

	FocusScope {
		id: stage
		width: root.fullWidth
		height: root.fullHeight
		visible: root.open
		focus: true
		opacity: root.progress

		Keys.onPressed: event => {
			var key = event.key;
			if (key === Qt.Key_Escape || key === Qt.Key_Q) {
				if (!event.isAutoRepeat) {
					if (confirm.armed !== "")
						confirm.reset();
					else
						Panels.close("power");
				}
			} else if (key === Qt.Key_Right || (key === Qt.Key_L && (event.modifiers & Qt.ControlModifier))) {
				root.step(1);
			} else if (key === Qt.Key_Tab || key === Qt.Key_Backtab) {
				root.step(key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier) ? -1 : 1);
			} else if (key === Qt.Key_Left || key === Qt.Key_H) {
				root.step(-1);
			} else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
				if (!event.isAutoRepeat)
					root.trigger(root.currentIndex, false);
			} else if (!event.isAutoRepeat && event.modifiers === Qt.NoModifier) {
				var idx = root.actions.findIndex(a => a.key !== "" && key === a.key.charCodeAt(0));
				if (idx < 0)
					return;
				root.trigger(idx, false);
			} else {
				return;
			}
			event.accepted = true;
		}

		// Floating row of 5 sculptural Squircle tiles — no enclosing box.
		Row {
			id: tileRow
			anchors.centerIn: parent
			anchors.verticalCenterOffset: Math.round((1 - root.progress) * 24)
			spacing: 16
			scale: 0.92 + 0.08 * root.progress

			Repeater {
				model: root.actions

				delegate: Item {
					id: slot
					required property var modelData
					required property int index

					readonly property bool selected: index === root.currentIndex
					readonly property bool armed: confirm.armed === modelData.id
					readonly property color tone: armed ? (modelData.danger ? Theme.critical : Theme.warning)
						: modelData.danger && selected ? Theme.critical
						: Theme.accentBlue

					width: 132
					height: 124

					Item {
						id: tile
						x: 0
						y: slot.selected ? -8 : hoverSel.hovered ? -3 : 0
						width: parent.width
						height: parent.height
						scale: slot.selected ? 1.05 : hoverSel.hovered ? 1.02 : 1.0

						Behavior on y {
							NumberAnimation { duration: Theme.animNormal; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
						}
						Behavior on scale {
							NumberAnimation { duration: Theme.animNormal; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
						}

						RectangularShadow {
							anchors.fill: parent
							radius: Theme.roundingShown
							offset.y: slot.selected ? 14 : 6
							blur: slot.selected ? 28 : 16
							color: Theme.alpha(Theme.shadow, slot.selected ? 0.52 : 0.34)
						}

						Squircle {
							anchors.fill: parent
							color: slot.armed ? Theme.tint(slot.tone) : Theme.surface
							borderColor: slot.armed ? slot.tone
								: slot.selected ? Theme.alpha(slot.tone, 0.72)
								: Theme.border
							borderWidth: slot.armed || slot.selected ? 2 : Theme.borderSize
						}

						// Centered icon badge + label.
						Column {
							anchors.centerIn: parent
							spacing: 12

							Rectangle {
								anchors.horizontalCenter: parent.horizontalCenter
								width: 48
								height: 48
								radius: Theme.roundingElement
								color: slot.armed ? slot.tone
									: slot.selected ? Theme.tint(slot.tone)
									: Theme.raisedBg
								border.color: slot.armed ? "transparent"
									: slot.selected ? Theme.tintBorder(slot.tone)
									: Theme.tileBorderHover
								border.width: Theme.hairline

								Behavior on color { ColorAnimation { duration: Theme.animFast } }

								LineIcon {
									anchors.centerIn: parent
									name: slot.modelData.icon
									size: 24
									color: slot.armed ? Theme.bgMain
										: slot.selected ? slot.tone
										: Theme.textMain
								}
							}

							StyledText {
								anchors.horizontalCenter: parent.horizontalCenter
								text: slot.modelData.name
								font.bold: slot.selected || slot.armed
								color: slot.armed ? slot.tone
									: slot.selected ? Theme.textStrong
									: Theme.textMain
							}
						}

						HotkeyHint {
							anchors {
								right: parent.right
								bottom: parent.bottom
								rightMargin: 10
								bottomMargin: 8
							}
							key: slot.modelData.key
							lit: slot.selected || slot.armed
						}

						Press {
							id: tilePress
							target: tile
							depth: 0.96
						}

						HoverSelect {
							id: hoverSel
							enabled: root.shown
							onSelected: {
								if (root.currentIndex !== slot.index) {
									confirm.reset();
									root.currentIndex = slot.index;
								}
							}
						}

						MouseArea {
							anchors.fill: parent
							cursorShape: Qt.PointingHandCursor
							onPressed: tilePress.restart()
							onClicked: root.trigger(slot.index, true)
						}
					}
				}
			}
		}

		// Quiet Halo confirmation prompt below the row only when an action is armed.
		StyledText {
			readonly property var armedItem: root.actions.find(a => a.id === confirm.armed) ?? null
			anchors.horizontalCenter: parent.horizontalCenter
			y: tileRow.y + tileRow.height + 24
			opacity: armedItem ? 1 : 0
			visible: opacity > 0.01
			text: !armedItem ? ""
				: confirm.byPointer ? "Click again to " + armedItem.confirm
				: "Press Enter or " + armedItem.key + " again to " + armedItem.confirm
			font.bold: true
			color: armedItem?.danger ? Theme.critical : Theme.warning
			layer.enabled: true
			layer.effect: Halo {}

			Behavior on opacity {
				NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
			}
		}
	}
}

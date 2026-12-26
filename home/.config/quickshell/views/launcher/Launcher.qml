import "../.."
import "../../widgets"
import "../../widgets/Input.js" as Pointer
import Quickshell.Wayland
import QtQuick
import QtQuick.Effects
import QtQuick.Layouts

// One search field over the lists (LauncherPane): apps (with settings and files),
// clipboard, emoji, keys and settings; Backspace in the empty field goes back to the apps.
StandbyWindow {
	id: root

	property string scope: "apps"
	readonly property var panes: ({ apps: apps, emoji: emoji, clipboard: clipboard, keys: keys, settings: settings })
	readonly property var pane: panes[scope]
	readonly property var lists: ["apps", "clipboard", "emoji", "keys", "settings"]

	readonly property bool shown: Panels.active === "launcher"
	property real progress: 0
	readonly property bool animating: modalAnim.running

	open: !Panels.locked && (shown || progress > 0)
	backdropOpacity: progress
	backdropEnabled: shown
	onBackdropPressed: Panels.close("launcher")
	WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
	WlrLayershell.namespace: "quickshell"

	onAnimatingChanged: System.boostGpu("modal", animating)
	Component.onDestruction: {
		System.boostGpu("modal", false);
		System.boostGpu("modal-h", false);
	}

	onShownChanged: {
		if (shown) {
			screen = Panels.screen;
			Pointer.hold(Theme.animNormal);
		} else {
			root.pane.closed();
		}
		modalAnim.stop();
		modalAnim.to = shown ? 1 : 0;
		modalAnim.duration = shown ? Theme.animNormal : Theme.animFast;
		modalAnim.easing.type = shown ? Easing.BezierSpline : Easing.InCubic;
		modalAnim.start();
	}
	onProgressChanged: {
		if (progress === 0)
			// The empty list is made off screen: making it while opening dropped frames.
			search.clear();
	}

	NumberAnimation {
		id: modalAnim
		target: root
		property: "progress"
		easing.bezierCurve: Theme.easeOutQuint
	}

	Connections {
		target: Panels
		function onLockedChanged() {
			if (Panels.locked) {
				modalAnim.stop();
				root.progress = 0;
			}
		}
		function onOpened(name, mode, params) {
			if (name !== "launcher")
				return;
			var next = root.panes[mode] ? mode : "apps";
			if (next !== root.scope) {
				root.pane.closed();
				if (!root.animating)
					contentFade.restart();
			}
			root.scope = next;
			search.clear();
			search.focusInput();
			root.pane.opened(params);
		}
	}

	Connections {
		target: root.pane
		function onQueryRequested(text) {
			search.text = text;
			search.focusInput();
		}
		function onSelectAllRequested() {
			search.focusInput();
			search.selectAll();
		}
	}

	NumberAnimation {
		id: contentFade
		target: content
		property: "opacity"
		from: 0
		to: 1
		duration: Theme.animFast
		easing.type: Easing.OutCubic
	}

	FocusScope {
		id: stage
		width: root.fullWidth
		height: root.fullHeight
		visible: root.open
		focus: true
		opacity: root.progress

		Keys.onEscapePressed: Panels.close("launcher")

		RectangularShadow {
			x: cardRect.x
			y: cardRect.y
			width: cardRect.width
			height: cardRect.height - Math.max(0, cardRect.y + cardRect.height + offset.y + blur - parent.height)
			transformOrigin: cardRect.transformOrigin
			scale: cardRect.scale
			opacity: cardRect.opacity
			visible: cardRect.visible
			radius: Theme.roundingShown
			offset.y: 8
			blur: 32
			color: Theme.alpha(Theme.shadow, 0.45)
		}

		Rectangle {
			id: cardRect
			readonly property int topMin: Prefs.values.barPosition === "bottom" ? Theme.panelMargin : Theme.panelTop
			readonly property int bottomReserve: Prefs.values.barPosition === "bottom" ? Theme.panelTop : Theme.panelMargin
			readonly property int chromeHeight: search.implicitHeight + column.spacing * 2 + Theme.paddingCard * 2 + 12
				+ (errorBanner.visible ? errorBanner.implicitHeight + column.spacing : 0)
			readonly property int maxListHeight: Math.min(Theme.listHeight, Math.max(Theme.rowHeight * 3, parent.height - topMin - bottomReserve - chromeHeight))
			readonly property int idealY: Math.round((parent.height - maxListHeight - chromeHeight) / 2)

			anchors.horizontalCenter: parent.horizontalCenter
			// The top stays put as the list grows, clamped clear of the bar and screen edges.
			y: Math.max(topMin, Math.min(idealY, parent.height - bottomReserve - height))
			transformOrigin: Item.Top
			scale: 0.82 + 0.18 * root.progress
			width: Math.min(Theme.windowWidth, parent.width - Theme.panelMargin * 2)
			height: column.implicitHeight + Theme.paddingCard * 2
			color: "transparent"
			clip: true

			Squircle {
				anchors.fill: parent
				z: -1
				color: Theme.surface
				borderColor: Theme.border
				borderWidth: Theme.borderSize
			}

			Behavior on height {
				enabled: root.shown && !root.animating
				NumberAnimation {
					duration: Theme.animFast
					easing.type: Easing.OutCubic
					onRunningChanged: System.boostGpu("modal-h", running)
				}
			}

			// Clicks on the card stay on it, not on the dim behind.
			MouseArea {
				anchors.fill: parent
			}

			ColumnLayout {
				id: column
				anchors.fill: parent
				anchors.margins: Theme.paddingCard
				spacing: 12

				// Search field: leading icon, keyboard-driven TextInput, trailing scope buttons.
				Rectangle {
					id: search
					property alias text: input.text
					readonly property bool editable: root.pane.editable
					readonly property bool leftRightNavigate: root.pane.grid
					readonly property string placeholder: root.pane.placeholder
					readonly property string hint: root.pane.hint

					function focusInput(): void {
						input.focus = true;
						input.forceActiveFocus();
					}
					function clear(): void { input.text = ""; }
					function selectAll(): void { input.selectAll(); }

					Layout.fillWidth: true
					color: "transparent"
					implicitHeight: Theme.fontSizeLarge + 30

					MouseArea {
						anchors.fill: parent
						cursorShape: search.editable ? Qt.IBeamCursor : Qt.ArrowCursor
						onClicked: search.focusInput()
					}

					RowLayout {
						anchors.fill: parent
						anchors.leftMargin: 12
						anchors.rightMargin: 4
						spacing: 12

						IconButton {
							Layout.alignment: Qt.AlignVCenter
							implicitWidth: 28
							implicitHeight: 28
							icon: root.pane.canGoBack ? "arrow-left" : root.pane.icon
							iconSize: 20
							outlined: false
							enabled: root.pane.canGoBack
							onClicked: {
								root.pane.back();
								search.focusInput();
							}
						}

						TextInput {
							id: input
							renderType: TextInput.NativeRendering
							Layout.fillWidth: true
							Layout.alignment: Qt.AlignVCenter
							font.family: Theme.fontFamily
							font.pixelSize: Theme.fontSizeLarge
							color: Theme.textMain
							selectionColor: Theme.accentBlue
							readOnly: !search.editable
							cursorVisible: search.editable && activeFocus
							focus: true
							clip: true

							Keys.onPressed: event => {
								if (root.pane.captureKey(event)) {
									event.accepted = true;
									return;
								}
								var ctrl = event.modifiers & Qt.ControlModifier;
								var vim = ctrl ? [Qt.Key_H, Qt.Key_J, Qt.Key_K, Qt.Key_L].indexOf(event.key) : -1;
								var key = vim < 0 ? event.key : [Qt.Key_Left, Qt.Key_Down, Qt.Key_Up, Qt.Key_Right][vim];
								var held = event.isAutoRepeat;
								if (ctrl && event.modifiers & Qt.ShiftModifier && (vim === 0 || vim === 3)) {
									var order = root.lists;
									Panels.open("launcher", order[(order.indexOf(root.scope) + (vim === 0 ? -1 : 1) + order.length) % order.length]);
									event.accepted = true;
									return;
								}
								if (key === Qt.Key_Down)
									root.pane.step(1, held);
								else if (key === Qt.Key_Up)
									root.pane.step(-1, held);
								else if (search.leftRightNavigate && key === Qt.Key_Left)
									root.pane.stepColumn(-1, held);
								else if (search.leftRightNavigate && key === Qt.Key_Right)
									root.pane.stepColumn(1, held);
								else if (vim >= 0)
									input.cursorPosition = Math.max(0, Math.min(input.text.length, input.cursorPosition + (key === Qt.Key_Right ? 1 : -1)));
								else if (key === Qt.Key_Tab || key === Qt.Key_Backtab)
									root.pane.tab(event.modifiers & Qt.ShiftModifier || key === Qt.Key_Backtab ? -1 : 1, held);
								else if (key === Qt.Key_Backspace && input.text === "") {
									if (!root.pane.back() && root.scope !== "apps")
										Panels.open("launcher", "apps");
								} else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
									if (!held) root.pane.activate();
								} else if (key === Qt.Key_Escape) {
									if (!held && !root.pane.back())
										Panels.close("launcher");
								} else if (ctrl && key === Qt.Key_R) {
									if (!held) root.pane.resetValue();
								} else if (ctrl && key === Qt.Key_E) {
									if (!held) root.pane.editValue();
								} else if (ctrl && key === Qt.Key_P) {
									if (!held) root.pane.copyPath();
								} else if (key === Qt.Key_Delete && input.cursorPosition === input.text.length) {
									if (!held) root.pane.removeValue();
								} else
									return;
								event.accepted = true;
							}

							Text {
								anchors.fill: parent
								text: search.placeholder
								font: input.font
								color: Theme.textDim
								verticalAlignment: Text.AlignVCenter
								elide: Text.ElideRight
								visible: input.text === ""
							}

							Text {
								x: input.contentWidth + (input.text.endsWith(" ") ? 0 : fontMetrics.advanceWidth(" "))
								width: Math.max(0, input.width - x)
								anchors.verticalCenter: parent.verticalCenter
								text: search.hint
								font: input.font
								color: Theme.textDim
								elide: Text.ElideRight
								visible: input.text !== "" && search.hint !== ""

								FontMetrics {
									id: fontMetrics
									font: input.font
								}
							}
						}

						Row {
							spacing: 6
							Layout.alignment: Qt.AlignVCenter

							Repeater {
								model: root.lists

								delegate: IconButton {
									id: listButton
									required property string modelData
									readonly property var command: modelData === "apps" ? ({ name: "Apps & search", icon: "search", bind: "Essential: Launcher" }) : Commands.get(modelData)
									readonly property string chord: command?.bind ? Keybinds.chordFor(command.bind) : ""
									readonly property bool open: root.scope === modelData

									implicitWidth: Theme.controlHeight
									implicitHeight: Theme.controlHeight
									icon: command.icon
									iconSize: 18
									outlined: false
									iconColor: open ? Theme.accentBlue : Theme.textDim
									onClicked: {
										if (!open)
											Panels.open("launcher", modelData);
										else if (!root.pane.home() && modelData !== "apps")
											Panels.open("launcher", "apps");
										search.focusInput();
									}

									Tip {
										text: listButton.command.name + (listButton.chord !== "" ? " · " + Keybinds.prose(listButton.chord) : "")
										visible: listButton.hovered && !listButton.wasClicked
										x: Math.round((listButton.width - width) / 2)
										y: listButton.height + 6
									}
								}
							}

							IconButton {
								id: powerButton
								readonly property var command: Commands.get("power")
								readonly property string chord: command?.bind ? Keybinds.chordFor(command.bind) : ""

								implicitWidth: Theme.controlHeight
								implicitHeight: Theme.controlHeight
								icon: command.icon
								iconSize: 18
								outlined: false
								iconColor: Theme.textDim
								onClicked: Panels.open("power")

								Tip {
									text: powerButton.command.name + (powerButton.chord !== "" ? " · " + Keybinds.prose(powerButton.chord) : "")
									visible: powerButton.hovered && !powerButton.wasClicked
									x: Math.round((powerButton.width - width) / 2)
									y: powerButton.height + 6
								}
							}
						}
					}
				}

				Rectangle {
					Layout.fillWidth: true
					Layout.leftMargin: -Theme.paddingCard
					Layout.rightMargin: -Theme.paddingCard
					Layout.topMargin: -4
					Layout.preferredHeight: 1
					color: Theme.border
				}

				Item {
					id: content
					Layout.fillWidth: true
					Layout.fillHeight: true
					Layout.preferredHeight: Math.min(root.pane.preferredHeight, cardRect.maxListHeight)

					AppsPane {
						id: apps
						anchors.fill: parent
						visible: root.scope === "apps"
						query: visible ? search.text : ""
					}

					EmojiPane {
						id: emoji
						anchors.fill: parent
						visible: root.scope === "emoji"
						query: visible ? search.text : ""
					}

					ClipboardPane {
						id: clipboard
						anchors.fill: parent
						visible: root.scope === "clipboard"
						query: visible ? search.text : ""
					}

					KeysPane {
						id: keys
						anchors.fill: parent
						visible: root.scope === "keys"
						query: visible ? search.text : ""
					}

					SettingsPane {
						id: settings
						anchors.fill: parent
						visible: root.scope === "settings"
						query: visible ? search.text : ""
					}
				}

				ErrorBanner {
					id: errorBanner
					visible: message !== ""
					message: root.pane.error
				}
			}
		}
	}
}

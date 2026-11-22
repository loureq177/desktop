import "../.."
import "../../widgets"
import QtQuick
import QtQuick.Layouts

// One search field over the lists (LauncherPane): apps (with settings and files), open
// windows, emoji, clipboard, keys, settings and power; Backspace in the empty field goes back to the apps.
ModalWindow {
	id: root

	property string scope: "apps"
	readonly property var panes: ({ apps: apps, windows: windows, emoji: emoji, clipboard: clipboard, keys: keys, settings: settings, power: power })
	readonly property var pane: panes[scope]
	// The lists, in the order of their buttons.
	readonly property var lists: ["apps", "windows", "clipboard", "emoji", "keys", "settings", "power"]

	shown: Panels.active === "launcher"
	onDismissRequested: Panels.close("launcher")
	onShownChanged: {
		if (!shown)
			root.pane.closed();
	}
	onProgressChanged: {
		if (progress === 0) {
			windows.arrive();
			// The empty list is made off screen: making it while opening dropped frames.
			search.clear();
		}
	}

	Connections {
		target: Panels
		function onOpened(name, mode) {
			if (name !== "launcher")
				return;
			// "settings:sound": a list, and a page of it.
			var parts = (mode || "").split(":");
			var next = root.panes[parts[0]] ? parts[0] : "apps";
			// Another list in the open window: its contents fade in.
			if (next !== root.scope) {
				root.pane.closed();
				if (!root.animating)
					contentFade.restart();
			}
			root.scope = next;
			search.clear();
			search.focusInput();
			root.pane.opened();
			if (parts[1] && root.pane.openSection)
				root.pane.openSection(parts[1]);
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

	CardShadow {
		card: card
	}

	Rectangle {
		id: card
		anchors.horizontalCenter: parent.horizontalCenter
		// The top stays put as the list grows.
		y: Math.round((parent.height - Theme.listHeight - search.height - column.spacing - Theme.paddingCard * 2) / 2)
		transformOrigin: Item.Top
		scale: 0.82 + 0.18 * root.progress
		width: Theme.windowWidth
		// As tall as what the list has.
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

			SearchBar {
				id: search
				Layout.fillWidth: true
				icon: root.pane.canGoBack ? "arrow-left" : root.pane.icon
				iconClickable: root.pane.canGoBack
				editable: root.pane.editable
				placeholder: root.pane.placeholder
				leftRightNavigate: root.pane.grid

				onAccepted: root.pane.activate()
				onCancelled: {
					if (!root.pane.back())
						Panels.close("launcher");
				}
				onIconClicked: {
					root.pane.back();
					search.focusInput();
				}
				onResetRequested: root.pane.resetValue()
				onEditRequested: root.pane.editValue()
				onRemoveRequested: root.pane.removeValue()
				onStepped: (delta, repeat) => root.pane.step(delta, repeat)
				onSteppedColumn: (delta, repeat) => root.pane.stepColumn(delta, repeat)
				onTabbed: (delta, repeat) => root.pane.tab(delta, repeat)
				onSwitched: delta => {
					var order = root.lists;
					Panels.open("launcher", order[(order.indexOf(root.scope) + delta + order.length) % order.length]);
				}
				onErased: {
					if (!root.pane.back() && root.scope !== "apps")
						Panels.open("launcher", "apps");
				}

				// The lists, the open one in blue: a click switches to it, or back to its start / apps.
				Repeater {
					model: root.lists

					delegate: IconButton {
						id: listButton
						required property string modelData
						readonly property var command: modelData === "apps" ? ({ name: "Apps & search", icon: "search", bind: "Essential: Launcher" }) : Commands.get(modelData)
						readonly property string chord: Keybinds.chordFor(command.bind)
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
				Layout.preferredHeight: Math.min(root.pane.preferredHeight, root.pane.tall ? Theme.listHeight + footerRoom(36) - footerRoom(footer.visible ? footer.Layout.preferredHeight : -1) : Theme.listHeight)

				// The footer with its line and spacing; -1: none.
				function footerRoom(h: int): int {
					return h < 0 ? 0 : column.spacing * 2 + 1 + footer.Layout.topMargin + h;
				}

				AppsPane {
					id: apps
					anchors.fill: parent
					visible: root.scope === "apps"
					query: visible ? search.text : ""
					settingsPane: settings
				}

				WindowsPane {
					id: windows
					anchors.fill: parent
					visible: root.scope === "windows"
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
					// Brightness changed here lifts the dim behind until the row loses focus.
					readonly property bool onBrightness: root.shown && visible && current?.id === "display:brightness"
					property bool briAdjusted: false
					Connections {
						target: Brightness
						function onLevelSet(): void {
							settings.briAdjusted = settings.onBrightness;
						}
					}
					anchors.fill: parent
					visible: root.scope === "settings"
					query: visible ? search.text : ""
					onOnBrightnessChanged: if (!onBrightness) briAdjusted = false
					onBriAdjustedChanged: Brightness.hold("settings", briAdjusted)
					Component.onDestruction: Brightness.hold("settings", false)
				}

				PowerPane {
					id: power
					anchors.fill: parent
					visible: root.scope === "power"
					query: visible ? search.text : ""
				}
			}

			ErrorBanner {
				visible: message !== ""
				message: root.pane.error
			}

			Rectangle {
				Layout.fillWidth: true
				Layout.leftMargin: -Theme.paddingCard
				Layout.rightMargin: -Theme.paddingCard
				Layout.preferredHeight: 1
				visible: footer.visible
				color: Theme.border
			}

			// What the picked row does: up to two lines, the same height for a page's rows.
			StyledText {
				id: footer
				readonly property int line: Math.ceil(fontMetrics.height * 1.15)
				Layout.fillWidth: true
				Layout.topMargin: -2
				Layout.preferredHeight: root.pane.keepFooter ? line * 2 + 8 : Math.max(36, implicitHeight + 8)
				visible: text !== "" || root.pane.keepFooter
				verticalAlignment: Text.AlignVCenter
				wrapMode: Text.Wrap
				maximumLineCount: 2
				lineHeight: 1.15
				font.pixelSize: Theme.fontSizeSmall
				color: Theme.textDim
				elide: Text.ElideRight
				text: root.pane.footer

				FontMetrics {
					id: fontMetrics
					font: footer.font
				}
			}
		}
	}
}

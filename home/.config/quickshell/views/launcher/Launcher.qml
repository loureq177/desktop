import "../.."
import "../../Search.js" as Search
import "../../widgets"
import "../../widgets/Input.js" as Pointer
import Quickshell.Wayland
import QtQuick
import QtQuick.Effects
import QtQuick.Layouts

// One search field over the lists (LauncherPane): apps (with settings and files),
// theme switcher, clipboard, emoji, keys, settings and power; Backspace in the empty field goes back to the apps.
StandbyWindow {
	id: root

	property string scope: "apps"
	readonly property var panes: ({ apps: apps, theme: themePane, emoji: emoji, clipboard: clipboard, keys: keys, settings: settings, power: power })
	readonly property var pane: panes[scope]
	readonly property var lists: ["apps", "theme", "clipboard", "emoji", "keys", "settings", "power"]

	readonly property bool shown: Panels.active === "launcher"
	property real progress: 0
	readonly property bool animating: modalAnim.running

	open: shown || progress > 0
	backdropOpacity: scope === "theme" ? progress * 0.25 : progress
	backdropEnabled: shown
	onBackdropPressed: Panels.close("launcher")
	WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
	WlrLayershell.namespace: "quickshell"

	onAnimatingChanged: System.boostGpu("modal", animating)
	Component.onDestruction: System.boostGpu("modal", false)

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
		function onOpened(name, mode) {
			if (name !== "launcher")
				return;
			var parts = (mode || "").split(":");
			var next = root.panes[parts[0]] ? parts[0] : "apps";
			if (next !== root.scope) {
				root.pane.closed();
				if (!root.animating)
					contentFade.restart();
			}
			root.scope = next;
			search.clear();
			search.focusInput();
			root.pane.opened();
			if (parts[1] || parts[2])
				root.pane.openSection(parts[1] ?? "", parts[2] ?? "");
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
			anchors.horizontalCenter: parent.horizontalCenter
			// The top stays put as the list grows.
			y: Math.round((parent.height - Theme.listHeight - search.height - column.spacing - Theme.paddingCard * 2) / 2)
			transformOrigin: Item.Top
			scale: 0.82 + 0.18 * root.progress
			width: Theme.windowWidth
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
				NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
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
					implicitHeight: 48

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
							font.family: Theme.fontMono
							font.pixelSize: Theme.fontSizeLarge
							color: Theme.textMain
							selectionColor: Theme.accentBlue
							readOnly: !search.editable
							cursorVisible: search.editable && activeFocus
							focus: true
							clip: true

							Keys.onPressed: event => {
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
					Layout.preferredHeight: Math.min(root.pane.preferredHeight, Theme.listHeight)

					AppsPane {
						id: apps
						anchors.fill: parent
						visible: root.scope === "apps"
						query: visible ? search.text : ""
						settingsPane: settings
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

					// Omarchy-style live theme switcher (home/.config/ui/themes/*.toml via apply-ui).
					LauncherPane {
						id: themePane
						anchors.fill: parent
						visible: root.scope === "theme"
						query: visible ? search.text : ""
						view: themeList
						icon: "palette"
						placeholder: "Switch theme…"
						error: Settings.lastError
						onQueryChanged: themeList.reset()
						function opened(): void {
							Settings.lastError = "";
							Settings.refresh();
							Theme.refreshWallpapers();
							themeList.rewind();
						}
						function wallpaperThumb(stem: string): string {
							if (!stem)
								return "";
							var found = Theme.wallpapers.find(p => p.replace(/^.*\//, "").replace(/\.[^.]*$/, "") === stem);
							return found ? "file://" + found.split("/").map(encodeURIComponent).join("/") : "";
						}

						ResultList {
							id: themeList
							anchors.fill: parent
							emptyText: "No themes found"
							items: Search.rank(Settings.uiChoices["theme.name"] ?? [], t => Search.matchScore([[t.label, 0], [t.value, 4]], themePane.query)).map(t => {
								var active = t.value === Theme.ui.theme.name;
								return {
									label: t.label,
									subtitle: active ? "Active" : "",
									accent: active,
									thumb: themePane.wallpaperThumb(t.wallpaper ?? ""),
									lineIcon: active ? "check" : "palette",
									palette: t.palette,
									run: () => {
										Settings.applyTheme(t.value);
										return false;
									}
								};
							})
						}
					}

					// Session commands (lock, suspend, log out, reboot, power off).
					LauncherPane {
						id: power
						anchors.fill: parent
						visible: root.scope === "power"
						query: visible ? search.text : ""
						view: powerList
						icon: "power"
						placeholder: "Search the power menu…"
						onQueryChanged: powerList.reset()

						ResultList {
							id: powerList
							anchors.fill: parent
							emptyText: "Nothing matches"
							items: Search.rank(Commands.all.filter(c => c.group === "session" && c.id !== "power").map(c => ({
								label: c.name,
								lineIcon: c.icon,
								keywords: c.keywords,
								confirm: c.confirm,
								chord: c.bind ? Keybinds.chordFor(c.bind) : "",
								run: c.run
							})), it => Search.itemScore(it, power.query))
						}
					}
				}

				ErrorBanner {
					visible: message !== ""
					message: root.pane.error
				}
			}
		}
	}
}

import "../.."
import "../../widgets"
import "../../widgets/ListNav.js" as ListNav
import QtQuick
import QtQuick.Layouts

// The Wi-Fi and Bluetooth pages: radio switch, list, and what shows while off.
// `items`: { key, name, icon, iconBase (faint behind it), connected, saved, detail, level (Wi-Fi: "72%"),
// dim, secured (a lock), battery }. They look for devices on their own while `looking`, from when the panel opens.
FocusScope {
	id: root

	property string title: ""
	property string subtitle: ""
	property string offIcon: ""
	// Said, under offIcon, when a search found nothing.
	property string emptyText: ""
	property int radioKey: 0
	property bool radioOn: false
	property bool scanning: false
	property bool panelOpen: false
	property bool looking: panelOpen && radioOn
	// R or the row's pencil asks for a new name.
	property bool renameable: false
	// S or the row's QR code shows it to a phone (items with `share`).
	property bool shareable: false
	property var items: []
	property string errorMessage: ""
	// A form under the list (the Wi-Fi password) has the keys and the errors.
	property bool prompting: false

	// The row the keyboard is on, by key: it stays on it when the list resorts.
	property string currentKey: ""
	readonly property var currentItem: items.find(i => i.key === currentKey) ?? null

	property string pendingKey: ""
	property string pendingStatus: ""
	// How long a try may take before "Timed out".
	property int pendingTimeout: 15000

	default property alias extra: column.data

	// The height of a form under the list.
	property int extraHeight: 0
	implicitHeight: !radioOn ? 260 : items.length === 0 ? 220 + extraHeight : Math.min(620, Math.max(260, 75 + items.length * 56 + extraHeight))

	signal backRequested()
	signal radioToggled()
	// Enter or a click on a row that is not connected: connect, pair, ask.
	signal activated(var item)
	signal disconnectRequested(var item)
	signal forgetConfirmed(var item)
	signal renameRequested(var item)
	signal shareRequested(var item)
	signal promptKeyPressed(var event)
	signal timedOut()

	function isPending(item): bool {
		return item !== null && pendingKey === item.key && pendingStatus !== "";
	}

	function startPending(key: string, status: string): void {
		errorMessage = "";
		pendingKey = key;
		pendingStatus = status;
		pendingTimer.restart();
	}

	function clearPending(): void {
		pendingTimer.stop();
		pendingKey = "";
		pendingStatus = "";
	}

	// Back to the list from a form under it: the scope alone would hand the keys to the form's field.
	function focusList(): void {
		list.forceActiveFocus();
	}

	function toggleConnection(item): void {
		if (!item || isPending(item))
			return;
		if (item.connected)
			root.disconnectRequested(item);
		else
			root.activated(item);
	}

	function forget(item, pointer): void {
		if (!item)
			return;
		if (!forgetConfirm.ask(item.key, pointer === true))
			return;
		if (pendingKey === item.key)
			clearPending();
		root.forgetConfirmed(item);
	}

	// The model set here, not bound: a new one sends the view to its first row, which would
	// take currentKey along before this reads it.
	onItemsChanged: {
		var key = currentKey;
		list.model = items;
		var i = items.findIndex(item => item.key === key);
		// Gone, or nothing there before: the first row.
		currentKey = i < 0 ? (items[0]?.key ?? "") : key;
		list.currentIndex = Math.max(0, i);
	}
	onRadioOnChanged: {
		if (!radioOn) {
			clearPending();
			errorMessage = "";
		}
	}
	onVisibleChanged: {
		if (visible) {
			errorMessage = "";
			currentKey = items[0]?.key ?? "";
			list.currentIndex = 0;
		} else {
			clearPending();
		}
	}

	Timer {
		id: pendingTimer
		interval: root.pendingTimeout
		onTriggered: {
			root.clearPending();
			root.errorMessage = "Timed out";
			root.timedOut();
		}
	}

	Confirm {
		id: forgetConfirm
	}

	Keys.onPressed: event => {
		if (root.prompting) {
			root.promptKeyPressed(event);
			return;
		}
		var key = event.key;
		if (key === Qt.Key_Space || key === radioKey || (!radioOn && (key === Qt.Key_Return || key === Qt.Key_Enter))) {
			event.isAutoRepeat || root.radioToggled();
		} else if (key === Qt.Key_X || key === Qt.Key_Delete) {
			event.isAutoRepeat || forget(currentItem);
		} else if (key === Qt.Key_R) {
			if (root.renameable && currentItem?.saved && !event.isAutoRepeat)
				root.renameRequested(currentItem);
		} else if (key === Qt.Key_S) {
			if (root.shareable && currentItem?.share && !event.isAutoRepeat)
				root.shareRequested(currentItem);
		} else if (ListNav.back(event)) {
			root.backRequested();
		} else {
			return;
		}
		event.accepted = true;
	}

	ColumnLayout {
		id: column
		anchors.fill: parent
		spacing: 12

		SubViewHeader {
			Layout.fillWidth: true
			title: root.title
			subtitle: root.subtitle
			enabledState: root.radioOn
			isScanning: root.scanning
			toggleKey: String.fromCharCode(root.radioKey)
			onBackClicked: root.backRequested()
			onToggleClicked: root.radioToggled()
		}

		Rectangle {
			Layout.fillWidth: true
			Layout.preferredHeight: 1
			color: Theme.border
		}

		ErrorBanner {
			visible: root.radioOn && !root.prompting && root.errorMessage !== ""
			message: root.errorMessage
		}

		Item {
			visible: !root.radioOn
			Layout.fillWidth: true
			Layout.fillHeight: true

			ColumnLayout {
				anchors.centerIn: parent
				spacing: 16

				EmptyState {
					Layout.alignment: Qt.AlignHCenter
					icon: root.offIcon
					text: root.title + " is off"
				}

				TextButton {
					Layout.alignment: Qt.AlignHCenter
					primary: true
					text: "Turn on"
					onClicked: root.radioToggled()
				}
			}
		}

		SelectList {
			id: list
			visible: root.radioOn
			focus: true
			Layout.fillWidth: true
			Layout.fillHeight: true
			// Each row lights up in place, as the tiles of Actions do.
			slidingHighlight: false
			spacing: 6
			onCurrentIndexChanged: root.currentKey = root.items[currentIndex]?.key ?? ""
			onActivated: index => root.toggleConnection(root.items[index])

			delegate: ListRow {
				id: row

				required property var modelData
				readonly property bool connected: modelData.connected
				readonly property bool busy: root.isPending(modelData)

				height: Theme.rowHeightDrawer
				color: connected ? Theme.tint() : Theme.raised
				border.color: connected ? Theme.tintBorder() : Theme.tileBorder
				border.width: Theme.hairline

				Behavior on color { ColorAnimation { duration: Theme.animFast } }

				FadeHighlight {
					selected: row.selected
				}

				// A click only connects; Enter on a connected row disconnects.
				MouseArea {
					anchors.fill: parent
					cursorShape: Qt.PointingHandCursor
					onClicked: {
						list.currentIndex = row.index;
						if (!row.connected && !row.busy)
							root.activated(row.modelData);
					}
				}

				RowLayout {
					anchors.fill: parent
					anchors.leftMargin: 12
					anchors.rightMargin: 12
					spacing: 10

					Item {
						Layout.preferredWidth: 24
						Layout.preferredHeight: 20

						LineIcon {
							anchors.centerIn: parent
							visible: !!row.modelData.iconBase
							name: row.modelData.iconBase ?? ""
							size: 20
							// Solid: an SVG stroke takes no alpha in the colour.
							color: Theme.textMuted
						}

						LineIcon {
							anchors.centerIn: parent
							name: row.modelData.icon
							size: 20
							color: row.connected ? Theme.accentBlue : (row.modelData.dim ? Theme.textDim : Theme.textMain)
						}
					}

					ColumnLayout {
						Layout.fillWidth: true
						spacing: 1

						// The lock right after the name, on every row.
						RowLayout {
							Layout.fillWidth: true
							spacing: 6

							// Its own width, less only when the row has no more.
							StyledText {
								Layout.minimumWidth: 0
								Layout.preferredWidth: implicitWidth
								text: row.modelData.name
								font.bold: row.connected
								color: row.connected ? Theme.accentBlue : Theme.textMain
								elide: Text.ElideRight
							}

							LineIcon {
								visible: row.modelData.secured === true
								name: "lock"
								size: 13
								color: Theme.textDim
							}

							Item {
								Layout.fillWidth: true
							}
						}

						RowLayout {
							visible: status.text !== "" || battery.visible
							spacing: 6

							StyledText {
								id: status
								visible: text !== ""
								text: row.busy ? root.pendingStatus : [row.connected ? "Connected" : row.modelData.detail, row.modelData.level ?? ""].filter(t => t !== "").join(" · ")
								mono: true
								font.pixelSize: Theme.fontSizeTiny
								color: row.busy ? Theme.warning : (row.connected ? Theme.accentBlue : Theme.textDim)
							}

							Row {
								id: battery
								readonly property real level: row.modelData.battery
								readonly property color tint: level <= 0.20 ? Theme.critical : (level <= 0.40 ? Theme.warning : Theme.accentGreen)
								visible: level >= 0
								spacing: 4

								StyledText {
									anchors.verticalCenter: parent.verticalCenter
									visible: status.visible
									text: "·"
									mono: true
									font.pixelSize: Theme.fontSizeTiny
									color: battery.tint
								}

								LineIcon {
									anchors.verticalCenter: parent.verticalCenter
									name: "battery-medium"
									size: Theme.fontSizeSmall
									color: battery.tint
								}

								StyledText {
									anchors.verticalCenter: parent.verticalCenter
									text: Math.round(battery.level * 100) + "%"
									mono: true
									font.pixelSize: Theme.fontSizeTiny
									color: battery.tint
								}
							}
						}
					}

					TextButton {
						visible: row.connected
						implicitHeight: Theme.controlHeightSmall
						text: "Disconnect"
						onClicked: root.disconnectRequested(row.modelData)
					}

					IconButton {
						visible: root.renameable && row.modelData.saved
						implicitWidth: Theme.controlHeightSmall
						implicitHeight: Theme.controlHeightSmall
						icon: "pencil"
						iconSize: 14
						outlined: false
						onClicked: root.renameRequested(row.modelData)
					}

					IconButton {
						visible: root.shareable && row.modelData.share === true
						implicitWidth: Theme.controlHeightSmall
						implicitHeight: Theme.controlHeightSmall
						icon: "qr-code"
						iconSize: 14
						outlined: false
						onClicked: root.shareRequested(row.modelData)
					}

					// Armed, it asks in its own place: the list stays put under the second click.
					TextButton {
						visible: forgetConfirm.armed === row.modelData.key
						implicitHeight: Theme.controlHeightSmall
						danger: true
						text: forgetConfirm.byPointer ? "Click to forget" : "X to forget"
						onClicked: root.forget(row.modelData, true)
					}

					IconButton {
						visible: (row.modelData.saved || row.connected) && forgetConfirm.armed !== row.modelData.key
						implicitWidth: Theme.controlHeightSmall
						implicitHeight: Theme.controlHeightSmall
						icon: "trash"
						iconSize: 14
						outlined: false
						danger: true
						onClicked: root.forget(row.modelData, true)
					}

					StyledText {
						visible: !row.connected && !row.busy
						text: "›"
						font.pixelSize: Theme.fontSizeLarge
						color: row.selected ? Theme.textMain : Theme.textMuted
					}
				}
			}

			EmptyState {
				anchors.centerIn: parent
				visible: root.items.length === 0 && !root.scanning
				icon: root.offIcon
				text: root.emptyText
			}
		}
	}
}

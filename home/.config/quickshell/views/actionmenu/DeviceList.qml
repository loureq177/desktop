import "../.."
import "../../widgets"
import "../../widgets/Input.js" as ListNav
import QtQuick
import QtQuick.Layouts

// Composed radio/device list for Wi-Fi and Bluetooth SubViewPages: handles empty/off state,
// key-stable selection, pending operation timeout, forget confirmation, and an optional trailing action.
FocusScope {
	id: root
	focus: true

	property string title: ""
	property string offIcon: ""
	property string emptyText: ""
	property int radioKey: 0
	property bool radioOn: false
	property bool scanning: false
	property var items: []
	property string errorMessage: ""
	property bool showError: true
	property bool hasAbove: false
	property bool listActive: true
	// Optional trailing row action: { icon, key, canShow(item), run(item) }
	property var extraAction: null

	property string currentKey: ""
	readonly property var currentItem: items.find(i => i.key === currentKey) ?? null

	property string pendingKey: ""
	// Typed action kind ("connect" | "pair" | "disconnect" | "signin" | "").
	property string pendingKind: ""
	property string pendingStatus: ""
	property int pendingTimeout: 15000
	property double pendingAt: 0
	// Prevent accidental double-clicks without locking out retries for the full 15 s timeout.
	readonly property int pendingRetryDelayMs: 1200

	signal radioToggled()
	signal backRequested()
	signal escapeTop()
	signal activated(var item)
	signal disconnectRequested(var item)
	signal forgetConfirmed(var item)
	signal timedOut()

	Layout.fillWidth: true
	Layout.fillHeight: true
	Layout.preferredHeight: !radioOn ? 190
		: items.length === 0 ? 150 + (errorBanner.visible ? errorBanner.implicitHeight + 12 : 0)
		: Math.max(190, items.length * (Theme.rowHeightDrawer + list.spacing) + (errorBanner.visible ? errorBanner.implicitHeight + 12 : 0))

	function isPending(item): bool {
		return item !== null && pendingKey === item.key && pendingKind !== "";
	}

	function canRetry(item): bool {
		return !isPending(item) || (Date.now() - pendingAt) >= pendingRetryDelayMs;
	}

	function startPending(key: string, kind: string, status: string): void {
		errorMessage = "";
		pendingKey = key;
		pendingKind = kind;
		pendingStatus = status;
		pendingAt = Date.now();
		pendingTimer.restart();
	}

	function clearPending(): void {
		pendingTimer.stop();
		pendingKey = "";
		pendingKind = "";
		pendingStatus = "";
		pendingAt = 0;
	}

	function focusList(): void {
		list.forceActiveFocus();
	}

	function resetSelection(): void {
		errorMessage = "";
		currentKey = items[0]?.key ?? "";
		list.currentIndex = 0;
	}

	function toggleConnection(item): void {
		if (!item || !canRetry(item))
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

	// Set imperatively so resorting items keeps currentKey instead of jumping to row 0.
	onItemsChanged: {
		var key = currentKey;
		list.model = items;
		var i = items.findIndex(item => item.key === key);
		currentKey = i < 0 ? (items[0]?.key ?? "") : key;
		list.currentIndex = Math.max(0, i);
	}
	onRadioOnChanged: {
		if (!radioOn) {
			clearPending();
			errorMessage = "";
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
		var key = event.key;
		if (root.hasAbove && (key === Qt.Key_Backtab || key === Qt.Key_Tab || ((!root.radioOn || root.items.length === 0) && (key === Qt.Key_Up || key === Qt.Key_K)))) {
			root.escapeTop();
		} else if (key === Qt.Key_Space || key === root.radioKey || (!root.radioOn && (key === Qt.Key_Return || key === Qt.Key_Enter))) {
			event.isAutoRepeat || root.radioToggled();
		} else if (key === Qt.Key_X || key === Qt.Key_Delete) {
			if (!event.isAutoRepeat && root.currentItem && (root.currentItem.saved || root.currentItem.connected))
				root.forget(root.currentItem);
		} else if (root.extraAction && key === root.extraAction.key) {
			if (!event.isAutoRepeat && root.currentItem && root.extraAction.canShow(root.currentItem))
				root.extraAction.run(root.currentItem);
		} else if (ListNav.back(event)) {
			root.backRequested();
		} else {
			return;
		}
		event.accepted = true;
	}

	ColumnLayout {
		anchors.fill: parent
		spacing: 12

		ErrorBanner {
			id: errorBanner
			visible: root.radioOn && root.showError && root.errorMessage !== ""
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
			escapeTop: root.hasAbove
			Layout.fillWidth: true
			Layout.fillHeight: true
			slidingHighlight: false
			spacing: 6
			onBoundaryTop: root.escapeTop()
			onCurrentIndexChanged: root.currentKey = root.items[currentIndex]?.key ?? ""
			onActivated: index => {
				var item = root.items[index];
				if (!item)
					return;
				if (list.byPointer) {
					if (!item.connected && !root.isPending(item))
						root.activated(item);
				} else {
					root.toggleConnection(item);
				}
			}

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

				ListHighlight {
					selected: row.selected && root.listActive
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

						RowLayout {
							Layout.fillWidth: true
							spacing: 6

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
									tabular: true
									font.pixelSize: Theme.fontSizeTiny
									color: battery.tint
								}
							}
						}
					}

					TextButton {
						visible: row.connected
						implicitHeight: Theme.controlHeightSmall
						hitPadding: 5
						text: "Disconnect"
						onClicked: root.disconnectRequested(row.modelData)
					}

					IconButton {
						visible: !!root.extraAction && root.extraAction.canShow(row.modelData)
						implicitWidth: Theme.controlHeightSmall
						implicitHeight: Theme.controlHeightSmall
						hitPadding: 4
						icon: root.extraAction?.icon ?? ""
						iconSize: 14
						outlined: false
						onClicked: root.extraAction.run(row.modelData)
					}

					TextButton {
						visible: forgetConfirm.armed === row.modelData.key
						implicitHeight: Theme.controlHeightSmall
						hitPadding: 5
						danger: true
						text: forgetConfirm.byPointer ? "Click to forget" : "X to forget"
						onClicked: root.forget(row.modelData, true)
					}

					IconButton {
						visible: (row.modelData.saved || row.connected) && forgetConfirm.armed !== row.modelData.key
						implicitWidth: Theme.controlHeightSmall
						implicitHeight: Theme.controlHeightSmall
						hitPadding: 4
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

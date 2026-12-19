import "../.."
import "../../widgets"
import "../../widgets/Input.js" as ListNav
import QtQuick
import QtQuick.Layouts

// Toggle and reorder Quick Actions grid tiles (persisted via Prefs.values.quickActions).
SubViewPage {
	id: root

	required property var catalog

	title: "Quick actions"
	subtitle: "Choose and reorder tiles"
	showToggle: false
	fillHeight: true
	minHeight: 340
	maxHeight: 620

	readonly property var enabledIds: Prefs.quickActionIds
	readonly property var orderedRows: {
		var byId = {};
		for (const item of catalog)
			byId[item.id] = item;
		var active = enabledIds.map(id => byId[id]).filter(x => x);
		var activeSet = {};
		for (const item of active)
			activeSet[item.id] = true;
		var inactive = catalog.filter(item => !activeSet[item.id]);
		return active.map((item, idx) => Object.assign({}, item, { enabled: true, activeIndex: idx, activeCount: active.length }))
			.concat(inactive.map(item => Object.assign({}, item, { enabled: false, activeIndex: -1, activeCount: active.length })));
	}

	function saveIds(ids: var): void {
		if (ids.length === 0)
			return;
		Prefs.set("quickActions", ids.join(","));
	}

	function toggleItem(id: string): void {
		var ids = enabledIds.slice();
		var idx = ids.indexOf(id);
		if (idx >= 0) {
			if (ids.length <= 1)
				return;
			ids.splice(idx, 1);
		} else {
			ids.push(id);
		}
		saveIds(ids);
	}

	function moveItem(id: string, delta: int): void {
		var ids = enabledIds.slice();
		var idx = ids.indexOf(id);
		var next = idx + delta;
		if (idx < 0 || next < 0 || next >= ids.length)
			return;
		var tmp = ids[idx];
		ids[idx] = ids[next];
		ids[next] = tmp;
		saveIds(ids);
	}

	Keys.onPressed: event => {
		if (ListNav.back(event)) {
			root.backRequested();
			event.accepted = true;
		}
	}

	Flickable {
		id: scroll
		Layout.fillWidth: true
		Layout.fillHeight: true
		contentWidth: width
		contentHeight: rowsCol.implicitHeight
		clip: true
		boundsBehavior: Flickable.StopAtBounds

		WheelScroll {
			flickable: scroll
		}

		ColumnLayout {
			id: rowsCol
			width: scroll.width
			spacing: 6

			Repeater {
				model: root.orderedRows

				delegate: Rectangle {
					id: rowCard
					required property var modelData
					readonly property bool canUp: modelData.enabled && modelData.activeIndex > 0
					readonly property bool canDown: modelData.enabled && modelData.activeIndex < modelData.activeCount - 1
					readonly property bool canToggleOff: !modelData.enabled || modelData.activeCount > 1

					Layout.fillWidth: true
					Layout.preferredHeight: Theme.rowHeightDrawer
					radius: Theme.roundingElement
					color: rowCard.modelData.enabled ? Theme.raised : "transparent"
					border.color: rowCard.modelData.enabled ? Theme.tileBorder : Theme.alpha(Theme.textMain, 0.05)
					border.width: Theme.hairline

					RowLayout {
						anchors.fill: parent
						anchors.leftMargin: 10
						anchors.rightMargin: 10
						spacing: 8

						Rectangle {
							Layout.preferredWidth: 28
							Layout.preferredHeight: 28
							radius: Theme.roundingSubtle
							color: rowCard.modelData.enabled ? Theme.tint(Theme.accentBlue) : Theme.raisedBg

							LineIcon {
								anchors.centerIn: parent
								name: rowCard.modelData.icon
								size: 16
								color: rowCard.modelData.enabled ? Theme.accentBlue : Theme.textDim
							}
						}

						StyledText {
							Layout.fillWidth: true
							text: rowCard.modelData.title
							font.pixelSize: Theme.fontSizeSmall
							font.bold: rowCard.modelData.enabled
							color: rowCard.modelData.enabled ? Theme.textMain : Theme.textDim
							elide: Text.ElideRight
						}

						Rectangle {
							visible: rowCard.modelData.enabled
							Layout.preferredWidth: 24
							Layout.preferredHeight: 24
							radius: Theme.roundingSubtle
							color: upArea.containsMouse && rowCard.canUp ? Theme.hoverBg : "transparent"
							opacity: rowCard.canUp ? 1 : 0.3

							StyledText {
								anchors.centerIn: parent
								text: "↑"
								font.pixelSize: Theme.fontSizeSmall
								color: upArea.containsMouse && rowCard.canUp ? Theme.textMain : Theme.textDim
							}

							MouseArea {
								id: upArea
								anchors.fill: parent
								enabled: rowCard.canUp
								hoverEnabled: true
								cursorShape: Qt.PointingHandCursor
								onClicked: root.moveItem(rowCard.modelData.id, -1)
							}
						}

						Rectangle {
							visible: rowCard.modelData.enabled
							Layout.preferredWidth: 24
							Layout.preferredHeight: 24
							radius: Theme.roundingSubtle
							color: downArea.containsMouse && rowCard.canDown ? Theme.hoverBg : "transparent"
							opacity: rowCard.canDown ? 1 : 0.3

							StyledText {
								anchors.centerIn: parent
								text: "↓"
								font.pixelSize: Theme.fontSizeSmall
								color: downArea.containsMouse && rowCard.canDown ? Theme.textMain : Theme.textDim
							}

							MouseArea {
								id: downArea
								anchors.fill: parent
								enabled: rowCard.canDown
								hoverEnabled: true
								cursorShape: Qt.PointingHandCursor
								onClicked: root.moveItem(rowCard.modelData.id, 1)
							}
						}

						Toggle {
							on: rowCard.modelData.enabled
							interactive: rowCard.canToggleOff
							opacity: rowCard.canToggleOff ? 1 : 0.45
							onToggled: root.toggleItem(rowCard.modelData.id)
						}
					}
				}
			}
		}
	}

	RowLayout {
		visible: Prefs.changed("quickActions")
		Layout.fillWidth: true

		Item {
			Layout.fillWidth: true
		}

		TextButton {
			text: "Reset default"
			subtle: true
			onClicked: Prefs.reset("quickActions")
		}
	}
}

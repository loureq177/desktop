import "../.."
import "../../widgets"
import "."
import QtQuick
import QtQuick.Layouts

// Animated bar pill with hover halo, press feedback, and panel-toggle integration.
Rectangle {
	id: pill

	required property var host
	property string icon: ""
	property string value: ""
	property color textColor: Theme.textMain
	property bool isActive: false
	property color tone: Theme.accentBlue
	property string panel: ""
	property bool custom: false
	property bool interactive: true
	property bool shown: true
	property int iconDay: 0
	property int inset: 7
	property bool edgeLeft: false
	property bool edgeRight: false
	// Optional hover hint shown beside the special icons.
	property string hoverHint: ""
	readonly property bool hovered: pillArea.containsMouse
	readonly property bool wanted: shown && (icon !== "" || value !== "" || custom)
	property real revealed: 0
	default property alias content: pillRow.data
	signal activated()
	signal rightClicked()
	signal released()

	onHoveredChanged: {
		if (hoverHint === "")
			return;
		if (hovered)
			host.specialHint = hoverHint;
		else if (host.specialHint === hoverHint)
			host.specialHint = "";
	}
	onHoverHintChanged: {
		if (hovered && hoverHint !== "")
			host.specialHint = hoverHint;
	}
	Component.onDestruction: {
		if (hoverHint !== "" && host.specialHint === hoverHint)
			host.specialHint = "";
	}

	Layout.alignment: Qt.AlignVCenter
	implicitHeight: Theme.barHeight
	implicitWidth: (pillRow.implicitWidth + inset * 2) * revealed
	visible: revealed > 0
	opacity: revealed
	clip: revealed < 1
	color: isActive ? Theme.tint(tone) : (hovered ? host.hoverColor : "transparent")
	radius: Theme.roundingElement

	Component.onCompleted: revealed = Qt.binding(() => wanted ? 1 : 0)

	Behavior on revealed { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
	Behavior on color { ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

	Press {
		id: pillPress
		target: pillFace
	}

	BarLit {
		id: pillFace
		anchors.centerIn: parent
		halo: true
		lit: pill.hovered
		rest: pill.textColor

		Row {
			id: pillRow
			spacing: pill.custom ? 10 : 6

			LineIcon {
				anchors.verticalCenter: parent.verticalCenter
				name: pill.icon
				day: pill.iconDay
				color: pill.textColor
			}

			StyledText {
				anchors.verticalCenter: parent.verticalCenter
				visible: pill.value !== ""
				text: pill.value
				tabular: true
				font.pixelSize: Theme.fontSizeBar
				font.bold: true
				color: pill.textColor
			}
		}
	}

	MouseArea {
		id: pillArea
		anchors {
			fill: parent
			topMargin: pill.host.bottom ? 0 : -Theme.barMarginY
			bottomMargin: pill.host.bottom ? -Theme.barMarginY : 0
			leftMargin: pill.edgeLeft ? -Theme.barMarginX : 0
			rightMargin: pill.edgeRight ? -Theme.barMarginX : 0
		}
		enabled: pill.interactive
		hoverEnabled: true
		cursorShape: Qt.PointingHandCursor
		acceptedButtons: Qt.LeftButton | Qt.RightButton
		onPressed: mouse => {
			pillPress.restart();
			if (pill.panel === "" || mouse.button !== Qt.LeftButton)
				pill.host.leavePanels(pill.panel);
			if (mouse.button === Qt.RightButton)
				pill.rightClicked();
			else
				pill.activated();
		}
		onClicked: mouse => {
			if (mouse.button === Qt.LeftButton)
				pill.released();
		}
	}
}

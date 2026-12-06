import ".."
import "."
import Quickshell.Widgets
import QtQuick
import QtQuick.Layouts

// A delegate for Notifications.history and .toasts: the properties are the
// rows' roles (see Notifications.row()).
Rectangle {
	id: root

	required property int nid
	required property string appName
	required property string summary
	required property string body
	required property string image
	required property string appIcon
	required property string desktopEntry
	required property var actions
	required property double time

	property bool isSelected: false
	property bool isToast: false
	property bool expanded: false
	readonly property bool expandable: !isToast && (bodyText.truncated || expanded)
	readonly property bool hovered: hover.hovered

	// The image hint, else a file passed as the app icon (e.g. `notify-send -i screenshot.png`);
	// theme icons and SVGs are skipped.
	function pictureUrl(raw: string): string {
		var pic = (raw || "").trim();
		if (pic.startsWith("data:") || pic.startsWith("http:") || pic.startsWith("https:") || pic.startsWith("image://qsimage/"))
			return pic;
		if (pic.startsWith("image://icon//") || pic.startsWith("image://icon/file://"))
			pic = pic.slice("image://icon/".length);
		if ((!pic.startsWith("/") && !pic.startsWith("file:")) || pic.includes("/icons/") || pic.includes("/pixmaps/") || pic.endsWith(".svg"))
			return "";
		return pic.startsWith("/") ? "file://" + pic : pic;
	}

	readonly property string picSource: pictureUrl(image) || pictureUrl(appIcon)
	readonly property bool hasPicture: picSource !== "" && picImg.status !== Image.Error
	readonly property real picAspect: picImg.status === Image.Ready && picImg.implicitHeight > 0 ? picImg.implicitWidth / picImg.implicitHeight : 1
	// A screenshot, wide or tall, shows whole below the text; avatars stay a 64px square beside it.
	readonly property bool bigPicture: hasPicture && picImg.status === Image.Ready && (picAspect >= 1.2 || Math.max(picImg.implicitWidth, picImg.implicitHeight) > 256)
	readonly property int sidePicSize: hasPicture && !bigPicture ? 64 : 0

	signal activated()
	signal dismissed()

	implicitHeight: Math.max(bodyCol.implicitHeight, sidePicSize) + Theme.notifPadV * 2
	readonly property color face: isToast ? (hoverArea.containsMouse ? Theme.surfaceHover : Theme.surface) : Theme.raised
	readonly property color edge: isToast ? Theme.tileBorderHover : Theme.tileBorder
	color: isToast ? "transparent" : face
	border.color: isToast ? "transparent" : edge
	border.width: isToast ? 0 : Theme.hairline
	radius: Theme.roundingElement
	clip: true

	Behavior on color { ColorAnimation { duration: Theme.animFast } }
	Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

	Squircle {
		visible: root.isToast
		anchors.fill: parent
		z: -1
		color: root.face
		borderColor: root.edge
		borderWidth: Theme.hairline

		Behavior on color { ColorAnimation { duration: Theme.animFast } }
	}

	ListHighlight {
		selected: root.isSelected && !root.isToast
	}

	HoverHandler {
		id: hover
	}

	MouseArea {
		id: hoverArea
		anchors.fill: parent
		hoverEnabled: true
		cursorShape: Qt.PointingHandCursor
		onClicked: root.activated()
	}

	ColumnLayout {
		id: bodyCol
		anchors.left: parent.left
		anchors.leftMargin: root.sidePicSize > 0 ? Theme.notifPadH + root.sidePicSize + 12 : Theme.notifPadH
		anchors.right: parent.right
		anchors.rightMargin: Theme.notifPadH
		anchors.top: parent.top
		anchors.topMargin: Theme.notifPadV + Math.max(0, (root.sidePicSize - implicitHeight) / 2)
		spacing: 4

		RowLayout {
			Layout.fillWidth: true
			Layout.rightMargin: closeBtn.width
			spacing: 6
			visible: root.isToast && root.appName !== ""

			IconImage {
				readonly property string path: Notifications.appIconFor(root.desktopEntry, root.appName, root.appIcon)
				visible: path !== ""
				implicitSize: 16
				source: path
				asynchronous: true
			}

			StyledText {
				Layout.fillWidth: true
				text: root.appName.toUpperCase()
				font.pixelSize: Theme.fontSizeTiny
				font.bold: true
				font.letterSpacing: 1
				color: Theme.textMuted
				elide: Text.ElideRight
			}
		}

		RowLayout {
			Layout.fillWidth: true
			Layout.rightMargin: !root.isToast || root.appName === "" ? closeBtn.width : 0
			spacing: 8
			visible: root.summary !== "" || !root.isToast

			StyledText {
				Layout.fillWidth: true
				text: root.summary
				font.bold: true
				color: Theme.textMain
				elide: Text.ElideRight
			}

			StyledText {
				visible: !root.isToast
				text: Notifications.clockText(root.time)
				mono: true
				font.pixelSize: Theme.fontSizeSmall
				color: Theme.textDim
			}
		}

		StyledText {
			id: bodyText
			Layout.fillWidth: true
			text: root.body.replace(/\n\s*\n/g, "\n")
			color: Theme.textDim
			wrapMode: Text.Wrap
			maximumLineCount: root.expanded ? 24 : 3
			elide: Text.ElideRight
			visible: text !== ""
		}

		StyledText {
			visible: root.expandable
			text: root.expanded ? "Show less" : "Show more"
			font.pixelSize: Theme.fontSizeTiny
			font.bold: true
			color: expandArea.containsMouse ? Theme.textMain : Theme.accentBlue

			MouseArea {
				id: expandArea
				anchors.fill: parent
				anchors.margins: -4
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: root.expanded = !root.expanded
			}
		}

		// Reserves layout space below the text when the single picture switches to large mode.
		Item {
			id: bigSlot
			readonly property real shownHeight: Math.min(360, bodyCol.width / root.picAspect)
			visible: root.bigPicture
			Layout.topMargin: 6
			Layout.alignment: Qt.AlignHCenter
			Layout.preferredWidth: Math.min(bodyCol.width, shownHeight * root.picAspect)
			Layout.preferredHeight: shownHeight
		}

		RowLayout {
			Layout.fillWidth: true
			Layout.topMargin: 4
			spacing: 6
			visible: (root.actions?.count ?? 0) > 0

			Repeater {
				model: root.actions

				delegate: TextButton {
					required property string identifier
					required text

					Layout.fillWidth: true
					onClicked: Notifications.invoke(root.nid, identifier)
				}
			}
		}
	}

	// Single decoded Image: sits beside the text as a 64px avatar, or fills bigSlot for screenshots.
	ClippingRectangle {
		visible: root.hasPicture
		x: root.bigPicture ? bodyCol.x + bigSlot.x : Theme.notifPadH
		y: root.bigPicture ? bodyCol.y + bigSlot.y : Theme.notifPadV
		width: root.bigPicture ? bigSlot.width : 64
		height: root.bigPicture ? bigSlot.height : 64
		radius: root.bigPicture ? Theme.roundingElement : Math.abs(root.picAspect - 1) < 0.15 ? width / 2 : Theme.roundingElement
		color: root.bigPicture ? Theme.bgMain : "transparent"

		Image {
			id: picImg
			anchors.fill: parent
			source: root.picSource
			fillMode: root.bigPicture ? Image.PreserveAspectFit : Image.PreserveAspectCrop
			asynchronous: true
			cache: false
			mipmap: true
		}
	}

	IconButton {
		id: closeBtn
		anchors.top: parent.top
		anchors.right: parent.right
		anchors.margins: 6
		implicitWidth: Theme.controlHeightSmall
		implicitHeight: Theme.controlHeightSmall
		icon: "x"
		iconSize: 14
		outlined: false
		onClicked: root.dismissed()
	}
}

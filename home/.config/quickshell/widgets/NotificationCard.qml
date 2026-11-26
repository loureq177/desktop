import ".."
import "."
import Quickshell.Services.Notifications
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
	required property int urgency
	required property string image
	required property string appIcon
	required property string desktopEntry
	required property var actions
	required property double time

	property bool isSelected: false
	property bool isToast: false
	property bool expanded: false
	readonly property bool expandable: !isToast && (bodyText.truncated || expanded)

	readonly property bool critical: urgency === NotificationUrgency.Critical

	readonly property bool hovered: hover.hovered
	// A screenshot, wide or a tall snip, whole under the text; an avatar or a small icon
	// stays a square beside it.
	readonly property bool bigPicture: notifPic.hasPicture && (notifPic.aspect >= 1.2 || Math.max(notifPic.natural.width, notifPic.natural.height) > 256)

	signal activated()
	signal dismissed()

	implicitHeight: Math.max(bodyCol.implicitHeight, notifPic.implicitHeight) + Theme.notifPadV * 2
	// A toast lights up under the pointer; in the center the pointer moves the
	// selection instead (HoverSelect there).
	readonly property color face: isToast ? (hoverArea.containsMouse ? Theme.surfaceHover : Theme.surface) : Theme.raised
	// A hairline: a heavy edge round a toast looked pasted on.
	readonly property color edge: critical ? Theme.critical : isToast ? Theme.tileBorderHover : Theme.tileBorder
	color: isToast ? "transparent" : face
	border.color: isToast ? "transparent" : edge
	border.width: isToast ? 0 : Theme.hairline
	radius: Theme.roundingElement
	clip: true

	Behavior on color { ColorAnimation { duration: Theme.animFast } }
	Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

	// A toast is a card of its own on the screen, as the panels are: their corners.
	Squircle {
		visible: root.isToast
		anchors.fill: parent
		z: -1
		color: root.face
		borderColor: root.edge
		borderWidth: Theme.hairline

		Behavior on color { ColorAnimation { duration: Theme.animFast } }
	}

	FadeHighlight {
		selected: root.isSelected && !root.isToast
	}

	// Unlike hoverArea, it also holds over the buttons on the card.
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

	// The picture by the first line of text, one size whatever the body's length; text
	// shorter than the picture is centred on it.
	NotificationPicture {
		id: notifPic
		anchors.left: parent.left
		anchors.leftMargin: Theme.notifPadH
		anchors.top: parent.top
		anchors.topMargin: Theme.notifPadV
		image: root.image
		appIcon: root.appIcon
		size: root.bigPicture ? 0 : 64
	}

	ColumnLayout {
		id: bodyCol
		anchors.left: notifPic.hasPicture && !root.bigPicture ? notifPic.right : parent.left
		anchors.leftMargin: notifPic.hasPicture && !root.bigPicture ? 12 : Theme.notifPadH
		// To the card's padding: only the first line keeps clear of the X.
		anchors.right: parent.right
		anchors.rightMargin: Theme.notifPadH
		anchors.top: parent.top
		anchors.topMargin: Theme.notifPadV + Math.max(0, (notifPic.implicitHeight - implicitHeight) / 2)
		spacing: 4

		// A toast says whose it is; in the center the group's heading does, and the time is here.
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

			// As the center's group headings.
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
				color: root.critical ? Theme.critical : Theme.textMain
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
			// Browsers put the site and an empty line before the message.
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

		ClippingRectangle {
			// Whole, at the card's width; only a very tall snip is capped, and then shown whole too.
			readonly property real shownHeight: Math.min(360, bodyCol.width / notifPic.aspect)
			visible: root.bigPicture
			Layout.topMargin: 6
			// A narrow one in the middle.
			Layout.alignment: Qt.AlignHCenter
			Layout.preferredWidth: Math.min(bodyCol.width, shownHeight * notifPic.aspect)
			Layout.preferredHeight: shownHeight
			radius: Theme.roundingElement
			color: Theme.bgMain

			Image {
				anchors.fill: parent
				source: root.bigPicture ? notifPic.source : ""
				// Decoded at the size it is shown: sharper than a bigger decode scaled on the GPU.
				sourceSize.width: Math.ceil(width * Screen.devicePixelRatio)
				fillMode: Image.PreserveAspectFit
				asynchronous: true
				cache: false
			}
		}

		RowLayout {
			Layout.fillWidth: true
			Layout.topMargin: 4
			spacing: 6
			// Emptied with its row, which may still be fading out.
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

	CloseButton {
		id: closeBtn
		anchors.top: parent.top
		anchors.right: parent.right
		anchors.margins: 6
		implicitWidth: Theme.controlHeightSmall
		implicitHeight: Theme.controlHeightSmall
		onClicked: root.dismissed()
	}
}

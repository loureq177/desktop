import ".."
import "."
import Quickshell.Services.Notifications
import Quickshell.Widgets
import QtQuick
import QtQuick.Effects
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
	required property int urgency

	readonly property bool critical: urgency === NotificationUrgency.Critical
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
	readonly property bool pictureLoading: picSource !== "" && picImg.status === Image.Loading
	// Synced imperatively from picImg.sourceSize so switching fillMode never loops bigPicture.
	property size picNatural: Qt.size(0, 0)
	readonly property real picAspect: picNatural.height > 0 ? picNatural.width / picNatural.height : 1
	// A screenshot, wide or tall, shows whole below the text; avatars stay a 44px square beside it.
	readonly property bool bigPicture: hasPicture && picNatural.width > 0 && (picAspect >= 1.2 || Math.max(picNatural.width, picNatural.height) > 256)
	readonly property int sidePicSize: hasPicture && picNatural.width > 0 && !bigPicture ? 44 : 0

	readonly property bool hasHeader: isToast && appName !== ""
	readonly property bool hasTitle: summary !== "" || !isToast
	readonly property string cleanBody: body.replace(/\n\s*\n/g, "\n")
	readonly property bool hasBody: cleanBody !== ""

	signal activated()
	signal dismissed()

	implicitHeight: cardCol.implicitHeight + Theme.notifPadV * 2
	readonly property color face: isToast
		? (hoverArea.containsMouse ? Theme.surfaceHover : Theme.surface)
		: critical ? Theme.tint(Theme.critical) : Theme.raised
	readonly property color edge: critical
		? Theme.tintBorder(Theme.critical)
		: isToast ? Theme.tileBorderHover : Theme.tileBorder
	color: isToast ? "transparent" : face
	border.color: isToast ? "transparent" : edge
	border.width: isToast ? 0 : Theme.hairline
	radius: Theme.roundingElement
	clip: !isToast

	Behavior on color { ColorAnimation { duration: Theme.animFast } }
	Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

	RectangularShadow {
		visible: root.isToast
		anchors.fill: parent
		z: -2
		radius: Theme.roundingShown
		offset.y: 6
		blur: 24
		color: Theme.alpha(Theme.shadow, 0.45)
	}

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
		id: cardCol
		anchors.left: parent.left
		anchors.right: parent.right
		anchors.top: parent.top
		anchors.leftMargin: Theme.notifPadH
		anchors.rightMargin: Theme.notifPadH
		anchors.topMargin: Theme.notifPadV
		spacing: 8

		RowLayout {
			Layout.fillWidth: true
			Layout.rightMargin: closeBtn.width
			spacing: 6
			visible: root.hasHeader

			IconImage {
				readonly property string path: Notifications.appIconFor(root.desktopEntry, root.appName, root.appIcon)
				visible: path !== ""
				implicitSize: 16
				source: path
				asynchronous: true
			}

			Rectangle {
				visible: root.critical
				Layout.alignment: Qt.AlignVCenter
				Layout.preferredWidth: 6
				Layout.preferredHeight: 6
				radius: 3
				color: Theme.critical
			}

			StyledText {
				Layout.fillWidth: true
				text: root.appName.toUpperCase()
				font.pixelSize: Theme.fontSizeTiny
				font.bold: true
				font.letterSpacing: 1
				color: root.critical ? Theme.critical : Theme.textDim
				elide: Text.ElideRight
			}
		}

		RowLayout {
			id: contentRow
			Layout.fillWidth: true
			spacing: 12
			visible: root.sidePicSize > 0 || root.hasTitle || root.hasBody

			Item {
				id: sideSlot
				visible: root.sidePicSize > 0
				Layout.preferredWidth: root.sidePicSize
				Layout.preferredHeight: root.sidePicSize
				Layout.alignment: Qt.AlignTop
				Layout.topMargin: 2
			}

			ColumnLayout {
				Layout.fillWidth: true
				Layout.alignment: Qt.AlignVCenter
				spacing: 3

				RowLayout {
					Layout.fillWidth: true
					Layout.rightMargin: !root.hasHeader ? closeBtn.width : 0
					spacing: 8
					visible: root.hasTitle

					Rectangle {
						visible: root.critical && !root.hasHeader
						Layout.alignment: Qt.AlignTop
						Layout.topMargin: 6
						Layout.preferredWidth: 6
						Layout.preferredHeight: 6
						radius: 3
						color: Theme.critical
					}

					StyledText {
						Layout.fillWidth: true
						text: root.summary
						font.bold: true
						color: Theme.textMain
						wrapMode: Text.Wrap
						maximumLineCount: 2
						elide: Text.ElideRight
					}

					StyledText {
						visible: !root.isToast
						Layout.alignment: Qt.AlignTop
						Layout.topMargin: 2
						text: Modes.clockText(root.time)
						tabular: true
						font.pixelSize: Theme.fontSizeSmall
						color: Theme.textDim
					}
				}

				StyledText {
					id: bodyText
					Layout.fillWidth: true
					Layout.rightMargin: !root.hasHeader && !root.hasTitle ? closeBtn.width : 0
					text: root.cleanBody
					font.pixelSize: Theme.fontSizeSmall
					lineHeight: 1.25
					color: Theme.textDim
					wrapMode: Text.Wrap
					maximumLineCount: root.expanded ? 24 : 3
					elide: Text.ElideRight
					visible: root.hasBody
				}

				StyledText {
					visible: root.expandable
					Layout.topMargin: 2
					text: root.expanded ? "Show less" : "Show more"
					font.pixelSize: Theme.fontSizeTiny
					font.bold: true
					color: expandArea.containsMouse ? Theme.textMain : Theme.accentBlue

					MouseArea {
						id: expandArea
						anchors.fill: parent
						anchors.margins: -8
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: root.expanded = !root.expanded
					}
				}
			}
		}

		// Reserves layout space below the text when the single picture switches to large mode.
		Item {
			id: bigSlot
			readonly property real shownHeight: Math.min(360, cardCol.width / root.picAspect)
			visible: root.bigPicture
			Layout.alignment: Qt.AlignHCenter
			Layout.preferredWidth: Math.min(cardCol.width, shownHeight * root.picAspect)
			Layout.preferredHeight: shownHeight
		}

		RowLayout {
			Layout.fillWidth: true
			Layout.topMargin: 2
			spacing: 8
			visible: (root.actions?.count ?? 0) > 0

			Repeater {
				model: root.actions

				delegate: TextButton {
					required property string identifier
					required text

					Layout.fillWidth: true
					subtle: true
					hitPadding: 5
					radius: root.isToast ? Theme.roundingElement : Theme.roundingSubtle
					onClicked: Notifications.invoke(root.nid, identifier)
				}
			}
		}
	}

	// Single decoded Image: sits beside the text as a 44px avatar, or fills bigSlot for screenshots.
	ClippingRectangle {
		visible: root.hasPicture && root.picNatural.width > 0
		x: root.bigPicture ? cardCol.x + bigSlot.x : cardCol.x + contentRow.x + sideSlot.x
		y: root.bigPicture ? cardCol.y + bigSlot.y : cardCol.y + contentRow.y + sideSlot.y
		width: root.bigPicture ? bigSlot.width : root.sidePicSize
		height: root.bigPicture ? bigSlot.height : root.sidePicSize
		radius: root.bigPicture ? Theme.roundingElement : Math.abs(root.picAspect - 1) < 0.15 ? width / 2 : Theme.roundingElement
		color: root.bigPicture ? Theme.bgMain : "transparent"

		Image {
			id: picImg
			anchors.fill: parent
			source: root.picSource
			// bigSlot matches picAspect exactly, so Crop fits screenshots whole too without switching fillMode.
			fillMode: Image.PreserveAspectCrop
			asynchronous: true
			// Share decoded file-backed previews between toast and center; keep transient qsimage uncached.
			cache: !root.picSource.startsWith("image://")
			mipmap: true
			function syncNatural(): void {
				root.picNatural = status === Image.Ready ? sourceSize : Qt.size(0, 0);
			}
			onStatusChanged: syncNatural()
			onSourceChanged: syncNatural()
			Component.onCompleted: syncNatural()
		}
	}

	IconButton {
		id: closeBtn
		anchors.top: parent.top
		anchors.right: parent.right
		anchors.topMargin: root.hasHeader ? Theme.notifPadV - 4 : Theme.notifPadV - 2
		anchors.rightMargin: Theme.notifPadH - 5
		implicitWidth: Theme.controlHeightSmall
		implicitHeight: Theme.controlHeightSmall
		hitPadding: 8
		icon: "x"
		iconSize: 14
		outlined: false
		onClicked: root.dismissed()
	}
}

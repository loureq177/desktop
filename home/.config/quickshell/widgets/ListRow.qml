import ".."
import QtQuick

// A row of a SelectList (or a GridView cell), lit over `highlightArea`; `topInset`
// leaves room for a heading.
Rectangle {
	id: row

	required property int index
	readonly property var view: ListView.view ?? GridView.view
	readonly property bool selected: ListView.isCurrentItem || GridView.isCurrentItem
	property int topInset: 0
	// Room around the highlight on every side (the cells of a grid).
	property int inset: 0
	property real pressDepth: 0.985
	// A part of the row lit instead of all of it (one of its tiles); a direct child of the row.
	property Item highlightPart: null
	readonly property Item highlightArea: highlightPart ?? area
	readonly property bool hovered: hover.hovered

	width: view?.rowWidth ?? view?.width ?? 0
	radius: Theme.roundingElement
	color: "transparent"

	Item {
		id: area
		anchors.fill: parent
		anchors.margins: row.inset
		anchors.topMargin: row.topInset + row.inset

		HoverSelect {
			id: hover
			enabled: !!row.view && !row.view.dragging
			onSelected: if (row.view) row.view.currentIndex = row.index
		}

		Press {
			id: press
			target: row
			depth: row.pressDepth
		}

		MouseArea {
			anchors.fill: parent
			cursorShape: Qt.PointingHandCursor
			onPressed: press.restart()
			onClicked: {
				if (!row.view)
					return;
				row.view.currentIndex = row.index;
				if (row.view.byPointer !== undefined)
					row.view.byPointer = true;
				row.view.activated(row.index);
			}
		}
	}
}

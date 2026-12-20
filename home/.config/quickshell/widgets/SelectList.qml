import "Input.js" as ListNav
import QtQuick
import QtQuick.Controls

// A list picked from by keyboard and pointer, one highlight for both: J / K, arrows,
// g / G, Enter or click; `wrap` goes round at the ends.
ListView {
	id: list

	property bool wrap: false
	// When true, Up/K on row 0 emits boundaryTop instead of staying on row 0.
	property bool escapeTop: false
	// A thin bar while the rows overflow; rows leave room for it.
	property bool scrollBar: true
	// The highlight over the rows: for rows that paint a background of their own.
	property alias highlightOver: selectionHighlight.over
	// One highlight sliding from row to row; off for rows that light up on
	// their own (ListHighlight), as the notification cards do.
	property bool slidingHighlight: true
	readonly property int rowWidth: width - (scrollBar && ScrollBar.vertical.visible ? 10 : 0)
	readonly property alias gliding: scrolling.gliding
	readonly property alias pointerScrolling: scrolling.byPointer

	signal activated(int index)
	signal boundaryTop()
	// The last activation was a click (ListRow), not Enter.
	property bool byPointer: false

	function step(delta: int, repeat: bool): void {
		if (count === 0)
			return;
		var next = currentIndex + delta;
		currentIndex = wrap ? ListNav.wrap(currentIndex, delta, count, repeat) : Math.max(0, Math.min(count - 1, next));
	}

	function activate(): void {
		byPointer = false;
		if (count > 0)
			activated(currentIndex);
	}

	function jumpTo(index: int): void {
		if (index < 0 || index >= count)
			return;
		scrolling.stop();
		selectionHighlight.gliding = false;
		ListNav.pick(() => { currentIndex = index; });
		positionViewAtIndex(index, ListView.Beginning);
		Qt.callLater(() => {
			if (currentIndex === index) {
				scrolling.stop();
				positionViewAtIndex(index, ListView.Beginning);
			}
			selectionHighlight.gliding = selectionHighlight.item !== null;
		});
	}

	function glideTo(index: int, duration: int): void {
		if (index < 0 || index >= count)
			return;
		selectionHighlight.gliding = false;
		ListNav.pick(() => { currentIndex = index; });
		scrolling.glideToIndex(index, duration);
		Qt.callLater(() => {
			selectionHighlight.gliding = selectionHighlight.item !== null;
		});
	}

	clip: true
	highlightFollowsCurrentItem: false
	keyNavigationEnabled: false
	onCurrentIndexChanged: scrolling.reveal(currentIndex)
	// Every row fits (one was revealed while the rows or the list had other heights): from the top.
	function settle(): void {
		if (contentHeight <= height && contentY !== originY) {
			scrolling.stop();
			positionViewAtBeginning();
		}
	}
	onHeightChanged: settle()
	onContentHeightChanged: settle()
	onCountChanged: {
		if (currentIndex >= count)
			currentIndex = Math.max(0, count - 1);
	}

	Keys.onPressed: event => {
		if (escapeTop && !wrap && currentIndex === 0 && (event.key === Qt.Key_Up || event.key === Qt.Key_K)) {
			boundaryTop();
			event.accepted = true;
			return;
		}
		var next = ListNav.step(event, count, currentIndex);
		if (next >= 0) {
			currentIndex = next;
		} else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
			if (!event.isAutoRepeat)
				list.activate();
		} else {
			return;
		}
		event.accepted = true;
	}

	ScrollBar.vertical: ThinScrollBar {
		visible: list.scrollBar && size < 0.99
	}

	ListHighlight {
		id: selectionHighlight
		view: list
		item: list.slidingHighlight ? list.currentItem : null
	}

	WheelScroll {
		id: scrolling
		flickable: list
	}
}

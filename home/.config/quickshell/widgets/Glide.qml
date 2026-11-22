import ".."
import QtQuick

// The parent, moved by its view, slides there through `shift`; the view's own layout stays
// exact, so a height that comes late moves the rest too (a displaced transition loses it).
Item {
	id: glide

	// A top row gone moves the view's origin, not the rows: measured from it.
	property Flickable view: null
	// Off, it only takes note: for a view that is still sliding in.
	property bool active: true
	property real offset: 0
	property real last: NaN
	readonly property real place: parent.y - (view ? view.originY : 0)
	readonly property Translate shift: Translate {
		y: glide.offset
	}

	// Where the view first puts it is no move, nor where it corrects that (its origin, scrolled).
	property bool placed: false
	Component.onCompleted: Qt.callLater(() => {
		glide.last = glide.place;
		glide.placed = true;
	})

	onPlaceChanged: {
		if (!placed)
			return;
		if (!isNaN(last) && active) {
			offset += last - place;
			slide.restart();
		}
		last = place;
	}

	NumberAnimation {
		id: slide
		target: glide
		property: "offset"
		to: 0
		// The drawers' curve.
		duration: Theme.animNormal
		easing.type: Easing.BezierSpline
		easing.bezierCurve: Theme.easeOutQuint
	}
}

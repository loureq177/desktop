.pragma library

// Shared keyboard list navigation and pointer hover-guard state for widgets & views.

function step(event, count, current) {
	var key = event.key;
	if (key === Qt.Key_J || key === Qt.Key_Down)
		return count > 0 ? Math.min(count - 1, current + 1) : current;
	if (key === Qt.Key_K || key === Qt.Key_Up)
		return count > 0 ? Math.max(0, current - 1) : current;
	if (key === Qt.Key_G)
		return (event.modifiers & Qt.ShiftModifier) ? Math.max(0, count - 1) : 0;
	return -1;
}

function wrap(current, delta, count, repeat) {
	if (count === 0)
		return 0;
	if (!repeat && delta < 0 && current === 0)
		return count - 1;
	if (!repeat && delta > 0 && current === count - 1)
		return 0;
	return Math.max(0, Math.min(count - 1, current + delta));
}

function back(event) {
	var key = event.key;
	return key === Qt.Key_Escape || key === Qt.Key_H || key === Qt.Key_Left || key === Qt.Key_Backspace || key === Qt.Key_Q;
}

// Pointer movement & scroll-lock state shared by HoverSelect, WheelScroll, and modals.
var last = null;
var scrolling = false;
var picking = false;
var heldUntil = 0;

function moved(x, y) {
	var m = last !== null && (Math.abs(x - last.x) > 0.5 || Math.abs(y - last.y) > 0.5);
	last = { x: x, y: y };
	return m && Date.now() >= heldUntil;
}

function hold(ms) {
	last = null;
	heldUntil = Date.now() + ms;
}

function setScrolling(on) {
	scrolling = on;
}

function pick(select) {
	picking = true;
	try {
		select();
	} finally {
		picking = false;
	}
}

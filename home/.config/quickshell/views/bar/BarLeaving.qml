import "../.."
import QtQuick

// Keeps removed items in `shown` until the exit animation finishes, then prunes them.
Item {
	id: leavingRoot

	property var values: []
	property var shown: []
	visible: false

	onValuesChanged: {
		var gone = shown.filter(v => !values.includes(v));
		shown = gone.concat(values).sort((a, b) => a < b ? -1 : a > b ? 1 : 0);
		prune.restart();
	}

	Timer {
		id: prune
		interval: Theme.animFast + 50
		onTriggered: leavingRoot.shown = leavingRoot.values
	}
}

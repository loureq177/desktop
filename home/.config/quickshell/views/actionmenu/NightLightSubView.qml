import "../.."
import "../../widgets/Input.js" as ListNav
import "."
import QtQuick

// Warm light (hyprsunset) strength slider and schedule shortcut.
SubViewPage {
	id: root

	title: "Warm light"
	subtitle: "From " + Modes.nightStart + " to " + Modes.dayStart
	enabledState: Modes.nightLight
	tone: Theme.warning
	toggleKey: "W"
	onToggleRequested: Modes.toggleNightLight()

	Keys.onPressed: event => {
		var key = event.key;
		if (key === Qt.Key_H || key === Qt.Key_Left) {
			Modes.setNightLightKelvin(Math.min(Modes.nightLightWeakest, Modes.nightLightKelvin + 100));
		} else if (key === Qt.Key_L || key === Qt.Key_Right) {
			Modes.setNightLightKelvin(Math.max(Modes.nightLightStrongest, Modes.nightLightKelvin - 100));
		} else if (key === Qt.Key_Space || key === Qt.Key_W) {
			event.isAutoRepeat || Modes.toggleNightLight();
		} else if (key === Qt.Key_O) {
			event.isAutoRepeat || Panels.open("launcher", "settings", { section: "desktop", back: { panel: "actions", mode: "nightlight" } });
		} else if (ListNav.back(event)) {
			root.backRequested();
		} else {
			return;
		}
		event.accepted = true;
	}

	SliderRow {
		current: false
		icon: "moon"
		label: Modes.nightLightStrength + "%"
		ready: true
		muted: !Modes.nightLight
		tone: Theme.warning
		value: Modes.nightLightStrength
		iconInteractive: true
		onIconClicked: Modes.toggleNightLight()
		onScrubbed: v => Modes.setNightLightKelvin(Modes.kelvinFor(v))
		pageName: "Warm light schedule"
		onPageRequested: Panels.open("launcher", "settings", { section: "desktop", back: { panel: "actions", mode: "nightlight" } })
	}
}

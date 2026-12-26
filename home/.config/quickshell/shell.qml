import Quickshell
import Quickshell.Wayland
import QtQuick
import "views"
import "views/launcher"
import "widgets"

// Windows created later stack above earlier ones on the same layer.
ShellRoot {
	WallpaperView {}

	Variants {
		model: Quickshell.screens
		Bar {}
	}

	Variants {
		model: Quickshell.screens
		SpecialOverlay {}
	}

	// The drawers under the bar (Actions, Notifications, Weather) in one standby window.
	StandbyWindow {
		id: drawerWindow

		readonly property bool shown: Panels.drawers.includes(Panels.active)
		readonly property real level: Math.max(actions.progress, notifications.progress, weather.progress)

		open: !Panels.locked && (shown || level > 0)
		backdropOpacity: level
		backdropEnabled: shown
		onBackdropPressed: Panels.close()
		WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
		WlrLayershell.namespace: "quickshell"
		onShownChanged: {
			if (shown)
				screen = Panels.screen;
		}

		Item {
			width: drawerWindow.fullWidth
			height: drawerWindow.fullHeight

			ActionsDrawer { id: actions }
			NotificationCenter { id: notifications }
			WeatherView { id: weather }
		}
	}

	Launcher {}

	LookView {}

	PowerView {}

	RecordOverlay {}

	NotificationToasts {}

	Osd {}

	Variants {
		model: Quickshell.screens
		Screensaver {}
	}

	LockScreen {}

	HalIpc {}

	// Stops with the main thread, and systemd then restarts the shell (WatchdogSec=30).
	Timer {
		interval: 12000
		running: Quickshell.env("HAL_SANDBOX") !== "1"
		repeat: true
		onTriggered: Quickshell.execDetached(["systemd-notify", "WATCHDOG=1"])
	}
}

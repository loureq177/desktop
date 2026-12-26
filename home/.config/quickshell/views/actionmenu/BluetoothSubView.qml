import "../.."
import "."
import Quickshell.Bluetooth
import QtQuick

SubViewPage {
	id: root

	property bool panelOpen: false
	readonly property var btAdapter: System.btAdapter
	readonly property bool radioOn: System.btEnabled
	readonly property bool scanning: btAdapter?.discovering ?? false
	// Ahead of the page only with nothing connected: discovery can make headphones stutter.
	readonly property bool looking: radioOn && (visible || (panelOpen && System.btConnected.length === 0))
	// The device the name form is open for.
	property var renaming: null
	property bool pendingSawActive: false

	title: "Bluetooth"
	subtitle: radioOn && scanning ? "Scanning…" : ""
	enabledState: radioOn
	isScanning: scanning
	toggleKey: "B"
	fillHeight: true
	minHeight: 260
	maxHeight: 620
	onToggleRequested: System.toggleBt()

	// Paired devices first, connected on top, then nearby ones with a name of their own.
	// Populated while the drawer is open so switching to Bluetooth needs no delegate build.
	readonly property var items: {
		if (!visible && !panelOpen)
			return [];
		var paired = [];
		var nearby = [];
		for (const d of root.btAdapter?.devices?.values ?? []) {
			var isPaired = d.paired || d.connected;
			if (!isPaired && !d.deviceName)
				continue;
			var pct = System.btBattery(d);
			(isPaired ? paired : nearby).push({
				key: d.address,
				name: System.btName(d),
				device: d,
				icon: root.deviceIcon(d),
				connected: d.connected,
				saved: isPaired,
				state: d.state,
				pairing: d.pairing,
				detail: isPaired ? "" : "Ready to pair",
				dim: !isPaired,
				battery: pct >= 0 ? pct / 100 : -1
			});
		}
		paired.sort((a, b) => a.connected !== b.connected ? (a.connected ? -1 : 1) : a.name.localeCompare(b.name));
		nearby.sort((a, b) => a.name.localeCompare(b.name));
		return paired.concat(nearby);
	}

	// The action under way is over once the device is where it was headed, or fails back to Disconnected.
	onItemsChanged: {
		if (devices.pendingKey === "")
			return;
		var target = items.find(i => i.key === devices.pendingKey);
		if (!target
			|| (devices.pendingKind === "pair" && target.saved)
			|| (devices.pendingKind === "connect" && target.connected)
			|| (devices.pendingKind === "disconnect" && !target.connected)) {
			if (devices.pendingKind === "pair" && btAdapter)
				btAdapter.pairable = false;
			pendingSawActive = false;
			devices.clearPending();
			return;
		}
		var active = target.pairing
			|| target.state === BluetoothDeviceState.Connecting
			|| target.state === BluetoothDeviceState.Disconnecting;
		if (active) {
			pendingSawActive = true;
		} else if (pendingSawActive) {
			var failedKind = devices.pendingKind;
			if (failedKind === "pair" && btAdapter)
				btAdapter.pairable = false;
			pendingSawActive = false;
			devices.clearPending();
			devices.errorMessage = failedKind === "pair" ? "Pairing failed" : "Couldn't connect";
		}
	}

	readonly property var iconRules: [
		{ icon: "headphones", bluez: /head/, name: /airpods|px8|headphone|buds/ },
		{ icon: "speaker", bluez: /audio/, name: /charge|speaker|sound|jbl/ },
		{ icon: "mouse", bluez: /mouse/, name: /mouse/ },
		{ icon: "keyboard", bluez: /keyboard/, name: /keyboard/ },
		{ icon: "smartphone", bluez: /phone/, name: /phone/ },
		{ icon: "gamepad-2", bluez: /gamepad/, name: /controller/ }
	]

	function deviceIcon(d): string {
		var bluez = (d.icon || "").toLowerCase();
		var name = (d.name || d.deviceName || "").toLowerCase();
		return iconRules.find(r => r.bluez.test(bluez) || r.name.test(name))?.icon ?? "bluetooth";
	}

	function openRename(item): void {
		renaming = item;
		nameField.text = System.btName(item.device);
		nameField.selectAll();
		nameField.focusInput();
	}

	function closeRename(): void {
		renaming = null;
		devices.focusList();
	}

	// An empty one gives the device's own name back (BlueZ's alias).
	function saveRename(): void {
		renaming.device.name = nameField.text.trim();
		closeRename();
	}

	onLookingChanged: {
		if (btAdapter)
			btAdapter.discovering = looking;
	}
	onVisibleChanged: {
		if (visible) {
			devices.resetSelection();
		} else {
			if (renaming !== null)
				closeRename();
			if (btAdapter && devices.pendingKind !== "pair")
				btAdapter.pairable = false;
			devices.clearPending();
		}
	}
	Component.onDestruction: {
		if (btAdapter) {
			if (looking)
				btAdapter.discovering = false;
			btAdapter.pairable = false;
		}
	}

	DeviceList {
		id: devices
		title: root.title
		offIcon: "bluetooth-off"
		emptyText: "No devices in range"
		radioKey: Qt.Key_B
		radioOn: root.radioOn
		scanning: root.scanning
		items: root.items
		showError: root.renaming === null
		extraAction: ({
			icon: "pencil",
			key: Qt.Key_R,
			canShow: item => item.saved,
			run: item => root.openRename(item),
		})
		onRadioToggled: System.toggleBt()
		onBackRequested: root.backRequested()
		onActivated: item => {
			root.pendingSawActive = false;
			if (item.saved) {
				startPending(item.key, "connect", "Connecting…");
				item.device.connect();
			} else {
				startPending(item.key, "pair", "Pairing… confirm on device");
				if (root.btAdapter)
					root.btAdapter.pairable = true;
				item.device.pair();
			}
		}
		onDisconnectRequested: item => {
			root.pendingSawActive = false;
			startPending(item.key, "disconnect", "Disconnecting…");
			item.device.disconnect();
		}
		onForgetConfirmed: item => item.device.forget()
	}

	FormCard {
		id: nameCard
		visible: root.renaming !== null
		title: "New name for “" + (root.renaming?.name ?? "") + "”"
		acceptText: "Save"
		onAccepted: root.saveRename()
		onCancelled: root.closeRename()

		FormField {
			id: nameField
			onAccepted: root.saveRename()
		}
	}
}

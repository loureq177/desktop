pragma Singleton
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Io
import Quickshell.Networking
import QtQuick

// Hardware and radio state: memory, Wi-Fi/wired network, Bluetooth, and iGPU animation boost.
Singleton {
	id: root

	// --- Memory (/proc/meminfo every 5 s; -1 until read) ---------------------
	property int memoryPercent: -1

	Timer {
		interval: 5000
		running: true
		repeat: true
		triggeredOnStart: true
		onTriggered: meminfo.reload()
	}

	FileView {
		id: meminfo
		path: "/proc/meminfo"
		onLoaded: {
			var text = this.text();
			var total = Number((text.match(/MemTotal:\s+(\d+)/) || [0, 0])[1]);
			var avail = Number((text.match(/MemAvailable:\s+(\d+)/) || [0, 0])[1]);
			root.memoryPercent = total > 0 ? Math.round((total - avail) * 100 / total) : -1;
		}
	}

	// --- Bluetooth -----------------------------------------------------------
	readonly property var btAdapter: Bluetooth.defaultAdapter
	readonly property bool btEnabled: btAdapter?.enabled ?? false
	readonly property var btConnected: (btAdapter?.devices?.values ?? []).filter(d => d.connected)
	readonly property string btIcon: !btEnabled ? "bluetooth-off" : btConnected.length > 0 ? "bluetooth-connected" : "bluetooth"
	readonly property string btStatus: !btAdapter ? "No adapter"
		: !btEnabled ? ""
		: btConnected.length > 1 ? btConnected.length + " connected"
		: btConnected.length === 1 ? btName(btConnected[0])
		: "Not connected"

	function btName(d): string {
		return d.name || d.deviceName || d.address;
	}

	function toggleBt(): void {
		if (btAdapter)
			btAdapter.enabled = !btEnabled;
	}

	// --- Network (Wi-Fi and wired) -------------------------------------------
	readonly property var wifi: netDevice(DeviceType.Wifi)
	readonly property var wired: netDevice(DeviceType.Wired)
	readonly property bool wifiUp: wifi?.connected ?? false
	readonly property bool wiredUp: wired?.connected ?? false
	readonly property bool online: wifiUp || wiredUp
	readonly property bool wifiOn: Networking.wifiEnabled
	readonly property string netIcon: wifiUp ? "wifi" : wiredUp ? "ethernet-port" : "wifi-off"
	readonly property var wifiNetwork: (wifi?.networks?.values ?? []).find(n => n?.connected) ?? null
	readonly property string wifiStatus: !Networking.wifiHardwareEnabled ? "Blocked"
		: !Networking.wifiEnabled ? "Off"
		: wifiNetwork?.name || (wifiUp ? "On" : "No connection")
	readonly property int wifiSignal: Math.round(signalPercent(wifiNetwork)) || -1

	function netDevice(type): var {
		return Networking.devices.values.find(d => d.type === type) ?? null;
	}

	function signalPercent(net): real {
		var s = net?.signalStrength ?? 0;
		return s > 1 ? s : s * 100;
	}

	function signalIcon(strength: real): string {
		return strength >= 75 ? "wifi" : strength >= 50 ? "wifi-high" : strength >= 25 ? "wifi-low" : strength > 0 ? "wifi-zero" : "wifi-off";
	}

	function toggleWifi(): void {
		if (Networking.wifiHardwareEnabled)
			Networking.wifiEnabled = !Networking.wifiEnabled;
	}

	// --- AMD iGPU clock boost while panels animate on battery ----------------
	property var gpuHolders: ({})
	readonly property bool gpuBoostWanted: Battery.onBattery && Object.keys(gpuHolders).length > 0
	readonly property string drmCard: (Quickshell.env("AQ_DRM_DEVICES") || "/dev/dri/card0").split(":")[0].split("/").pop()

	function boostGpu(name: string, on: bool): void {
		if (!!gpuHolders[name] === on)
			return;
		var next = Object.assign({}, gpuHolders);
		if (on)
			next[name] = true;
		else
			delete next[name];
		gpuHolders = next;
	}

	onGpuBoostWantedChanged: gpuLevel.setText(gpuBoostWanted ? "high" : "auto")

	FileView {
		id: gpuLevel
		path: "/sys/class/drm/" + root.drmCard + "/device/power_dpm_force_performance_level"
		atomicWrites: false
		printErrors: false
		onLoaded: {
			if (!root.gpuBoostWanted && this.text().trim() === "high")
				setText("auto");
		}
	}
}

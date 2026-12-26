pragma Singleton
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Services.UPower
import QtQuick

// Hardware and radio state: memory, Wi-Fi/wired network, Bluetooth, and iGPU animation boost.
Singleton {
	id: root

	readonly property bool sandbox: Quickshell.env("HAL_SANDBOX") === "1"

	// --- Memory (/proc/meminfo: 5 s while Actions is open or RAM > 70%, 15 s idle) -
	property int memoryPercent: -1
	// Notify once at >= 90% RAM; re-arm once usage drops back to <= 80%.
	property bool memoryWarned: false
	readonly property int memoryWarnThreshold: 90
	readonly property int memoryRearmThreshold: 80

	Timer {
		interval: Panels.active === "actions" || root.memoryPercent > 70 ? 5000 : 15000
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

	onMemoryPercentChanged: root.warnHighMemory()

	function warnHighMemory(): void {
		if (root.memoryPercent < 0)
			return;
		if (root.memoryPercent <= root.memoryRearmThreshold) {
			root.memoryWarned = false;
			return;
		}
		if (root.memoryPercent >= root.memoryWarnThreshold && !root.memoryWarned) {
			root.memoryWarned = true;
			Quickshell.execDetached([
				"notify-send", "--app-name", "System", "-u", "critical", "-i", "dialog-warning",
				"High memory usage",
				root.memoryPercent + "% of RAM in use"
			]);
		}
	}

	// --- Bluetooth -----------------------------------------------------------
	readonly property var btAdapter: Bluetooth.defaultAdapter
	readonly property bool btEnabled: btAdapter?.enabled ?? false
	readonly property var btConnected: (btAdapter?.devices?.values ?? []).filter(d => d.connected)
	readonly property string btIcon: !btEnabled ? "bluetooth-off" : btConnected.length > 0 ? "bluetooth-connected" : "bluetooth"
	readonly property string btStatus: sandbox ? "Not connected"
		: !btAdapter ? "No adapter"
		: !btEnabled ? ""
		: btConnected.length > 1 ? btConnected.length + " connected"
		: btConnected.length === 1 ? btName(btConnected[0])
		: "Not connected"

	function btName(d): string {
		return d.name || d.deviceName || d.address;
	}

	// Battery level in 0..100 for a Bluetooth device (-1 if unknown): BlueZ Battery1 first,
	// falling back to a matching UPower peripheral (e.g. BLE HID mice/keyboards).
	function btBattery(d): int {
		if (!d)
			return -1;
		if (d.batteryAvailable && d.battery >= 0)
			return Math.round(d.battery * 100);
		var addr = String(d.address ?? "").toLowerCase();
		var name = btName(d).toLowerCase();
		for (const u of UPower.devices.values) {
			if (!u.isPresent || u.isLaptopBattery || u.percentage < 0)
				continue;
			var serial = String(u.serial ?? "").toLowerCase();
			var nativePath = String(u.nativePath ?? "").toLowerCase();
			var model = String(u.model ?? "").toLowerCase();
			if ((addr !== "" && (serial === addr || nativePath.includes(addr.replace(/:/g, "_"))))
				|| (name !== "" && model !== "" && model === name))
				return Math.round(u.percentage * 100);
		}
		return -1;
	}

	function toggleBt(): void {
		if (btAdapter)
			btAdapter.enabled = !btEnabled;
	}

	// --- Network (Wi-Fi and wired) -------------------------------------------
	readonly property var wifi: sandbox ? ({ connected: true }) : netDevice(DeviceType.Wifi)
	readonly property var wired: sandbox ? null : netDevice(DeviceType.Wired)
	readonly property bool wifiUp: sandbox ? true : (wifi?.connected ?? false)
	readonly property bool wiredUp: sandbox ? false : (wired?.connected ?? false)
	readonly property bool online: wifiUp || wiredUp
	readonly property bool wifiOn: sandbox ? true : Networking.wifiEnabled
	readonly property string netIcon: wifiUp ? "wifi" : wiredUp ? "ethernet-port" : !wifi ? "ethernet-port" : "wifi-off"
	readonly property var wifiNetwork: sandbox ? null : ((wifi?.networks?.values ?? []).find(n => n?.connected) ?? null)
	readonly property string wifiStatus: sandbox ? "Demo-WiFi"
		: !Networking.wifiHardwareEnabled ? "Blocked"
		: !Networking.wifiEnabled ? "Off"
		: wifiNetwork?.name || (wifiUp ? "On" : "No connection")
	readonly property int wifiSignal: sandbox ? 85 : (Math.round(signalPercent(wifiNetwork)) || -1)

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

	// --- AMD iGPU clock boost while panels animate ---------------------------
	// AMD APUs sit at ~400 MHz in "auto" DPM on both AC and battery, causing opening frames
	// of glass/blur animations to drop while clocks ramp. Hold "high" for 500 ms after the
	// last holder releases so back-to-back animations (e.g. drawer open -> subview) stay warm.
	property var gpuHolders: ({})
	property string gpuLevelPath: ""
	property bool gpuBoostActive: false
	readonly property bool gpuBoostWanted: Object.keys(gpuHolders).length > 0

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

	onGpuBoostWantedChanged: {
		if (gpuBoostWanted) {
			gpuCooldown.stop();
			gpuBoostActive = true;
		} else {
			gpuCooldown.restart();
		}
	}

	onGpuBoostActiveChanged: {
		if (gpuLevelPath !== "")
			gpuLevel.setText(gpuBoostActive ? "high" : "auto");
	}

	Timer {
		id: gpuCooldown
		interval: 500
		onTriggered: root.gpuBoostActive = false
	}

	// Resolve the rendering AMD card once: AQ_DRM_DEVICES may be unset (single GPU)
	// or a udev symlink (/dev/dri/amd-igpu), and simpledrm leaves the iGPU at card1.
	Process {
		id: findGpuLevel
		running: !root.sandbox
		command: [
			"sh", "-c",
			"first=\"${AQ_DRM_DEVICES%%:*}\"\n" +
			"if [ -n \"$first\" ] && resolved=$(readlink -f \"$first\" 2>/dev/null) && [ -n \"$resolved\" ]; then\n" +
			"  p=\"/sys/class/drm/${resolved##*/}/device/power_dpm_force_performance_level\"\n" +
			"  [ -w \"$p\" ] && { printf '%s\\n' \"$p\"; exit 0; }\n" +
			"fi\n" +
			"for p in /sys/class/drm/card[0-9]*/device/power_dpm_force_performance_level; do\n" +
			"  [ -w \"$p\" ] || continue\n" +
			"  [ -s \"${p%/*}/mem_info_vram_vendor\" ] && continue\n" +
			"  printf '%s\\n' \"$p\"; exit 0;\n" +
			"done\n" +
			"for p in /sys/class/drm/card[0-9]*/device/power_dpm_force_performance_level; do\n" +
			"  [ -w \"$p\" ] && { printf '%s\\n' \"$p\"; exit 0; }\n" +
			"done\n" +
			"exit 0\n"
		]
		stdout: StdioCollector {
			onStreamFinished: {
				var p = this.text.trim();
				if (p !== "")
					root.gpuLevelPath = p;
			}
		}
	}

	FileView {
		id: gpuLevel
		path: root.gpuLevelPath
		atomicWrites: false
		printErrors: false
		onLoaded: {
			if (root.gpuBoostActive)
				setText("high");
			else if (this.text().trim() === "high")
				setText("auto");
		}
	}
}

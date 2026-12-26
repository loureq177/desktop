import "../.."
import "../../widgets"
import "../../widgets/Input.js" as ListNav
import "."
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import QtQuick
import QtQuick.Layouts

SubViewPage {
	id: root

	property bool panelOpen: false
	readonly property var wifiDevice: System.wifi
	readonly property bool radioOn: Networking.wifiEnabled
	property bool scanning: false
	readonly property bool looking: panelOpen && radioOn
	// The network the password form is open for.
	property var promptItem: null
	// Signed in to with a username (WPA-Enterprise): `wifi join`, with a certificate from the home.
	readonly property bool enterprise: promptItem?.enterprise === true
	property var certFiles: []
	property int certPick: 0
	// The form's fields while the page is away (to fetch the certificate): it opens with them
	// again. Cancel or a sign-in drops them, and so do 10 minutes.
	property var draft: null
	readonly property string home: Quickshell.env("HOME")
	readonly property var certMatches: {
		var words = certField.text.trim().toLowerCase().split(/\s+/).filter(w => w !== "");
		return certFiles.filter(f => words.every(w => f.rel.toLowerCase().includes(w))).slice(0, 3);
	}
	// The saved network shown as a QR code, and where `wifi share` drew it.
	property var shareItem: null
	readonly property string shareFile: Quickshell.env("XDG_RUNTIME_DIR") + "/wifi-share.svg"
	readonly property bool prompting: promptItem !== null || shareItem !== null

	// Network extras (DNS presets, Tailscale, NetworkManager/external VPNs) via `network`.
	property var netStatus: ({ dns: { preset: "auto", servers: [], connection: "" }, tailscale: { installed: false, connected: false, ip: "" }, vpns: [] })
	property string netError: ""
	property double lastNetRefresh: 0
	readonly property bool hasWifi: root.wifiDevice !== null
	// Keyboard cursor inside the network extras card (-1 means focus is in DeviceList).
	property int extraRow: -1
	property int dnsIndex: 0
	readonly property var dnsPresets: [
		{ key: "auto", label: "Auto" },
		{ key: "cloudflare", label: "Cloudflare" },
		{ key: "quad9", label: "Quad9" },
		{ key: "mullvad", label: "Mullvad" },
		{ key: "google", label: "Google" }
	]
	readonly property var extraRows: {
		var rows = [{ kind: "dns" }];
		if (netStatus?.tailscale?.installed)
			rows.push({ kind: "tailscale" });
		for (const vpn of netStatus?.vpns ?? []) {
			if (vpn.source === "nm")
				rows.push({ kind: "vpn", vpn: vpn });
		}
		return rows;
	}
	readonly property string activeDnsLabel: {
		var p = netStatus?.dns?.preset ?? "auto";
		if (p === "auto")
			return "";
		var found = dnsPresets.find(x => x.key === p);
		return (found ? found.label : "Custom") + " DNS";
	}

	function syncDnsIndex(): void {
		var idx = dnsPresets.findIndex(x => x.key === (netStatus?.dns?.preset ?? "auto"));
		if (idx >= 0)
			dnsIndex = idx;
	}

	function enterExtras(row: int): void {
		if (extraRows.length === 0)
			return;
		extraRow = Math.max(0, Math.min(extraRows.length - 1, row));
		if (extraRow === 0)
			syncDnsIndex();
		netCard.forceActiveFocus();
	}

	function enterDevices(): void {
		if (!hasWifi)
			return;
		extraRow = -1;
		devices.focusList();
	}

	function refreshNetStatus(): void {
		lastNetRefresh = Date.now();
		netStatusRun.run([Commands.libexec + "network", "status"]);
	}

	function runNetAction(argv: var): void {
		netError = "";
		netActionRun.run([Commands.libexec + "network"].concat(argv));
	}

	title: "Network"
	subtitle: hasWifi && radioOn && scanning ? "Scanning…"
		: [activeDnsLabel, netStatus?.tailscale?.connected ? "Tailscale" : ""].filter(s => s !== "").join(" · ")
	enabledState: radioOn
	isScanning: hasWifi && scanning
	showToggle: hasWifi
	toggleKey: "W"
	fillHeight: hasWifi
	minHeight: hasWifi ? 320 : 0
	maxHeight: 660
	onToggleRequested: Networking.wifiEnabled = !Networking.wifiEnabled

	// One row per name: the connected access point, else the strongest.
	// Populated while the drawer is open so clicking Network swaps in instantly without
	// building delegates or resizing the card mid-transition; empty once the drawer closes.
	readonly property var items: {
		if (!visible && !panelOpen)
			return [];
		var byName = {};
		for (const net of root.wifiDevice?.networks?.values ?? []) {
			if (!net || !net.name || net.name.trim() === "")
				continue;
			var strength = System.signalPercent(net);
			var best = byName[net.name];
			if (best && (best.connected || (!net.connected && best.strength >= strength)))
				continue;
			byName[net.name] = {
				key: net.name,
				name: net.name,
				net: net,
				strength: strength,
				icon: strength > 0 ? System.signalIcon(strength) : "wifi-zero",
				iconBase: "wifi",
				connected: net.connected,
				saved: net.known,
				detail: net.known ? "Saved" : "",
				level: net.connected && strength > 0 ? Math.round(strength) + "%" : "",
				dim: strength < 50,
				share: net.known && [WifiSecurityType.Wpa2Psk, WifiSecurityType.WpaPsk, WifiSecurityType.Sae, WifiSecurityType.Open, WifiSecurityType.Owe].includes(net.security),
				secured: net.security !== WifiSecurityType.Open && net.security !== WifiSecurityType.Unknown,
				enterprise: [WifiSecurityType.Wpa2Eap, WifiSecurityType.WpaEap, WifiSecurityType.Wpa3SuiteB192].includes(net.security),
				battery: -1
			};
		}
		return Object.values(byName).sort((a, b) => {
			if (a.connected !== b.connected)
				return a.connected ? -1 : 1;
			if (a.saved !== b.saved)
				return a.saved ? -1 : 1;
			return b.strength - a.strength;
		});
	}

	onItemsChanged: {
		var connected = items.find(i => i.connected);
		if (connected && connected.key === devices.pendingKey)
			devices.clearPending();
		if (connected && promptItem && connected.key === promptItem.key)
			closePrompt();
		if (draft && !promptItem && items.some(i => i.key === draft.key))
			Qt.callLater(() => {
				var item = items.find(i => i.key === draft?.key);
				if (item && !promptItem && visible)
					openPrompt(item);
			});
	}

	function connect(item): void {
		if (promptItem && promptItem.key !== item.key)
			closePrompt();
		devices.startPending(item.key, "connect", "Connecting…");
		item.net.connect();
	}

	function openShare(item): void {
		closePrompt();
		shareItem = item;
		qrImage.source = "";
		devices.errorMessage = "";
		shareRun.run([Commands.libexec + "wifi", "share", item.name, shareFile]);
		shareCard.forceActiveFocus();
	}

	function closeShare(): void {
		if (shareItem === null)
			return;
		shareRun.cancel();
		shareItem = null;
		qrImage.source = "";
		devices.errorMessage = "";
		Quickshell.execDetached(["rm", "-f", shareFile]);
		devices.focusList();
	}

	function openPrompt(item): void {
		closeShare();
		devices.clearPending();
		devices.errorMessage = "";
		for (const f of [userField, passField, certField]) {
			f.text = "";
			f.shown = false;
		}
		certPick = 0;
		var kept = draft?.key === item.key ? draft : null;
		draft = null;
		if (kept) {
			userField.text = kept.user;
			passField.text = kept.pass;
			certField.text = kept.cert;
		}
		promptItem = item;
		if (item.enterprise && !certFind.running)
			certFind.running = true;
		var fields = item.enterprise ? [userField, passField, certField] : [passField];
		(fields.find(f => f.text === "") ?? fields[fields.length - 1]).focusInput();
	}

	function closePrompt(): void {
		joinRun.cancel();
		draft = null;
		promptItem = null;
		devices.errorMessage = "";
		devices.clearPending();
		for (const f of [userField, passField, certField])
			f.text = "";
		devices.focusList();
	}

	function said(text: string, script: string): string {
		var t = text.trim().replace(new RegExp("^" + script + ": "), "");
		return t.charAt(0).toUpperCase() + t.slice(1);
	}

	function certPath(): string {
		var t = certField.text.trim();
		if (t.startsWith("~/"))
			return home + t.slice(1);
		if (t.startsWith("/"))
			return t;
		return t === "" ? "" : (certMatches[certPick]?.full ?? "");
	}

	function submitPassword(): void {
		if (!promptItem || !devices.canRetry(promptItem))
			return;
		if (!enterprise) {
			if (passField.text.trim() === "") {
				passField.focusInput();
				return;
			}
			devices.startPending(promptItem.key, "connect", "Connecting…");
			promptItem.net.connectWithPsk(passField.text);
			passField.focusInput();
			return;
		}
		var empty = [userField, passField].find(f => f.text.trim() === "");
		if (empty) {
			empty.focusInput();
			return;
		}
		var cert = certPath();
		if (cert === "") {
			devices.errorMessage = "Pick the network's certificate";
			certField.focusInput();
			return;
		}
		if (joinRun.busy)
			return;
		devices.errorMessage = "";
		devices.startPending(promptItem.key, "signin", "Signing in…");
		joinRun.run([Commands.libexec + "wifi", "join", promptItem.name, userField.text.trim(), cert], {
			stdin: passField.text + "\n",
		});
	}

	function nextField(back: bool): void {
		var fields = enterprise ? [userField, passField, certField] : [passField];
		var at = fields.findIndex(f => f.focused);
		if (!back && fields[at] === certField && certMatches.length > 0 && certPath() !== certMatches[certPick].full) {
			certField.text = certMatches[certPick].rel;
			certPick = 0;
			return;
		}
		var next = at < 0 ? 0 : (at + (back ? fields.length - 1 : 1)) % fields.length;
		fields[next].focusInput();
	}

	onPanelOpenChanged: {
		if (panelOpen)
			refreshNetStatus();
	}
	onLookingChanged: {
		if (wifiDevice)
			wifiDevice.scannerEnabled = looking;
		if (!looking)
			return;
		scanning = true;
		Quickshell.execDetached(["nmcli", "device", "wifi", "rescan"]);
		scanTimer.restart();
	}
	onVisibleChanged: {
		if (visible) {
			devices.resetSelection();
			netError = "";
			syncDnsIndex();
			if (Date.now() - lastNetRefresh > 2000)
				refreshNetStatus();
			if (hasWifi) {
				extraRow = -1;
				Qt.callLater(() => devices.focusList());
			} else {
				extraRow = 0;
				Qt.callLater(() => netCard.forceActiveFocus());
			}
			return;
		}
		if (promptItem !== null) {
			var kept = { key: promptItem.key, user: userField.text, pass: passField.text, cert: certField.text };
			closePrompt();
			if (kept.user + kept.pass + kept.cert !== "") {
				draft = kept;
				draftTimer.restart();
			}
		}
		closeShare();
		devices.clearPending();
	}
	Component.onDestruction: {
		if (looking && wifiDevice)
			wifiDevice.scannerEnabled = false;
		if (shareItem !== null)
			Quickshell.execDetached(["rm", "-f", shareFile]);
	}

	Timer {
		id: draftTimer
		interval: 600000
		onTriggered: root.draft = null
	}

	Timer {
		id: scanTimer
		interval: 3000
		onTriggered: root.scanning = false
	}

	Process {
		id: certFind
		command: ["fd", "--type", "f", "-e", "pem", "-e", "crt", "-e", "cer", "-e", "der", "--max-results", "300", ".", root.home]
		stdout: StdioCollector {
			onStreamFinished: {
				var prefix = root.home + "/";
				root.certFiles = this.text.split("\n").filter(l => l !== "").map(full => ({
					full: full,
					rel: "~/" + (full.startsWith(prefix) ? full.slice(prefix.length) : full)
				})).sort((a, b) => a.rel.split("/").length - b.rel.split("/").length || a.rel.localeCompare(b.rel));
			}
		}
	}

	CommandRunner {
		id: joinRun
		mode: "replace"
		onFinished: (code, out, err) => {
			devices.clearPending();
			if (code === 0)
				root.closePrompt();
			else
				devices.errorMessage = root.said(err, "wifi") || "Couldn't sign in";
		}
	}

	CommandRunner {
		id: shareRun
		mode: "replace"
		onFinished: (code, out, err) => {
			if (root.shareItem === null)
				return;
			if (code === 0)
				qrImage.source = "file://" + root.shareFile;
			else
				devices.errorMessage = root.said(err, "wifi") || "Couldn't make the code";
		}
	}

	CommandRunner {
		id: netStatusRun
		mode: "replace"
		onFinished: (code, out) => {
			if (code !== 0 || out.trim() === "")
				return;
			try {
				root.netStatus = JSON.parse(out);
				if (root.extraRow >= root.extraRows.length)
					root.extraRow = root.extraRows.length - 1;
				root.syncDnsIndex();
			} catch (e) {
				root.netError = "Could not read network status";
			}
		}
	}

	CommandRunner {
		id: netActionRun
		mode: "queue"
		onFinished: (code, out, err) => {
			if (code !== 0)
				root.netError = root.said(err || out, "network") || "Network action failed";
			root.refreshNetStatus();
		}
	}

	// DNS presets, Tailscale, and provider-agnostic VPNs (hidden while password/QR card is open).
	Rectangle {
		id: netCard
		visible: !root.prompting
		Layout.fillWidth: true
		implicitHeight: netCol.implicitHeight + 20
		radius: Theme.roundingElement
		color: Theme.raised
		border.color: Theme.tileBorder
		border.width: Theme.hairline

		Keys.onPressed: event => {
			var cur = root.extraRows[root.extraRow] ?? null;
			var key = event.key;
			if (key === Qt.Key_Up || key === Qt.Key_K) {
				if (root.extraRow > 0)
					root.extraRow--;
			} else if (key === Qt.Key_Down || key === Qt.Key_J) {
				if (root.extraRow < root.extraRows.length - 1)
					root.extraRow++;
				else if (root.hasWifi)
					root.enterDevices();
			} else if (key === Qt.Key_Tab || key === Qt.Key_Backtab) {
				if (root.hasWifi)
					root.enterDevices();
			} else if (key === Qt.Key_Left || key === Qt.Key_H) {
				if (cur?.kind === "dns")
					root.dnsIndex = (root.dnsIndex + root.dnsPresets.length - 1) % root.dnsPresets.length;
				else
					root.backRequested();
			} else if (key === Qt.Key_Right || key === Qt.Key_L) {
				if (cur?.kind === "dns")
					root.dnsIndex = (root.dnsIndex + 1) % root.dnsPresets.length;
				else if (cur?.kind === "tailscale" && !event.isAutoRepeat)
					Quickshell.execDetached([Commands.libexec + "network", "tailscale", "admin"]);
			} else if (key === Qt.Key_O) {
				if (cur?.kind === "tailscale" && !event.isAutoRepeat)
					Quickshell.execDetached([Commands.libexec + "network", "tailscale", "admin"]);
			} else if (key === Qt.Key_Return || key === Qt.Key_Enter || key === Qt.Key_Space) {
				if (event.isAutoRepeat || !cur) {
					event.accepted = true;
					return;
				}
				if (cur.kind === "dns" && System.online && !netActionRun.busy)
					root.runNetAction(["dns", root.dnsPresets[root.dnsIndex].key]);
				else if (cur.kind === "tailscale" && !netActionRun.busy)
					root.runNetAction(["tailscale", "toggle"]);
				else if (cur.kind === "vpn" && !netActionRun.busy)
					root.runNetAction(["vpn", "toggle", cur.vpn.id]);
			} else if (key === Qt.Key_W && root.hasWifi) {
				event.isAutoRepeat || (Networking.wifiEnabled = !Networking.wifiEnabled);
			} else if (ListNav.back(event)) {
				root.backRequested();
			} else {
				return;
			}
			event.accepted = true;
		}

		ColumnLayout {
			id: netCol
			anchors.fill: parent
			anchors.margins: 10
			spacing: 8

			// DNS presets row.
			ColumnLayout {
				Layout.fillWidth: true
				spacing: 6

				RowLayout {
					Layout.fillWidth: true
					spacing: 6

					LineIcon {
						name: "globe"
						size: 14
						color: (root.netStatus?.dns?.preset ?? "auto") !== "auto" || root.extraRow === 0 ? Theme.accentBlue : Theme.textDim
					}

					StyledText {
						text: "DNS"
						font.pixelSize: Theme.fontSizeSmall
						font.bold: true
						color: root.extraRow === 0 ? Theme.textStrong : Theme.textMain
					}

					Item {
						Layout.fillWidth: true
					}

					StyledText {
						readonly property var servers: root.netStatus?.dns?.servers ?? []
						text: !System.online ? "Offline" : servers.length > 0 ? servers.slice(0, 2).join(" · ") : "Auto"
						tabular: true
						font.pixelSize: Theme.fontSizeTiny
						color: Theme.textDim
						elide: Text.ElideRight
					}
				}

				RowLayout {
					Layout.fillWidth: true
					spacing: 4

					Repeater {
						model: root.dnsPresets

						delegate: Rectangle {
							id: dnsBtn
							required property var modelData
							required property int index
							readonly property bool active: (root.netStatus?.dns?.preset ?? "auto") === modelData.key
							readonly property bool focused: root.extraRow === 0 && root.dnsIndex === index
							readonly property bool canUse: System.online && !netActionRun.busy

							Layout.fillWidth: true
							Layout.preferredHeight: Theme.controlHeightSmall + 4
							radius: Theme.roundingSubtle
							color: dnsBtn.active ? Theme.tint(Theme.accentBlue) : (dnsArea.containsMouse && dnsBtn.canUse) || dnsBtn.focused ? Theme.hoverBg : "transparent"
							border.color: dnsBtn.focused ? Theme.accentBlue : dnsBtn.active ? Theme.tintBorder(Theme.accentBlue) : Theme.tileBorder
							border.width: dnsBtn.focused ? Theme.borderSize : Theme.hairline
							opacity: System.online ? 1 : 0.45

							Behavior on color { ColorAnimation { duration: Theme.animFast } }

							StyledText {
								anchors.centerIn: parent
								width: parent.width - 8
								horizontalAlignment: Text.AlignHCenter
								text: dnsBtn.modelData.label
								font.pixelSize: Theme.fontSizeTiny
								font.bold: dnsBtn.active || dnsBtn.focused
								color: dnsBtn.active ? Theme.accentBlue : (dnsArea.containsMouse && dnsBtn.canUse) || dnsBtn.focused ? Theme.textMain : Theme.textDim
								elide: Text.ElideRight
							}

							MouseArea {
								id: dnsArea
								anchors.fill: parent
								enabled: dnsBtn.canUse
								hoverEnabled: true
								cursorShape: Qt.PointingHandCursor
								onEntered: {
									root.dnsIndex = dnsBtn.index;
									root.extraRow = 0;
								}
								onClicked: {
									root.dnsIndex = dnsBtn.index;
									root.runNetAction(["dns", dnsBtn.modelData.key]);
								}
							}
						}
					}
				}
			}

			// Tailscale row (only shown when Tailscale is installed).
			Rectangle {
				visible: !!root.netStatus?.tailscale?.installed
				Layout.fillWidth: true
				Layout.preferredHeight: 1
				color: Theme.tileBorder
			}

			Rectangle {
				id: tsRow
				visible: !!root.netStatus?.tailscale?.installed
				Layout.fillWidth: true
				implicitHeight: tsLayout.implicitHeight + 8
				radius: Theme.roundingSubtle
				color: "transparent"
				readonly property bool tsOn: !!root.netStatus?.tailscale?.connected
				readonly property int myRow: root.extraRows.findIndex(r => r.kind === "tailscale")
				readonly property bool selected: root.extraRow >= 0 && root.extraRow === myRow

				ListHighlight {
					selected: tsRow.selected
				}

				RowLayout {
					id: tsLayout
					anchors.fill: parent
					anchors.leftMargin: 6
					anchors.rightMargin: 6
					spacing: 8

					LineIcon {
						name: "shield"
						size: 16
						color: tsRow.tsOn ? Theme.accentBlue : Theme.textDim
					}

					ColumnLayout {
						Layout.fillWidth: true
						spacing: 0

						StyledText {
							Layout.fillWidth: true
							text: "Tailscale"
							font.pixelSize: Theme.fontSizeSmall
							font.bold: true
							elide: Text.ElideRight
						}

						StyledText {
							Layout.fillWidth: true
							readonly property string ip: root.netStatus?.tailscale?.ip ?? ""
							text: tsRow.tsOn ? (ip !== "" ? ip : "Connected") : "Disconnected"
							tabular: true
							font.pixelSize: Theme.fontSizeTiny
							color: tsRow.tsOn ? Theme.accentBlue : Theme.textDim
							elide: Text.ElideRight
						}
					}

					HotkeyHint {
						visible: tsRow.selected
						key: "O"
						lit: true
					}

					TextButton {
						text: "Admin"
						subtle: true
						implicitHeight: Theme.controlHeightSmall + 2
						onClicked: Quickshell.execDetached([Commands.libexec + "network", "tailscale", "admin"])
					}

					Toggle {
						on: tsRow.tsOn
						interactive: !netActionRun.busy
						onToggled: root.runNetAction(["tailscale", "toggle"])
					}
				}
			}

			// Provider-agnostic VPN rows (NetworkManager VPN/WireGuard + active external tunnels).
			Rectangle {
				visible: (root.netStatus?.vpns ?? []).length > 0
				Layout.fillWidth: true
				Layout.preferredHeight: 1
				color: Theme.tileBorder
			}

			Repeater {
				model: root.netStatus?.vpns ?? []

				delegate: Rectangle {
					id: vpnRow
					required property var modelData
					Layout.fillWidth: true
					implicitHeight: vpnLayout.implicitHeight + 8
					radius: Theme.roundingSubtle
					color: "transparent"
					readonly property int myRow: modelData.source === "nm" ? root.extraRows.findIndex(r => r.kind === "vpn" && r.vpn.id === modelData.id) : -1
					readonly property bool selected: root.extraRow >= 0 && root.extraRow === myRow

					ListHighlight {
						selected: vpnRow.selected
					}

					RowLayout {
						id: vpnLayout
						anchors.fill: parent
						anchors.leftMargin: 6
						anchors.rightMargin: 6
						spacing: 8

						LineIcon {
							name: "lock"
							size: 15
							color: vpnRow.modelData.active ? Theme.accentGreen : Theme.textDim
						}

						ColumnLayout {
							Layout.fillWidth: true
							spacing: 0

							StyledText {
								Layout.fillWidth: true
								text: vpnRow.modelData.name
								font.pixelSize: Theme.fontSizeSmall
								font.bold: true
								elide: Text.ElideRight
							}

							StyledText {
								text: vpnRow.modelData.type + (vpnRow.modelData.source === "external" ? " · active" : vpnRow.modelData.active ? " · connected" : "")
								font.pixelSize: Theme.fontSizeTiny
								color: vpnRow.modelData.active ? Theme.accentGreen : Theme.textDim
							}
						}

						Toggle {
							visible: vpnRow.modelData.source === "nm"
							on: !!vpnRow.modelData.active
							tone: Theme.accentGreen
							interactive: !netActionRun.busy
							onToggled: root.runNetAction(["vpn", "toggle", vpnRow.modelData.id])
						}

						StyledText {
							visible: vpnRow.modelData.source !== "nm"
							text: "On"
							font.pixelSize: Theme.fontSizeTiny
							font.bold: true
							color: Theme.accentGreen
						}
					}
				}
			}

			ErrorBanner {
				visible: root.netError !== ""
				Layout.fillWidth: true
				message: root.netError
			}
		}
	}

	DeviceList {
		id: devices
		visible: root.hasWifi
		title: "Wi-Fi"
		offIcon: "wifi-off"
		emptyText: "No networks in range"
		radioKey: Qt.Key_W
		radioOn: root.radioOn
		scanning: root.scanning
		items: root.items
		showError: !root.prompting
		hasAbove: !root.prompting && root.extraRows.length > 0
		listActive: root.extraRow < 0
		pendingTimeout: root.enterprise ? 120000 : 15000
		extraAction: ({
			icon: "qr-code",
			key: Qt.Key_S,
			canShow: item => item.share === true,
			run: item => root.openShare(item),
		})
		onEscapeTop: root.enterExtras(root.extraRows.length - 1)
		onRadioToggled: Networking.wifiEnabled = !Networking.wifiEnabled
		onBackRequested: root.backRequested()
		onActivated: item => {
			root.extraRow = -1;
			if (item.saved || !item.secured)
				root.connect(item);
			else
				root.openPrompt(item);
		}
		onDisconnectRequested: item => {
			if (root.promptItem && root.promptItem.key === item.key)
				root.closePrompt();
			clearPending();
			item.net.disconnect();
		}
		onForgetConfirmed: item => {
			if (root.promptItem && root.promptItem.key === item.key)
				root.closePrompt();
			item.net.forget();
		}
		onTimedOut: {
			joinRun.cancel();
			if (root.promptItem !== null)
				passField.focusInput();
		}
	}

	FormCard {
		id: shareCard
		visible: root.shareItem !== null
		title: "Share “" + (root.shareItem?.name ?? "") + "”"
		cancelText: "Close"
		onCancelled: root.closeShare()
		Keys.onPressed: event => {
			if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_S) {
				root.closeShare();
				event.accepted = true;
			}
		}

		Item {
			Layout.fillWidth: true
			implicitHeight: 188
			visible: devices.errorMessage === ""

			Rectangle {
				anchors.horizontalCenter: parent.horizontalCenter
				width: 188
				height: 188
				radius: Theme.roundingElement
				color: Theme.textStrong

				Image {
					id: qrImage
					anchors.fill: parent
					anchors.margins: 6
					sourceSize: Qt.size(176, 176)
					fillMode: Image.PreserveAspectFit
					smooth: false
					cache: false
				}
			}
		}

		ErrorBanner {
			visible: devices.errorMessage !== ""
			Layout.fillWidth: true
			message: devices.errorMessage
		}
	}

	FormCard {
		id: passwordCard
		visible: root.promptItem !== null
		title: (root.enterprise ? "Sign in to “" : "Enter password for “") + (root.promptItem?.name ?? "") + "”"
		busy: devices.isPending(root.promptItem)
		acceptText: busy ? (root.enterprise ? "Signing in…" : "Connecting…") : (root.enterprise ? "Sign in" : "Connect")
		onAccepted: root.submitPassword()
		onCancelled: root.closePrompt()
		Keys.onPressed: event => {
			if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
				root.nextField(event.key === Qt.Key_Backtab);
			} else if ((event.key === Qt.Key_Down || event.key === Qt.Key_Up) && certField.focused) {
				root.certPick = Math.max(0, Math.min(root.certMatches.length - 1, root.certPick + (event.key === Qt.Key_Down ? 1 : -1)));
			} else {
				return;
			}
			event.accepted = true;
		}

		StyledText {
			visible: root.enterprise
			Layout.fillWidth: true
			text: "The method (PEAP or TTLS) is found automatically"
			font.pixelSize: Theme.fontSizeTiny
			color: Theme.textDim
			wrapMode: Text.Wrap
		}

		FormField {
			id: userField
			visible: root.enterprise
			placeholder: "Username…"
			onAccepted: root.submitPassword()
			onTextChanged: {
				devices.errorMessage = "";
				if (devices.isPending(root.promptItem))
					devices.clearPending();
			}
		}

		FormField {
			id: passField
			secret: true
			placeholder: root.enterprise ? "Password…" : "Wi-Fi password…"
			onAccepted: root.submitPassword()
			onTextChanged: {
				devices.errorMessage = "";
				if (devices.isPending(root.promptItem))
					devices.clearPending();
			}
		}

		FormField {
			id: certField
			visible: root.enterprise
			placeholder: "The network's certificate: type to find it…"
			onAccepted: root.submitPassword()
			onTextChanged: {
				root.certPick = 0;
				devices.errorMessage = "";
			}
		}

		Column {
			Layout.fillWidth: true
			visible: root.enterprise && certField.focused
			spacing: 2

			Repeater {
				model: root.certMatches

				delegate: Rectangle {
					required property var modelData
					required property int index
					width: parent.width
					height: 24
					radius: Theme.roundingSubtle
					color: index === root.certPick ? Theme.selectionBg : "transparent"

					StyledText {
						anchors.left: parent.left
						anchors.leftMargin: 8
						anchors.right: parent.right
						anchors.verticalCenter: parent.verticalCenter
						text: modelData.rel
						font.pixelSize: Theme.fontSizeTiny
						color: index === root.certPick ? Theme.textMain : Theme.textDim
						elide: Text.ElideMiddle
					}

					MouseArea {
						anchors.fill: parent
						cursorShape: Qt.PointingHandCursor
						onClicked: {
							certField.text = modelData.rel;
							certField.focusInput();
						}
					}
				}
			}

			StyledText {
				visible: root.certMatches.length === 0
				width: parent.width
				text: root.certFiles.length === 0 ? "No certificate in your home: the network's page has it (.pem, .crt)" : "No certificate matches"
				font.pixelSize: Theme.fontSizeTiny
				color: Theme.textDim
				wrapMode: Text.Wrap
			}
		}

		StyledText {
			visible: devices.errorMessage !== "" || passwordCard.busy
			Layout.fillWidth: true
			text: devices.errorMessage !== "" ? devices.errorMessage : devices.pendingStatus
			font.pixelSize: Theme.fontSizeTiny
			color: devices.errorMessage !== "" ? Theme.critical : Theme.warning
			wrapMode: Text.Wrap
		}
	}
}

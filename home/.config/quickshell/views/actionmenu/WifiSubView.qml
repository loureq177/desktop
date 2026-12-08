import "../.."
import "../../widgets"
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

	title: "Wi-Fi"
	subtitle: radioOn && scanning ? "Scanning…" : ""
	enabledState: radioOn
	isScanning: scanning
	toggleKey: "W"
	fillHeight: true
	minHeight: 260
	maxHeight: 620
	onToggleRequested: Networking.wifiEnabled = !Networking.wifiEnabled

	// One row per name: the connected access point, else the strongest.
	// Only while shown: each signal reading would remake the hidden list (every few seconds).
	readonly property var items: {
		if (!visible)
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
		shareRun.run([Commands.bin + "wifi", "share", item.name, shareFile]);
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
		if (!promptItem || devices.isPending(promptItem))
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
		joinRun.run([Commands.bin + "wifi", "join", promptItem.name, userField.text.trim(), cert], {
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
		fields[(at + (back ? fields.length - 1 : 1)) % fields.length].focusInput();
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

	DeviceList {
		id: devices
		title: root.title
		offIcon: "wifi-off"
		emptyText: "No networks in range"
		radioKey: Qt.Key_W
		radioOn: root.radioOn
		scanning: root.scanning
		items: root.items
		showError: !root.prompting
		pendingTimeout: root.enterprise ? 120000 : 15000
		extraAction: ({
			icon: "qr-code",
			key: Qt.Key_S,
			canShow: item => item.share === true,
			run: item => root.openShare(item),
		})
		onRadioToggled: Networking.wifiEnabled = !Networking.wifiEnabled
		onBackRequested: root.backRequested()
		onActivated: item => {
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

		StyledText {
			visible: devices.errorMessage !== ""
			Layout.fillWidth: true
			text: devices.errorMessage
			mono: true
			font.pixelSize: Theme.fontSizeTiny
			color: Theme.critical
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
		}

		FormField {
			id: passField
			secret: true
			placeholder: root.enterprise ? "Password…" : "Wi-Fi password…"
			onAccepted: root.submitPassword()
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
						mono: true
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
			mono: true
			font.pixelSize: Theme.fontSizeTiny
			color: devices.errorMessage !== "" ? Theme.critical : Theme.warning
			wrapMode: Text.Wrap
		}
	}
}

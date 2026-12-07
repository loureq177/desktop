import "../.."
import "../../widgets"
import "."
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import QtQuick
import QtQuick.Layouts

DeviceList {
	id: root

	readonly property var wifiDevice: System.wifi
	// The network the password form is open for.
	property var promptItem: null
	// Signed in to with a username (WPA-Enterprise): `wifi join`, with a certificate from the home.
	readonly property bool enterprise: promptItem?.enterprise === true
	property var certFiles: []
	property int certPick: 0
	property string joinSecret: ""
	// The form's fields while the page is away (to fetch the certificate): it opens with them
	// again. Cancel or a sign-in drops them, and so do 10 minutes.
	property var draft: null
	readonly property string home: Quickshell.env("HOME")
	// The certificates whose path has every word typed, the shallow ones first.
	readonly property var certMatches: {
		var words = certField.text.trim().toLowerCase().split(/\s+/).filter(w => w !== "");
		return certFiles.filter(f => words.every(w => f.rel.toLowerCase().includes(w))).slice(0, 3);
	}
	// The saved network shown as a QR code, and where `wifi share` drew it.
	property var shareItem: null
	readonly property string shareFile: Quickshell.env("XDG_RUNTIME_DIR") + "/wifi-share.svg"

	title: "Wi-Fi"
	subtitle: radioOn && scanning ? "Scanning…" : ""
	offIcon: "wifi-off"
	emptyText: "No networks in range"
	radioKey: Qt.Key_W
	radioOn: Networking.wifiEnabled
	prompting: promptItem !== null || shareItem !== null
	shareable: true
	extraHeight: promptItem !== null ? passwordCard.implicitHeight + 12 : shareItem !== null ? shareCard.implicitHeight + 12 : 0
	// Up to three sign-ins, each waiting for its answer.
	pendingTimeout: enterprise ? 120000 : 15000

	// One row per name: the connected access point, else the strongest.
	// Only while shown: each signal reading would remake the hidden list (every few seconds).
	items: {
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
				// Not "wifi-off" for a network not measured yet: that reads as the radio off.
				icon: strength > 0 ? System.signalIcon(strength) : "wifi-zero",
				// The whole fan faint behind the level: a weak one is a dot otherwise.
				iconBase: "wifi",
				connected: net.connected,
				saved: net.known,
				detail: net.known ? "Saved" : "",
				// The bars say the rest's.
				level: net.connected && strength > 0 ? Math.round(strength) + "%" : "",
				dim: strength < 50,
				// One password, or none: what a phone's camera can join from.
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
		if (connected && connected.key === pendingKey)
			clearPending();
		if (connected && promptItem && connected.key === promptItem.key)
			closePrompt();
		// After the page's own focus on showing, or that would take the field's.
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
		startPending(item.key, "Connecting…");
		item.net.connect();
	}

	property int shareGen: 0
	property var sharePending: null
	property int joinGen: 0

	function startShare(item): void {
		if (shareRun.running) {
			sharePending = item;
			return;
		}
		shareRun.gen = shareGen;
		shareRun.command = [Commands.bin + "wifi", "share", item.name, shareFile];
		shareRun.running = true;
	}

	function openShare(item): void {
		closePrompt();
		shareGen++;
		shareItem = item;
		qrImage.source = "";
		errorMessage = "";
		startShare(item);
		// Its keys reach the page's handler, not the list's Enter.
		shareCard.forceActiveFocus();
	}

	function closeShare(): void {
		if (shareItem === null)
			return;
		shareGen++;
		sharePending = null;
		shareItem = null;
		qrImage.source = "";
		errorMessage = "";
		// The code holds the password.
		Quickshell.execDetached(["rm", "-f", shareFile]);
		focusList();
	}

	function openPrompt(item): void {
		closeShare();
		clearPending();
		errorMessage = "";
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
		(fields.find(f => f.text === "") ?? fields[fields.length - 1]).input.forceActiveFocus();
	}

	function closePrompt(): void {
		joinGen++;
		if (joinRun.running)
			joinRun.running = false;
		joinSecret = "";
		draft = null;
		promptItem = null;
		errorMessage = "";
		clearPending();
		for (const f of [userField, passField, certField])
			f.text = "";
		focusList();
	}

	// A script's error as a sentence: its name off the front.
	function said(text: string, script: string): string {
		var t = text.trim().replace(new RegExp("^" + script + ": "), "");
		return t.charAt(0).toUpperCase() + t.slice(1);
	}

	// A path typed as it is (~ for the home), else the match picked under the field.
	function certPath(): string {
		var t = certField.text.trim();
		if (t.startsWith("~/"))
			return home + t.slice(1);
		if (t.startsWith("/"))
			return t;
		return t === "" ? "" : (certMatches[certPick]?.full ?? "");
	}

	function submitPassword(): void {
		if (!promptItem || isPending(promptItem))
			return;
		if (!enterprise) {
			if (passField.text.trim() === "") {
				passField.input.forceActiveFocus();
				return;
			}
			startPending(promptItem.key, "Connecting…");
			promptItem.net.connectWithPsk(passField.text);
			passField.input.forceActiveFocus();
			return;
		}
		var empty = [userField, passField].find(f => f.text.trim() === "");
		if (empty) {
			empty.input.forceActiveFocus();
			return;
		}
		var cert = certPath();
		if (cert === "") {
			errorMessage = "Pick the network's certificate";
			certField.input.forceActiveFocus();
			return;
		}
		if (joinRun.running)
			return;
		errorMessage = "";
		startPending(promptItem.key, "Signing in…");
		joinGen++;
		joinRun.gen = joinGen;
		joinSecret = passField.text;
		joinRun.command = [Commands.bin + "wifi", "join", promptItem.name, userField.text.trim(), cert];
		joinRun.running = true;
	}

	// Tab and Shift+Tab go round the fields; in the certificate's, Tab takes the match picked.
	function nextField(back: bool): void {
		var fields = enterprise ? [userField, passField, certField] : [passField];
		var at = fields.findIndex(f => f.input.activeFocus);
		if (!back && fields[at] === certField && certMatches.length > 0 && certPath() !== certMatches[certPick].full) {
			certField.text = certMatches[certPick].rel;
			certPick = 0;
			return;
		}
		fields[(at + (back ? fields.length - 1 : 1)) % fields.length].input.forceActiveFocus();
	}

	// The scanner goes round every 10 s while the page is open, and rests after: scans take
	// the radio off the network for a moment.
	onLookingChanged: {
		if (wifiDevice)
			wifiDevice.scannerEnabled = looking;
		if (!looking)
			return;
		scanning = true;
		// Now rather than at the scanner's next round: Quickshell has no call for it.
		Quickshell.execDetached(["nmcli", "device", "wifi", "rescan"]);
		scanTimer.restart();
	}
	onRadioToggled: Networking.wifiEnabled = !Networking.wifiEnabled
	Component.onDestruction: {
		if (looking && wifiDevice)
			wifiDevice.scannerEnabled = false;
		if (shareItem !== null)
			Quickshell.execDetached(["rm", "-f", shareFile]);
	}
	onActivated: item => {
		if (item.saved || !item.secured)
			connect(item);
		else
			openPrompt(item);
	}
	onDisconnectRequested: item => {
		if (promptItem && promptItem.key === item.key)
			closePrompt();
		clearPending();
		item.net.disconnect();
	}
	onForgetConfirmed: item => {
		if (promptItem && promptItem.key === item.key)
			closePrompt();
		item.net.forget();
	}
	onTimedOut: {
		joinGen++;
		if (joinRun.running)
			joinRun.running = false;
		joinSecret = "";
		if (promptItem !== null)
			passField.input.forceActiveFocus();
	}
	onShareRequested: item => openShare(item)
	onPromptKeyPressed: event => {
		if (shareItem !== null) {
			if (event.key === Qt.Key_Escape || event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_S)
				closeShare();
			event.accepted = true;
			return;
		}
		if (event.key === Qt.Key_Escape) {
			closePrompt();
		} else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
			submitPassword();
		} else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
			nextField(event.key === Qt.Key_Backtab);
		} else if ((event.key === Qt.Key_Down || event.key === Qt.Key_Up) && certField.input.activeFocus) {
			certPick = Math.max(0, Math.min(certMatches.length - 1, certPick + (event.key === Qt.Key_Down ? 1 : -1)));
		} else if (event.key !== Qt.Key_J && event.key !== Qt.Key_K && event.key !== Qt.Key_Down && event.key !== Qt.Key_Up) {
			return;
		}
		event.accepted = true;
	}
	onVisibleChanged: {
		if (!visible && promptItem !== null) {
			var kept = { key: promptItem.key, user: userField.text, pass: passField.text, cert: certField.text };
			closePrompt();
			if (kept.user + kept.pass + kept.cert !== "") {
				draft = kept;
				draftTimer.restart();
			}
		}
		if (!visible)
			closeShare();
	}

	Timer {
		id: draftTimer
		interval: 600000
		onTriggered: root.draft = null
	}

	// The certificates in the home, found once the form opens.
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

	// The password goes on its stdin, never on a command line.
	Process {
		id: joinRun
		property int gen: 0
		stdinEnabled: true
		stderr: StdioCollector {
			id: joinErr
		}
		onStarted: {
			write(root.joinSecret + "\n");
			root.joinSecret = "";
		}
		onExited: code => {
			root.joinSecret = "";
			if (gen !== root.joinGen)
				return;
			root.clearPending();
			if (code === 0)
				root.closePrompt();
			else
				root.errorMessage = root.said(joinErr.text, "wifi") || "Couldn't sign in";
		}
	}

	Process {
		id: shareRun
		property int gen: 0
		stderr: StdioCollector {
			id: shareErr
		}
		onExited: code => {
			if (root.sharePending !== null) {
				var next = root.sharePending;
				root.sharePending = null;
				Qt.callLater(() => root.startShare(next));
				return;
			}
			if (root.shareItem === null || gen !== root.shareGen)
				return;
			if (code === 0)
				qrImage.source = "file://" + root.shareFile;
			else
				root.errorMessage = root.said(shareErr.text, "wifi") || "Couldn't make the code";
		}
	}

	FormCard {
		id: shareCard
		visible: root.shareItem !== null
		title: "Share “" + (root.shareItem?.name ?? "") + "”"
		cancelText: "Close"
		onCancelled: root.closeShare()

		Item {
			Layout.fillWidth: true
			implicitHeight: 188
			visible: root.errorMessage === ""

			Rectangle {
				anchors.horizontalCenter: parent.horizontalCenter
				width: 188
				height: 188
				radius: Theme.roundingElement
				// Dark on light: not every camera reads a code the other way round.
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
			visible: root.errorMessage !== ""
			Layout.fillWidth: true
			text: root.errorMessage
			mono: true
			font.pixelSize: Theme.fontSizeTiny
			color: Theme.critical
		}
	}

	Timer {
		id: scanTimer
		interval: 3000
		onTriggered: root.scanning = false
	}

	FormCard {
		id: passwordCard
		visible: root.promptItem !== null
		title: (root.enterprise ? "Sign in to “" : "Enter password for “") + (root.promptItem?.name ?? "") + "”"
		busy: root.isPending(root.promptItem)
		acceptText: busy ? (root.enterprise ? "Signing in…" : "Connecting…") : (root.enterprise ? "Sign in" : "Connect")
		onAccepted: root.submitPassword()
		onCancelled: root.closePrompt()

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
				root.errorMessage = "";
			}
		}

		// The certificates that match, Up / Down picks, Tab or a click takes one.
		Column {
			Layout.fillWidth: true
			visible: root.enterprise && certField.input.activeFocus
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
							certField.input.forceActiveFocus();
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
			visible: root.errorMessage !== "" || passwordCard.busy
			Layout.fillWidth: true
			text: root.errorMessage !== "" ? root.errorMessage : root.pendingStatus
			mono: true
			font.pixelSize: Theme.fontSizeTiny
			color: root.errorMessage !== "" ? Theme.critical : Theme.warning
			wrapMode: Text.Wrap
		}
	}
}

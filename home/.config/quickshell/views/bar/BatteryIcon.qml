import "../.."
import Quickshell
import QtQuick

// Vector battery indicator with charging bolt / battery-care shield mask.
Image {
	id: batRoot

	property color color: Battery.color
	readonly property real ratio: QsWindow.window?.devicePixelRatio ?? Screen.devicePixelRatio
	readonly property bool careHeld: Battery.plugged && Modes.batteryCare && !Battery.charging
	readonly property string boltPath: "M17.1 0.7 L11.3 8.6 H15.1 L13.9 15.3 L19.7 7.4 H15.9 Z"
	readonly property string shieldPath: "M15.5 2.0 C17.3 3.2 19.3 3.7 20.4 3.9 V8.2 C20.4 11.4 18.2 13.3 15.5 14.3 C12.8 13.3 10.6 11.4 10.6 8.2 V3.9 C11.7 3.7 13.7 3.2 15.5 2.0 Z"

	visible: Battery.present
	width: 34
	height: 16
	fillMode: Image.PreserveAspectFit
	sourceSize: Qt.size(width * ratio, height * ratio)
	source: {
		var c = String(batRoot.color);
		var fillW = (24.2 * Math.max(0, Math.min(100, Battery.percent)) / 100).toFixed(2);
		var crit = Battery.critical
			? '<rect x="2.8" y="3.3" width="25.4" height="9.4" rx="1.6" fill="' + Theme.critical + '" fill-opacity="0.35"/>'
			: "";
		var fill = Battery.percent > 0
			? '<rect x="3.4" y="3.9" width="' + fillW + '" height="8.2" rx="1.3" fill="' + c + '"/>'
			: "";
		var body = crit
			+ '<rect x="1" y="1.5" width="29" height="13" rx="3.2" fill="none" stroke="' + c + '" stroke-width="1.5"/>'
			+ fill
			+ '<rect x="31.8" y="5.5" width="2.2" height="5" rx="1" fill="' + c + '"/>';
		var badgePath = batRoot.careHeld ? batRoot.shieldPath : batRoot.boltPath;
		var svg = Battery.plugged
			? '<defs><mask id="b" maskUnits="userSpaceOnUse" x="0" y="0" width="34" height="16">'
				+ '<rect width="34" height="16" fill="white"/>'
				+ '<path d="' + badgePath + '" fill="black" stroke="black" stroke-width="2.2" stroke-linejoin="round" stroke-linecap="round"/>'
				+ '</mask></defs>'
				+ '<g mask="url(#b)">' + body + '</g>'
				+ '<path d="' + badgePath + '" fill="' + c + '"/>'
			: body;
		return "data:image/svg+xml;utf8," + encodeURIComponent(
			'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 34 16">' + svg + '</svg>');
	}
}

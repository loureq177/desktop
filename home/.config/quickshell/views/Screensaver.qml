import ".."
import "../widgets"
import Quickshell
import Quickshell.Wayland
import QtQuick

// Multi-monitor terminal-aesthetic generative screensaver (Topographic contour field,
// Braille constellation, and Phosphor telemetry cascade) with drifting minimal clock HUD.
PanelWindow {
	id: win

	required property var modelData
	readonly property bool active: Panels.screensaver
	readonly property string styleName: Prefs.values.screensaverStyle || "topo"
	property real fade: 0
	property real elapsed: 0
	property bool armed: false
	property real originX: -1
	property real originY: -1
	property var columns: []

	screen: modelData
	visible: active || fade > 0
	color: "transparent"
	exclusionMode: ExclusionMode.Ignore
	exclusiveZone: 0
	WlrLayershell.layer: WlrLayer.Overlay
	WlrLayershell.namespace: "quickshell"
	WlrLayershell.keyboardFocus: active && screen === Panels.screen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

	anchors {
		top: true
		bottom: true
		left: true
		right: true
	}

	function dismiss(): void {
		if (Panels.screensaver)
			Panels.screensaver = false;
	}

	onActiveChanged: {
		fadeAnim.stop();
		if (active) {
			armed = false;
			originX = -1;
			originY = -1;
			armTimer.restart();
			fadeAnim.duration = 600;
			fadeAnim.easing.type = Easing.BezierSpline;
			fadeAnim.easing.bezierCurve = Theme.easeOutQuint;
			fadeAnim.to = 1;
			fadeAnim.start();
			fieldCanvas.requestPaint();
		} else {
			armTimer.stop();
			armed = false;
			fadeAnim.duration = 180;
			fadeAnim.easing.type = Easing.OutCubic;
			fadeAnim.to = 0;
			fadeAnim.start();
		}
	}

	Timer {
		id: armTimer
		interval: 450
		onTriggered: win.armed = true
	}

	NumberAnimation {
		id: fadeAnim
		target: win
		property: "fade"
	}

	// ~18 FPS gentle tick only while visible: keeps CPU tiny while motion feels silky smooth.
	Timer {
		id: frameTimer
		interval: 55
		running: win.visible
		repeat: true
		onTriggered: {
			win.elapsed += 0.055;
			fieldCanvas.requestPaint();
		}
	}

	Item {
		anchors.fill: parent
		opacity: win.fade
		focus: win.active

		Keys.onPressed: event => {
			win.dismiss();
			event.accepted = true;
		}

		Rectangle {
			anchors.fill: parent
			color: Theme.bgDeep
		}

		Canvas {
			id: fieldCanvas
			anchors.fill: parent
			renderStrategy: Canvas.Cooperative

			readonly property color cMuted: Qt.color(Theme.textMuted)
			readonly property color cDim: Qt.color(Theme.textDim)
			readonly property color cBlue: Qt.color(Theme.accentBlue)
			readonly property color cPurple: Qt.color(Theme.accentPurple)
			readonly property color cTeal: Qt.color(Theme.ui?.colors?.teal ?? Theme.accentBlue)
			readonly property color cMain: Qt.color(Theme.textMain)

			function rgbaStr(c: color, a: real): string {
				return "rgba(" + Math.round(c.r * 255) + "," + Math.round(c.g * 255) + "," + Math.round(c.b * 255) + "," + a.toFixed(3) + ")";
			}

			function mixColor(a: color, b: color, t: real): color {
				var k = Math.max(0, Math.min(1, t));
				return Qt.rgba(a.r + (b.r - a.r) * k, a.g + (b.g - a.g) * k, a.b + (b.b - a.b) * k, 1);
			}

			function ensureColumns(cols: int, rows: int): void {
				if (win.columns.length === cols)
					return;
				var arr = [];
				for (var c = 0; c < cols; c++) {
					var seed = (c * 2654435761) >>> 0;
					var layer = c % 3;
					arr.push({
						y: ((seed % 1000) / 1000) * rows,
						speed: layer === 0 ? 0.14 : layer === 1 ? 0.24 : 0.36,
						len: 7 + (seed % 14),
						phase: (seed % 97),
						layer: layer
					});
				}
				win.columns = arr;
			}

			function drawTopo(ctx: var, w: real, h: real, t: real): void {
				var cellW = 14;
				var cellH = 22;
				var cols = Math.ceil(w / cellW);
				var rows = Math.ceil(h / cellH);
				ctx.font = "14px \"" + Theme.fontMono + "\"";
				ctx.textAlign = "center";
				ctx.textBaseline = "middle";

				// Subtle coordinate crosshairs and edge tick marks.
				ctx.fillStyle = rgbaStr(cMuted, 0.22);
				for (var gr = 4; gr < rows - 2; gr += 8) {
					for (var gc = 6; gc < cols - 2; gc += 12)
						ctx.fillText("+", gc * cellW + cellW * 0.5, gr * cellH + cellH * 0.5);
				}

				var glyphs = [" ", "·", "∘", "─", "╱", "╲", "│", "░", "▒"];
				var t1 = t * 0.32;
				var t2 = t * 0.21;
				for (var r = 1; r < rows - 1; r++) {
					var ny = r / rows * 4.2;
					var py = r * cellH + cellH * 0.5;
					for (var c = 1; c < cols - 1; c++) {
						var nx = c / cols * 6.8;
						var v = Math.sin(nx * 1.15 + t1) * Math.cos(ny * 1.35 - t2)
							+ 0.55 * Math.sin((nx * 0.8 - ny * 0.9) * 1.6 + t2 * 1.3)
							+ 0.35 * Math.cos(Math.hypot(nx - 3.4, ny - 2.1) * 1.9 - t1 * 1.4);
						var norm = (v + 1.9) / 3.8;
						// Sharp topographic isoline bands with breathing quiet troughs between them.
						var band = (norm * 7.0) % 1.0;
						if (band < 0.72) {
							if (band > 0.60 && norm > 0.45) {
								ctx.fillStyle = rgbaStr(cMuted, 0.16);
								ctx.fillText("·", c * cellW + cellW * 0.5, py);
							}
							continue;
						}
						var ridge = (band - 0.72) / 0.28;
						var slope = Math.cos(nx * 1.15 + t1) - Math.sin(ny * 1.35 - t2);
						var glyph = ridge > 0.78 ? (Math.abs(slope) < 0.35 ? "─" : slope > 0 ? "╱" : "╲")
							: ridge > 0.42 ? "∘" : "·";
						if (norm > 0.82 && ridge > 0.72)
							glyph = glyphs[7];
						var col = norm < 0.52 ? mixColor(cDim, cBlue, (norm - 0.2) / 0.35)
							: norm < 0.76 ? mixColor(cBlue, cPurple, (norm - 0.52) / 0.24)
							: mixColor(cPurple, cTeal, (norm - 0.76) / 0.24);
						var alpha = 0.24 + ridge * 0.58;
						ctx.fillStyle = rgbaStr(col, alpha);
						ctx.fillText(glyph, c * cellW + cellW * 0.5, py);
					}
				}
			}

			function drawConstellation(ctx: var, w: real, h: real, t: real): void {
				var cellW = 14;
				var cellH = 22;
				var cols = Math.ceil(w / cellW);
				var rows = Math.ceil(h / cellH);
				var braille = ["⠀", "⠁", "⠂", "⠃", "⠇", "⠏", "⠟", "⠿"];
				ctx.font = "14px \"" + Theme.fontMono + "\"";
				ctx.textAlign = "center";
				ctx.textBaseline = "middle";

				// Harmonic braille wave ribbons.
				for (var c = 1; c < cols - 1; c++) {
					var nx = c / cols;
					var px = c * cellW + cellW * 0.5;
					for (var wave = 0; wave < 3; wave++) {
						var freq = 3.2 + wave * 1.7;
						var amp = (0.14 + wave * 0.05) * rows;
						var center = rows * (0.34 + wave * 0.16)
							+ Math.sin(nx * freq * Math.PI + t * (0.55 - wave * 0.12) + wave * 1.9) * amp
							+ Math.cos(nx * (freq * 0.5) * Math.PI - t * 0.35) * (amp * 0.45);
						var baseRow = Math.round(center);
						for (var dr = -2; dr <= 2; dr++) {
							var rr = baseRow + dr;
							if (rr < 1 || rr >= rows - 1)
								continue;
							var dist = Math.abs(rr - center);
							if (dist > 2.2)
								continue;
							var lvl = Math.max(1, Math.min(7, Math.round((1 - dist / 2.3) * 7)));
							var tint = wave === 0 ? cBlue : wave === 1 ? cPurple : cTeal;
							ctx.fillStyle = rgbaStr(tint, (1 - dist / 2.4) * 0.52);
							ctx.fillText(braille[lvl], px, rr * cellH + cellH * 0.5);
						}
					}
				}

				// Slow orbital telemetry nodes connected by faint sightlines.
				var nodes = [];
				for (var i = 0; i < 11; i++) {
					var a = t * (0.12 + (i % 4) * 0.04) + i * 0.92;
					var rx = w * (0.18 + (i % 5) * 0.08);
					var ry = h * (0.16 + ((i * 3) % 4) * 0.09);
					nodes.push({
						x: w * 0.5 + Math.cos(a) * rx,
						y: h * 0.5 + Math.sin(a * 0.83 + i) * ry
					});
				}
				ctx.lineWidth = 1;
				for (var p = 0; p < nodes.length; p++) {
					for (var q = p + 1; q < nodes.length; q++) {
						var d = Math.hypot(nodes[p].x - nodes[q].x, nodes[p].y - nodes[q].y);
						if (d < 280) {
							ctx.strokeStyle = rgbaStr(cBlue, (1 - d / 280) * 0.22);
							ctx.beginPath();
							ctx.moveTo(nodes[p].x, nodes[p].y);
							ctx.lineTo(nodes[q].x, nodes[q].y);
							ctx.stroke();
						}
					}
				}
				for (var k = 0; k < nodes.length; k++) {
					ctx.fillStyle = rgbaStr(k % 2 === 0 ? cTeal : cPurple, 0.78);
					ctx.fillText(k % 3 === 0 ? "◎" : "∘", nodes[k].x, nodes[k].y);
				}
			}

			function drawCascade(ctx: var, w: real, h: real, t: real): void {
				var cellW = 16;
				var cellH = 22;
				var cols = Math.ceil(w / cellW);
				var rows = Math.ceil(h / cellH);
				ensureColumns(cols, rows);
				var charset = "0123456789abcdef·∘─│┆░▒";
				ctx.font = "14px \"" + Theme.fontMono + "\"";
				ctx.textAlign = "center";
				ctx.textBaseline = "middle";

				for (var c = 0; c < cols; c++) {
					var col = win.columns[c];
					// Keep density calm and airy: skip half the columns.
					if ((c + col.phase) % 2 === 0)
						continue;
					var head = (col.y + t * col.speed * 14) % (rows + col.len + 6);
					var px = c * cellW + cellW * 0.5;
					var baseColor = col.layer === 0 ? cBlue : col.layer === 1 ? cPurple : cTeal;
					for (var j = 0; j < col.len; j++) {
						var r = Math.floor(head) - j;
						if (r < 0 || r >= rows)
							continue;
						var k = 1 - j / col.len;
						var idx = Math.abs(Math.floor(r * 7 + c * 13 + Math.floor(t * 2 + col.phase))) % charset.length;
						var ch = charset.charAt(idx);
						ctx.fillStyle = j === 0
							? rgbaStr(cMain, 0.78)
							: rgbaStr(baseColor, k * k * (col.layer === 2 ? 0.56 : 0.36));
						ctx.fillText(ch, px, r * cellH + cellH * 0.5);
					}
				}
			}

			onPaint: {
				var ctx = getContext("2d");
				if (!ctx || width <= 0 || height <= 0)
					return;
				ctx.clearRect(0, 0, width, height);
				if (win.styleName === "constellation")
					drawConstellation(ctx, width, height, win.elapsed);
				else if (win.styleName === "cascade")
					drawCascade(ctx, width, height, win.elapsed);
				else
					drawTopo(ctx, width, height, win.elapsed);
			}
		}

		// Drifting minimal terminal clock & telemetry HUD (slow Lissajous drift prevents burn-in).
		Rectangle {
			id: hud
			visible: Prefs.values.screensaverClock
			readonly property real driftX: Math.sin(win.elapsed * 0.045) * Math.min(180, parent.width * 0.14)
			readonly property real driftY: Math.cos(win.elapsed * 0.031) * Math.min(110, parent.height * 0.12)
			x: Math.round((parent.width - width) / 2 + driftX)
			y: Math.round((parent.height - height) / 2 + driftY)
			width: Math.max(290, hudCol.implicitWidth + 44)
			height: hudCol.implicitHeight + 32
			radius: Theme.roundingElement
			color: Theme.alpha(Theme.bgDeep, 0.84)
			border.color: Theme.alpha(Theme.border, 0.75)
			border.width: 1

			Column {
				id: hudCol
				anchors.centerIn: parent
				spacing: 8

				StyledText {
					anchors.horizontalCenter: parent.horizontalCenter
					text: "┌─ " + (win.styleName === "constellation" ? "orbital" : win.styleName === "cascade" ? "telemetry" : "topo") + " · " + Panels.now.toLocaleDateString(Qt.locale("en_GB"), "ddd d MMM").toLowerCase() + " ─┐"
					font.family: Theme.fontMono
					font.pixelSize: Theme.fontSizeTiny
					color: Theme.textDim
				}

				Row {
					anchors.horizontalCenter: parent.horizontalCenter
					spacing: 2

					StyledText {
						id: clockMain
						text: Qt.formatTime(Panels.now, "HH:mm")
						font.family: Theme.fontMono
						font.pixelSize: 54
						font.bold: true
						tabular: true
						color: Theme.textMain
					}

					StyledText {
						anchors.baseline: clockMain.baseline
						text: ":" + Qt.formatTime(Panels.now, "ss")
						font.family: Theme.fontMono
						font.pixelSize: 22
						tabular: true
						color: Theme.accentBlue
					}
				}

				StyledText {
					anchors.horizontalCenter: parent.horizontalCenter
					readonly property string telemetry: {
						var parts = [];
						if (System.memoryPercent >= 0)
							parts.push("mem " + System.memoryPercent + "%");
						if (Battery.present)
							parts.push("bat " + Battery.percent + "%");
						if (Weather.current)
							parts.push(Weather.current.tempNum + "°");
						return parts.join(" · ");
					}
					visible: telemetry !== ""
					text: telemetry
					font.family: Theme.fontMono
					font.pixelSize: Theme.fontSizeSmall
					tabular: true
					color: Theme.textDim
				}

				StyledText {
					anchors.horizontalCenter: parent.horizontalCenter
					text: "any key or move to wake"
					font.family: Theme.fontMono
					font.pixelSize: Theme.fontSizeTiny
					color: Theme.textMuted
				}
			}
		}

		MouseArea {
			anchors.fill: parent
			hoverEnabled: true
			cursorShape: Qt.BlankCursor
			onPressed: win.dismiss()
			onPositionChanged: mouse => {
				if (!win.armed)
					return;
				if (win.originX < 0) {
					win.originX = mouse.x;
					win.originY = mouse.y;
					return;
				}
				if (Math.hypot(mouse.x - win.originX, mouse.y - win.originY) > 24)
					win.dismiss();
			}
		}
	}
}

import "../.."
import "../../widgets"
import Quickshell.Widgets
import QtQuick
import QtQuick.Layouts

// Rows of the launcher's lists: { label, subtitle, icon, lineIcon, run } and maybe chord,
// changed (the chord in blue), editing (the subtitle in blue), desc (said beside the name of the
// picked row only), argument (what to type after it), swatch (a colour), accent,
// heading, confirm, setting, armId, usage (Prefs's usage key); run returning false keeps the launcher.
// A row of `tiles` (items too) shows them side by side: Left and Right pick among them.
SelectList {
	id: list

	property var items: []
	property string emptyText: ""
	property string emptyIcon: "search"
	// The row asking for a second press, by its armId, and what it says: no new list.
	property string armedId: ""
	property string armedText: ""
	readonly property int headingHeight: Theme.fontSizeTiny + 10
	property int tilesPerRow: 6
	// An app's tile: the icon, its name on up to tileLines lines under it, both in the middle.
	property int tileLines: 1
	readonly property int tileIcon: 56
	readonly property int tileGap: tileLines > 1 ? 6 : 8
	readonly property real tileLineHeight: tileLines > 1 ? 0.9 : 1
	readonly property int tileContent: tileIcon + tileGap + tileLines * Math.ceil(tileFont.height * tileLineHeight)
	property int tileHeight: tileContent + 32
	FontMetrics {
		id: tileFont
		font.family: Theme.fontFamily
		font.pixelSize: Theme.fontSizeSmall
	}
	// The tile picked in a row of tiles.
	property int tileIndex: 0
	readonly property int preferredHeight: items.length === 0 ? 120
		: items.reduce((h, it) => h + (it.tiles ? tileHeight : Theme.rowHeight), 0) + items.filter((it, i) => headingAt(i) !== "").length * headingHeight

	// The item picked: the row, or its tile.
	function picked(): var {
		var it = items[currentIndex];
		return it?.tiles ? it.tiles[Math.min(tileIndex, it.tiles.length - 1)] : it;
	}

	// Past a row's end on to the next row of tiles, as a grid reads.
	function stepTile(delta: int): void {
		var n = items[currentIndex]?.tiles?.length ?? 0;
		if (n === 0)
			return;
		var next = Math.min(tileIndex, n - 1) + delta;
		var row = currentIndex + (next < 0 ? -1 : 1);
		var tiles = next >= 0 && next < n ? null : items[row]?.tiles;
		if (!tiles) {
			tileIndex = Math.max(0, Math.min(n - 1, next));
			return;
		}
		tileIndex = next < 0 ? tiles.length - 1 : 0;
		currentIndex = row;
	}

	function headingAt(i: int): string {
		var h = items[i]?.heading ?? "";
		return h !== "" && (i === 0 || items[i - 1].heading !== h) ? h : "";
	}

	// The list is made again as a row changes: the row stays selected.
	function keepIndex(change: var): void {
		var index = currentIndex;
		change();
		Qt.callLater(() => currentIndex = Math.min(index, count - 1));
	}

	function reset(): void {
		// The rows stay as they change: scrolled away from the first, nothing else goes up.
		if (currentIndex === 0)
			positionViewAtBeginning();
		currentIndex = 0;
		tileIndex = 0;
		confirm.reset();
	}

	// At the top, at once: the launcher opens on the start of its list.
	function rewind(): void {
		positionViewAtBeginning();
		reset();
	}

	wrap: true
	// Rows stay as the items change, only their count follows: making every row again
	// was most of a keypress.
	model: ListModel {
		id: slots
	}
	onItemsChanged: {
		if (slots.count > items.length)
			slots.remove(items.length, slots.count - items.length);
		else if (slots.count < items.length)
			slots.append(Array.from({ length: items.length - slots.count }, () => ({})));
	}
	Component.onCompleted: itemsChanged()
	onActivated: index => {
		var item = items[index]?.tiles ? picked() : items[index];
		if (!item)
			return;
		if (item.confirm && !confirm.ask(item.label, list.byPointer))
			return;
		Prefs.noteUsage(item.usage ?? "");
		if (item.run() !== false)
			Panels.close("launcher");
	}

	Confirm {
		id: confirm
	}

	EmptyState {
		visible: list.items.length === 0 && list.emptyText !== ""
		anchors.centerIn: parent
		icon: list.emptyIcon
		text: list.emptyText
	}

	component KeyCaps: Row {
		id: capsRoot
		property string chord: ""
		property bool highlighted: false
		readonly property var parts: chord.split(/( \/ |, )/).reduce((out, p) => out.concat(p === " / " || p === ", "
			? [{ text: p.trim(), cap: false }]
			: p.split(" + ").map(k => ({ text: k, cap: true }))), [])
		spacing: 4
		visible: chord !== ""

		Repeater {
			model: capsRoot.parts
			delegate: Item {
				required property var modelData
				width: modelData.cap ? Math.max(Theme.controlHeightSmall, capText.implicitWidth + 12) : sepText.implicitWidth
				height: Theme.controlHeightSmall

				Rectangle {
					visible: parent.modelData.cap
					anchors.fill: parent
					radius: Theme.roundingSubtle
					color: capsRoot.highlighted ? Theme.raisedBg : Theme.hoverBg
					border.color: Theme.tileBorder
					border.width: Theme.hairline
				}
				StyledText {
					id: capText
					visible: parent.modelData.cap
					anchors.centerIn: parent
					font.pixelSize: Theme.fontSizeTiny
					font.bold: true
					color: capsRoot.highlighted ? Theme.textMain : Theme.textDim
					text: parent.modelData.text
				}
				StyledText {
					id: sepText
					visible: !parent.modelData.cap
					anchors.centerIn: parent
					font.pixelSize: Theme.fontSizeTiny
					color: Theme.textMuted
					text: parent.modelData.text
				}
			}
		}
	}

	component StepArrow: Item {
		id: wrap
		property string glyph: ""
		property bool show: false
		property bool active: false
		signal clicked()
		visible: show
		anchors.verticalCenter: parent.verticalCenter
		implicitWidth: arrowText.implicitWidth + 6
		implicitHeight: 24
		StyledText {
			id: arrowText
			anchors.centerIn: parent
			text: wrap.glyph
			color: arrowArea.containsMouse ? Theme.textMain : Theme.textDim
			opacity: wrap.active ? 1 : 0
		}
		MouseArea {
			id: arrowArea
			anchors.fill: parent
			enabled: wrap.active
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			onClicked: wrap.clicked()
		}
	}

	component SettingValue: Row {
		id: svRoot
		required property var setting
		property bool selected: false
		property bool removeArmed: false
		signal stepRequested(int delta)
		signal valueSet(var value)
		signal badgeClicked()
		signal removeClicked()

		readonly property string kind: setting?.kind ?? ""
		readonly property bool changed: !!setting?.changed
		readonly property bool steppable: kind === "enum" && !setting?.stepless
		readonly property color tint: changed ? Theme.accentBlue : selected ? Theme.textMain : Theme.textDim
		readonly property bool choiceSlider: !!setting?.slider && Array.isArray(setting?.choices) && setting.choices.length > 1
		readonly property real fraction: {
			if (!setting)
				return -1;
			if (choiceSlider && Array.isArray(setting.choices) && setting.choices.length > 1) {
				var idx = setting.choices.findIndex(c => c.value === setting.value);
				return idx >= 0 ? idx / (setting.choices.length - 1) : 0;
			}
			if ((kind === "int" || kind === "float") && setting.min !== null && setting.max !== null && setting.max > setting.min)
				return Math.max(0, Math.min(1, (Number(setting.value) - setting.min) / (setting.max - setting.min)));
			return -1;
		}

		function scrub(x: real, w: real): void {
			if (!setting || w <= 0)
				return;
			var t = Math.max(0, Math.min(1, x / w));
			if (choiceSlider && Array.isArray(setting.choices) && setting.choices.length > 1) {
				var i = Math.round(t * (setting.choices.length - 1));
				svRoot.valueSet(setting.choices[i].value);
				return;
			}
			var raw = setting.min + t * (setting.max - setting.min);
			var step = setting.step || 1;
			var snapped = Math.round((raw - setting.min) / step) * step + setting.min;
			var clamped = Math.max(setting.min, Math.min(setting.max, snapped));
			svRoot.valueSet(kind === "int" ? Math.round(clamped) : Number(clamped.toFixed(4)));
		}

		spacing: 8

		Rectangle {
			visible: svRoot.kind === "bool" && svRoot.changed
			anchors.verticalCenter: parent.verticalCenter
			width: 6
			height: 6
			radius: 3
			color: Theme.accentBlue
		}
		Toggle {
			visible: svRoot.kind === "bool"
			anchors.verticalCenter: parent.verticalCenter
			on: !!svRoot.setting?.value
		}
		Rectangle {
			readonly property string swatch: svRoot.setting?.swatch ?? ""
			visible: swatch !== ""
			anchors.verticalCenter: parent.verticalCenter
			width: 14
			height: 14
			radius: width / 2
			color: swatch || "transparent"
			border.color: Theme.tileBorderHover
			border.width: 1
		}

		StepArrow { glyph: "‹"; show: svRoot.kind === "enum"; active: svRoot.selected && svRoot.steppable; onClicked: svRoot.stepRequested(-1) }
		StyledText {
			visible: svRoot.kind !== "bool" && svRoot.kind !== "keybind"
			anchors.verticalCenter: parent.verticalCenter
			width: Math.min(implicitWidth, 340)
			elide: Text.ElideRight
			textFormat: Text.PlainText
			text: svRoot.setting?.display ?? ""
			tabular: true
			font.pixelSize: Theme.fontSizeSmall
			color: svRoot.tint
		}
		StepArrow { id: nextWrap; glyph: "›"; show: svRoot.kind === "enum"; active: svRoot.selected && svRoot.steppable; onClicked: svRoot.stepRequested(1) }

		Rectangle {
			id: keybindBadge
			visible: svRoot.kind === "keybind"
			anchors.verticalCenter: parent.verticalCenter
			readonly property bool capturing: !!svRoot.setting?.capturing
			readonly property bool captureError: !!svRoot.setting?.captureError
			readonly property bool clickable: !!svRoot.setting?.onBadgeClick
			width: Math.min(keybindText.implicitWidth + 18, 220)
			height: Theme.controlHeightSmall + 2
			radius: Theme.roundingSubtle
			color: captureError ? Theme.alpha(Theme.warning, 0.16)
				: capturing ? Theme.alpha(Theme.accentBlue, 0.16)
				: keybindArea.containsMouse && clickable ? Theme.raisedBg
				: svRoot.selected ? Theme.raisedBg : Theme.hoverBg
			border.color: captureError ? Theme.warning
				: capturing ? Theme.accentBlue
				: keybindArea.containsMouse && clickable ? Theme.tileBorderHover
				: Theme.tileBorder
			border.width: capturing ? 1 : Theme.hairline

			StyledText {
				id: keybindText
				anchors.centerIn: parent
				width: Math.min(implicitWidth, parent.width - 14)
				elide: Text.ElideRight
				horizontalAlignment: Text.AlignHCenter
				font.pixelSize: Theme.fontSizeTiny
				font.bold: true
				textFormat: Text.PlainText
				text: svRoot.setting?.display ?? ""
				color: keybindBadge.captureError ? Theme.warning
					: keybindBadge.capturing ? Theme.accentBlue
					: svRoot.selected || keybindArea.containsMouse ? Theme.textMain : Theme.textDim
			}

			MouseArea {
				id: keybindArea
				anchors.fill: parent
				enabled: keybindBadge.clickable
				hoverEnabled: true
				cursorShape: keybindBadge.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
				onClicked: svRoot.badgeClicked()
			}
		}

		Item {
			id: removeWrap
			visible: svRoot.kind === "keybind" && !!svRoot.setting?.removable
			anchors.verticalCenter: parent.verticalCenter
			implicitWidth: Theme.controlHeightSmall + 2
			implicitHeight: Theme.controlHeightSmall + 2

			Rectangle {
				anchors.fill: parent
				radius: Theme.roundingSubtle
				color: svRoot.removeArmed ? Theme.alpha(Theme.warning, 0.16)
					: removeArea.containsMouse ? Theme.hoverBg : "transparent"
				border.color: svRoot.removeArmed ? Theme.warning : "transparent"
				border.width: svRoot.removeArmed ? 1 : 0
			}

			LineIcon {
				anchors.centerIn: parent
				name: "trash"
				size: 14
				color: svRoot.removeArmed ? Theme.warning
					: removeArea.containsMouse ? Theme.textMain : Theme.textMuted
			}

			MouseArea {
				id: removeArea
				anchors.fill: parent
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: svRoot.removeClicked()
			}
		}

		Item {
			visible: svRoot.kind === "keybind" && !svRoot.setting?.removable
			anchors.verticalCenter: parent.verticalCenter
			width: Theme.controlHeightSmall + 2
			height: 1
		}

		Item {
			visible: svRoot.fraction >= 0
			anchors.verticalCenter: parent.verticalCenter
			width: 96
			height: 24
			Level {
				anchors.verticalCenter: parent.verticalCenter
				width: parent.width
				height: levelArea.containsMouse || levelArea.pressed ? 6 : 4
				radius: height / 2
				value: svRoot.fraction
				fill: svRoot.changed || levelArea.containsMouse || levelArea.pressed ? Theme.accentBlue : Theme.textDim
			}
			MouseArea {
				id: levelArea
				anchors.fill: parent
				anchors.topMargin: -8
				anchors.bottomMargin: -8
				hoverEnabled: true
				preventStealing: true
				cursorShape: Qt.PointingHandCursor
				onPressed: mouse => svRoot.scrub(mouse.x, width)
				onPositionChanged: mouse => { if (pressed) svRoot.scrub(mouse.x, width); }
			}
			WheelSteps {
				onStepped: delta => svRoot.stepRequested(-delta)
			}
		}
		Item {
			visible: svRoot.kind !== "enum" && svRoot.kind !== "keybind"
			width: nextWrap.implicitWidth
			height: 1
		}
	}

	delegate: ListRow {
		id: row

		// Blank for a row on its way out.
		readonly property var modelData: list.items[index] ?? ({ label: "" })
		readonly property string heading: list.headingAt(index)
		readonly property bool armed: modelData.confirm !== undefined && confirm.armed === modelData.label
		readonly property bool armedOutside: list.armedId !== "" && modelData.armId === list.armedId
		readonly property color tint: modelData.accent ? Theme.accentBlue
			: armed || armedOutside ? Theme.warning
			: selected ? Theme.textMain : Theme.textDim

		readonly property var tiles: modelData.tiles ?? null
		readonly property real tileWidth: width / list.tilesPerRow

		height: (tiles ? list.tileHeight : Theme.rowHeight) + topInset
		topInset: heading !== "" ? list.headingHeight : 0
		highlightPart: tiles && selected ? tileSpot : null

		// Where the picked tile is, for the highlight to light.
		Item {
			id: tileSpot
			x: Math.min(list.tileIndex, (row.tiles?.length ?? 1) - 1) * row.tileWidth
			y: row.topInset
			width: row.tileWidth
			// Clear of the heading below.
			height: list.tileHeight - 6
		}

		Row {
			visible: row.tiles !== null
			y: row.topInset

			Repeater {
				model: row.tiles ?? []

				delegate: Item {
					id: tile
					required property var modelData
					required property int index
					width: row.tileWidth
					height: list.tileHeight

					HoverSelect {
						onSelected: {
							list.currentIndex = row.index;
							list.tileIndex = tile.index;
						}
					}

					Press {
						id: tilePress
						target: tile
						depth: 0.94
					}

					MouseArea {
						anchors.fill: parent
						cursorShape: Qt.PointingHandCursor
						onPressed: tilePress.restart()
						onClicked: {
							list.currentIndex = row.index;
							list.tileIndex = tile.index;
							list.byPointer = true;
							list.activated(row.index);
						}
					}

					IconImage {
						readonly property string name: tile.modelData.icon ?? ""
						visible: name !== ""
						anchors.horizontalCenter: parent.horizontalCenter
						y: Math.round((list.tileHeight - 6 - list.tileContent) / 2)
						implicitSize: list.tileIcon
						source: Commands.iconSource(name)
						asynchronous: true
					}

					LineIcon {
						anchors.horizontalCenter: parent.horizontalCenter
						y: Math.round((list.tileHeight - 6 - list.tileContent) / 2 + (list.tileIcon - size) / 2)
						name: tile.modelData.icon ? "" : (tile.modelData.lineIcon ?? "")
						size: 24
						color: Theme.textMain
					}

					StyledText {
						anchors.horizontalCenter: parent.horizontalCenter
						readonly property bool armed: list.armedId !== "" && tile.modelData.armId === list.armedId
						y: Math.round((list.tileHeight - 6 - list.tileContent) / 2) + list.tileIcon + list.tileGap
						width: parent.width - 12
						horizontalAlignment: Text.AlignHCenter
						font.pixelSize: Theme.fontSizeSmall
						color: armed ? Theme.warning : tile.modelData.subtitle ? Theme.accentBlue : Theme.textMain
						wrapMode: list.tileLines > 1 ? Text.Wrap : Text.NoWrap
						maximumLineCount: list.tileLines
						lineHeight: list.tileLineHeight
						elide: Text.ElideRight
						textFormat: Text.PlainText
						// The second press's warning in place of the name.
						text: armed ? list.armedText : tile.modelData.label + (tile.modelData.subtitle ? " · " + tile.modelData.subtitle : "")
					}
				}
			}
		}

		// The heading's name inside its divider: ── NAME ──────
		SectionDivider {
			visible: row.heading !== ""
			width: parent.width
			height: list.headingHeight
			title: row.heading
		}

		RowLayout {
			visible: row.tiles === null
			anchors.fill: parent
			anchors.topMargin: row.topInset
			anchors.leftMargin: 12
			anchors.rightMargin: 12
			spacing: 12

			Item {
				id: rowIconWrap
				Layout.preferredWidth: Theme.rowIcon
				Layout.preferredHeight: Theme.rowIcon
				readonly property string iconSource: Commands.iconSource(row.modelData.icon ?? "")

				Rectangle {
					visible: !!row.modelData.swatch
					anchors.centerIn: parent
					width: 20
					height: 20
					radius: 10
					color: row.modelData.swatch ?? "transparent"
					border.color: Theme.tileBorderHover
					border.width: 1
				}

				IconImage {
					visible: rowIconWrap.iconSource !== ""
					anchors.fill: parent
					implicitSize: Theme.rowIcon
					source: rowIconWrap.iconSource
					asynchronous: true
				}

				LineIcon {
					anchors.centerIn: parent
					name: rowIconWrap.iconSource !== "" ? "" : (row.modelData.lineIcon ?? "")
					size: 22
					color: row.tint
				}
			}

			StyledText {
				Layout.maximumWidth: row.width * 0.55
				font.bold: row.modelData.accent ?? false
				color: row.modelData.accent ? Theme.accentBlue : Theme.textMain
				elide: Text.ElideRight
				textFormat: Text.PlainText
				text: row.modelData.label
			}

			// A field to fill, as the search field shows it once picked: something to type after the name.
			Rectangle {
				visible: (row.modelData.argument ?? "") !== ""
				Layout.preferredWidth: argumentLabel.implicitWidth + 16
				Layout.preferredHeight: 24
				radius: Theme.roundingSubtle
				color: Theme.alpha(Theme.accentBlue, row.selected ? 0.14 : 0.08)
				border.color: Theme.alpha(Theme.accentBlue, 0.45)
				border.width: 1

				StyledText {
					id: argumentLabel
					anchors.centerIn: parent
					font.pixelSize: Theme.fontSizeSmall
					color: Theme.accentBlue
					text: row.modelData.argument ?? ""
				}
			}

			StyledText {
				// Settings show their subtitle on every row; other lists keep unselected rows quiet.
				readonly property string desc: row.selected || row.modelData.alwaysDesc === true
					? (typeof row.modelData.desc === "function" ? row.modelData.desc() : (row.modelData.desc ?? ""))
					: ""
				Layout.fillWidth: true
				font.pixelSize: Theme.fontSizeSmall
				color: row.armed || row.armedOutside ? Theme.warning : Theme.textDim
				elide: Text.ElideRight
				text: row.armedOutside ? list.armedText
					: row.armed && confirm.byPointer ? "Click again to " + row.modelData.confirm
					: row.armed ? (row.modelData.chord ? Keybinds.prose(row.modelData.chord) + " or " : "") + "Enter again to " + row.modelData.confirm
					: [row.modelData.subtitle ?? "", desc].filter(t => t !== "").join(" · ")
			}

			SettingValue {
				visible: row.modelData.setting !== undefined
				setting: row.modelData.setting ?? null
				selected: row.selected
				removeArmed: row.armedOutside
				onStepRequested: delta => {
					var s = row.modelData.setting;
					if (s?.stepBy)
						list.keepIndex(() => s.stepBy(delta));
				}
				onValueSet: val => {
					var s = row.modelData.setting;
					if (s?.setValue)
						list.keepIndex(() => s.setValue(val));
				}
				onBadgeClicked: {
					var s = row.modelData.setting;
					if (s?.onBadgeClick) {
						list.currentIndex = row.index;
						s.onBadgeClick();
					}
				}
				onRemoveClicked: {
					var s = row.modelData.setting;
					if (s?.onRemove) {
						list.currentIndex = row.index;
						s.onRemove();
					}
				}
			}

			StyledText {
				visible: row.modelData.chevron === true
				text: "›"
				font.bold: true
				color: row.selected ? Theme.textMain : Theme.textDim
			}

			KeyCaps {
				chord: row.modelData.chord ?? ""
				highlighted: row.selected
			}
		}
	}
}

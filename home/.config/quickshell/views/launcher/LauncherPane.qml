import QtQuick

// One of the launcher's lists. Set `view` to a SelectList/ResultList to inherit default
// navigation, activation, rewind, and preferredHeight.
Item {
	property var view: null
	property string query: ""
	property string icon: "search"
	property string placeholder: ""
	property int preferredHeight: view?.preferredHeight ?? 0
	property string hint: ""
	property bool canGoBack: false
	property bool editable: true
	property string error: ""
	property bool grid: false

	signal queryRequested(string text)
	signal selectAllRequested()

	function step(delta: int, repeat: bool): void {
		view?.step(delta, repeat);
	}

	function stepColumn(delta: int, repeat: bool): void {
	}

	function tab(delta: int, repeat: bool): void {
		step(delta, repeat);
	}

	function activate(): void {
		view?.activate();
	}

	function back(): bool {
		return false;
	}

	function home(): bool {
		if (query === "")
			return false;
		queryRequested("");
		return true;
	}

	function resetValue(): void {
	}

	function editValue(): void {
	}

	function removeValue(): void {
	}

	function opened(): void {
		view?.rewind?.();
	}

	function openSection(section: string, origin): void {
	}

	function closed(): void {
	}

	// Called once the launcher window finishes closing (progress === 0).
	function afterClose(): void {
	}
}

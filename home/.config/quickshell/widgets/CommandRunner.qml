import QtQuick
import Quickshell.Io
import "CommandQueue.js" as Q

// Single-flight Process adapter supporting FIFO queuing ("queue"), latest/keyed coalescing
// ("latest"), cancel-and-replace ("replace"), and one-shot stdin delivery.
QtObject {
	id: root

	// "latest" | "queue" | "replace"
	property string mode: "latest"
	// Default argv used when run() is called without an explicit argv.
	property var command: []
	readonly property bool busy: _busy
	property bool _busy: false

	signal finished(int code, string out, string err)
	signal settled(int code)

	property var _state: Q.create(mode)
	onModeChanged: {
		if (_state)
			_state.mode = mode;
	}

	function run(argv, opts): void {
		var o = opts ?? ({});
		var res = Q.submit(_state, {
			argv: argv ?? command,
			stdin: o.stdin,
			key: o.key,
			done: o.done,
		});
		_busy = Q.isBusy(_state);
		if (res.action === "start")
			_launch(res.entry);
		else if (res.action === "kill")
			_stopActive();
	}

	function cancel(): void {
		var res = Q.cancel(_state);
		_busy = Q.isBusy(_state);
		if (res.action === "kill")
			_stopActive();
	}

	function _stopActive(): void {
		if (proc.running) {
			proc.running = false;
		} else {
			var next = Q.finish(_state, -1, 0);
			_busy = Q.isBusy(_state);
			if (next.action === "start")
				_schedule(next.entry);
		}
	}

	function _schedule(entry): void {
		Qt.callLater(() => {
			if (_state.active === entry)
				_launch(entry);
		});
	}

	function _launch(entry): void {
		proc.runGen = entry.gen;
		proc.payload = entry.stdin;
		proc.stdinEnabled = entry.stdin !== null;
		proc.command = entry.argv;
		proc.running = true;
	}

	property Process _proc: Process {
		id: proc
		property int runGen: 0
		property var payload: null
		stdout: StdioCollector { id: out }
		stderr: StdioCollector { id: err }

		onStarted: {
			if (payload !== null) {
				var text = payload;
				payload = null;
				write(text);
				stdinEnabled = false;
			}
		}

		onExited: code => {
			payload = null;
			stdinEnabled = false;
			var stdoutText = out.text;
			var stderrText = err.text;
			var res = Q.finish(root._state, runGen, code);
			root._busy = Q.isBusy(root._state);
			if (!res.stale) {
				if (res.done)
					res.done(code, stdoutText, stderrText);
				root.finished(code, stdoutText, stderrText);
			}
			if (res.action === "start")
				root._schedule(res.entry);
			else if (res.settled)
				root.settled(res.settledCode);
		}
	}
}

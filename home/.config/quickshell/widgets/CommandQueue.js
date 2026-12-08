.pragma library

// Pure scheduling state machine for CommandRunner.
// Modes:
//   "queue"   — run every request in FIFO order
//   "latest"  — keep only the latest pending request (per key; "*" clears all queued)
//   "replace" — cancel the active run and start the new request once it exits
function create(mode) {
	return {
		mode: mode || "latest",
		running: false,
		active: null,
		pending: [],
		gen: 0,
		batchError: 0,
	};
}

function isBusy(state) {
	return state.active !== null || state.pending.length > 0;
}

function submit(state, req) {
	var entry = {
		argv: req.argv,
		stdin: req.stdin !== undefined && req.stdin !== null ? String(req.stdin) : null,
		key: req.key !== undefined && req.key !== null ? String(req.key) : "",
		done: req.done || null,
	};
	if (!state.running) {
		state.gen++;
		state.running = true;
		state.batchError = 0;
		entry.gen = state.gen;
		state.active = entry;
		return { action: "start", entry: entry };
	}
	if (state.mode === "queue") {
		state.pending.push(entry);
		return { action: "queued" };
	}
	if (state.mode === "replace") {
		state.gen++;
		state.active = null;
		state.batchError = 0;
		state.pending = [entry];
		return { action: "kill" };
	}
	if (entry.key === "*") {
		state.pending = [entry];
	} else {
		state.pending = state.pending.filter(e => e.key !== entry.key);
		state.pending.push(entry);
	}
	return { action: "queued" };
}

function cancel(state) {
	state.pending = [];
	state.batchError = 0;
	if (!state.running) {
		state.active = null;
		return { action: "noop" };
	}
	state.gen++;
	state.active = null;
	return { action: "kill" };
}

function finish(state, gen, code) {
	var stale = !state.active || state.active.gen !== gen || gen !== state.gen;
	var done = stale ? null : state.active.done;
	if (!stale && code !== 0)
		state.batchError = code;
	state.active = null;
	if (state.pending.length > 0) {
		var next = state.pending.shift();
		state.gen++;
		if (stale)
			state.batchError = 0;
		next.gen = state.gen;
		state.active = next;
		return { action: "start", entry: next, stale: stale, done: done, settled: false, settledCode: 0 };
	}
	state.running = false;
	var settledCode = state.batchError;
	state.batchError = 0;
	return { action: "idle", entry: null, stale: stale, done: done, settled: !stale, settledCode: settledCode };
}

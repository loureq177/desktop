import Quickshell
import Quickshell.Io
import QtQuick

// Unified JSON IPC bridge (`qs ipc call hal <fn> [args...]`) for the `hal` CLI & MCP server.
Scope {
	id: root

	function ok(data): string {
		return JSON.stringify({ ok: true, data: data });
	}

	function err(msg): string {
		return JSON.stringify({ ok: false, error: String(msg) });
	}

	function parseBool(raw): var {
		var s = String(raw || "").trim().toLowerCase();
		if (s === "on" || s === "true" || s === "1" || s === "yes")
			return true;
		if (s === "off" || s === "false" || s === "0" || s === "no")
			return false;
		return null;
	}

	function extractActions(raw): var {
		var out = [];
		if (!raw)
			return out;
		if (typeof raw.count === "number" && typeof raw.get === "function") {
			for (var i = 0; i < raw.count; i++) {
				var a = raw.get(i);
				out.push({ id: String(a.identifier ?? ""), text: String(a.text ?? "") });
			}
		} else if (Array.isArray(raw)) {
			for (var j = 0; j < raw.length; j++) {
				var b = raw[j];
				out.push({ id: String(b.identifier ?? ""), text: String(b.text ?? "") });
			}
		}
		return out;
	}

	function audioSnapshot(): var {
		var streams = [];
		var list = Audio.streams || [];
		for (var i = 0; i < list.length; i++) {
			var n = list[i];
			if (!n)
				continue;
			streams.push({
				id: n.id,
				title: Audio.streamTitle(n),
				subtitle: Audio.streamSubtitle(n),
				volume: Audio.streamVolume(n),
				muted: !!(n.audio && n.audio.muted),
				playing: Audio.isStreamPlaying(n)
			});
		}
		var sinkId = Audio.sink?.id ?? -1;
		var sourceId = Audio.source?.id ?? -1;
		var sinks = (Audio.devices(true) || []).map(d => ({ id: d.value, label: d.label, active: d.value === sinkId }));
		var sources = (Audio.devices(false) || []).map(d => ({ id: d.value, label: d.label, active: d.value === sourceId }));
		var players = [];
		var plist = Audio.mprisPlayers || [];
		for (var pi = 0; pi < plist.length; pi++) {
			var p = plist[pi];
			if (!p)
				continue;
			players.push({
				dbusName: String(p.dbusName ?? ""),
				identity: String(p.identity ?? ""),
				title: String(p.trackTitle ?? ""),
				artist: String(p.trackArtist ?? ""),
				album: String(p.trackAlbum ?? ""),
				playing: !!p.isPlaying,
				position: Math.round(p.position || 0),
				length: Math.round(p.length || 0),
				canSeek: !!p.canSeek
			});
		}
		return {
			ready: Audio.ready,
			volume: Audio.volume,
			muted: Audio.muted,
			inputVolume: Audio.inputVolume,
			inputMuted: Audio.inputMuted,
			micInUse: Audio.micInUse,
			mutedForCall: Audio.mutedForCall,
			playing: Audio.playing,
			sinkId: sinkId,
			sourceId: sourceId,
			streams: streams,
			players: players,
			sinks: sinks,
			sources: sources
		};
	}

	function modesSnapshot(): var {
		return {
			focus: Modes.focus,
			focusLeft: Modes.focusLeft,
			focusUntil: Modes.focusUntil,
			quiet: Modes.quiet,
			focusDim: !!Prefs.values.focusDim,
			focusWallpaper: !!Prefs.values.focusWallpaper,
			nightLight: Modes.nightLight,
			nightLightKelvin: Modes.nightLightKelvin,
			nightLightStrength: Modes.nightLightStrength,
			nightStart: Modes.nightStart,
			dayStart: Modes.dayStart,
			awake: Modes.awake,
			batteryCare: Modes.batteryCare,
			batteryCareSupported: Modes.batteryCareSupported,
			timerActive: Modes.timerActive,
			timerLeft: Modes.timerLeft,
			recording: Modes.recording,
			recordingState: Modes.recordingState,
			dictation: Modes.dictation,
			inCall: Modes.inCall,
			debug: Modes.debug,
			debugErrors: Modes.debugErrors,
			debugWarnings: Modes.debugWarnings
		};
	}

	function netSnapshot(): var {
		var connected = [];
		var btList = System.btConnected || [];
		for (var i = 0; i < btList.length; i++) {
			var d = btList[i];
			if (!d)
				continue;
			connected.push({
				name: System.btName(d),
				address: String(d.address ?? ""),
				battery: System.btBattery(d)
			});
		}
		return {
			online: System.online,
			wifiOn: System.wifiOn,
			wifiUp: System.wifiUp,
			wiredUp: System.wiredUp,
			wifiStatus: System.wifiStatus,
			wifiSignal: System.wifiSignal,
			btEnabled: System.btEnabled,
			btStatus: System.btStatus,
			btConnected: connected
		};
	}

	function prefsSnapshot(): var {
		var out = {};
		var keys = Object.keys(Prefs.defaults || {});
		for (var i = 0; i < keys.length; i++) {
			var k = keys[i];
			out[k] = Prefs.values[k];
		}
		return out;
	}

	IpcHandler {
		target: "hal"

		function state(): string {
			return root.ok({
				panel: {
					active: Panels.active,
					mode: Panels.mode,
					locked: Panels.locked,
					screensaver: Panels.screensaver
				},
				modes: root.modesSnapshot(),
				audio: root.audioSnapshot(),
				brightness: {
					available: Brightness.percent >= 0,
					percent: Brightness.percent
				},
				battery: {
					present: Battery.present,
					percent: Battery.percent,
					status: Battery.status,
					charging: Battery.charging,
					onBattery: Battery.onBattery,
					critical: Battery.critical,
					low: Battery.low
				},
				system: {
					memoryPercent: System.memoryPercent,
					net: root.netSnapshot()
				},
				notifications: {
					count: Notifications.history.count,
					toastsCount: Notifications.toasts.count,
					heldCount: (Notifications.heldDuringQuiet || []).length
				},
				look: {
					theme: Theme.ui?.theme?.name ?? "",
					wallpaper: Theme.wallpaperPath,
					wallpaperName: Theme.wallpaperName
				},
				hypr: {
					specials: Hypr.specials,
					activeSpecials: Hypr.activeSpecials
				},
				weather: {
					location: Weather.location,
					current: Weather.current,
					today: Weather.today
				}
			});
		}

		function panel(action: string, name: string, mode: string): string {
			var act = String(action || "status").toLowerCase();
			if (act === "status")
				return root.ok({ active: Panels.active, mode: Panels.mode, locked: Panels.locked, screensaver: Panels.screensaver });
			if (act === "close") {
				Panels.close(name || undefined);
				return root.ok({ active: Panels.active, mode: Panels.mode });
			}
			if (act === "back") {
				var went = Panels.goBack();
				return root.ok({ back: went, active: Panels.active, mode: Panels.mode });
			}
			if (act === "open") {
				if (!name)
					return root.err("panel name required");
				Panels.open(name, mode || "");
				return root.ok({ active: Panels.active, mode: Panels.mode });
			}
			if (act === "toggle") {
				if (!name)
					return root.err("panel name required");
				Panels.toggle(name, mode || "");
				return root.ok({ active: Panels.active, mode: Panels.mode });
			}
			if (act === "lock") {
				Panels.lockScreen(false);
				return root.ok({ locked: true });
			}
			if (act === "screensaver") {
				if (!Panels.locked)
					Panels.screensaver = !Panels.screensaver;
				return root.ok({ screensaver: Panels.screensaver });
			}
			return root.err("unknown panel action: " + act);
		}

		function mode(domain: string, action: string, value: string): string {
			var dom = String(domain || "status").toLowerCase();
			var act = String(action || "status").toLowerCase();
			if (dom === "status")
				return root.ok(root.modesSnapshot());
			if (dom === "focus" || dom === "dnd") {
				if (act === "status")
					return root.ok({ focus: Modes.focus, focusLeft: Modes.focusLeft, focusUntil: Modes.focusUntil, focusDim: !!Prefs.values.focusDim, focusWallpaper: !!Prefs.values.focusWallpaper });
				if (act === "on") {
					var mins = parseInt(value || "0", 10);
					Modes.focusFor(isNaN(mins) || mins < 0 ? 0 : mins, 0);
				} else if (act === "off") {
					Modes.focus = false;
				} else if (act === "toggle") {
					if (Modes.focus)
						Modes.focus = false;
					else
						Modes.focusFor(0, 0);
				} else if (act === "dim") {
					var dv = root.parseBool(value);
					if (dv === null)
						return root.err("expected on/off for focus dim");
					Prefs.set("focusDim", dv);
					if (Modes.focus)
						Modes.dimOthers(dv);
				} else if (act === "wallpaper") {
					var wv = root.parseBool(value);
					if (wv === null)
						return root.err("expected on/off for focus wallpaper");
					Prefs.set("focusWallpaper", wv);
				} else {
					return root.err("unknown focus action: " + act);
				}
				return root.ok({ focus: Modes.focus, focusLeft: Modes.focusLeft, focusDim: !!Prefs.values.focusDim, focusWallpaper: !!Prefs.values.focusWallpaper });
			}
			if (dom === "nightlight") {
				if (act === "status")
					return root.ok({ nightLight: Modes.nightLight, kelvin: Modes.nightLightKelvin, strength: Modes.nightLightStrength, nightStart: Modes.nightStart, dayStart: Modes.dayStart });
				if (act === "on") {
					if (!Modes.nightLight)
						Modes.toggleNightLight();
				} else if (act === "off") {
					if (Modes.nightLight)
						Modes.toggleNightLight();
				} else if (act === "toggle") {
					Modes.toggleNightLight();
				} else if (act === "kelvin") {
					var k = parseInt(value || "", 10);
					if (isNaN(k) || k < 1500 || k > 6500)
						return root.err("kelvin must be 1500..6500");
					Modes.setNightLightKelvin(k);
				} else if (act === "schedule") {
					var parts = String(value || "").split(",");
					if (parts.length !== 2 || !Modes.setSchedule(parts[0].trim(), parts[1].trim()))
						return root.err("schedule expects HH:MM,HH:MM (24-hour)");
				} else {
					return root.err("unknown nightlight action: " + act);
				}
				return root.ok({ nightLight: Modes.nightLight, kelvin: Modes.nightLightKelvin, nightStart: Modes.nightStart, dayStart: Modes.dayStart });
			}
			if (dom === "record" || dom === "recording") {
				if (act === "status")
					return root.ok({ recording: Modes.recording, state: Modes.recordingState });
				if (act === "start")
					Modes.startRecording();
				else if (act === "stop")
					Modes.stopRecording();
				else if (act === "audio" || act === "mic" || act === "cam") {
					var rv = root.parseBool(value);
					if (rv === null)
						return root.err("expected on/off for record " + act);
					Modes.setRecordSource(act, rv);
				} else {
					return root.err("unknown record action: " + act);
				}
				return root.ok({ recording: Modes.recording, state: Modes.recordingState });
			}
			return root.err("unknown mode domain: " + dom);
		}

		function audio(action: string, target: string, value: string): string {
			var act = String(action || "status").toLowerCase();
			if (act === "status")
				return root.ok(root.audioSnapshot());
			if (act === "vol" || act === "volume") {
				var s = String(value || target || "").trim();
				if (s.startsWith("+") || s.startsWith("-")) {
					var d = parseInt(s, 10);
					if (isNaN(d))
						return root.err("invalid volume delta: " + s);
					Audio.step(d);
				} else {
					var v = parseInt(s, 10);
					if (isNaN(v))
						return root.err("invalid volume: " + s);
					Audio.setVolume(Math.max(0, Math.min(100, v)));
				}
				return root.ok({ volume: Audio.volume, muted: Audio.muted });
			}
			if (act === "mute") {
				var m = root.parseBool(value || target);
				if (m === null)
					Audio.toggleMute();
				else if (Audio.muted !== m)
					Audio.toggleMute();
				return root.ok({ volume: Audio.volume, muted: Audio.muted });
			}
			if (act === "mic" || act === "mic-volume") {
				var mv = parseInt(String(value || target || ""), 10);
				if (isNaN(mv))
					return root.err("invalid mic volume");
				Audio.setInputVolume(Math.max(0, Math.min(100, mv)));
				return root.ok({ inputVolume: Audio.inputVolume, inputMuted: Audio.inputMuted });
			}
			if (act === "mic-mute") {
				var mm = root.parseBool(value || target);
				if (mm === null)
					Audio.toggleInputMute();
				else if (Audio.inputMuted !== mm)
					Audio.toggleInputMute();
				return root.ok({ inputVolume: Audio.inputVolume, inputMuted: Audio.inputMuted });
			}
			if (act === "call-mute") {
				var cm = root.parseBool(value || target);
				if (cm === null)
					Audio.toggleCallMute();
				else
					Audio.setCallMute(cm);
				return root.ok({ mutedForCall: Audio.mutedForCall, inputMuted: Audio.inputMuted });
			}
			if (act === "stream-volume" || act === "stream-mute" || act === "stream-focus") {
				var list = Audio.streams || [];
				var needle = String(target || "").trim().toLowerCase();
				if (needle === "")
					return root.err("audio stream target required");
				var idNum = parseInt(needle, 10);
				var match = null;
				for (var i = 0; i < list.length; i++) {
					var n = list[i];
					if (!n)
						continue;
					if ((!isNaN(idNum) && n.id === idNum) || Audio.streamTitle(n).toLowerCase().indexOf(needle) >= 0) {
						match = n;
						break;
					}
				}
				if (!match)
					return root.err("audio stream not found: " + target);
				if (act === "stream-focus") {
					Audio.focusStream(match);
					return root.ok({ focused: match.id, title: Audio.streamTitle(match) });
				}
				if (act === "stream-volume") {
					var rawSv = String(value || "").trim();
					var sv = parseInt(rawSv, 10);
					if (isNaN(sv))
						return root.err("invalid stream volume");
					var nextSv = (rawSv.startsWith("+") || rawSv.startsWith("-")) ? (Audio.streamVolume(match) + sv) : sv;
					Audio.setStreamVolume(match, Math.max(0, Math.min(100, nextSv)));
				} else {
					var sm = root.parseBool(value);
					var curMuted = !!(match.audio && match.audio.muted);
					if (sm === null || curMuted !== sm)
						Audio.toggleStreamMute(match);
				}
				return root.ok({ id: match.id, title: Audio.streamTitle(match), volume: Audio.streamVolume(match), muted: !!(match.audio && match.audio.muted) });
			}
			if (act === "sink" || act === "source") {
				var devs = Audio.devices(act === "sink") || [];
				var q = String(target || "").trim().toLowerCase();
				if (q === "")
					return root.err(act + " device target required");
				var did = parseInt(q, 10);
				var chosen = null;
				for (var j = 0; j < devs.length; j++) {
					if ((!isNaN(did) && devs[j].value === did) || String(devs[j].label || "").toLowerCase().indexOf(q) >= 0) {
						chosen = devs[j];
						break;
					}
				}
				if (!chosen)
					return root.err(act + " device not found: " + target);
				Audio.choose(chosen.value);
				return root.ok({ selected: chosen.value, label: chosen.label });
			}
			if (act === "media") {
				var ma = String(target || "status").toLowerCase();
				if (ma === "status") {
					var snap = root.audioSnapshot();
					return root.ok({ playing: snap.playing, players: snap.players });
				}
				if (ma === "seek") {
					var ps = Audio.mprisPlayers || [];
					var pl = ps[0] ?? null;
					if (!pl)
						return root.err("no active media player");
					if (!pl.canSeek)
						return root.err("player does not support seeking");
					var rawSec = String(value || "").trim();
					var sec = parseFloat(rawSec);
					if (isNaN(sec))
						return root.err("invalid seek seconds: " + value);
					var dest = (rawSec.startsWith("+") || rawSec.startsWith("-")) ? ((pl.position || 0) + sec) : sec;
					var maxLen = pl.length || 0;
					pl.position = maxLen > 0 ? Math.max(0, Math.min(maxLen, dest)) : Math.max(0, dest);
					return root.ok({ identity: String(pl.identity ?? ""), position: Math.round(pl.position || 0), length: Math.round(maxLen) });
				}
				if (ma === "prev")
					ma = "previous";
				if (ma === "toggle")
					ma = "play-pause";
				Audio.mediaControl(ma);
				return root.ok({ action: ma });
			}
			return root.err("unknown audio action: " + act);
		}

		function brightness(action: string, value: string): string {
			var act = String(action || "status").toLowerCase();
			if (act === "status")
				return root.ok({ available: Brightness.percent >= 0, percent: Brightness.percent });
			if (Brightness.percent < 0)
				return root.err("no backlight device available");
			if (act === "set") {
				var v = parseInt(value || "", 10);
				if (isNaN(v))
					return root.err("invalid brightness percent");
				Brightness.setPercent(Math.max(0, Math.min(100, v)));
				return root.ok({ percent: Brightness.percent });
			}
			if (act === "step") {
				var d = parseInt(value || "", 10);
				if (isNaN(d))
					return root.err("invalid brightness step");
				Brightness.step(d);
				return root.ok({ percent: Brightness.percent });
			}
			return root.err("unknown brightness action: " + act);
		}

		function notifications(action: string, target: string, arg: string): string {
			var act = String(action || "list").toLowerCase();
			if (act === "list") {
				var items = [];
				for (var i = 0; i < Notifications.history.count; i++) {
					var r = Notifications.history.get(i);
					items.push({
						id: r.nid,
						app: String(r.appName ?? ""),
						summary: String(r.summary ?? ""),
						body: String(r.body ?? ""),
						urgency: r.urgency,
						time: r.time,
						actions: root.extractActions(r.actions)
					});
				}
				return root.ok({ count: items.length, toastsCount: Notifications.toasts.count, items: items });
			}
			if (act === "clear") {
				Notifications.clear();
				return root.ok({ count: Notifications.history.count });
			}
			if (act === "dismiss") {
				var nid = parseInt(target || "", 10);
				if (isNaN(nid))
					return root.err("notification id required");
				Notifications.dismiss(nid);
				return root.ok({ dismissed: nid });
			}
			if (act === "dismiss-app") {
				if (!target)
					return root.err("app name required");
				Notifications.dismissApp(target);
				return root.ok({ dismissedApp: target });
			}
			if (act === "activate") {
				var aid = parseInt(target || "", 10);
				if (isNaN(aid))
					return root.err("notification id required");
				Notifications.activate(aid);
				return root.ok({ activated: aid });
			}
			if (act === "invoke") {
				var iid = parseInt(target || "", 10);
				if (isNaN(iid) || !arg)
					return root.err("notification id and action identifier required");
				Notifications.invoke(iid, arg);
				return root.ok({ invoked: iid, action: arg });
			}
			return root.err("unknown notifications action: " + act);
		}

		function net(domain: string, action: string, target: string): string {
			var dom = String(domain || "status").toLowerCase();
			var act = String(action || "status").toLowerCase();
			if (dom === "status")
				return root.ok(root.netSnapshot());
			if (dom === "wifi") {
				if (act === "list") {
					var nets = [];
					var raw = System.wifi?.networks?.values ?? [];
					for (var i = 0; i < raw.length; i++) {
						var w = raw[i];
						if (!w)
							continue;
						nets.push({
							ssid: String(w.name ?? ""),
							connected: !!w.connected,
							known: !!w.known,
							signal: Math.round(System.signalPercent(w))
						});
					}
					return root.ok({ enabled: System.wifiOn, status: System.wifiStatus, networks: nets });
				}
				var wwant = root.parseBool(act);
				if (act === "toggle")
					System.toggleWifi();
				else if (wwant !== null) {
					if (System.wifiOn !== wwant)
						System.toggleWifi();
				} else if (act !== "status") {
					return root.err("unknown wifi action: " + act);
				}
				return root.ok({ wifiOn: System.wifiOn, wifiStatus: System.wifiStatus });
			}
			if (dom === "bt" || dom === "bluetooth") {
				var devs = System.btAdapter?.devices?.values ?? [];
				if (act === "list") {
					var out = [];
					for (var j = 0; j < devs.length; j++) {
						var d = devs[j];
						if (!d)
							continue;
						out.push({
							name: System.btName(d),
							address: String(d.address ?? ""),
							paired: !!d.paired,
							connected: !!d.connected,
							battery: System.btBattery(d)
						});
					}
					return root.ok({ enabled: System.btEnabled, status: System.btStatus, devices: out });
				}
				var bwant = root.parseBool(act);
				if (act === "toggle") {
					System.toggleBt();
				} else if (bwant !== null) {
					if (System.btEnabled !== bwant)
						System.toggleBt();
				} else if (act === "connect" || act === "disconnect") {
					var q = String(target || "").trim().toLowerCase();
					if (q === "")
						return root.err("bluetooth device target required");
					var found = null;
					for (var k = 0; k < devs.length; k++) {
						var bd = devs[k];
						if (!bd)
							continue;
						if (String(bd.address ?? "").toLowerCase() === q || System.btName(bd).toLowerCase().indexOf(q) >= 0) {
							found = bd;
							break;
						}
					}
					if (!found)
						return root.err("bluetooth device not found: " + target);
					if (act === "connect")
						found.connect();
					else
						found.disconnect();
					return root.ok({ action: act, name: System.btName(found), address: String(found.address ?? "") });
				} else if (act !== "status") {
					return root.err("unknown bluetooth action: " + act);
				}
				return root.ok({ btEnabled: System.btEnabled, btStatus: System.btStatus });
			}
			return root.err("unknown net domain: " + dom);
		}

		function special(action: string, name: string, monitor: string): string {
			var act = String(action || "list").toLowerCase();
			if (act === "list")
				return root.ok({ open: Hypr.specials, active: Hypr.activeSpecials });
			if (!name)
				return root.err("special workspace name required");
			if (act === "show")
				Hypr.showSpecial(name);
			else if (act === "toggle")
				Hypr.toggleSpecial(name, monitor || "");
			else if (act === "close")
				Hypr.closeSpecial(name);
			else
				return root.err("unknown special action: " + act);
			return root.ok({ action: act, name: name });
		}

		function look(action: string, value: string): string {
			var act = String(action || "status").toLowerCase();
			if (act === "status")
				return root.ok({ theme: Theme.ui?.theme?.name ?? "", wallpaper: Theme.wallpaperPath, wallpaperName: Theme.wallpaperName });
			if (act === "wallpaper") {
				if (!value)
					return root.err("wallpaper path or stem required");
				Theme.setWallpaper(value);
				return root.ok({ wallpaper: value });
			}
			if (act === "preview-clear") {
				Theme.clearPreview();
				return root.ok({ cleared: true });
			}
			return root.err("unknown look action: " + act);
		}

		function prefs(action: string, key: string, value: string): string {
			var act = String(action || "list").toLowerCase();
			if (act === "list")
				return root.ok(root.prefsSnapshot());
			if (act === "hidden-apps")
				return root.ok({ hiddenApps: Prefs.hiddenApps });
			if (act === "hide-app") {
				if (!key)
					return root.err("app id required");
				Prefs.hideApp(key);
				return root.ok({ hidden: key });
			}
			if (act === "unhide-app") {
				if (!key)
					return root.err("app id required");
				Prefs.unhideApp(key);
				return root.ok({ unhidden: key });
			}
			if (!key)
				return root.err("pref key required");
			if (act === "get") {
				if (!(key in Prefs.defaults))
					return root.err("unknown pref key: " + key);
				return root.ok({ key: key, value: Prefs.values[key], defaultValue: Prefs.defaults[key] });
			}
			if (act === "reset") {
				if (!(key in Prefs.defaults))
					return root.err("unknown pref key: " + key);
				Prefs.reset(key);
				return root.ok({ key: key, value: Prefs.values[key] });
			}
			if (act === "set") {
				if (!(key in Prefs.defaults))
					return root.err("unknown pref key: " + key);
				var parsed;
				try {
					parsed = JSON.parse(value);
				} catch (e) {
					parsed = value;
				}
				var defVal = Prefs.defaults[key];
				if (Array.isArray(defVal) ? !Array.isArray(parsed) : typeof parsed !== typeof defVal)
					return root.err("invalid type for pref " + key + " (expected " + (Array.isArray(defVal) ? "array" : typeof defVal) + ")");
				Prefs.set(key, parsed);
				return root.ok({ key: key, value: Prefs.values[key] });
			}
			return root.err("unknown prefs action: " + act);
		}

		function weather(action: string): string {
			var act = String(action || "status").toLowerCase();
			if (act === "refresh")
				Weather.refresh();
			else if (act !== "status")
				return root.err("unknown weather action: " + act);
			return root.ok({
				location: Weather.location,
				current: Weather.current,
				today: Weather.today,
				hourly: Weather.hourlyForecast,
				days: Weather.forecastDays,
				lastError: Weather.lastError
			});
		}

		function keybinds(filter: string): string {
			var q = String(filter || "").trim().toLowerCase();
			var items = [];
			var list = Keybinds.entries || [];
			for (var i = 0; i < list.length; i++) {
				var e = list[i];
				if (!e)
					continue;
				var hay = (String(e.category || "") + " " + String(e.action || "") + " " + String(e.chord || "")).toLowerCase();
				if (q && hay.indexOf(q) < 0)
					continue;
				items.push({
					category: String(e.category ?? ""),
					action: String(e.action ?? ""),
					chord: String(e.chord ?? "")
				});
			}
			return root.ok({ count: items.length, items: items });
		}

		function commands(action: string, target: string): string {
			var act = String(action || "list").toLowerCase();
			if (act === "list") {
				var out = [];
				var list = Commands.all || [];
				for (var i = 0; i < list.length; i++) {
					var c = list[i];
					if (!c)
						continue;
					out.push({
						id: String(c.id ?? ""),
						group: String(c.group ?? ""),
						name: Commands.label(c),
						desc: typeof c.desc === "function" ? String(c.desc()) : String(c.desc ?? ""),
						active: !!c.active,
						bind: String(c.bind ?? "")
					});
				}
				return root.ok({ count: out.length, items: out });
			}
			if (act === "run") {
				if (!target)
					return root.err("command id required");
				var cmd = Commands.get(target);
				if (!cmd)
					return root.err("unknown launcher command: " + target);
				Commands.run(target);
				return root.ok({ ran: target, name: Commands.label(cmd) });
			}
			return root.err("unknown commands action: " + act);
		}

		function apps(action: string, query: string): string {
			var act = String(action || "list").toLowerCase();
			var all = DesktopEntries.applications.values ?? [];
			var hidden = Prefs.hiddenAppIds || [];
			if (act === "list") {
				var q = String(query || "").trim().toLowerCase();
				var out = [];
				for (var i = 0; i < all.length; i++) {
					var e = all[i];
					if (!e)
						continue;
					var eid = String(e.id ?? "");
					var ename = String(e.name ?? "");
					var ecom = String(e.comment ?? "");
					if (q && (eid + " " + ename + " " + ecom).toLowerCase().indexOf(q) < 0)
						continue;
					out.push({
						id: eid,
						name: ename,
						comment: ecom,
						hidden: hidden.indexOf(eid) >= 0
					});
				}
				out.sort((a, b) => a.name.localeCompare(b.name));
				return root.ok({ count: out.length, items: out });
			}
			if (act === "launch") {
				if (!query)
					return root.err("app id or name required");
				var exact = DesktopEntries.byId(query);
				var chosen = exact;
				if (!chosen) {
					var needle = String(query).toLowerCase();
					for (var j = 0; j < all.length; j++) {
						var cand = all[j];
						if (!cand)
							continue;
						if (String(cand.id ?? "").toLowerCase() === needle || String(cand.name ?? "").toLowerCase() === needle) {
							chosen = cand;
							break;
						}
					}
					if (!chosen) {
						for (var k = 0; k < all.length; k++) {
							var cand2 = all[k];
							if (!cand2)
								continue;
							if (String(cand2.id ?? "").toLowerCase().indexOf(needle) >= 0 || String(cand2.name ?? "").toLowerCase().indexOf(needle) >= 0) {
								chosen = cand2;
								break;
							}
						}
					}
				}
				if (!chosen)
					return root.err("app not found: " + query);
				Hypr.exec(Commands.entryCommand(chosen));
				return root.ok({ launched: String(chosen.id ?? ""), name: String(chosen.name ?? "") });
			}
			return root.err("unknown apps action: " + act);
		}
	}
}

pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick
import "WeatherModel.js" as WeatherModel

// Open-Meteo's forecast every 15 minutes, for the town set in the settings (Open-Meteo's
// geocoding finds it), or automatically via nearby Wi-Fi AP geolocation (Positon / BeaconDB)
// with IP geolocation (ipwho.is) as fallback when Wi-Fi is unavailable.
Singleton {
	id: root

	// parseOpenMeteoCurrent's fields; null until the first forecast arrives.
	property var current: null
	property var today: ({ high: "", low: "" })
	property var hourlyForecast: []
	property var forecastDays: []
	// Where the forecast is for.
	property string location: ""
	// What went wrong, while there is no forecast to show instead.
	property string lastError: ""
	// Failed tries in a row while there is no forecast.
	property int retries: 0
	// The town set in the settings, once found: { city, name, latitude, longitude }.
	property var cityPlace: null
	// Cached Wi-Fi geolocation for the strongest visible BSSID: { bssid, name, latitude, longitude }.
	property var wifiPlace: null
	property bool refreshPending: false

	// Open-Meteo answered curl's own User-Agent with 403 (2026-11-20); a name of its own passes.
	readonly property var curl: ["curl", "-fsS", "-A", "weather-widget/1.0"]
	readonly property string cacheDir: (Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache") + "/quickshell"

	function show(report, loc, keepError): void {
		if (loc !== undefined)
			location = loc;
		current = WeatherModel.parseOpenMeteoCurrent(report);
		hourlyForecast = WeatherModel.parseOpenMeteoHourly(report);
		forecastDays = WeatherModel.parseOpenMeteoDaily(report, Qt.formatDate(new Date(), "yyyy-MM-dd"));
		today = WeatherModel.parseTodayHighLow(report);
		if (!keepError)
			lastError = "";
		retries = 0;
	}

	// Single-flight JSON fetcher (GET or POST with JSON body).
	function fetchJson(url: string, timeoutSec: int, onOk, onErr, postBody): void {
		if (fetcher.running || wifiScanner.running) {
			refreshPending = true;
			return;
		}
		fetcher.onOk = onOk;
		fetcher.onErr = onErr;
		var args = root.curl.concat(["--max-time", String(timeoutSec)]);
		if (postBody !== undefined && postBody !== null)
			args = args.concat(["-X", "POST", "-H", "Content-Type: application/json", "-d", JSON.stringify(postBody)]);
		fetcher.command = args.concat([url]);
		fetcher.running = true;
	}

	function refresh(): void {
		if (fetcher.running || wifiScanner.running) {
			refreshPending = true;
			return;
		}
		var city = Prefs.values.weatherCity.trim();
		if (city !== "" && cityPlace?.city === city) {
			fetchForecast(cityPlace.latitude, cityPlace.longitude, cityPlace.name, false);
			return;
		}
		if (city !== "") {
			fetchJson("https://geocoding-api.open-meteo.com/v1/search?count=1&language=en&format=json&name=" + encodeURIComponent(city), 4,
				data => {
					if (city !== Prefs.values.weatherCity.trim()) {
						root.refresh();
						return;
					}
					var found = data?.results?.[0] ?? null;
					if (!found) {
						root.lastError = "No place called " + city;
						root.detectAuto(true);
						return;
					}
					root.cityPlace = { city: city, name: found.name, latitude: found.latitude, longitude: found.longitude };
					root.fetchForecast(found.latitude, found.longitude, found.name, false);
				},
				() => root.fail("Offline — couldn't find " + city));
			return;
		}
		detectAuto(false);
	}

	function detectAuto(keepError: bool): void {
		wifiScanner.keepError = keepError;
		wifiScanner.running = true;
	}

	function fetchByWifi(aps: var, keepError: bool): void {
		var body = { wifiAccessPoints: aps, fallbacks: { ipf: false } };
		var strongest = aps[0].macAddress;
		var onCoords = (lat, lon) => root.reverseGeocode(lat, lon, strongest, keepError);
		var tryBeaconDb = () => {
			root.fetchJson("https://api.beacondb.net/v1/geolocate", 4,
				found => {
					var loc = found?.location;
					if (loc && typeof loc.lat === "number" && typeof loc.lng === "number")
						onCoords(loc.lat, loc.lng);
					else
						root.fetchByIp(keepError);
				},
				() => root.fetchByIp(keepError), body);
		};
		fetchJson("https://api.positon.xyz/v1/geolocate?key=test", 4,
			found => {
				var loc = found?.location;
				if (loc && typeof loc.lat === "number" && typeof loc.lng === "number")
					onCoords(loc.lat, loc.lng);
				else
					tryBeaconDb();
			},
			() => tryBeaconDb(), body);
	}

	function reverseGeocode(lat: real, lon: real, bssid: string, keepError: bool): void {
		var finish = name => {
			if (name !== "")
				root.wifiPlace = { bssid: bssid, name: name, latitude: lat, longitude: lon };
			root.fetchForecast(lat, lon, name, keepError);
		};
		var tryNominatim = () => {
			root.fetchJson("https://nominatim.openstreetmap.org/reverse?format=jsonv2&zoom=10&accept-language=en&lat=" + lat + "&lon=" + lon, 4,
				data => finish(WeatherModel.parseReverseCity(data)),
				() => finish(""));
		};
		fetchJson("https://api.bigdatacloud.net/data/reverse-geocode-client?localityLanguage=en&latitude=" + lat + "&longitude=" + lon, 4,
			data => {
				var name = WeatherModel.parseReverseCity(data);
				if (name !== "")
					finish(name);
				else
					tryNominatim();
			},
			() => tryNominatim());
	}

	function fetchByIp(keepError: bool): void {
		fetchJson("https://ipwho.is/?fields=success,city,latitude,longitude", 4,
			found => {
				if (found?.success && typeof found.latitude === "number" && typeof found.longitude === "number")
					root.fetchForecast(found.latitude, found.longitude, found.city || "", keepError);
				else
					root.fail("Couldn't detect location");
			},
			() => root.fail("Offline — couldn't detect location"));
	}

	function fetchForecast(latitude: real, longitude: real, loc: string, keepError: bool): void {
		var url = "https://api.open-meteo.com/v1/forecast"
			+ "?latitude=" + latitude + "&longitude=" + longitude
			+ "&daily=weather_code,temperature_2m_max,temperature_2m_min"
			+ "&current=temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,weather_code,is_day"
			+ "&hourly=temperature_2m,precipitation_probability,weather_code,is_day"
			+ "&forecast_hours=27&forecast_days=4&timezone=auto";
		fetchJson(url, 6,
			report => {
				try {
					if (!report || !report.current || !report.hourly || !report.daily)
						throw new Error("Unexpected forecast payload");
					root.show(report, loc, keepError);
					cacheFile.setText(JSON.stringify({ time: Date.now(), location: root.location, report: report }));
				} catch (e) {
					root.fail("Forecast unavailable");
				}
			},
			() => root.fail("Offline — couldn't fetch forecast"));
	}

	function fail(message: string): void {
		if (!current) {
			lastError = message;
			retryTimer.interval = Math.min(30000, 1000 * Math.pow(2, retries));
			retries++;
			retryTimer.restart();
		}
	}

	Component.onCompleted: {
		try {
			var kept = JSON.parse(cacheFile.text());
			if (Date.now() - kept.time < 2 * 3600 * 1000)
				show(kept.report, kept.location, false);
		} catch (e) {}
		refresh();
	}

	FileView {
		id: cacheFile
		path: root.cacheDir + "/weather.json"
		blockLoading: true
		printErrors: false
	}

	Connections {
		target: Prefs.values
		function onWeatherCityChanged() {
			root.retries = 0;
			root.refresh();
		}
	}

	Process {
		id: wifiScanner
		property bool keepError: false
		command: ["nmcli", "-t", "-f", "BSSID,SIGNAL", "dev", "wifi", "list"]
		stdout: StdioCollector { id: wifiOut }
		onExited: code => {
			if (root.refreshPending) {
				root.refreshPending = false;
				Qt.callLater(root.refresh);
				return;
			}
			var aps = code === 0 ? WeatherModel.parseWifiAps(wifiOut.text) : [];
			if (aps.length === 0) {
				Qt.callLater(() => root.fetchByIp(wifiScanner.keepError));
				return;
			}
			if (root.wifiPlace && root.wifiPlace.bssid === aps[0].macAddress) {
				var p = root.wifiPlace;
				Qt.callLater(() => root.fetchForecast(p.latitude, p.longitude, p.name, wifiScanner.keepError));
				return;
			}
			Qt.callLater(() => root.fetchByWifi(aps, wifiScanner.keepError));
		}
	}

	Process {
		id: fetcher
		property var onOk: null
		property var onErr: null
		stdout: StdioCollector { id: fetchOut }
		onExited: code => {
			var ok = onOk, err = onErr;
			onOk = null;
			onErr = null;
			if (root.refreshPending) {
				root.refreshPending = false;
				Qt.callLater(root.refresh);
				return;
			}
			if (code !== 0 || fetchOut.text.trim() === "") {
				if (err)
					err();
				return;
			}
			try {
				var parsed = JSON.parse(fetchOut.text);
				if (ok)
					Qt.callLater(() => ok(parsed));
			} catch (e) {
				if (err)
					err();
			}
		}
	}

	Connections {
		target: System
		function onOnlineChanged() {
			if (System.online) {
				root.wifiPlace = null;
				root.retries = 0;
				root.refresh();
			}
		}
	}

	Timer {
		id: retryTimer
		onTriggered: root.refresh()
	}

	Timer {
		interval: 15 * 60 * 1000
		running: true
		repeat: true
		onTriggered: root.refresh()
	}
}

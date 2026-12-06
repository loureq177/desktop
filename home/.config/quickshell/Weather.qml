pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick
import "WeatherModel.js" as WeatherModel

// Open-Meteo's forecast every 15 minutes, for the town set in the settings (Open-Meteo's
// geocoding finds it), ~/.config/weather.json's place, or wherever ipwho.is puts this IP.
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

	// Single-flight JSON fetcher: coalesces overlapping refreshes instead of dropping or racing.
	function fetchJson(url: string, timeoutSec: int, onOk, onErr): void {
		if (fetcher.running) {
			refreshPending = true;
			return;
		}
		fetcher.onOk = onOk;
		fetcher.onErr = onErr;
		fetcher.command = root.curl.concat(["--max-time", String(timeoutSec), url]);
		fetcher.running = true;
	}

	function refresh(): void {
		if (fetcher.running) {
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
						root.fetchByIp(true);
						return;
					}
					root.cityPlace = { city: city, name: found.name, latitude: found.latitude, longitude: found.longitude };
					root.fetchForecast(found.latitude, found.longitude, found.name, false);
				},
				() => root.fail("Offline — couldn't find " + city));
			return;
		}
		var place = WeatherModel.parseLocationFile(placeFile.text());
		if (place.latitude !== null)
			fetchForecast(place.latitude, place.longitude, place.name, false);
		else
			fetchByIp(false);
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
				root.show(report, loc, keepError);
				cacheFile.setText(JSON.stringify({ time: Date.now(), location: root.location, report: report }));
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

	FileView {
		id: placeFile
		path: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/weather.json"
		blockLoading: true
		printErrors: false
		watchChanges: true
		onFileChanged: reload()
	}

	Connections {
		target: Prefs.values
		function onWeatherCityChanged() {
			root.retries = 0;
			root.refresh();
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
			if (System.online && !root.current) {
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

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

	// Open-Meteo answered curl's own User-Agent with 403 (2026-11-20); a name of its own passes.
	readonly property var curl: ["curl", "-fsS", "-A", "weather-widget/1.0"]
	readonly property string cacheDir: (Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache") + "/quickshell"

	// A report shown, fresh or the last one kept (up to 2 h old: "Now" is its first hour).
	function show(report): void {
		current = WeatherModel.parseOpenMeteoCurrent(report);
		hourlyForecast = WeatherModel.parseOpenMeteoHourly(report);
		forecastDays = WeatherModel.parseOpenMeteoDaily(report, Qt.formatDate(new Date(), "yyyy-MM-dd"));
		today = WeatherModel.parseTodayHighLow(report);
		lastError = "";
		retries = 0;
	}

	function refresh(): void {
		var city = Prefs.values.weatherCity.trim();
		if (city !== "" && cityPlace?.city === city) {
			location = cityPlace.name;
			fetchForecast(cityPlace.latitude, cityPlace.longitude);
			return;
		}
		if (city !== "" && !cityProc.running) {
			cityProc.city = city;
			cityProc.command = root.curl.concat(["--max-time", "4", "https://geocoding-api.open-meteo.com/v1/search?count=1&language=en&format=json&name=" + encodeURIComponent(city)]);
			cityProc.running = true;
			return;
		}
		var place = WeatherModel.parseLocationFile(placeFile.text());
		if (place.latitude !== null) {
			location = place.name;
			fetchForecast(place.latitude, place.longitude);
		} else if (!ipProc.running) {
			ipProc.running = true;
		}
	}

	// Without a forecast yet (offline at login, a slow answer) the bar has nothing to
	// show: it tries again as a browser does, after 1 s, 2, 4… up to 30.
	function fail(message: string): void {
		if (!current) {
			lastError = message;
			retryTimer.interval = Math.min(30000, 1000 * Math.pow(2, retries));
			retries++;
			retryTimer.restart();
		}
	}

	// One at a time: a refresh asked for meanwhile gets the same forecast.
	function fetchForecast(latitude: real, longitude: real): void {
		if (forecastProc.running)
			return;
		forecastProc.command = root.curl.concat(["--max-time", "6", "https://api.open-meteo.com/v1/forecast"
			+ "?latitude=" + latitude
			+ "&longitude=" + longitude
			+ "&daily=weather_code,temperature_2m_max,temperature_2m_min"
			+ "&current=temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,weather_code,is_day"
			+ "&hourly=temperature_2m,precipitation_probability,weather_code,is_day"
			+ "&forecast_hours=27"
			+ "&forecast_days=4"
			+ "&timezone=auto"]);
		forecastProc.running = true;
	}

	Component.onCompleted: {
		Quickshell.execDetached(["mkdir", "-p", cacheDir]);
		try {
			var kept = JSON.parse(cacheFile.text());
			if (Date.now() - kept.time < 2 * 3600 * 1000) {
				location = kept.location;
				show(kept.report);
			}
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
		// Kept current here: text() right after a reload() is the read before.
		watchChanges: true
		onFileChanged: reload()
	}

	// Another town: its forecast at once.
	Connections {
		target: Prefs.values
		function onWeatherCityChanged() {
			root.retries = 0;
			root.refresh();
		}
	}

	Process {
		id: cityProc
		property string city: ""
		onExited: code => {
			if (code !== 0)
				root.fail("Offline — couldn't find " + city);
		}
		stdout: StdioCollector {
			onStreamFinished: {
				var found = null;
				try {
					found = JSON.parse(this.text).results?.[0] ?? null;
				} catch (e) {
					found = null;
				}
				if (cityProc.city !== Prefs.values.weatherCity.trim())
					return;
				if (!found) {
					// Not a place Open-Meteo knows: the network's, and a word why.
					root.lastError = "No place called " + cityProc.city;
					ipProc.running = true;
					return;
				}
				root.cityPlace = { city: cityProc.city, name: found.name, latitude: found.latitude, longitude: found.longitude };
				root.location = found.name;
				root.fetchForecast(found.latitude, found.longitude);
			}
		}
	}

	Process {
		id: ipProc
		// ipwho.is answers 200 with success=false when it cannot place the address.
		command: root.curl.concat(["--max-time", "4", "https://ipwho.is/?fields=success,city,latitude,longitude"])
		onExited: code => {
			if (code !== 0)
				root.fail("Offline — couldn't detect location");
		}
		stdout: StdioCollector {
			onStreamFinished: {
				if (this.text.trim() === "")
					return;
				try {
					var found = JSON.parse(this.text);
					if (found.success && typeof found.latitude === "number" && typeof found.longitude === "number") {
						root.location = found.city || "";
						root.fetchForecast(found.latitude, found.longitude);
					} else {
						root.fail("Couldn't detect location");
					}
				} catch (e) {
					root.fail("Couldn't detect location");
				}
			}
		}
	}

	Process {
		id: forecastProc
		onExited: code => {
			if (code !== 0)
				root.fail("Offline — couldn't fetch forecast");
		}
		stdout: StdioCollector {
			onStreamFinished: {
				if (this.text.trim() === "")
					return;
				try {
					var report = JSON.parse(this.text);
					root.show(report);
					cacheFile.setText(JSON.stringify({ time: Date.now(), location: root.location, report: report }));
				} catch (e) {
					root.fail("Couldn't read the forecast");
				}
			}
		}
	}

	// Up at login often after the shell: tried at once, the waits from the start.
	Connections {
		target: Net
		function onOnlineChanged() {
			if (Net.online && !root.current) {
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

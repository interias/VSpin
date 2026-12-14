## Entwicklerwerkzeug „Live-Look“: liest alle POLL_S Sekunden `res://dev/live_look.json` und wendet Farbton, Himmel und
## Lautstärken auf die laufende Fahrt an – ohne Neustart, ohne Weltneubau, ohne Bus-Nachricht. Aktiv nur im Debug-Build
## mit dem Schalter FLAG (`godot --path games/island-ride -- --live-look`), nie im Web oder Release (`is_enabled`).
## Schlüssel (alle optional):
##   nature_tint   {Materialname: [r, g, b]} – Faktoren über dem Farbton der Jahreszeit (IslandWorld.tint_nature)
##   sky           {"time": Stunde 0–24 | "realtime" | "timelapse", "weather": Weather.STATES | "changing",
##                  "season": Season.PHASES | "real"}
##   world         {"seed": ganze Zahl ab 0, "vegetation": 0–2, "hills": 0–3, "rebuild": ganze Zahl} – baut die
##                 Landschaft während der Fahrt neu (DevWorldRebuild, IslandWorld.LANDSCAPE). Nur die Insel-Strecke.
##   restart       ganze Zahl ab 0 – eine neue Zahl startet das Spiel neu und setzt die Fahrt fort (DevRestart)
##   sound_volume  0–1
##   wind_volume   0–1
## Es gilt immer „Einstellungen des Spielers + Datei“: ein gelöschter Schlüssel kehrt zum Spielerwert zurück. Die
## Einstellungen selbst bleiben unverändert (nichts davon wird gespeichert). Eine ungültige oder halb geschriebene Datei
## zeigt eine Warnung im HUD, der letzte gültige Stand bleibt.
##
## Gelesen wird der Inhalt, nicht die Änderungszeit: die hat nur Sekundenauflösung und übersähe ein zweites Speichern
## in derselben Sekunde.
class_name DevLiveLook
extends Node

const FLAG := "--live-look"
const DEFAULT_PATH := "res://dev/live_look.json"
const POLL_S := 0.5
const KEYS := ["nature_tint", "sky", "world", "restart", "sound_volume", "wind_volume"]
const WORLD_RANGES := {"seed": [0.0, 1000000.0], "vegetation": [0.0, 2.0], "hills": [0.0, 3.0], "rebuild": [0.0, 1000000.0]}
const SKY_KEYS := ["time", "weather", "season"]

var main: Node3D
var path := DEFAULT_PATH
## Zuletzt gelesener Text (auch ein ungültiger) und der zuletzt gültige Stand.
var _text := ""
var _look: Dictionary = {}
var _since_poll := INF
var _warning: Label
var rebuild: DevWorldRebuild
var restarter: DevRestart
## `restart` of the first valid read (-1 = none): only a change from it restarts, so the new game does not loop.
var _restart_seen = null


## Läuft das Werkzeug? Die Parameter sind für Tests injizierbar.
static func is_enabled(args: PackedStringArray = OS.get_cmdline_user_args(), debug: bool = OS.is_debug_build(),
		web: bool = OS.has_feature("web")) -> bool:
	return debug and not web and FLAG in args


func setup(main_scene: Node3D, file_path: String = DEFAULT_PATH) -> void:
	name = "LiveLook"
	main = main_scene
	path = file_path
	_warning = Label.new()
	_warning.name = "LiveLookWarning"
	_warning.visible = false
	_warning.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_warning.position = Vector2(16.0, 330.0)  # unter der Werte-Tafel
	_warning.add_theme_font_size_override("font_size", 22)
	_warning.add_theme_color_override("font_color", Color(1.0, 0.75, 0.3))
	_warning.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	_warning.add_theme_constant_override("outline_size", 5)
	main.hud.add_child(_warning)
	rebuild = DevWorldRebuild.new()
	rebuild.main = main_scene
	add_child(rebuild)
	restarter = DevRestart.new()
	restarter.main = main_scene
	restarter.report = _warn
	add_child(restarter)
	print("Live-Look aktiv: ", ProjectSettings.globalize_path(path))


## Gezeigte Warnung ("" = keine).
func warning_text() -> String:
	return _warning.text if _warning.visible else ""


## Überschreibt die Datei gerade Zeit, Wetter oder Jahreszeit? Dann zählen diese nicht für Erfolge.
func overrides_sky() -> bool:
	return not (_look.get("sky", {}) as Dictionary).is_empty()


func _process(delta: float) -> void:
	_since_poll += delta
	if _since_poll >= POLL_S:
		_since_poll = 0.0
		poll()
	# Ein Jahreszeitenwechsel (Datum, Menü) färbt die Welt neu: den Farbton der Datei wieder darüberlegen.
	if _look.has("nature_tint") and IslandWorld.nature_tint != _tint():
		IslandWorld.tint_nature(_tint())


## Datei lesen und bei geändertem Inhalt anwenden; ohne Datei bleibt alles, wie es ist.
func poll() -> void:
	if not FileAccess.file_exists(path):
		if _restart_seen == null:
			_restart_seen = -1
		return
	var text := FileAccess.get_file_as_string(path)
	if FileAccess.get_open_error() != OK or (text == _text and not text.is_empty()):
		return
	_text = text
	var json := JSON.new()
	if json.parse(text) != OK:
		_warn("Zeile %d: %s" % [json.get_error_line() + 1, json.get_error_message()])
		return
	var problem := check(json.data)
	if not problem.is_empty():
		_warn(problem)
		return
	_warning.visible = false
	_apply(json.data)
	var restart := int(json.data.get("restart", -1))
	if _restart_seen == null:
		_restart_seen = restart
	elif restart >= 0 and restart != _restart_seen:
		_restart_seen = restart
		restarter.request()


## Fehler im gelesenen Stand ("" = gültig): erst alles prüfen, dann anwenden.
static func check(data: Variant) -> String:
	if not data is Dictionary:
		return "kein JSON-Objekt"
	for key in data:
		if key not in KEYS:
			return "unbekannter Schlüssel „%s“" % key
	for key in ["sound_volume", "wind_volume"]:
		if data.has(key) and not _in_range(data[key], 0.0, 1.0):
			return "%s: Zahl von 0 bis 1" % key
	if data.has("restart") and not _in_range(data["restart"], 0.0, 1000000.0):
		return "restart: Zahl von 0 bis 1000000"
	var world: Variant = data.get("world", {})
	if not world is Dictionary:
		return "world: Objekt"
	for key in world:
		if not WORLD_RANGES.has(key):
			return "unbekannter Schlüssel „world.%s“" % key
		var span: Array = WORLD_RANGES[key]
		if not _in_range(world[key], span[0], span[1]):
			return "world.%s: Zahl von %d bis %d" % [key, span[0], span[1]]
	var tints: Variant = data.get("nature_tint", {})
	if not tints is Dictionary:
		return "nature_tint: Objekt"
	for material in tints:
		var rgb: Variant = tints[material]
		if not (rgb is Array and rgb.size() == 3 and rgb.all(func(c): return _in_range(c, 0.0, 4.0))):
			return "nature_tint.%s: [r, g, b] mit 0 bis 4" % material
	var sky: Variant = data.get("sky", {})
	if not sky is Dictionary:
		return "sky: Objekt"
	for key in sky:
		if key not in SKY_KEYS:
			return "unbekannter Schlüssel „sky.%s“" % key
	if sky.has("time") and not (_in_range(sky["time"], 0.0, 24.0)
			or (sky["time"] is String and sky["time"] in [DayNight.MODE_REALTIME, DayNight.MODE_TIMELAPSE])):
		return "sky.time: Stunde 0–24, realtime oder timelapse"
	if sky.has("weather") and not (sky["weather"] is String
			and (sky["weather"] == Weather.MODE_CHANGING or Weather.STATES.has(sky["weather"]))):
		return "sky.weather: %s oder changing" % ", ".join(Weather.STATES.keys())
	if sky.has("season") and not (sky["season"] is String
			and (sky["season"] == Season.MODE_REAL or sky["season"] in Season.PHASES)):
		return "sky.season: %s oder real" % ", ".join(Season.PHASES)
	return ""


static func _in_range(value: Variant, low: float, high: float) -> bool:
	return (value is float or value is int) and value >= low and value <= high


func _warn(problem: String) -> void:
	_warning.text = "Live-Look: %s" % problem
	_warning.visible = true


func _apply(look: Dictionary) -> void:
	var before := _look
	_look = look
	# Himmel nur bei Änderung: sonst spränge das wechselnde Wetter bei jedem Speichern.
	if before.get("sky", {}) != look.get("sky", {}):
		_apply_sky(look.get("sky", {}))
	if before.get("world", {}) != look.get("world", {}):
		rebuild.request(look.get("world", {}))
	if look.has("nature_tint") or before.has("nature_tint"):
		IslandWorld.tint_nature(_tint())
	var settings: GraphicsSettings = main.settings_menu.settings
	if ["sound_volume", "wind_volume"].any(func(k): return before.get(k) != look.get(k)):
		main.sound.apply_settings(settings.sound_enabled, look.get("sound_volume", settings.sound_volume),
				look.get("wind_volume", settings.wind_volume))


## Farbton der Jahreszeit, darüber die Werte der Datei.
func _tint() -> Dictionary:
	var tints: Dictionary = Season.LOOKS[main.sky.season()]["nature"].duplicate()
	for material in _look.get("nature_tint", {}):
		var rgb: Array = _look["nature_tint"][material]
		tints[material] = Color(rgb[0], rgb[1], rgb[2])
	return tints


## Derselbe Weg wie das Einstellungsmenü (GraphicsSettings.apply_sky), aber über eine Kopie: erst der Stand des Spielers,
## darüber die Datei.
func _apply_sky(sky: Dictionary) -> void:
	var player: GraphicsSettings = main.settings_menu.settings
	var values := GraphicsSettings.new()
	for property in ["time_mode", "fixed_hour", "timelapse_day_min", "weather_mode", "weather", "season_mode", "season"]:
		values.set(property, player.get(property))
	if sky.has("time"):
		if sky["time"] is String:
			values.time_mode = sky["time"]
		else:
			values.time_mode = DayNight.MODE_FIXED
			values.fixed_hour = fposmod(sky["time"], 24.0)
	if sky.has("weather"):
		values.weather_mode = Weather.MODE_CHANGING if sky["weather"] == Weather.MODE_CHANGING else Weather.MODE_FIXED
		if sky["weather"] != Weather.MODE_CHANGING:
			values.weather = sky["weather"]
	if sky.has("season"):
		values.season_mode = Season.MODE_REAL if sky["season"] == Season.MODE_REAL else Season.MODE_FIXED
		if sky["season"] != Season.MODE_REAL:
			values.season = sky["season"]
	values.apply_sky(main.sky)

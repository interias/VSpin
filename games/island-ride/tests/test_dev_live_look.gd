## Live-Look (`DevLiveLook`): eine Testdatei rein → Farbton, Himmel und Ton der laufenden Fahrt raus.
extends "res://tests/support/bus_test.gd"

const FULL := '{"nature_tint": {"grass": [2.0, 0.5, 0.5]}, "sky": {"time": 21.5, "weather": "rain", "season": "summer"},
	"sound_volume": 0.25, "wind_volume": 0.1}'

var _file := TestIsolation.path("test_live_look.json")
var _fake: FakeBusServer


func after_each() -> void:
	super.after_each()
	DirAccess.remove_absolute(_file)
	IslandWorld.tint_nature({})


func _write(text: String) -> void:
	var file := FileAccess.open(_file, FileAccess.WRITE)
	file.store_string(text)
	file.close()


## Fahrt am Fake-Bus mit angehängtem Werkzeug an der Testdatei.
func _ride() -> Node:
	DirAccess.remove_absolute(_file)
	_fake = start_fake_bus([FakeBusServer.status("connected", "ble", ["CADENCE", "RESISTANCE_CONTROL"])]
			+ FakeBusServer.steady_cadence(80.0, 0.0, 6.0))
	var ride := spawn_ride(_fake)
	ride.live_look = DevLiveLook.new()
	ride.add_child(ride.live_look)
	ride.live_look.setup(ride, _file)
	return ride


func test_only_with_flag_in_a_debug_build_outside_the_web() -> void:
	var flag := PackedStringArray([DevLiveLook.FLAG])
	assert_true(DevLiveLook.is_enabled(flag, true, false))
	assert_false(DevLiveLook.is_enabled(PackedStringArray(), true, false), "ohne Schalter")
	assert_false(DevLiveLook.is_enabled(flag, false, false), "Release")
	assert_false(DevLiveLook.is_enabled(flag, true, true), "Web")


func test_not_attached_without_flag() -> void:
	var ride := spawn_ride(start_fake_bus([FakeBusServer.status()]))
	assert_null(ride.live_look)
	assert_null(ride.get_node_or_null("LiveLook"))


func test_change_shows_within_a_second() -> void:
	var ride := _ride()
	await run_for(0.3)
	_write(FULL)
	assert_true(await run_until(func(): return ride.sky.weather.state == Weather.RAIN, 1.0))
	assert_eq(ride.sky.clock.mode, DayNight.MODE_FIXED)
	assert_eq(ride.sky.clock.fixed_hour, 21.5)
	assert_eq(ride.sky.season(), Season.SUMMER)
	assert_eq(IslandWorld.nature_tint["grass"], Color(2.0, 0.5, 0.5))
	assert_eq(IslandWorld.nature_tint["leafsGreen"], Season.LOOKS[Season.SUMMER]["nature"]["leafsGreen"],
			"nicht genannte Materialien behalten den Farbton der Jahreszeit")
	assert_eq(ride.sound.wind_volume, 0.1)
	assert_almost_eq(ride.sound.bus_volume(), 0.25, 0.001)
	_write(FULL.replace("21.5", "6"))  # gleich danach: auch innerhalb derselben Sekunde
	assert_true(await run_until(func(): return ride.sky.clock.fixed_hour == 6.0, 1.0))


func test_broken_file_warns_and_keeps_the_last_good_state() -> void:
	var ride := _ride()
	_write(FULL)
	ride.live_look.poll()
	for broken in ['{"sky": {"weather": "cle', "", '{"sky": {"weather": "snow"}}', '{"sound_volume": 2}',
			'{"sound_volum": 0.5}', '{"nature_tint": {"grass": [1, 1]}}', '[1]', '{"sky": {"time": []}}']:
		_write(broken)
		ride.live_look.poll()
		assert_string_contains(ride.live_look.warning_text(), "Live-Look", broken)
		assert_eq(ride.sky.weather.state, Weather.RAIN, broken)
		assert_almost_eq(ride.sound.bus_volume(), 0.25, 0.001, broken)
	_write('{"sky": {"weather": "clear"}}')
	ride.live_look.poll()
	assert_eq(ride.live_look.warning_text(), "")
	assert_eq(ride.sky.weather.state, Weather.CLEAR)


func test_removed_keys_return_to_the_players_values_which_stay_untouched() -> void:
	var ride := _ride()
	var settings: GraphicsSettings = ride.settings_menu.settings
	var before := [settings.time_mode, settings.fixed_hour, settings.weather_mode, settings.weather, settings.season_mode,
			settings.season, settings.sound_volume, settings.wind_volume, settings.sky_saved]
	_write(FULL)
	ride.live_look.poll()
	assert_eq([settings.time_mode, settings.fixed_hour, settings.weather_mode, settings.weather, settings.season_mode,
			settings.season, settings.sound_volume, settings.wind_volume, settings.sky_saved], before)
	_write("{}")
	ride.live_look.poll()
	assert_eq(ride.sky.clock.mode, settings.time_mode)
	assert_eq(ride.sky.weather.mode, settings.weather_mode)
	assert_eq(ride.sky.season_mode, settings.season_mode)
	assert_eq(ride.sound.wind_volume, settings.wind_volume)
	assert_eq(IslandWorld.nature_tint, Season.LOOKS[ride.sky.season()]["nature"])


func test_tint_survives_a_season_change() -> void:
	var ride := _ride()
	_write('{"nature_tint": {"grass": [2, 0.5, 0.5]}}')
	ride.live_look.poll()
	IslandWorld.tint_nature(Season.LOOKS[Season.WINTER]["nature"])  # wie ein Wechsel im Menü
	await run_for(0.1)
	assert_eq(IslandWorld.nature_tint["grass"], Color(2.0, 0.5, 0.5))


func test_fake_sky_unlocks_no_achievement() -> void:
	var ride := _ride()
	assert_eq(ride._km_events().size(), 4)
	_write('{"sky": {"weather": "rain"}}')
	ride.live_look.poll()
	assert_eq(ride._km_events().map(func(e): return e["type"]), [Achievements.EVENT_DISTANCE])


func test_reload_keeps_the_ride_and_sends_nothing() -> void:
	var ride := _ride()
	assert_true(await run_until(func(): return ride.state == ride.STATE_RIDING, 3.0))
	await run_for(0.5)
	var distance: float = ride.model.distance_m
	var time_s: float = ride.stats.ride_time_s
	var gear: String = ride.gears.text()
	var sent: int = _fake.received.size()
	_write(FULL)
	ride.live_look.poll()  # ohne Frame dazwischen: nur das Neuladen
	assert_eq([ride.model.distance_m, ride.stats.ride_time_s, ride.gears.text()], [distance, time_s, gear])
	_fake.poll()
	assert_eq(_fake.received.size(), sent, "keine Bus-Nachricht")

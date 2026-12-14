## A ride in progress survives quitting and restarting the game (RideResume): offered on start, never resumed on its own,
## one logbook entry and one `ride_id` for the whole ride, a restarted bridge and dev rides handled openly.
extends "res://tests/support/bus_test.gd"

const SWEET_SPOT := "res://trainings/watt_sweet_spot.json"
const FTP := 250

var _save_path := ""
var _state_path := ""
## Start of the fake bridge run (ms ticks): `t_ms` of its telemetry counts from here.
var _bridge_start_ms := 0


func before_each() -> void:
	_save_path = TestIsolation.path("resume_save.json")
	_state_path = RideResume.path_for(_save_path)
	_bridge_start_ms = Time.get_ticks_msec()
	_clear()


func after_each() -> void:
	super.after_each()
	_clear()


func _clear() -> void:
	RideResume.clear(_state_path)
	if FileAccess.file_exists(_save_path):
		DirAccess.remove_absolute(_save_path)


## A trainer bridge with steady power. `new_run`: its time starts at 0 again (restarted bridge).
func _bus(new_run: bool = false) -> FakeBusServer:
	var t0 := 0 if new_run else Time.get_ticks_msec() - _bridge_start_ms
	var steps := [FakeBusServer.status("connected", "ble", ["CADENCE", "POWER", "RESISTANCE_CONTROL", "SPEED"], 0.0, {},
			"active")]
	for i in range(160):
		steps.append(FakeBusServer.telemetry(90.0, i * 0.25,
				{"t_ms": t0 + i * 250, "power_w": 150.0, "power_estimated": false}))
	return start_fake_bus(steps)


func _game(bus: FakeBusServer, in_menu: bool, start_m: float = 20.0) -> Node:
	var game := MAIN_SCENE.instantiate()
	game.config = config_for(bus)
	game.start_distance_m = start_m
	game.quit_on_request = false
	game.settings_path = ""
	game.save_path = _save_path
	game.start_in_menu = in_menu
	add_child_autofree(game)
	return game


## Quits like „Beenden“ and removes the scene, as if the program had ended.
func _quit(game: Node) -> void:
	game._on_quit_requested()
	remove_child(game)


func _riding(game: Node, seconds: float) -> void:
	assert_true(await run_until(func(): return game.state == "riding", 3.0), "fährt")
	await run_for(seconds)


func _training_game() -> Node:
	var game := _game(_bus(), false)
	game.save_game.set_ftp(FTP)
	game.save_game.save_file(_save_path)
	game.start_ride(SaveGame.MODE_TRAINING, 0, "", Training.load_file(SWEET_SPOT))
	return game


func _rides() -> Array:
	return SaveGame.load_file(_save_path).rides()


func test_quit_mid_training_offers_and_resumes_the_same_ride() -> void:
	var first := _training_game()
	await _riding(first, 1.5)
	_quit(first)
	var elapsed: float = first.training.elapsed_s
	var remaining: float = first.training.remaining_s()
	var phase: int = first.training.phase_index()
	var distance: float = first.stats.distance_m
	var kcal: float = first.stats.kcal()
	var id: String = first.ride_id
	assert_eq(_rides().size(), 1, "Beenden speichert die Fahrt wie bisher")

	var bus := _bus()
	var game := _game(bus, true)
	assert_true(game.resume_dialog.visible, "angeboten …")
	await run_for(0.4)
	assert_eq(game.state, "menu", "… und nie von selbst fortgesetzt")
	game.resume_dialog.buttons["resume"].pressed.emit()
	assert_eq(game.training.phase_index(), phase)
	assert_almost_eq(game.training.remaining_s(), remaining, 0.001)
	assert_almost_eq(game.training.elapsed_s, elapsed, 0.001)
	assert_almost_eq(game.training.ridden_s[0], elapsed, 0.001)
	assert_almost_eq(game.stats.distance_m, distance, 0.001)
	assert_almost_eq(game.stats.kcal(), kcal, 0.001)
	assert_eq(game.ride_id, id)
	assert_true(await run_until(func(): return game.state == "paused_manual", 3.0), "beginnt pausiert")
	assert_eq(bus.received_of_type("set_target_power").size(), 0, "in der Pause kein ERG")
	await press_key(KEY_P)
	await _riding(game, 1.0)
	var targets := bus.received_of_type("set_target_power")
	assert_eq(int(targets[0]["message"]["watts"]), game.training.target_power_w(), "ERG-Ziel erneut gesendet")
	assert_false(game.dev_ride)

	game.return_to_menu()  # Teilbewertung
	game.return_to_menu()  # Dialog „Fahrt speichern“
	assert_true(game.ride_save_dialog.visible)
	game.ride_save_dialog.save()
	await run_until(func(): return not bus.received_of_type("save_ride").is_empty(), 3.0)
	var message: Dictionary = bus.received_of_type("save_ride")[0]["message"]
	assert_eq(message["ride_id"], id, "dieselbe Fahrt für die FIT-Datei")
	var rides := _rides()
	assert_eq(rides.size(), 1, "ein Fahrteintrag")
	assert_almost_eq(float(rides[0]["distance_km"]), game.stats.distance_m / 1000.0, 0.001)
	assert_almost_eq(SaveGame.load_file(_save_path).total_km(), game.stats.distance_m / 1000.0, 0.001)
	assert_false(rides[0].has("dev"))
	assert_false(FileAccess.file_exists(_state_path), "beendet: nichts mehr anzubieten")


func test_state_is_written_while_riding_without_a_clean_quit() -> void:
	var game := _training_game()
	await _riding(game, 0.5)
	RideResume.clear(_state_path)
	game._resume_save_s = game.RESUME_SAVE_S
	await run_for(0.2)
	var kept := RideResume.read(_state_path)
	assert_gt(float(kept["stats"]["ride_time_s"]), 0.4)
	assert_eq(kept["ride_id"], game.ride_id)


func test_discard_removes_the_state_and_keeps_the_logbook() -> void:
	var first := _training_game()
	await _riding(first, 0.5)
	_quit(first)
	var game := _game(_bus(), true)
	game.resume_dialog.buttons["discard"].pressed.emit()
	assert_false(game.resume_dialog.visible)
	assert_true(game.start_menu.visible)
	assert_false(FileAccess.file_exists(_state_path))
	assert_eq(_rides().size(), 1)


func test_restarted_bridge_exports_only_the_part_since_and_says_so() -> void:
	var first := _training_game()
	await _riding(first, 1.0)
	_quit(first)
	var before: float = first.stats.distance_m
	var bus := _bus(true)
	var game := _game(bus, true)
	game.resume_dialog.buttons["resume"].pressed.emit()
	assert_true(await run_until(func(): return game.state == "paused_manual", 3.0))
	assert_eq(game.ride_trace.ride_id, game.ride_id + "-2", "eigene Datei, die erste wird nicht überschrieben")
	await press_key(KEY_P)
	await _riding(game, 1.5)
	game.return_to_menu()
	game.return_to_menu()
	var dialog = game.ride_save_dialog
	assert_string_contains(dialog.page_text(), "neu gestartet")
	assert_false(dialog.upload_check.button_pressed, "Teilfahrt: Upload nur auf Wunsch")
	dialog.save()
	await run_until(func(): return not bus.received_of_type("save_ride").is_empty(), 3.0)
	var message: Dictionary = bus.received_of_type("save_ride")[0]["message"]
	assert_eq(message["ride_id"], game.ride_id + "-2")
	assert_eq(float(message["distance"][0][1]), 0.0)
	assert_almost_eq(float(message["distance"][-1][1]), game.stats.distance_m - before, 0.2)
	assert_eq(_rides().size(), 1)
	assert_eq(_rides()[0]["ride_id"], game.ride_id)


## A round trip quit shortly before the line and resumed; `change` alters the kept state or the new game.
func _lap_after_resume(change: Callable) -> Node:
	var first := _game(_bus(), false, 0.0)
	var start_m: float = first.track.length_m() - 25.0
	_quit(first)
	_clear()
	first = _game(_bus(), false, start_m)
	first.start_ride(SaveGame.MODE_ROUND_TRIP, 0)
	await _riding(first, 0.5)
	_quit(first)
	assert_eq(first.lap_timing.lap_times.size(), 0, "vor der Linie beendet")
	var game := _game(_bus(), true, start_m)
	change.call(game)
	game.resume_dialog.buttons["resume"].pressed.emit()
	assert_almost_eq(game.model.distance_m, first.model.distance_m, 0.001)
	assert_almost_eq(game.lap_timing.lap_time_s, first.lap_timing.lap_time_s, 0.001)
	assert_true(await run_until(func(): return game.state == "paused_manual", 3.0))
	await press_key(KEY_P)
	assert_true(await run_until(func(): return game.lap_timing.lap_times.size() == 1, 12.0), "Runde voll")
	game.return_to_menu()
	return game


func test_resumed_lap_counts_for_the_best_time() -> void:
	var game := await _lap_after_resume(func(_game_node): pass)
	assert_false(game.dev_ride)
	assert_true(is_finite(game.save_game.best_time_s(game.config.track, "cw", RideModel.KIND_POWER)))


func _assert_dev_ride(game: Node) -> void:
	assert_true(game.dev_ride)
	assert_false(is_finite(game.save_game.best_time_s(game.config.track, "cw", RideModel.KIND_POWER)), "keine Bestzeit")
	assert_null(game.save_game.ghost(game.config.track, "cw", Ghost.LAST, RideModel.KIND_POWER), "kein Ghost")
	assert_eq(_rides().size(), 1)
	assert_true(_rides()[0]["dev"])
	game.return_to_menu()
	assert_true(game.ride_save_dialog.visible)
	assert_false(game.ride_save_dialog.upload_check.button_pressed)
	assert_true(game.ride_save_dialog.upload_check.disabled, "kein Garmin-Upload")


func test_resume_after_changed_logic_is_a_dev_ride() -> void:
	var game := await _lap_after_resume(func(_game_node):
		var kept := RideResume.read(_state_path)
		kept["fingerprint"] = "older build"
		RideResume.write(_state_path, kept))
	_assert_dev_ride(game)


func test_resume_with_live_look_is_a_dev_ride() -> void:
	var game := await _lap_after_resume(func(game_node): game_node.live_look = autofree(DevLiveLook.new()))
	_assert_dev_ride(game)


func test_fingerprint_follows_route_and_riding_model() -> void:
	var game := _game(_bus(), false)
	var before := RideResume.fingerprint(game.config, game.track)
	assert_eq(RideResume.fingerprint(game.config, game.track), before)
	game.config.uphill_damping += 1.0
	assert_ne(RideResume.fingerprint(game.config, game.track), before)


func test_unreadable_state_is_ignored_and_a_new_ride_replaces_the_kept_one() -> void:
	var file := FileAccess.open(_state_path, FileAccess.WRITE)
	file.store_string("kaputt, kein Zustand")
	file.close()
	assert_eq(RideResume.read(_state_path), {})
	var first := _training_game()
	await _riding(first, 0.3)
	first.start_ride(SaveGame.MODE_ROUND_TRIP, 1)
	assert_false(FileAccess.file_exists(_state_path))


func test_arcade_is_not_kept() -> void:
	var game := _game(_bus(), false)
	game.start_ride(SaveGame.MODE_ARCADE)
	await _riding(game, 0.5)
	_quit(game)
	assert_false(FileAccess.file_exists(_state_path))

## Restart during a ride from the live look (`DevRestart`): script check first, the same ride resumed without a question
## by the new game only, the own bridge handed over.
extends "res://tests/support/bus_test.gd"

var _save_path := TestIsolation.path("restart_save.json")
var _state_path := RideResume.path_for(_save_path)
var _file := TestIsolation.path("restart_live_look.json")
var _stop_file := TestIsolation.path("restart_bridge.stop")


## Fake processes: the script check ends with `check_code`; the game start is only recorded.
class FakeProcesses:
	extends DevRestart.Processes

	var started: Array = []
	var check_code := 0

	func start(args: PackedStringArray) -> int:
		started.append(args)
		return 5000 + started.size()

	func is_running(_pid: int) -> bool:
		return false

	func exit_code(_pid: int) -> int:
		return check_code


class FakeBridge:
	extends BridgeLauncher.Processes

	func start(_program: String, _args: PackedStringArray) -> int:
		return 4001

	func is_running(_pid: int) -> bool:
		return true

	func kill(_pid: int) -> void:
		assert(false, "a handed over bridge is never killed")

	func program_exists(_path: String) -> bool:
		return true


func before_each() -> void:
	_clear()


func after_each() -> void:
	super.after_each()
	_clear()


func _clear() -> void:
	RideResume.clear(_state_path)
	for path in [_save_path, _file, _stop_file, _stop_file + ".parent"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)


func _write(text: String) -> void:
	var file := FileAccess.open(_file, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func _game() -> Node:
	var bus := start_fake_bus([FakeBusServer.status("connected", "ble", ["CADENCE"])]
			+ FakeBusServer.steady_cadence(90.0, 0.0, 20.0))
	var game := MAIN_SCENE.instantiate()
	game.config = config_for(bus)
	game.quit_on_request = false
	game.settings_path = ""
	game.save_path = _save_path
	game.start_in_menu = false
	add_child_autofree(game)
	return game


## A riding game with the live look on `_file`, its processes faked.
func _riding_game() -> Node:
	var game := _game()
	_write('{"restart": 1}')
	game.live_look = DevLiveLook.new()
	game.add_child(game.live_look)
	game.live_look.setup(game, _file)
	game.live_look.restarter.processes = FakeProcesses.new()
	assert_true(await run_until(func(): return game.state == "riding", 3.0))
	await run_for(0.5)
	return game


func test_arguments_are_kept_and_the_flag_is_replaced() -> void:
	var args := DevRestart.arguments(true, true, PackedStringArray(["res://scenes/main.tscn"]),
			PackedStringArray(["--live-look", "--restarted=shared,menu"]), "C:/game")
	assert_eq(args, PackedStringArray(["--path", "C:/game", "res://scenes/main.tscn", "--", "--live-look",
			"--restarted=own,ride"]))
	assert_eq(DevRestart.restarted(args), {"own_bridge": true, "ride": true})
	assert_eq(DevRestart.restarted(PackedStringArray(["--live-look"])), {})


func test_only_a_new_number_restarts_and_the_ride_is_kept() -> void:
	var game := await _riding_game()
	var processes: FakeProcesses = game.live_look.restarter.processes
	game.live_look.poll()
	assert_eq(processes.started.size(), 0, "the number read at start does not restart")
	var quits := []
	game.quit_requested.connect(func(): quits.append(true))
	_write('{"restart": 2}')
	game.live_look.poll()
	assert_true(await run_until(func(): return not quits.is_empty(), 2.0))
	assert_eq(processes.started.size(), 2)
	assert_true("res://tools/check_scripts.gd" in processes.started[0])
	assert_eq(DevRestart.restarted(processes.started[1]), {"own_bridge": false, "ride": true})
	assert_eq(RideResume.read(_state_path)["ride_id"], game.ride_id)
	assert_eq(SaveGame.load_file(_save_path).rides().size(), 1, "saved like a normal quit")


func test_a_broken_script_stops_the_restart_and_the_ride_goes_on() -> void:
	var game := await _riding_game()
	var processes: FakeProcesses = game.live_look.restarter.processes
	processes.check_code = 1
	_write('{"restart": 2}')
	game.live_look.poll()
	assert_true(await run_until(func(): return "abgebrochen" in game.live_look.warning_text(), 2.0))
	assert_eq(processes.started.size(), 1, "no new game")
	assert_eq(game.state, "riding")


func test_restarted_game_resumes_the_kept_ride_without_asking() -> void:
	var first := await _riding_game()
	first.store_ride_state()
	var id: String = first.ride_id
	var distance: float = first.stats.distance_m
	remove_child(first)
	var game := _game_after_restart()
	assert_false(game.resume_dialog.visible)
	assert_eq(game.ride_id, id)
	assert_almost_eq(game.stats.distance_m, distance, 0.001)
	assert_true(await run_until(func(): return game.state == "paused_manual", 3.0), "paused until P")


## `_ready` reads the flag from the real command line, so the test runs the same branch by hand.
func _game_after_restart() -> Node:
	var game := _game()
	game.live_look = autofree(DevLiveLook.new())
	game._enter_menu()
	assert_false(game.kept_ride_id().is_empty())
	game._on_resume_chosen()
	return game


func test_bridge_is_handed_over_and_adopted() -> void:
	var config := RideConfig.new()
	config.bus_url = "ws://127.0.0.1:1"
	var old := BridgeLauncher.new(config, "C:/game", FakeBridge.new(), true, _stop_file, 1)
	old.state = BridgeLauncher.STATE_OWN
	old.pid = 4001
	old.release(5002)
	assert_eq(FileAccess.get_file_as_string(_stop_file + ".parent"), "5002")
	assert_true(old.stop(), "the old game leaves the bridge alone")
	assert_false(FileAccess.file_exists(_stop_file))
	var new := BridgeLauncher.new(config, "C:/game", FakeBridge.new(), true, _stop_file, 1)
	new.adopt()
	new.poll(1.0)
	assert_eq(new.state, BridgeLauncher.STATE_OWN)
	assert_false(new.stop(0.1), "nobody removes the stop file here")
	assert_true(FileAccess.file_exists(_stop_file), "the own bridge is told to end")


func test_script_check_fails_on_a_script_that_does_not_parse() -> void:
	var dir := TestIsolation.path("check_scripts")
	DirAccess.make_dir_recursive_absolute(dir)
	var run := func() -> int:
		return OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
				"-s", DevRestart.CHECK_SCRIPT, "--", ProjectSettings.globalize_path(dir)], [], true)
	var file := FileAccess.open(dir.path_join("broken.gd"), FileAccess.WRITE)
	file.store_string("extends Node\nfunc f(:\n")
	file.close()
	assert_eq(run.call(), 1)
	DirAccess.remove_absolute(dir.path_join("broken.gd"))
	assert_eq(run.call(), 0)

## Live-Umbau der Landschaft (`world` in der Live-Look-Datei): die Welt wird während der Fahrt neu, die Fahrt nicht.
extends "res://tests/support/bus_test.gd"

var _file := TestIsolation.path("test_world_rebuild.json")
var _fake: FakeBusServer


func after_each() -> void:
	super.after_each()
	DirAccess.remove_absolute(_file)
	IslandWorld.tint_nature({})


func _write(text: String) -> void:
	var file := FileAccess.open(_file, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func _ride() -> Node:
	DirAccess.remove_absolute(_file)
	_fake = start_fake_bus([FakeBusServer.status("connected", "ble", ["CADENCE", "RESISTANCE_CONTROL"])]
			+ FakeBusServer.steady_cadence(80.0, 0.0, 20.0))
	var config := config_for(_fake)
	config.track = RideConfig.TRACK_ISLAND
	var ride := spawn_ride(_fake, 0.0, config)
	ride.live_look = DevLiveLook.new()
	ride.add_child(ride.live_look)
	ride.live_look.setup(ride, _file)
	return ride


func _rebuild(ride: Node, world: String) -> void:
	_write('{"world": %s}' % world)
	ride.live_look.poll()
	assert_true(await run_until(func(): return not ride.live_look.rebuild.is_busy(), 30.0), "Umbau fertig")


func _plants(world: IslandWorld) -> PackedVector3Array:
	return world.vegetation.placements["hafen"]["Gras"]


func test_rebuild_swaps_the_world_and_keeps_the_ride() -> void:
	var ride := _ride()
	assert_true(await run_until(func(): return ride.state == ride.STATE_RIDING, 3.0))
	var old: IslandWorld = ride.world
	var plants := _plants(old).size()
	var bus: BusClient = ride.bus
	var id: String = ride.ride_id
	var distance: float = ride.model.distance_m
	var time_s: float = ride.stats.ride_time_s
	var gear: int = ride.gears.gear
	assert_false(ride.dev_ride)
	await _rebuild(ride, '{"seed": 7, "vegetation": 0.5, "hills": 2}')
	assert_ne(ride.world, old)
	assert_false(is_instance_valid(old), "die alte Welt ist weg")
	assert_eq(ride.get_node("World"), ride.world)
	assert_null(ride.get_node_or_null("WorldNext"))
	assert_null(ride.get_node_or_null("WorldOld"))
	assert_eq(ride.sky.world, ride.world)
	assert_eq(ride.sound.world, ride.world)
	assert_between(_plants(ride.world).size(), int(plants * 0.4), int(plants * 0.6), "halbe Dichte")
	assert_ne(ride.world.terrain.height_at(-330.0, -730.0), IslandTerrain.for_course().height_at(-330.0, -730.0))
	assert_eq(ride.state, ride.STATE_RIDING)
	assert_eq([ride.bus, ride.ride_id, ride.gears.gear], [bus, id, gear])
	assert_gt(ride.model.distance_m, distance, "fährt weiter")
	assert_gt(ride.stats.ride_time_s, time_s)
	assert_true(ride.dev_ride)
	assert_gt(ride.live_look.rebuild.longest_frame_ms, 0.0)


func test_removing_the_keys_brings_the_delivered_island_back() -> void:
	var ride := _ride()
	var plants := _plants(ride.world)
	var terrain: IslandTerrain = ride.world.terrain
	await _rebuild(ride, '{"seed": 3, "hills": 0}')
	assert_ne(_plants(ride.world), plants)
	await _rebuild(ride, "{}")
	assert_eq(_plants(ride.world), plants)
	assert_eq(ride.world.terrain, terrain)


func test_training_survives_without_a_new_connection() -> void:
	var ride := _ride()
	ride.save_game.set_ftp(200)
	ride.start_ride("training", 0, "", Training.load_all()[0])
	await run_for(1.0)
	var training: Training = ride.training
	var elapsed: float = training.elapsed_s
	var phase: int = training.phase_index()
	var sent: int = _fake.received.size()
	await _rebuild(ride, '{"rebuild": 1}')
	assert_eq(ride.training, training)
	assert_gt(training.elapsed_s, elapsed)
	assert_eq(training.phase_index(), phase)
	_fake.poll()
	for message in _fake.received.slice(sent):
		assert_ne(message.get("type"), "set_devices", "keine neue Verbindung")


func test_counter_clockwise_ride_keeps_its_gates() -> void:
	var ride := _ride()
	ride.start_ride(SaveGame.MODE_ROUND_TRIP, 1, "", {}, Track.DIRECTION_CCW)
	await _rebuild(ride, '{"rebuild": 1}')
	assert_false(ride.world.get_node("Segments").visible)
	assert_true(ride.world.get_node("SegmentsCcw").visible)


func test_bad_values_warn_and_leave_the_world() -> void:
	var ride := _ride()
	var world: IslandWorld = ride.world
	for broken in ['{"world": {"hills": 9}}', '{"world": {"trees": 1}}', '{"world": []}']:
		_write(broken)
		ride.live_look.poll()
		assert_string_contains(ride.live_look.warning_text(), "Live-Look", broken)
		assert_false(ride.live_look.rebuild.is_busy(), broken)
	assert_eq(ride.world, world)

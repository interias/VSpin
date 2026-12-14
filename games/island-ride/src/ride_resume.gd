## State of the ride in progress, kept on disk so it survives a restart or page reload (in the web export `user://` is
## browser storage). The main scene writes it while riding and offers it on the next start; it is removed when the ride
## ends. Binary (`store_var`, no objects): training phases carry NAN, which JSON cannot hold.
## Arcade rides are not kept: the run and its loot have no restorable state.
class_name RideResume
extends RefCounted

const VERSION := 1
## Scripts that decide the figures of a ride; a change in any of them turns a resumed ride into a dev ride.
const LOGIC := ["res://scenes/main.gd", "res://src/ride_model.gd", "res://src/track.gd", "res://src/island_course.gd",
		"res://src/graybox_track.gd", "res://src/lap_timing.gd", "res://src/segment_timing.gd",
		"res://src/ride_stats.gd", "res://src/heart_rate_stats.gd", "res://src/training.gd", "res://src/ghost.gd",
		"res://src/medals.gd", "res://src/gears.gd", "res://src/ride_resume.gd"]


## The state file next to the save game ("" = no save game, nothing is kept).
static func path_for(save_path: String) -> String:
	return "" if save_path.is_empty() else save_path.get_basename() + ".ride.dat"


static func write(path: String, state: Dictionary) -> void:
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		push_warning("RideResume: %s nicht schreibbar (Fehler %d)" % [path, FileAccess.get_open_error()])
		return
	state["version"] = VERSION
	file.store_var(state)
	file.close()
	DirAccess.rename_absolute(path + ".tmp", path)


## The kept state, {} without one (or an unreadable or foreign file).
static func read(path: String) -> Dictionary:
	if path.is_empty() or not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < 8:
		return {}
	var state = file.get_var()
	return state if state is Dictionary and state.get("version") == VERSION else {}


static func clear(path: String) -> void:
	if not path.is_empty() and FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


## The values of `fields` of `object`, arrays and dictionaries copied.
static func take(object: Object, fields: Array) -> Dictionary:
	var values := {}
	for field in fields:
		var value = object.get(field)
		values[field] = value.duplicate(true) if value is Array or value is Dictionary else value
	return values


## Writes `values` (from `take`) back; arrays are filled in place so that typed ones keep their type.
static func restore(object: Object, values: Dictionary) -> void:
	for field in values:
		var current = object.get(field)
		if current is Array:
			current.assign(values[field])
		else:
			object.set(field, values[field])


## Route and ride logic as one string: the scripts in LOGIC, the road's grades and the riding model's configuration.
static func fingerprint(config: RideConfig, track: Track) -> String:
	var parts := []
	for script in LOGIC:  # an export holds the compiled file only
		var path: String = script if FileAccess.file_exists(script) else script.get_basename() + ".gdc"
		parts.append(FileAccess.get_md5(path))
	var model := RideModel.new(config)
	var length := track.length_m()
	parts.append([config.track, snappedf(length, 0.1), track.segments, config.inertia_s])
	for i in range(100):
		parts.append(snappedf(track.grade_at(length * i / 100.0), 0.0001))
	for grade in [-0.05, 0.0, 0.05]:
		parts.append(snappedf(model.target_speed_mps(80.0, grade), 0.0001))
		parts.append(snappedf(model.target_speed_power_mps(200.0, grade), 0.0001))
	return var_to_str(parts).md5_text()

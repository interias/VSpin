## Loads every script and scene in a process of its own and exits with 1 if one of them does not parse. DevRestart runs it
## before it restarts the game, so that a broken edit cannot end the ride:
##   godot --headless --path games/island-ride -s res://tools/check_scripts.gd [-- <dir> …]
extends SceneTree

const DIRS := ["res://src", "res://scenes"]


func _init() -> void:
	var dirs: Array = Array(OS.get_cmdline_user_args())
	var broken := []
	for dir in (dirs if not dirs.is_empty() else DIRS):
		_check(dir, broken)
	for path in broken:
		printerr("broken: ", path)
	quit(0 if broken.is_empty() else 1)


func _check(dir: String, broken: Array) -> void:
	for sub in DirAccess.get_directories_at(dir):
		_check(dir.path_join(sub), broken)
	for file in DirAccess.get_files_at(dir):
		var path := dir.path_join(file)
		if file.ends_with(".gd"):
			var script := ResourceLoader.load(path) as GDScript
			if script == null or not script.can_instantiate():
				broken.append(path)
		elif file.ends_with(".tscn") and ResourceLoader.load(path) == null:
			broken.append(path)

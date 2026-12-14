## Developer tool (part of the live look): restarts the game during a ride so that changed scripts, route and ride logic
## take effect, and resumes the same ride (RideResume) without asking. Triggered by a new number under `restart` in the
## live-look file.
##
## Order: check all scripts in a process of their own (tools/check_scripts.gd) → keep the ride on disk → start the new
## game with the same arguments plus FLAG → save the ride like a normal quit → quit. The bridge stays: a bridge the game
## launched itself gets the new game as its parent (BridgeLauncher.release/adopt), so its session and FIT file continue.
##
## Only the process started here carries FLAG; after a crash or a normal quit the game asks as always.
class_name DevRestart
extends Node

## `--restarted=<bridge>,<ride>`: bridge `own` (launched by the game) or `shared`, ride `ride` (resume it) or `menu`.
const FLAG := "--restarted="
const CHECK_SCRIPT := "res://tools/check_scripts.gd"


## Starts processes; tests replace it.
class Processes:
	extends RefCounted

	func start(args: PackedStringArray) -> int:
		return OS.create_process(OS.get_executable_path(), args)

	func is_running(pid: int) -> bool:
		return OS.is_process_running(pid)

	func exit_code(pid: int) -> int:
		return OS.get_process_exit_code(pid)


var main: Node3D
## Shows a message of this tool (the live-look warning).
var report: Callable
var processes: Processes = Processes.new()
var _check_pid := -1


## The `--restarted` argument of this process: {own_bridge, ride}, {} without one.
static func restarted(args: PackedStringArray = OS.get_cmdline_user_args()) -> Dictionary:
	for arg in args:
		if arg.begins_with(FLAG):
			var values := arg.trim_prefix(FLAG).split(",")
			return {"own_bridge": values[0] == "own", "ride": values.size() > 1 and values[1] == "ride"}
	return {}


## Arguments of the new game. Engine switches that Godot consumes itself (e.g. --resolution) are not passed on.
static func arguments(own_bridge: bool, ride: bool, engine_args: PackedStringArray = OS.get_cmdline_args(),
		user_args: PackedStringArray = OS.get_cmdline_user_args(),
		project_dir: String = ProjectSettings.globalize_path("res://")) -> PackedStringArray:
	var args := PackedStringArray(["--path", project_dir])
	args.append_array(engine_args)
	args.append("--")
	for arg in user_args:
		if not arg.begins_with(FLAG):
			args.append(arg)
	args.append("%s%s,%s" % [FLAG, "own" if own_bridge else "shared", "ride" if ride else "menu"])
	return args


func is_busy() -> bool:
	return _check_pid > 0


## Checks the scripts; the restart itself follows in `_process` once they are fine.
func request() -> void:
	if is_busy():
		return
	var blocker := _blocker()
	if not blocker.is_empty():
		report.call(blocker)
		return
	_check_pid = processes.start(PackedStringArray(["--headless", "--path", ProjectSettings.globalize_path("res://"),
			"-s", CHECK_SCRIPT]))
	if _check_pid <= 0:
		_check_pid = -1
		report.call("Neustart: Skriptprüfung startet nicht")
		return
	report.call("Neustart: prüfe Skripte …")


func _process(_delta: float) -> void:
	if not is_busy() or processes.is_running(_check_pid):
		return
	var code := processes.exit_code(_check_pid)
	_check_pid = -1
	if code != 0:
		report.call("Neustart abgebrochen: ein Skript lädt nicht (Konsole: godot -s %s). Fahrt läuft weiter; danach "
				% CHECK_SCRIPT + "neue Zahl bei restart")
		return
	_restart()


## Why a restart would lose the ride ("" = it may go).
func _blocker() -> String:
	if main.state == main.STATE_MENU:
		return ""
	if main.state == main.STATE_FINISHED or main.state == main.STATE_SAVING:
		return "Neustart erst aus dem Menü: die Fahrt ist zu Ende"
	if main.arcade_stage.is_active():
		return "Neustart nicht im Arcade: die Fahrt wird nicht festgehalten"
	if main.stats.ride_time_s <= 0.0:
		return "Neustart erst nach dem Losfahren"
	return ""


func _restart() -> void:
	var blocker := _blocker()  # the ride may have ended during the check
	if not blocker.is_empty():
		report.call(blocker)
		return
	var ride: bool = main.state != main.STATE_MENU
	if ride:
		main.store_ride_state()
		if main.kept_ride_id() != main.ride_id:
			report.call("Neustart abgebrochen: Fahrt nicht gespeichert")
			return
	var own: bool = main.bridge_launcher.state == BridgeLauncher.STATE_OWN
	var pid := processes.start(arguments(own, ride))
	if pid <= 0:
		report.call("Neustart abgebrochen: neues Spiel startet nicht")
		return
	main.quit_for_restart(pid)

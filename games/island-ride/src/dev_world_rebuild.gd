## Live-Umbau der Landschaft (Kind von DevLiveLook): baut eine zweite IslandWorld unsichtbar neben der alten – einen
## Bauschritt je Bild, Gelände und Bepflanzung in einem Hintergrund-Thread –, schaltet dann in einem Bild um und baut
## die alte stückweise ab. Die Fahrt (Zeit, Strecke, Werte, Training, Bus, Zielleistung) wird nicht angefasst.
## Eine Fahrt, in der umgebaut wurde, ist eine Entwickler-Fahrt (`main.dev_ride`).
class_name DevWorldRebuild
extends Node

var main: Node3D
## Dauer und längstes Bild des letzten Umbaus (ms); -1 = noch keiner.
var total_ms := -1.0
var longest_frame_ms := -1.0
## Name des Schritts, vor dem das längste Bild lag.
var longest_step := ""

var _wanted := {}
var _next: IslandWorld = null
var _steps: Array = []
var _index := 0
var _task := -1
var _old: Array[Node] = []
var _started_us := 0
var _frame_us := 0
var _longest_us := 0
var _last_step := ""
## Umschalten und Abbauen laufen noch: diese Bilder zählen zur Messung.
var _finishing := 0


## Neue Landschaft wünschen (Schlüssel wie IslandWorld.LANDSCAPE, fehlende = Standard). Während eines Umbaus zählt der
## letzte Wunsch; er wird danach gebaut.
func request(values: Dictionary) -> void:
	if main.world == null:
		return  # Graybox hat keine Landschaft
	var wanted := IslandWorld.LANDSCAPE.duplicate()
	for key in values:
		wanted[key] = float(values[key]) if wanted[key] is float else int(values[key])
	_wanted = wanted


func is_busy() -> bool:
	return _next != null or (not _wanted.is_empty() and _wanted != main.world.landscape) or _finishing > 0


func _process(_delta: float) -> void:
	if _next == null:
		if _finishing > 0:
			_finish()
		elif is_busy():
			_start()
		return
	_measure()
	if _task != -1:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	if _index == _steps.size():
		_swap()
		return
	var step: Array = _steps[_index]
	_index += 1
	_last_step = step[0].get_method()
	if step[1]:
		_task = WorkerThreadPool.add_task(step[0])
	else:
		step[0].call()


func _exit_tree() -> void:
	if _task != -1:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func _start() -> void:
	_next = IslandWorld.new()
	_next.name = "WorldNext"
	_next.landscape = _wanted
	_next.visible = false
	_next.process_mode = Node.PROCESS_MODE_DISABLED
	_next.compatibility = main.world.compatibility
	main.add_child(_next)
	_steps = _next.build_steps(main.track, main.world)
	_index = 0
	_last_step = "start"
	_longest_us = 0
	_started_us = Time.get_ticks_usec()
	_frame_us = _started_us


func _measure() -> void:
	var now := Time.get_ticks_usec()
	if now - _frame_us > _longest_us:
		_longest_us = now - _frame_us
		longest_step = _last_step
	_frame_us = now


func _swap() -> void:
	var old: IslandWorld = main.world
	_next.set_direction(main.track.direction)
	# Windmühlen, Wolken und Tiere laufen an derselben Stelle weiter.
	_next.motion._cloud_shift = old.motion._cloud_shift
	_next.motion.apply(old.motion.time_s)
	_next.fauna.time_s = old.fauna.time_s
	old.name = "WorldOld"
	old.visible = false
	old.process_mode = Node.PROCESS_MODE_DISABLED
	_next.name = "World"
	_next.visible = true
	_next.process_mode = Node.PROCESS_MODE_INHERIT
	main.world = _next
	main.panorama_spots = _next.panorama_spots()
	main.sky.set_world(_next)
	main.sound.set_world(_next)
	main.hud.set_world(main.track, _next)
	_old = [old]
	_next = null
	_steps = []
	if main.state != main.STATE_MENU:
		main.dev_ride = true
	_last_step = "swap"
	_finishing = 3  # das Umschaltbild und zwei danach (erstes Zeichnen) zählen mit


## Alte Welt abbauen, dann die Messung abschließen.
func _finish() -> void:
	_measure()
	if not _old.is_empty():
		_free_some()
		_last_step = "free" if _finishing < 3 else "swap"
	_finishing -= 1
	if _old.is_empty() and _finishing <= 0:
		_report()
	else:
		_finishing = maxi(_finishing, 1)


func _report() -> void:
	total_ms = (Time.get_ticks_usec() - _started_us) / 1000.0
	longest_frame_ms = _longest_us / 1000.0
	print("Live-Look: Landschaft neu gebaut in %.1f s, längstes Bild %.0f ms (%s)"
			% [total_ms / 1000.0, longest_frame_ms, longest_step])


## Alte Welt in kleinen Stücken freigeben: je Bild ein Teilbaum aus der zweiten Ebene.
func _free_some() -> void:
	var node: Node = _old.back()
	if node.get_child_count() == 0:
		_old.pop_back()
		node.free()
		return
	var child := node.get_child(node.get_child_count() - 1)
	if _old.size() == 1 and child.get_child_count() > 0:
		_old.append(child)
	else:
		child.free()

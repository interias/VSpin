## Asks on start whether an interrupted ride goes on (RideResume). A kept ride never resumes on its own.
extends CanvasLayer

signal resume_chosen
signal discard_chosen

## Buttons: resume, discard.
var buttons := {}
var summary: Label


func _ready() -> void:
	layer = 9  # over the menus, under the settings (10)
	visible = false
	var theme := Theme.new()
	theme.default_font_size = 20
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.04, 0.05, 0.08, 0.85)
	backdrop.theme = theme
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.add_child(center)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 16)
	center.add_child(column)
	var title := Label.new()
	title.text = "Unterbrochene Fahrt"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 36)
	column.add_child(title)
	summary = Label.new()
	summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(summary)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 16)
	column.add_child(row)
	for entry in [["resume", "Fortsetzen", resume_chosen], ["discard", "Verwerfen", discard_chosen]]:
		var button := Button.new()
		button.name = entry[0]
		button.text = entry[1]
		button.custom_minimum_size = Vector2(190, 46)
		var chosen: Signal = entry[2]
		button.pressed.connect(func(): chosen.emit())
		row.add_child(button)
		buttons[entry[0]] = button


func open(text: String) -> void:
	summary.text = text
	visible = true
	focus_default()


func close() -> void:
	visible = false


func focus_default() -> void:
	if visible:
		(buttons["resume"] as Button).grab_focus()

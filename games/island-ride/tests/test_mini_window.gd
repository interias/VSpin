## Floating mini window: which figures it shows.
extends GutTest


func test_training_shows_phase_remaining_time_and_target() -> void:
	var rows := MiniWindow.rows({"phase": "Grundlage Z2", "phase_left": "42:00", "total_left": "47:00",
			"target": "100 W", "power": "99 W", "pulse": "121 Z2", "cadence": ""})
	assert_eq(rows.map(func(r): return r[0]), ["Grundlage Z2", "Gesamt noch", "Ziel", "Leistung", "Puls", "Kadenz", "Kalorien"])
	assert_eq(rows[-1][1], "--", "no value")


func test_without_training_shows_time_and_distance() -> void:
	var rows := MiniWindow.rows({"time": "12:34", "distance": "3.12 km"})
	assert_eq(rows.map(func(r): return r[0]), ["Zeit", "Strecke", "Leistung", "Puls", "Kadenz", "Kalorien"])
	assert_eq(rows[0][1], "12:34")

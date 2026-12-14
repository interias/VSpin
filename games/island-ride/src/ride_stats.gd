## Fahrtstatistik einer Runde – reine Logik: Fahrzeit, Strecke, Durchschnitte.
## Nur Zeit, in der gefahren wird, zählt (der Besitzer ruft `add` in Pausen nicht auf).
##
##   Ø Kadenz = zeitgewichtetes Mittel der Kadenz über die Fahrzeit
##   Ø Tempo  = Strecke / Fahrzeit
class_name RideStats
extends RefCounted

## Fahrzeit in Sekunden (ohne Pausen).
var ride_time_s := 0.0
## Share of the burned energy that reaches the pedals (cycling: about 20–25 %).
const EFFICIENCY := 0.24
const J_PER_KCAL := 4184.0
## Mechanical work (J) from the power at the pedals; `has_energy` once any power value arrived.
var work_j := 0.0
var has_energy := false
## Gefahrene Strecke in Metern.
var distance_m := 0.0

var _cadence_seconds := 0.0  # Σ Kadenz · Δt


## `delta_s` Sekunden gefahren, mit `cadence_rpm`, dabei `distance_delta_m` Meter zurückgelegt.
func add(delta_s: float, cadence_rpm: float, distance_delta_m: float) -> void:
	if delta_s <= 0.0:
		return
	ride_time_s += delta_s
	_cadence_seconds += maxf(cadence_rpm, 0.0) * delta_s
	distance_m += distance_delta_m


## Durchschnittliche Kadenz in rpm (0 ohne Fahrzeit).
func add_power(delta_s: float, power_w: float) -> void:
	if is_nan(power_w) or delta_s <= 0.0:
		return
	has_energy = true
	work_j += maxf(power_w, 0.0) * delta_s


## Estimated calories burned; NAN without any power value.
func kcal() -> float:
	return work_j / EFFICIENCY / J_PER_KCAL if has_energy else NAN


func avg_cadence() -> float:
	return _cadence_seconds / ride_time_s if ride_time_s > 0.0 else 0.0


## Durchschnittsgeschwindigkeit in km/h (0 ohne Fahrzeit).
func avg_speed_kmh() -> float:
	return distance_m / ride_time_s * RideModel.KMH_PER_MPS if ride_time_s > 0.0 else 0.0

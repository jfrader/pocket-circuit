extends SceneTree

## The results card: the player's place in the display size over a table whose
## player row is on the yellow band, every strip or sprint win on yellow tape,
## and a disabled action that still reads.

const SKIN := preload("res://scripts/ui/motorsport_skin.gd")
const RACE := preload("res://scripts/race/prototype_race.gd")
const RESULTS_CARD := preload("res://scripts/ui/race_results_card.gd")
const BUTTON_SCRIPT := preload("res://scripts/ui/motorsport_button.gd")
const STRIP_CONTROLLER := preload("res://scripts/race/strip_controller.gd")
const CHASE_SPRINT_CONTROLLER := preload("res://scripts/race/chase_sprint_controller.gd")
const LOSING_OUTCOMES: Array[String] = ["CAPTURED", "TIME OUT", "CAUGHT"]
const MIN_BODY_CONTRAST := 4.5

class ResultsRace extends "res://scripts/race/prototype_race.gd":
	func _ready() -> void:
		pass


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var race := preload("res://scenes/race/prototype_race.tscn").instantiate()
	race.set_script(ResultsRace)
	race.set_process(false)
	race.set_physics_process(false)
	root.add_child(race)
	var card := RESULTS_CARD.new()
	race.add_child(card)
	race.set("_results_panel", card)
	race.set("_session", {"mode": "run"})
	race.set("_results_finalized", true)
	var player := VehicleController.new()
	var opponent := VehicleController.new()
	race.set("_player_vehicle", player)
	var results := [
		{"vehicle": player, "position": 1, "driver_name": "You", "vehicle_name": "Rustbug", "time": 47.9, "finished": true},
		{"vehicle": opponent, "position": 2, "driver_name": "Rae", "vehicle_name": "Owned car", "time": 50.9, "finished": true},
	]
	card.present(race.call("_results_view", results))
	var headline := card.find_child("ResultsHeadline", true, false) as Label
	var size := headline.get_theme_font_size("font_size")
	if not _expect(headline.text == "1ST" and size == SKIN.TYPE_DISPLAY and size >= 64, "the place is the headline in the display size"):
		return
	if not _expect(_taped(headline), "a race win puts the place on yellow tape"):
		return
	var player_band := _band(card.find_child("ResultsPlayerRow", true, false) as PanelContainer)
	var field_band := _band(card.find_child("ResultsRow2", true, false) as PanelContainer)
	if not _expect(player_band.draw_center and player_band.bg_color == SKIN.YELLOW and not field_band.draw_center, "only the player's row carries the yellow band"):
		return
	results[0]["position"] = 2
	results[1]["position"] = 1
	card.present(race.call("_results_view", results))
	if not _expect(headline.text == "2ND" and not _taped(headline), "a place off the top step is not taped"):
		return

	var wins: Array[String] = [STRIP_CONTROLLER.WIN_OUTCOME, CHASE_SPRINT_CONTROLLER.WIN_OUTCOME]
	if not _expect(RACE.WINNING_OUTCOMES == wins, "the winning outcomes are exactly the strip and sprint controllers' wins"):
		return
	for outcome: String in wins:
		race.call("_present_outcome", outcome, "01:18.7")
		if not _expect(headline.text == outcome and _taped(headline), outcome + " goes on yellow tape"):
			return
	for outcome: String in LOSING_OUTCOMES:
		race.call("_present_outcome", outcome, "")
		if not _expect(headline.text == outcome and not _taped(headline), outcome + " is not taped"):
			return

	var action := BUTTON_SCRIPT.new() as Button
	SKIN.apply_button(action, true)
	action.disabled = true
	var plate := action.get_theme_stylebox("disabled") as StyleBoxTexture
	var ink := action.get_theme_color("font_disabled_color")
	var contrast := _contrast(ink, plate.modulate_color)
	if not _expect(contrast >= MIN_BODY_CONTRAST, "disabled ink reads at %.2f:1 on its plate" % contrast):
		return
	if not _expect(plate.modulate_color != SKIN.plate_color(true, "normal") and plate.texture == SKIN.plate_texture(true), "a disabled plate differs from a live one and sits flat"):
		return
	var stamp := SKIN.plate_flat(true, "disabled")
	if not _expect(stamp.bg_color == plate.modulate_color and stamp.shadow_offset == Vector2.ONE * (SKIN.SHADOW - SKIN.PRESS), "the stamped disabled plate matches the textured one"):
		return
	action.free()
	opponent.free()
	player.free()
	race.free()
	print("RACE_RESULTS_CARD_TEST PASS display_place player_band win_tape=%d disabled_contrast=%.2f" % [wins.size(), contrast])
	quit(0)


func _taped(label: Label) -> bool:
	var tape := label.get_theme_stylebox("normal") as StyleBoxFlat
	return label.has_theme_stylebox_override("normal") and tape != null and tape.bg_color == SKIN.YELLOW


func _band(row: PanelContainer) -> StyleBoxFlat:
	return row.get_theme_stylebox("panel") as StyleBoxFlat


## WCAG contrast of `ink` composited over an opaque `plate`.
func _contrast(ink: Color, plate: Color) -> float:
	var shown := plate.lerp(Color(ink, 1.0), ink.a)
	var lighter := maxf(_luminance(shown), _luminance(plate))
	var darker := minf(_luminance(shown), _luminance(plate))
	return (lighter + 0.05) / (darker + 0.05)


func _luminance(color: Color) -> float:
	var linear := color.srgb_to_linear()
	return 0.2126 * linear.r + 0.7152 * linear.g + 0.0722 * linear.b


func _expect(ok: bool, message: String) -> bool:
	if not ok:
		push_error("RACE_RESULTS_CARD_TEST FAIL: " + message)
		quit(1)
	return ok

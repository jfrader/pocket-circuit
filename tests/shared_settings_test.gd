extends SceneTree

const CONTROLS := preload("res://scripts/ui/settings_controls.gd")
const STORE := preload("res://scripts/persistence/save_store.gd")

class SettingsRace extends "res://scripts/race/prototype_race.gd":
	func _ready() -> void:
		pass


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var app := root.get_node("App")
	var store := STORE.new("user://tests/shared_settings_test.json")
	store.remove_save()
	app.set("_save_store", store)
	var defaults := store.default_data()
	app.set("_save_data", defaults)
	app.call("_ensure_shell")
	var shell := app.get("_shell") as CanvasLayer
	shell.call("show_settings")
	var race := _pause_surface()
	var title_controls := _settings(shell.get("_content"))
	var pause_controls := _settings(race.get("_pause_settings_panel"))
	title_controls.erase("fullscreen")
	var expected_ids := ["master_volume", "music_volume", "sfx_volume", "engine_volume", "tyre_volume", "reduced_camera_shake", "reduced_motion"]
	if not _expect(title_controls.size() == expected_ids.size() and pause_controls.size() == expected_ids.size(), "both surfaces expose exactly the seven shared settings"):
		return
	for id: String in expected_ids:
		if not _expect(title_controls.has(id) and pause_controls.has(id), "shared setting id " + id):
			return
		for control: Control in [title_controls[id], pause_controls[id]]:
			if not _expect(_value(control) == defaults[id], "shared default " + id):
				return
			if control is HSlider and not _expect(control.min_value == 0.0 and control.max_value == 100.0 and control.step == 1.0, "shared volume range " + id):
				return
	for definition: Dictionary in CONTROLS.AUDIO:
		var id := String(definition["id"])
		if not _expect(CONTROLS.value({}, definition) == defaults[id], "missing settings use store defaults " + id):
			return
		if definition.has("fallback") and not _expect(CONTROLS.value({"sfx_volume": 0.37}, definition) == 0.37 and CONTROLS.value({id: 0.62, "sfx_volume": 0.37}, definition) == 0.62, "legacy fallback and explicit override " + id):
			return
	title_controls["engine_volume"].value = 37
	title_controls["reduced_motion"].button_pressed = true
	race.free()
	race = _pause_surface()
	pause_controls = _settings(race.get("_pause_settings_panel"))
	if not _expect(_value(pause_controls["engine_volume"]) == 0.37 and _value(pause_controls["reduced_motion"]) == true, "pause reads title changes through App store"):
		return
	pause_controls["tyre_volume"].value = 62
	pause_controls["reduced_camera_shake"].button_pressed = true
	shell.call("show_settings")
	title_controls = _settings(shell.get("_content"))
	var saved := store.load_data()
	if not _expect(_value(title_controls["tyre_volume"]) == 0.62 and _value(title_controls["reduced_camera_shake"]) == true and saved["engine_volume"] == 0.37 and saved["tyre_volume"] == 0.62 and saved["reduced_motion"] and saved["reduced_camera_shake"], "title reads pause changes and all four changes persist"):
		return
	race.free()
	store.remove_save()
	print("SHARED_SETTINGS_TEST PASS ids=7 defaults=store fallback=sfx sync=both_directions persisted=4")
	quit(0)


func _pause_surface() -> Node2D:
	var race := preload("res://scenes/race/prototype_race.tscn").instantiate()
	race.set_script(SettingsRace)
	race.set_process(false)
	race.set_physics_process(false)
	root.add_child(race)
	race.call("_create_pause_overlay")
	return race


func _settings(parent: Node) -> Dictionary:
	var controls := {}
	for control: Node in parent.find_children("*", "Control", true, false):
		if control.has_meta("setting_id"):
			controls[String(control.get_meta("setting_id"))] = control
	return controls


func _value(control: Control) -> Variant:
	return control.value / 100.0 if control is HSlider else control.button_pressed


func _expect(condition: bool, message: String) -> bool:
	if not condition:
		push_error("SHARED_SETTINGS_TEST FAIL: " + message)
		quit(1)
	return condition

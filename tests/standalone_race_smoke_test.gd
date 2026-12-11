extends SceneTree

const RACE_SCENE := "res://scenes/race/prototype_race.tscn"
const SMOKE_FRAMES := 600


func _initialize() -> void:
	call_deferred("_run_test")


func _run_test() -> void:
	if change_scene_to_file(RACE_SCENE) != OK:
		push_error("STANDALONE_RACE_SMOKE_TEST FAIL: race scene could not load")
		quit(1)
		return
	for frame in SMOKE_FRAMES:
		await process_frame
	if current_scene == null or current_scene.scene_file_path != RACE_SCENE or current_scene.get_node_or_null("RaceManager") == null:
		push_error("STANDALONE_RACE_SMOKE_TEST FAIL: race scene did not survive the smoke window")
		quit(1)
		return
	print("STANDALONE_RACE_SMOKE_TEST PASS frames=", SMOKE_FRAMES)
	quit(0)

extends SceneTree

const THREAD_SUPPORT := preload("res://scripts/utilities/thread_support.gd")
const RACE_PREPARATION := preload("res://scripts/race/race_preparation.gd")
const IDENTITIES := preload("res://scripts/race/generated_circuit_identity.gd")
const CIRCUIT_CACHE := preload("res://scripts/race/circuit_cache.gd")
const AUDIO_DIRECTOR := preload("res://scripts/audio/audio_director.gd")
const BOOT_SCENE := "res://scenes/boot/boot.tscn"
const BUDGET_MSEC := 60000
const RACE_SCENE := "res://scenes/race/prototype_race.tscn"

var _preview: Dictionary = {}


class PreloadProbe extends RaceAssetPreloader:
	var roster_passes := 0

	func _run_roster_pass() -> void:
		roster_passes += 1


func _initialize() -> void:
	THREAD_SUPPORT.test_override = false
	THREAD_SUPPORT.test_web_override = true
	call_deferred("_run_test")


func _run_test() -> void:
	var preparation := RACE_PREPARATION.new()
	root.add_child(preparation)
	var inline: Dictionary = await preparation.run_data_job(_job_thread)
	if not _expect(inline.get("main_thread") == true, "forced-threadless job must execute on the main thread"):
		return
	var app: Node = root.get_node("App")
	if not _expect(not AUDIO_DIRECTOR.uses_engine_generator() and not CIRCUIT_CACHE.disk_enabled(), "threadless web selects the WAV engine and skips circuit disk I/O"):
		return
	var preloader := PreloadProbe.new()
	root.add_child(preloader)
	preloader.start(app)
	preloader.prewarm_roster(["rustbug"])
	var skipped := preloader.debug_metrics()
	if not _expect(preloader.is_finished() and skipped["textures_remaining"] == 0 and skipped["visual_keys_remaining"] == 0 and preloader.roster_passes == 0, "web never schedules broad assets or a parallel roster pass"):
		return
	preloader.queue_free()
	change_scene_to_file(BOOT_SCENE)
	var menu_deadline := Time.get_ticks_msec() + BUDGET_MSEC
	while not app.call("is_menu_visible") and Time.get_ticks_msec() < menu_deadline:
		await process_frame
	if not _expect(app.call("is_menu_visible"), "the boot scene must open the title"):
		return
	var quit_button := _visible_button("Quit")
	if not _expect(quit_button != null, "Quit is available on the title screen"):
		return
	quit_button.pressed.emit()
	await process_frame
	if not _expect(current_scene != null and current_scene.scene_file_path == BOOT_SCENE and app.call("is_menu_visible"), "web Quit returns to the title without terminating"):
		return
	var identity := IDENTITIES.create(&"kitchen", &"classic", 24680)
	app.call("prewarm_selected_quick_race", identity, "rustbug")
	if not _expect((app.get("_prewarm_queue") as Array).is_empty(), "threadless web ignores selected prewarm requests"):
		return
	var started := Time.get_ticks_msec()
	_request_preview(app, identity)
	while _preview.is_empty() and Time.get_ticks_msec() - started < BUDGET_MSEC:
		await process_frame
	if not _expect(_preview.get("identity_fingerprint") == identity["fingerprint"] and not _preview.get("points", PackedVector2Array()).is_empty(), "threadless circuit preview must resolve"):
		return
	var preview_msec := Time.get_ticks_msec() - started
	started = Time.get_ticks_msec()
	if not _expect(app.call("start_circuit_race", &"kitchen", &"classic", 24680, "rustbug"), "Quick Race must accept a supported circuit"):
		return
	if not _expect(_visible_button("Quit") == null, "Quit is unavailable while a race loads"):
		return
	while app.call("is_race_loading") and Time.get_ticks_msec() - started < BUDGET_MSEC:
		await process_frame
	if not _expect(not app.call("is_race_loading") and current_scene != null and current_scene.scene_file_path == RACE_SCENE and current_scene.has_node("RaceManager"), "threadless Quick Race must load within the budget"):
		return
	var race_msec := Time.get_ticks_msec() - started
	current_scene.call("_set_paused", true)
	if not _expect(_visible_button("Resume") != null and _visible_button("Quit") == null, "the race pause menu does not expose the title-only Quit action"):
		return
	current_scene.call("_set_paused", false)
	# Complete the session without driving the track so Escape exercises the real
	# results input handler and removes the outgoing race scene synchronously.
	current_scene.call("_on_results_ready", [{
		"vehicle": current_scene.get("_player_vehicle"), "position": 1,
		"driver_name": "You", "vehicle_name": "Rustbug", "time": 30.0, "finished": true,
	}])
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	root.push_input(escape)
	for frame in 4:
		await process_frame
	if not _expect(current_scene != null and current_scene.scene_file_path == BOOT_SCENE, "Escape from results returns to the title"):
		return
	THREAD_SUPPORT.test_override = true
	if not _expect(not AUDIO_DIRECTOR.uses_engine_generator(), "threaded web still uses the WAV engine with sample playback"):
		return
	if not _verify_selected_prewarm(app, identity):
		return
	THREAD_SUPPORT.test_override = null
	THREAD_SUPPORT.test_web_override = null
	if not _expect(THREAD_SUPPORT.available(), "the native test runner must support threads"):
		return
	if not _expect(AUDIO_DIRECTOR.uses_engine_generator() and CIRCUIT_CACHE.disk_enabled(), "desktop keeps the generated engine and circuit disk cache"):
		return
	var desktop_preloader := PreloadProbe.new()
	root.add_child(desktop_preloader)
	desktop_preloader.start(app)
	desktop_preloader.prewarm_roster(["rustbug"])
	var desktop_work := desktop_preloader.debug_metrics()
	if not _expect(not desktop_preloader.is_finished() and desktop_work["textures_remaining"] > 0 and desktop_work["visual_keys_remaining"] > 0 and desktop_preloader.roster_passes == 1, "desktop still schedules the broad prewarm and the parallel roster pass"):
		return
	desktop_preloader.queue_free()
	var worker: Dictionary = await preparation.run_data_job(_job_thread)
	if not _expect(worker.get("main_thread") == false, "native preparation must still execute on a worker"):
		return
	preparation.queue_free()
	print("WEB_RACE_LOADING_TEST PASS preview_ms=%d race_ms=%d desktop_worker=true" % [preview_msec, race_msec])
	quit(0)


func _verify_selected_prewarm(app: Node, identity: Dictionary) -> bool:
	app.call("prewarm_selected_quick_race", identity, "rustbug")
	var first: Dictionary = app.get("_selected_web_prewarm")
	if not _expect(first.get("fingerprint") == identity["fingerprint"], "threaded web queues the selected circuit"):
		return false
	var next := IDENTITIES.create(&"office", &"classic", 97531)
	app.call("prewarm_selected_quick_race", next, "rustbug")
	var queue: Array = app.get("_prewarm_queue")
	if not _expect(not first["cancellation"].active() and queue.size() == 1 and queue[0]["selection"]["fingerprint"] == next["fingerprint"], "a new selection cancels and replaces the previous request"):
		return false
	app.call("clear_selected_web_prewarm")
	return _expect(queue.is_empty(), "leaving the screen drops the queued request")


func _visible_button(caption: String) -> Button:
	for button: Button in root.find_children("*", "Button", true, false):
		if button.is_visible_in_tree() and button.text.nocasecmp_to(caption) == 0:
			return button
	return null


func _request_preview(app: Node, identity: Dictionary) -> void:
	_preview = await app.call("prepare_circuit_preview", identity)


static func _job_thread() -> Dictionary:
	return {"main_thread": Thread.is_main_thread()}


func _expect(condition: bool, message: String) -> bool:
	if condition:
		return true
	push_error("WEB_RACE_LOADING_TEST FAIL: " + message)
	quit(1)
	return false

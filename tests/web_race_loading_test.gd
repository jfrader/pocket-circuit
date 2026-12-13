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


class ErrorCapture extends Logger:
	var _mutex := Mutex.new()
	var _errors := PackedStringArray()

	func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == Logger.ERROR_TYPE_WARNING:
			return
		_mutex.lock()
		_errors.append("%s:%d %s: %s" % [file, line, function, rationale if not rationale.is_empty() else code])
		_mutex.unlock()

	func captured() -> PackedStringArray:
		_mutex.lock()
		var errors := _errors.duplicate()
		_mutex.unlock()
		return errors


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
	if not await _verify_automatic_load_retry(app):
		return
	started = Time.get_ticks_msec()
	var failure_modes: Array[int] = []
	app.set("_race_resource_loader", func(path: String, mode: int) -> Resource:
		failure_modes.append(mode)
		return null if failure_modes.size() <= 2 else ResourceLoader.load(path, "PackedScene", mode))
	if not _expect(app.call("start_circuit_race", &"kitchen", &"classic", 24680, "rustbug"), "Quick Race must accept a supported circuit"):
		return
	if not _expect(_visible_button("Quit") == null, "Quit is unavailable while a race loads"):
		return
	while _visible_button("Retry") == null and Time.get_ticks_msec() - started < BUDGET_MSEC:
		await process_frame
	var retry := _visible_button("Retry")
	var failed_screen: Node = app.get("_loading_screen")
	if not _expect(retry != null and failure_modes.size() == 2 and failed_screen.get("phase") == "Race resources could not be loaded", "two failed loads must preserve the real error and show a Retry button"):
		return
	retry.pressed.emit()
	if not _expect(app.get("_loading_screen") != failed_screen, "Retry must restart the race loading screen"):
		return
	while app.call("is_race_loading") and Time.get_ticks_msec() - started < BUDGET_MSEC:
		await process_frame
	if not _expect(failure_modes.size() == 3 and not app.call("is_race_loading") and current_scene != null and current_scene.scene_file_path == RACE_SCENE and current_scene.has_node("RaceManager"), "Retry must open the same Quick Race within the budget"):
		return
	app.set("_race_resource_loader", Callable(app, "_load_scene_resources"))
	var race_msec := Time.get_ticks_msec() - started
	current_scene.call("_set_paused", true)
	if not _expect(_visible_button("Resume") != null and _visible_button("Quit") == null, "the race pause menu does not expose the title-only Quit action"):
		return
	current_scene.call("_set_paused", false)
	if not await _verify_touch_pause(current_scene):
		return
	if not await _verify_results_escape(app, current_scene):
		return
	THREAD_SUPPORT.test_override = true
	if not _expect(not AUDIO_DIRECTOR.uses_engine_generator(), "threaded web still uses the WAV engine with sample playback"):
		return
	if not _verify_selected_prewarm(app, identity):
		return
	if not await _verify_paused_returns(app):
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
	print("WEB_RACE_LOADING_TEST PASS automatic_retry retry_button orientation_pause menu_targets preview_ms=%d race_ms=%d desktop_worker=true" % [preview_msec, race_msec])
	quit(0)


func _verify_automatic_load_retry(app: Node) -> bool:
	var cache_modes: Array[int] = []
	app.set("_race_scene", null)
	app.set("_race_resource_loader", func(path: String, mode: int) -> Resource:
		cache_modes.append(mode)
		return null if cache_modes.size() == 1 else ResourceLoader.load(path, "PackedScene", mode))
	var packed: PackedScene = await app.call("_load_race_scene")
	app.set("_race_scene", null)
	return _expect(packed != null and cache_modes == [ResourceLoader.CACHE_MODE_REUSE, ResourceLoader.CACHE_MODE_IGNORE],
		"a transient null load must automatically retry once without reusing the scene cache")


func _verify_touch_pause(race: Node) -> bool:
	var overlay: Control = race.get("_pause_overlay")
	var desktop_resume: Button = race.get("_pause_resume_button")
	if not _expect(desktop_resume.custom_minimum_size.y == 58.0 and desktop_resume.get_theme_font_size("font_size") == 18, "desktop Resume target and font must stay unchanged"):
		return false
	overlay.free()
	var hud: RaceHUD = race.get("_race_hud")
	hud.touch_mode = true
	race.call("_create_pause_overlay")
	race.call("_set_race_portrait", true)
	if not _expect(paused and bool(race.get("_orientation_paused")), "portrait must automatically pause an active touch race"):
		return false
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	root.push_input(escape)
	if not _expect(paused, "pause input must not resume a race in portrait"):
		return false
	race.call("_set_race_portrait", false)
	if not _expect(not paused, "landscape must resume an automatic pause"):
		return false
	race.call("_set_paused", true)
	race.call("_set_race_portrait", true)
	race.call("_set_race_portrait", false)
	await process_frame
	if not _expect(paused and not bool(race.get("_orientation_paused")), "landscape must keep a manual pause"):
		return false
	if not _check_pause_targets(race.get("_pause_menu_panel")):
		return false
	race.call("_show_pause_settings")
	await process_frame
	if not _check_pause_targets(race.get("_pause_settings_panel")):
		return false
	race.call("_set_paused", false)
	hud.touch_mode = false
	return true


func _check_pause_targets(panel: Control) -> bool:
	const CSS_SCALE := 390.0 / 720.0
	var bounds := Rect2(Vector2.ZERO, Vector2(1280, 720))
	if not _expect(bounds.encloses(panel.get_global_rect()), "the touch panel must fit the landscape viewport"):
		return false
	for control: Control in panel.find_children("*", "Control", true, false):
		if control is Button or control is HSlider:
			if not _expect(control.size.y * CSS_SCALE >= 44.0 and bounds.encloses(control.get_global_rect()), "touch target must fit and be at least 44 CSS px: " + str(control.name)):
				return false
		if control is Button or (control is Label and control.is_visible_in_tree()):
			if not _expect(float(control.get_theme_font_size("font_size")) * CSS_SCALE >= 12.0, "pause text must be at least 12 CSS px: " + str(control.name)):
				return false
	return true


func _verify_results_escape(app: Node, race: Node) -> bool:
	# Complete the session without driving the track so Escape exercises the real
	# results input handler and removes the outgoing race scene synchronously.
	race.call("_on_results_ready", [{
		"vehicle": race.get("_player_vehicle"), "position": 1,
		"driver_name": "You", "vehicle_name": "Rustbug", "time": 30.0, "finished": true,
	}])
	var deadline := Time.get_ticks_msec() + BUDGET_MSEC
	while bool(race.get("_result_commit_pending")) and Time.get_ticks_msec() < deadline:
		await process_frame
	var session: Dictionary = app.call("get_current_race_session")
	var continue_button := race.get("_continue_button") as Button
	if not _expect(not bool(race.get("_result_commit_pending")) and session.get("result_committed", false)
			and continue_button.is_visible_in_tree() and not continue_button.disabled, "the committed web result is ready for Escape"):
		return false

	var race_requested_return := [false]
	race.connect("return_requested", func() -> void: race_requested_return[0] = true, CONNECT_ONE_SHOT)
	var errors := ErrorCapture.new()
	OS.add_logger(errors)
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	root.push_input(escape)
	deadline = Time.get_ticks_msec() + BUDGET_MSEC
	while current_scene == null and Time.get_ticks_msec() < deadline:
		await process_frame
	OS.remove_logger(errors)
	var captured := errors.captured()
	if not _expect(captured.is_empty(), "Escape from results logged an engine error: " + "; ".join(captured)):
		return false
	return _expect(race_requested_return[0] and current_scene != null and current_scene.scene_file_path == BOOT_SCENE,
		"the race handles Escape from Results and returns to the title")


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


func _verify_paused_returns(app: Node) -> bool:
	var errors := ErrorCapture.new()
	for path: Dictionary in [
		{"mode": "strip", "button": "Return to Title", "screen": "title"},
		{"mode": "championship", "button": "Return to Championship", "screen": "map"},
	]:
		if path["mode"] == "strip":
			if not _expect(await app.call("start_strip_race", &"kitchen", &"classic", 24680, "rustbug"), "Quick Strip must accept a supported route"):
				return false
		else:
			app.call("start_race", "kitchen_crumb_rush", "rustbug")
		var deadline := Time.get_ticks_msec() + BUDGET_MSEC
		while app.call("is_race_loading") and Time.get_ticks_msec() < deadline:
			await process_frame
		if not _expect(current_scene != null and current_scene.scene_file_path == RACE_SCENE, "%s race must load" % path["mode"]):
			return false
		var escape := InputEventKey.new()
		escape.physical_keycode = KEY_ESCAPE
		escape.pressed = true
		root.push_input(escape)
		var return_button := _visible_button(path["button"])
		if not _expect(paused and return_button != null, "Escape must show %s" % path["button"]):
			return false
		OS.add_logger(errors)
		return_button.pressed.emit()
		deadline = Time.get_ticks_msec() + BUDGET_MSEC
		while not app.call("is_menu_visible") and Time.get_ticks_msec() < deadline:
			await process_frame
		OS.remove_logger(errors)
		if not _expect(not paused and current_scene != null and current_scene.scene_file_path == BOOT_SCENE
				and app.call("is_menu_visible") and app.get("_shell").get("_screen") == path["screen"],
				"%s must return to its menu" % path["mode"]):
			return false
	var captured := errors.captured()
	return _expect(captured.is_empty(), "returning from paused races logged engine errors: " + "; ".join(captured))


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

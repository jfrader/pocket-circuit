extends SceneTree

const PROTOTYPE := preload("res://scenes/race/prototype_race.tscn")
const BUILDER := preload("res://scripts/race/track_builder_core.gd")
const CAMERA := preload("res://scripts/camera/follow_camera.gd")
const TOUCH_CONTROLS := preload("res://scripts/ui/touch_driving_controls.gd")
const DESIGN_SIZE := Vector2(1280, 720)
const PHONE_CSS_SIZE := Vector2(844, 390)
const MIN_CAPTION_CSS_PX := 12.0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var race := PROTOTYPE.instantiate()
	race.set("_session", {"event": {"theme": &"kitchen", "circuit": "generated", "room": &"classic", "seed": 42}})
	root.add_child(race)
	current_scene = race
	var manager := race.get_node("RaceManager") as RaceManager
	var hud: RaceHUD = race.get("_race_hud")
	var player: Node2D = race.get("_player_vehicle")
	manager.set_physics_process(false)
	manager.race_time = 0.0
	race.call("_update_race_hud")
	if not _expect(hud.call("clock_copy") == "00:00.0" and hud.call("finish_countdown_copy") == "", "elapsed time must be visible before anyone finishes, without an invented deadline"):
		return
	manager.race_time = 52.0
	var opponent: Node2D = manager.get_rankings().filter(func(racer: Node2D) -> bool: return racer != player)[0]
	var first := manager.get_racer_state_ref(opponent)
	first["elapsed"] = manager.race_time
	manager.call("_finish_racer", opponent, first)
	race.call("_update_race_hud")
	var deadline := 52.0 + manager.finish_grace_seconds
	if not _expect(hud.call("clock_copy") == "00:52.0" and hud.call("finish_countdown_copy") == "FINISH IN %ds" % ceili(manager.finish_grace_seconds), "first finisher must start the real grace countdown while preserving elapsed time"):
		return
	if not _expect(hud.call("deadline_warning") == "", "the full grace period must not already carry a low-time warning"):
		return
	manager.race_time = deadline - 2.1
	race.call("_update_race_hud")
	if not _expect(hud.call("finish_countdown_copy") == "FINISH IN 3s" and hud.call("deadline_warning") == "3s LEFT", "countdown must decrease and warn in the final three seconds"):
		return
	manager.race_time = deadline
	var player_state := manager.get_racer_state_ref(player)
	player_state["dnf"] = true
	player_state["finished"] = true
	var expected_limit := "%d:%02d" % [int(deadline) / 60, int(deadline) % 60]
	if not _expect(race.call("_player_dnf_explanation", manager.get_results()) == "TIME UP (LIMIT %s)" % expected_limit, "results must retain TIME UP with the actual first-finish-plus-grace limit"):
		return
	hud.set("finish_grace_countdown", false)
	hud.set("elapsed_seconds", 10.0)
	hud.set("deadline_seconds", 45.0)
	if not _expect(hud.call("clock_copy") == "00:10 / 00:45" and hud.call("finish_countdown_copy") == "", "fixed strip deadlines must keep their elapsed/limit display"):
		return
	var camera := race.get_node("FollowCamera2D") as Camera2D
	var bounds: Rect2 = (race.get("track_root") as Node).get_meta("room_bounds")
	if not _expect(camera.limit_left == floori(bounds.position.x) and camera.limit_right == ceili(bounds.end.x) and camera.limit_top == floori(bounds.position.y) and camera.limit_bottom == ceili(bounds.end.y), "race camera must retain its room bounds"):
		return
	if not _check_touch_hud(hud):
		return
	current_scene = null
	root.remove_child(race)
	race.free()
	await process_frame
	# The dark overscan void around the room is deliberate presentation
	# (generated_track_composition_test pins it); the HUD is this test's concern.
	print("RACE_DEADLINE_HUD_TEST PASS elapsed_first_finish_countdown_warning_time_up_touch_caption_floor")
	quit(0)


func _check_touch_hud(hud: RaceHUD) -> bool:
	if not _expect(hud.size == DESIGN_SIZE, "HUD should use the 1280×720 design size"):
		return false
	var desktop := hud.get_layout_rects()
	if not _expect(desktop["position"] == Rect2(24, 24, 150, 76)
			and desktop["clock"] == Rect2(996, 24, 260, 64)
			and desktop["controls_hint"] == Rect2(24, 672, 380, 24), "desktop instruments and keyboard hint must retain their design-space layout"):
		return false
	hud.touch_mode = true
	hud.set_nitro_count(5)
	hud.set_wrong_way(true)
	hud.set_route_progress(PackedFloat32Array([0.2, 0.5]), 0, 0)
	var controls := TOUCH_CONTROLS.new(true)
	hud.add_child(controls)
	var layout := hud.get_layout_rects()
	var css_scale := minf(PHONE_CSS_SIZE.x / DESIGN_SIZE.x, PHONE_CSS_SIZE.y / DESIGN_SIZE.y)
	# The position plate is drawn from a 150-unit card; its width reflects the
	# same draw transform used by the caption and the speed and nitro units.
	var caption_scale: float = layout["position"].size.x / desktop["position"].size.x
	var caption_css_px := float(mini(RaceHUD.CAPTION_FONT_SIZE, RacerTagLayer.FONT_SIZE)) * caption_scale * css_scale
	if not _expect(caption_css_px >= MIN_CAPTION_CSS_PX, "smallest touch caption at 844×390 must be at least 12 CSS px (%.2f)" % caption_css_px):
		return false
	if not _expect(not layout.has("controls_hint"), "touch mode must not show the desktop keyboard hint"):
		return false
	var instruments := hud.drawn_rects()
	for instrument in instruments:
		if not _expect(Rect2(Vector2.ZERO, DESIGN_SIZE).encloses(instrument), "instrument must fit the touch HUD: %s" % instrument):
			return false
		for pad: Rect2 in controls.reserved_rects():
			if not _expect(not instrument.intersects(pad), "touch HUD instrument %s must clear pad %s" % [instrument, pad]):
				return false
	for index in instruments.size():
		for other in range(index + 1, instruments.size()):
			if not _expect(not instruments[index].intersects(instruments[other]), "touch HUD instruments must not overlap"):
				return false
	controls.free()
	print("Smallest touch HUD caption at 844×390: %.2f CSS px" % caption_css_px)
	return true


func _expect(ok: bool, message: String) -> bool:
	if not ok:
		push_error("RACE_DEADLINE_HUD_TEST FAIL: " + message)
		quit(1)
	return ok

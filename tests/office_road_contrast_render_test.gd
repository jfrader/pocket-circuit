extends SceneTree
## The office road must read against its floor on screen, not only in the
## palette model: a real office race is rendered on a fixed seed and the
## luminance contrast between road pixels and the floor pixels just past the
## road's edge must hold the floor contrast the material model promises.

const MATERIALS := preload("res://scripts/race/household_surface_materials.gd")
const REQUIRES_RENDERING := true
const THEME := &"office"
const ROOM := &"el"
const SEED := 8
const VEHICLE := "rustbug"
const LOAD_TIMEOUT_MS := 45000
const SETTLE_FRAMES := 30
## World units past the road's painted edge where the floor sample is taken.
const FLOOR_OFFSET := 28.0
## Screen pixels kept clear around cars, HUD cards, callouts and tags.
const OVERLAY_MARGIN := 12.0
const MIN_SAMPLES := 24


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		print("SKIP OFFICE_ROAD_CONTRAST_RENDER_TEST framebuffer=headless")
		print("OFFICE_ROAD_CONTRAST_RENDER_TEST PASS rendered=false")
		quit(0)
		return
	var app := root.get_node("App")
	app.call("start_circuit_race", THEME, ROOM, SEED, VEHICLE)
	var deadline := Time.get_ticks_msec() + LOAD_TIMEOUT_MS
	while bool(app.call("is_race_loading")) and not bool(app.get("_loading_failed")) and Time.get_ticks_msec() < deadline:
		await process_frame
	if not _expect(not bool(app.call("is_race_loading")) and not bool(app.get("_loading_failed")), "the office race must load"):
		return
	var race := current_scene
	var track := race.get_node_or_null("Track") as Node2D
	if not _expect(track != null and StringName(track.get_meta("theme", &"")) == THEME, "the race must stand on a generated office track"):
		return
	var minimum := float(MATERIALS.resolve(THEME, int(track.get_meta("material_seed")))["course"]["min_floor_contrast"])
	if not _expect(minimum > 1.0, "the office model must require floor contrast"):
		return
	for _frame in SETTLE_FRAMES:
		await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	image.convert(Image.FORMAT_RGB8)
	var surface := track.get_node("TrackSurface") as Line2D
	var to_screen := surface.get_global_transform_with_canvas()
	var to_world := surface.get_global_transform()
	var room_surface := track.get_node("RoomSurface") as Polygon2D
	var to_room := room_surface.get_global_transform().affine_inverse()
	var island := track.get_node("InnerBarrier/TexturedRim") as Line2D
	var island_polygon := island.get_global_transform() * island.points
	var blocked := _overlay_rects(race)
	var bounds := Rect2(Vector2.ZERO, Vector2(image.get_size()))
	var half_width := surface.width * 0.5
	var points := surface.points
	var road: Array[float] = []
	var room_floor: Array[float] = []
	for index in points.size():
		var centre := points[index]
		var tangent := (points[(index + 1) % points.size()] - points[index - 1]).normalized()
		var road_pixel := to_screen * centre
		if not _clear(road_pixel, bounds, blocked):
			continue
		for side: float in [-1.0, 1.0]:
			var outside := centre + tangent.orthogonal() * side * (half_width + FLOOR_OFFSET)
			var world := to_world * outside
			var floor_pixel := to_screen * outside
			if not _clear(floor_pixel, bounds, blocked):
				continue
			if not Geometry2D.is_point_in_polygon(to_room * world, room_surface.polygon):
				continue
			if Geometry2D.is_point_in_polygon(world, island_polygon):
				continue
			if _distance_to_loop(outside, points) < half_width + FLOOR_OFFSET * 0.5:
				continue
			road.append(_luminance(image, road_pixel))
			room_floor.append(_luminance(image, floor_pixel))
	if not _expect(road.size() >= MIN_SAMPLES, "the frame must show enough road beside open floor (%d pairs)" % road.size()):
		return
	road.sort()
	room_floor.sort()
	var road_luminance := road[road.size() / 2]
	var floor_luminance := room_floor[room_floor.size() / 2]
	var contrast := (maxf(road_luminance, floor_luminance) + MATERIALS.COURSE.CONTRAST_LUMINANCE_OFFSET) / (minf(road_luminance, floor_luminance) + MATERIALS.COURSE.CONTRAST_LUMINANCE_OFFSET)
	print("OFFICE_ROAD_CONTRAST pairs=%d road_luminance=%.4f floor_luminance=%.4f contrast=%.2f minimum=%.2f" % [road.size(), road_luminance, floor_luminance, contrast, minimum])
	if not _expect(contrast >= minimum, "the rendered office road must hold %.1f:1 against its floor (measured %.2f:1)" % [minimum, contrast]):
		return
	print("OFFICE_ROAD_CONTRAST_RENDER_TEST PASS rendered=true seed=%d contrast=%.2f" % [SEED, contrast])
	quit(0)


func _overlay_rects(race: Node) -> Array[Rect2]:
	var rects: Array[Rect2] = []
	for node: Node in get_nodes_in_group(&"race_vehicle"):
		rects.append((node as VehicleController).screen_rect())
	rects.append_array((race.get("_race_hud") as RaceHUD).drawn_rects())
	for callout: String in ["_countdown_label", "_race_flash_label"]:
		var label := race.get(callout) as Control
		if label.visible:
			rects.append(label.get_global_rect())
	rects.append_array((race.get("_racer_tags") as RacerTagLayer).tag_rects().values())
	for index in rects.size():
		rects[index] = rects[index].grow(OVERLAY_MARGIN)
	return rects


func _clear(pixel: Vector2, bounds: Rect2, blocked: Array[Rect2]) -> bool:
	if not bounds.grow(-OVERLAY_MARGIN).has_point(pixel):
		return false
	for rect: Rect2 in blocked:
		if rect.has_point(pixel):
			return false
	return true


func _distance_to_loop(point: Vector2, loop: PackedVector2Array) -> float:
	var nearest := INF
	for index in loop.size():
		nearest = minf(nearest, point.distance_to(Geometry2D.get_closest_point_to_segment(point, loop[index - 1], loop[index])))
	return nearest


func _luminance(image: Image, pixel: Vector2) -> float:
	return image.get_pixelv(Vector2i(pixel)).srgb_to_linear().get_luminance()


func _expect(condition: bool, message: String) -> bool:
	if condition:
		return true
	push_error("OFFICE_ROAD_CONTRAST_RENDER_TEST FAIL: " + message)
	quit(1)
	return false

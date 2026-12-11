extends SceneTree

## Covers GURI-1599 prewarming: the shared cache key matches what the race path
## uses, an already-cached circuit is left alone, and a cold prewarm fills the
## cache with a real prepared circuit.

const TRACK_BUILDER := preload("res://scripts/race/track_builder_core.gd")
const PROTOTYPE_RACE := preload("res://scripts/race/prototype_race.gd")
const FIXTURE_EVENT := {"circuit": "generated", "theme": "kitchen", "room": "classic", "seed": 24680, "act": 1}


func _initialize() -> void:
	call_deferred("_run_test")


func _run_test() -> void:
	TRACK_BUILDER.clear_generated_cache()
	var app: Node = root.get_node_or_null("App")
	if not _expect(app != null, "the App autoload must exist"):
		return

	var key: String = TRACK_BUILDER.generated_circuit_cache_key(FIXTURE_EVENT)
	if not _expect(not key.is_empty(), "a generated event must produce a cache key"):
		return
	var race := PROTOTYPE_RACE.new()
	var race_key: String = race.call("_circuit_cache_key", FIXTURE_EVENT)
	race.free()
	if not _expect(race_key == key, "the race path must use the same key as the shared helper"):
		return

	# Already cached: prewarm must return early and leave the entry untouched.
	TRACK_BUILDER.store_prepared(key, {"marker": "synthetic"})
	app.call("prewarm_generated_circuit", FIXTURE_EVENT)
	for frame in 4:
		await process_frame
	if not _expect(String(TRACK_BUILDER.cached_prepared(key).get("marker", "")) == "synthetic", "prewarm must not regenerate an already-cached circuit"):
		return

	# Cold: prewarm must fill the cache with a real prepared circuit.
	TRACK_BUILDER.clear_generated_cache()
	app.call("prewarm_generated_circuit", FIXTURE_EVENT)
	var deadline := Time.get_ticks_msec() + 90000
	var filled := false
	while Time.get_ticks_msec() < deadline:
		if not TRACK_BUILDER.cached_prepared(key).is_empty():
			filled = true
			break
		await process_frame
	if not _expect(filled, "prewarm must fill the cache with the prepared circuit"):
		return
	var prepared := TRACK_BUILDER.cached_prepared(key)
	var layout_spec: Dictionary = prepared.get("spec", {})
	var centerline: PackedVector2Array = prepared.get("centerline", PackedVector2Array())
	var edges: Dictionary = prepared.get("edges", {})
	if not _expect(not layout_spec.is_empty() and centerline.size() >= 3 and edges.has("left") and edges.has("right") and prepared.get("theme") == &"kitchen", "the cached circuit must contain its prepared spec, centerline, edges and theme"):
		return
	if not _expect(layout_spec.has("controls") and int(layout_spec.get("requested_seed", -1)) == FIXTURE_EVENT["seed"] and not String(layout_spec.get("family", "")).is_empty(), "the prepared spec must describe the requested generated route"):
		return
	# Flat-width layouts legitimately omit half_widths; variable-width layouts
	# must provide one positive width per centerline sample.
	if float(layout_spec.get("road_width_amplitude", 0.0)) > 0.0:
		var widths: PackedFloat32Array = layout_spec.get("half_widths", PackedFloat32Array())
		if not _expect(widths.size() == centerline.size(), "variable-width prepared layouts must cover every centerline sample"):
			return
		for width: float in widths:
			if not _expect(is_finite(width) and width > 0.0, "prepared half widths must be finite and positive"):
				return
	if not _expect((edges["left"] as PackedVector2Array).size() == centerline.size() and (edges["right"] as PackedVector2Array).size() == centerline.size(), "prepared corridor edges must cover every centerline sample"):
		return

	# The prewarm continuation also warms the packed room and the scenery outlines.
	var room_deadline := Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < room_deadline and TRACK_BUILDER.cached_room(key) == null:
		await process_frame
	if not _expect(TRACK_BUILDER.cached_room(key) != null, "a completed prewarm must also pack the room"):
		return
	var packed_room: PackedScene = TRACK_BUILDER.cached_room(key)
	var room_instance: Node = packed_room.instantiate()
	var room_children := room_instance.get_child_count() if room_instance != null else -1
	if room_instance != null:
		room_instance.free()
	if not _expect(room_children > 0, "the packed room must contain its assembled children, saw %d" % room_children):
		return

	var spec: Dictionary = TRACK_BUILDER.cached_prepared(key).get("spec", {})
	for texture_path: String in TRACK_BUILDER.preparation_texture_paths(spec):
		if not ResourceLoader.exists(texture_path):
			continue
		var texture := load(texture_path) as Texture2D
		var ready_for_race := TRACK_BUILDER.has_prepared_outline_path(texture_path) or (texture != null and TRACK_BUILDER.has_prepared_outline(texture))
		if not _expect(ready_for_race, "a completed prewarm must prepare the outline for %s" % texture_path):
			return

	TRACK_BUILDER.clear_generated_cache()
	print("PREWARM_GENERATED_CIRCUIT_TEST PASS")
	quit(0)


func _expect(condition: bool, message: String) -> bool:
	if condition:
		return true
	push_error("PREWARM_GENERATED_CIRCUIT_TEST FAIL: " + message)
	quit(1)
	return false

extends SceneTree
## Run both revisions with the cache disabled and diff CIRCUIT_LAYOUT_FINGERPRINT
## rows. Timings cover uncached layout preparation, excluding room assembly.

const BUILDER := preload("res://scripts/race/track_builder_core.gd")
const CACHE := preload("res://scripts/race/circuit_cache.gd")
const IDENTITY := preload("res://scripts/race/generated_circuit_identity.gd")
const REPORTED_SEED := 24680
const SEED_COUNT := 20


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	CACHE.enabled = false
	var limit := 1 if OS.get_environment("PC_LAYOUT_SINGLE_SEED") == "1" else SEED_COUNT
	for index in limit:
		var theme: StringName = [&"kitchen", &"workshop", &"office"][index % 3]
		var room: StringName = [&"classic", &"long", &"square", &"el", &"tall"][index % 5]
		var tier: StringName = [&"compact", &"standard", &"long", &"marathon"][index % 4]
		var seed := REPORTED_SEED if index == 0 else index
		var identity := IDENTITY.create(theme, room, seed, index % 2 == 1, 0, "", "", {}, tier)
		var event := IDENTITY.apply_to_event(identity)
		var options := BUILDER.generated_circuit_options(event)
		var started := Time.get_ticks_usec()
		var prepared := BUILDER.prepare_layout(theme, room, seed, options)
		var elapsed := (Time.get_ticks_usec() - started) / 1000.0
		if not CACHE.valid_layout(prepared):
			push_error("Invalid layout: %s %s %s %d" % [theme, room, tier, seed])
			quit(1)
			return
		var track := BUILDER.create_layout_root(prepared)
		await BUILDER.assemble_runtime(track, prepared, Callable())
		var shapes: Array = []
		_collect_collision(track, shapes)
		track.free()
		if shapes.is_empty():
			push_error("No collision shapes: %s %s %s %d" % [theme, room, tier, seed])
			quit(1)
			return
		print("CIRCUIT_LAYOUT_FINGERPRINT %s %s %s %d %s" % [theme, room, tier, seed, CACHE._digest(var_to_bytes([CACHE._canonical(prepared), shapes])).hex_encode()])
		print("CIRCUIT_LAYOUT_TIME_MS %d %.3f" % [seed, elapsed])
	print("CIRCUIT_LAYOUT_BENCHMARK PASS")
	quit(0)


func _collect_collision(parent: Node, shapes: Array) -> void:
	for child: Node in parent.get_children():
		if child is CollisionObject2D:
			shapes.append([child.name, child.global_transform, child.collision_layer, child.collision_mask])
		elif child is CollisionPolygon2D:
			shapes.append([child.name, child.transform, child.build_mode, child.polygon, child.disabled])
		elif child is CollisionShape2D and child.shape != null:
			var shape: Shape2D = child.shape
			var geometry: Array = []
			for property in ["size", "height", "radius", "points", "segments"]:
				var value: Variant = shape.get(property)
				if value != null:
					geometry.append(value)
			shapes.append([child.name, child.transform, shape.get_class(), geometry, child.disabled])
		_collect_collision(child, shapes)

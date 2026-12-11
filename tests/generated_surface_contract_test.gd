extends SceneTree

const BUILDER := preload("res://scripts/race/track_builder_core.gd")
const DATA := preload("res://scripts/race/track_builder_catalog.gd")
const PRESENTER := preload("res://scripts/presentation/track_variant_presenter.gd")
const CACHE := preload("res://scripts/race/circuit_cache.gd")
const FIXED_FPS := 60


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	CACHE.enabled = false
	for theme in [&"kitchen", &"workshop", &"office"]:
		var originals: Array = DATA.ROOM_COMPOSITIONS[theme]
		var legacy: Array = originals.duplicate(true)
		var legacy_names: Array[StringName] = []
		for story: Dictionary in legacy:
			for surface: Dictionary in story["surfaces"]:
				legacy_names.append(surface["name"])
				surface.erase("carry")
		DATA.ROOM_COMPOSITIONS[theme] = legacy
		for shape in ["circuit", "strip"]:
			var prepared := BUILDER.prepare_layout(theme, &"classic", 42, {"route_shape": shape})
			if prepared.is_empty():
				_fail("Missing prepared " + shape)
				return
			var specs: Array = [prepared["spec"]]
			for region: Dictionary in prepared.get("strip_regions", []):
				specs.append(region["spec"])
			for spec: Dictionary in specs:
				for surface: Dictionary in spec["story_kit"]["surfaces"]:
					if not surface.has("carry") or not surface["carry"] is Dictionary:
						_fail("Prepared %s surface has no carry contract: %s" % [shape, surface["name"]])
						return
			var track := BUILDER.create_layout_root(prepared)
			root.add_child(track)
			await BUILDER.assemble_runtime(track, prepared, Callable())
			var surfaces: Array = track.get_meta("generated_surfaces", [])
			if surfaces.is_empty():
				_fail("Missing generated " + shape + " surfaces")
				return
			for surface: Dictionary in surfaces:
				if not surface.has("carry") or not surface["carry"] is Dictionary:
					_fail("Generated surface has no carry contract")
					return
				if surface["name"] in legacy_names:
					if surface["carry"] != DATA.CLEAN_CARRY:
						_fail("Unspecified carry must default to a zero-effect profile")
						return
			var presenter := PRESENTER.new()
			track.add_child(presenter)
			presenter.configure(track, theme)
			if presenter.surface_zones.size() != surfaces.size():
				_fail("Surface traversal lost generated zones")
				return
			track.free()
		DATA.ROOM_COMPOSITIONS[theme] = originals
		for story: Dictionary in originals:
			for surface: Dictionary in story["surfaces"]:
				if not surface.has("carry"):
					_fail("Preparing a story mutated its source")
					return
	CACHE.enabled = true
	CACHE.directory = "user://surface_contract_cache_test"
	DirAccess.make_dir_recursive_absolute(CACHE.directory)
	for shape in ["circuit", "strip"]:
		var options := {"route_shape": shape}
		var prepared := BUILDER.prepare_layout(&"kitchen", &"classic", 42, options)
		var legacy := prepared.duplicate(true)
		var specs: Array = [legacy["spec"]]
		for region: Dictionary in legacy.get("strip_regions", []):
			specs.append(region["spec"])
		for spec: Dictionary in specs:
			for surface: Dictionary in spec["story_kit"]["surfaces"]:
				surface.erase("carry")
		var identity := CACHE.key(&"kitchen", &"classic", 42, options)
		CACHE._write_payload(CACHE.entry_path(identity), var_to_bytes({"identity": identity, "layout": legacy}))
		var generations := BUILDER.prepared_layout_generations
		var restored := BUILDER.prepare_layout(&"kitchen", &"classic", 42, options)
		if BUILDER.prepared_layout_generations != generations + 1 or var_to_bytes(restored) != var_to_bytes(prepared):
			_fail("Legacy %s cache bypassed the surface contract instead of regenerating" % shape)
			return
		DirAccess.remove_absolute(CACHE.entry_path(identity))
	print("GENERATED_SURFACE_CONTRACT_TEST PASS legacy_defaults circuit strip traversal stale_cache_regeneration")
	quit(0)


func _fail(message: String) -> void:
	push_error(message)
	quit(1)

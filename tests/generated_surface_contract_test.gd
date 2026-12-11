extends SceneTree

const BUILDER := preload("res://scripts/race/track_builder_core.gd")
const DATA := preload("res://scripts/race/track_builder_catalog.gd")
const PRESENTER := preload("res://scripts/presentation/track_variant_presenter.gd")
const CACHE := preload("res://scripts/race/circuit_cache.gd")
const FINALE := preload("res://scripts/race/run_finale_circuit.gd")
const FIXED_FPS := 60
const LEGACY_CONTENT_VERSION := 1
const SURFACE_LIST_FIELDS := ["surfaces", "grip_patches", "signature_hazards"]


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	CACHE.directory = "user://surface_contract_cache_test"
	DirAccess.make_dir_recursive_absolute(CACHE.directory)
	for name: String in DirAccess.get_files_at(CACHE.directory):
		DirAccess.remove_absolute(CACHE.directory.path_join(name))
	var authored_counts := {"surfaces": 0, "grip_patches": 0, "signature_hazards": 0}
	if not _check_authored(DATA.catalog(), authored_counts) or not _check_authored(FINALE.spec(DATA.LAYOUTS[&"kitchen"]), authored_counts):
		return
	for field: String in SURFACE_LIST_FIELDS:
		if authored_counts[field] == 0:
			_fail("Authoring check never visited " + field)
			return
	CACHE.enabled = false
	for theme in [&"kitchen", &"workshop", &"office"]:
		var originals: Array = DATA.ROOM_COMPOSITIONS[theme]
		var original_layout: Dictionary = DATA.LAYOUTS[theme]
		var legacy_layout := original_layout.duplicate(true)
		legacy_layout["signature_hazards"] = FINALE.spec(original_layout)["signature_hazards"]
		var legacy: Array = originals.duplicate(true)
		var legacy_names: Array[StringName] = []
		var records: Array = legacy.duplicate()
		records.append(legacy_layout)
		for record: Dictionary in records:
			for field: String in SURFACE_LIST_FIELDS:
				for surface: Dictionary in record.get(field, []):
					legacy_names.append(surface["name"])
					surface.erase("carry")
		DATA.ROOM_COMPOSITIONS[theme] = legacy
		DATA.LAYOUTS[theme] = legacy_layout
		for shape in ["circuit", "strip"]:
			var prepared := BUILDER.prepare_layout(theme, &"classic", 42, {"route_shape": shape})
			if prepared.is_empty():
				_fail("Missing prepared " + shape)
				return
			var specs: Array = [prepared["spec"]]
			for region: Dictionary in prepared.get("strip_regions", []):
				specs.append(region["spec"])
			for spec: Dictionary in specs:
				if not _check_authored(spec, {}):
					return
				for record: Dictionary in [spec, spec["story_kit"]]:
					for field: String in SURFACE_LIST_FIELDS:
						for surface: Dictionary in record.get(field, []):
							if surface["name"] in legacy_names and surface["carry"] != DATA.CLEAN_CARRY:
								_fail("Unspecified %s carry must default to zero effects" % field)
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
		DATA.LAYOUTS[theme] = original_layout
		for story: Dictionary in originals:
			for surface: Dictionary in story["surfaces"]:
				if not surface.has("carry"):
					_fail("Preparing a story mutated its source")
					return
	CACHE.enabled = true
	if CACHE.CONTENT_VERSION <= LEGACY_CONTENT_VERSION:
		_fail("Cache content version must invalidate pre-carry layouts")
		return
	for shape in ["circuit", "strip"]:
		var options := {"route_shape": shape}
		var prepared := BUILDER.prepare_layout(&"kitchen", &"classic", 42, options)
		var identity := CACHE.key(&"kitchen", &"classic", 42, options)
		if CACHE.key(&"kitchen", &"classic", 42, options, LEGACY_CONTENT_VERSION) == identity:
			_fail("Old content version reused the current cache identity")
			return
		for defect in ["missing_carry", "old_version"]:
			var legacy := prepared.duplicate(true)
			if defect == "missing_carry":
				var specs: Array = [legacy["spec"]]
				for region: Dictionary in legacy.get("strip_regions", []):
					specs.append(region["spec"])
				for spec: Dictionary in specs:
					for surface: Dictionary in spec["story_kit"]["surfaces"]:
						surface.erase("carry")
			CACHE._write_payload(CACHE.entry_path(identity), var_to_bytes({"identity": identity, "layout": legacy}))
			if defect == "old_version":
				var file := FileAccess.open(CACHE.entry_path(identity), FileAccess.READ_WRITE)
				file.seek(4)
				file.store_32(LEGACY_CONTENT_VERSION)
				file.close()
			var generations := BUILDER.prepared_layout_generations
			var restored := BUILDER.prepare_layout(&"kitchen", &"classic", 42, options)
			if BUILDER.prepared_layout_generations != generations + 1 or var_to_bytes(restored) != var_to_bytes(prepared):
				_fail("Legacy %s %s cache bypassed regeneration" % [shape, defect])
				return
			DirAccess.remove_absolute(CACHE.entry_path(identity))
	print("GENERATED_SURFACE_CONTRACT_TEST PASS explicit_catalog all_list_defaults circuit strip traversal stale_cache_regeneration version_invalidation")
	quit(0)


func _check_authored(value: Variant, counts: Dictionary) -> bool:
	if value is Dictionary:
		for field: Variant in value:
			if field in SURFACE_LIST_FIELDS:
				for surface: Dictionary in value[field]:
					if not surface.has("carry") or not surface["carry"] is Dictionary or surface["carry"].size() != DATA.CLEAN_CARRY.size():
						return _fail("Declared %s surface must have explicit carry: %s" % [field, surface.get("name", "unnamed")])
					counts[field] = int(counts.get(field, 0)) + 1
			elif not _check_authored(value[field], counts):
				return false
	elif value is Array:
		for child: Variant in value:
			if not _check_authored(child, counts):
				return false
	return true


func _fail(message: String) -> bool:
	push_error(message)
	quit(1)
	return false

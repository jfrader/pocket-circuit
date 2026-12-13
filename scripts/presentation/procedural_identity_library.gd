class_name ProceduralIdentityLibrary
extends RefCounted

const SOURCE_REVISION := "c341efaccefd9c9e530a24282ed1957494e54b0a"
const NATIVE_PIXEL_SCALE := 2
const CATALOG := preload("res://data/championship/catalog.gd")
const AVATAR_GENERATOR := preload("res://scripts/vendor/procedural_2d/procedural_avatar_generator.gd")
const AVATAR_SPRITES := preload("res://scripts/vendor/procedural_2d/procedural_avatar_sprites.gd")
const CAR_GENERATOR := preload("res://scripts/vendor/procedural_2d/procedural_car_generator.gd")
const CAR_SPRITES := preload("res://scripts/vendor/procedural_2d/procedural_car_sprites.gd")
const CAR_WEAR := preload("res://scripts/presentation/car_wear_presenter.gd")

const REST_STEER_POSE := 2
const RACE_WHEEL_ROLL_DISTANCE := 64.0

## Generated rivals receive a fresh id every race, so their portraits and liveries
## must age out; otherwise a long session accumulates image textures without limit,
## which is what made later races progressively heavy. The shipped cast and the
## player are requested every race, so a modest cap keeps them resident. Entries are
## only evaluated when a new one is added, never on a hit, so the hot paths stay
## allocation free.
const MAX_AVATAR_ENTRIES := 24
const MAX_CAR_ENTRIES := 200
static var _avatar_entry_order: Array[String] = []
static var _car_entry_order: Array[String] = []

static var _avatar_payload_cache: Dictionary = {}
static var _avatar_texture_cache: Dictionary = {}
static var _avatar_seed_overrides: Dictionary = {}
static var _car_payload_cache: Dictionary = {}
static var _car_texture_cache: Dictionary = {}
static var _car_spin_cache: Dictionary = {}
static var _car_wear_cache: Dictionary = {}
static var _visual_resolutions: Dictionary = {}
static var motion_image_generations := 0
static var _car_icon_placeholder: Texture2D


## The player's portrait seed lives in the save file, so the presentation layer
## takes it as an override instead of reading persistence itself. Passing the
## configured seed clears the override.
static func set_avatar_seed_override(driver_id: String, seed: int, configured_seed: int) -> void:
	if driver_id.is_empty():
		return
	if seed == configured_seed:
		_avatar_seed_overrides.erase(driver_id)
	else:
		_avatar_seed_overrides[driver_id] = seed
	_avatar_payload_cache.erase(driver_id)
	_avatar_texture_cache.erase(driver_id)


## A new avatar id ages out the oldest portrait, payload and texture together so
## the image object is actually released.
static func _note_avatar_entry(driver_id: String) -> void:
	_avatar_entry_order.erase(driver_id)
	_avatar_entry_order.append(driver_id)
	while _avatar_entry_order.size() > MAX_AVATAR_ENTRIES:
		var oldest: String = _avatar_entry_order[0]
		_avatar_entry_order.remove_at(0)
		_avatar_payload_cache.erase(oldest)
		_avatar_texture_cache.erase(oldest)


## A new livery key ages out that key's payload, textures, spin poses and resolved
## cosmetics as one unit.
static func _note_car_entry(visual_key: String) -> void:
	_car_entry_order.erase(visual_key)
	_car_entry_order.append(visual_key)
	while _car_entry_order.size() > MAX_CAR_ENTRIES:
		var oldest: String = _car_entry_order[0]
		_car_entry_order.remove_at(0)
		_car_payload_cache.erase(oldest)
		_car_texture_cache.erase(oldest)
		_car_spin_cache.erase(oldest)
		_car_wear_cache.erase(oldest)
		_visual_resolutions.erase(oldest)


static func _ensure_spin_entry(visual_key: String) -> Dictionary:
	if not _car_spin_cache.has(visual_key):
		_note_car_entry(visual_key)
		_car_spin_cache[visual_key] = {}
	return _car_spin_cache[visual_key]


static func avatar_payload(driver_id: String) -> Dictionary:
	if _avatar_payload_cache.has(driver_id):
		return (_avatar_payload_cache[driver_id] as Dictionary).duplicate(true)
	var driver := CATALOG.get_driver(driver_id)
	var art: Dictionary = driver.get("avatar_art", {})
	if art.is_empty():
		# Generated opponents keep the same face after roster changes or cache eviction.
		art = {"seed": driver_id.hash(), "options": {"facing": "right"}}
	var seed := int(_avatar_seed_overrides.get(driver_id, art["seed"]))
	var options: Dictionary = (art.get("options", {}) as Dictionary).duplicate(true)
	if seed != int(art["seed"]):
		# A randomized portrait keeps the driver's stable non-visual traits but
		# must not inherit the trailing seeded picks of the cast look. Facing stays
		# pinned so every portrait card reads in the same direction.
		options = {"facing": art.get("options", {}).get("facing", "right")}
	var payload := AVATAR_GENERATOR.generate(seed, options)
	var payload_error := AVATAR_SPRITES.validate_payload(payload)
	if not payload_error.is_empty():
		push_error("Avatar art for '%s' is invalid: %s" % [driver_id, payload_error])
		return {}
	_avatar_payload_cache[driver_id] = payload
	_note_avatar_entry(driver_id)
	return payload.duplicate(true)


static func avatar_texture(driver_id: String) -> Texture2D:
	if _avatar_texture_cache.has(driver_id):
		return _avatar_texture_cache[driver_id]
	var payload := avatar_payload(driver_id)
	if payload.is_empty():
		return null
	var texture := AVATAR_SPRITES.avatar_texture(payload, NATIVE_PIXEL_SCALE)
	if texture:
		_avatar_texture_cache[driver_id] = texture
	return texture


static func car_payload(vehicle_id: String) -> Dictionary:
	var key := vehicle_id
	if _car_payload_cache.has(key):
		return (_car_payload_cache[key] as Dictionary).duplicate(true)
	var vehicle := CATALOG.get_vehicle(vehicle_id)
	var art: Dictionary = vehicle.get("car_art", {})
	if art.is_empty():
		push_error("No procedural car art is configured for vehicle '%s'." % vehicle_id)
		return {}
	var payload := CAR_GENERATOR.generate(int(art["seed"]), String(art["type"]), art.get("options", {}))
	var payload_error := CAR_SPRITES.validate_payload(payload)
	if not payload_error.is_empty():
		push_error("Car art for '%s' is invalid: %s" % [vehicle_id, payload_error])
		return {}
	_car_payload_cache[key] = payload
	_note_car_entry(key)
	if not _visual_resolutions.has(key):
		_visual_resolutions[key] = {"vehicle_id": vehicle_id, "cosmetic": {}}
	return payload.duplicate(true)


## Shared neutral silhouette reserves the icon's space without generating an identity.
static func car_icon_placeholder() -> Texture2D:
	if _car_icon_placeholder == null:
		var image := Image.create(CAR_SPRITES.IMAGE_WIDTH, CAR_SPRITES.IMAGE_HEIGHT, false, Image.FORMAT_RGBA8)
		var ink := Color("777c82")
		image.fill_rect(Rect2i(14, 12, 20, 40), ink)
		for y in [18, 40]:
			image.fill_rect(Rect2i(10, y, 28, 8), ink)
		image.resize(CAR_SPRITES.IMAGE_WIDTH * NATIVE_PIXEL_SCALE, CAR_SPRITES.IMAGE_HEIGHT * NATIVE_PIXEL_SCALE, Image.INTERPOLATE_NEAREST)
		_car_icon_placeholder = ImageTexture.create_from_image(image)
	return _car_icon_placeholder


static func car_texture(vehicle_id: String) -> Texture2D:
	var key := vehicle_id
	if _car_texture_cache.has(key):
		return _car_texture_cache[key]
	var payload := car_payload(key)
	if payload.is_empty():
		return null
	var texture := CAR_SPRITES.car_texture(payload, NATIVE_PIXEL_SCALE)
	if texture:
		_car_texture_cache[key] = texture
	return texture


static func car_motion_texture(vehicle_id: String, travel: float, steer: float) -> Texture2D:
	return car_motion_texture_for_key(vehicle_id, travel, steer)


static func car_texture_with_wear(vehicle_id: String, wear_level: String, pixel_scale: int = NATIVE_PIXEL_SCALE, display_height: int = 32) -> Texture2D:
	return car_texture_with_wear_for_key(vehicle_id, wear_level, pixel_scale, display_height)


static func car_texture_with_wear_for_key(visual_key: String, wear_level: String, pixel_scale: int = NATIVE_PIXEL_SCALE, display_height: int = 32) -> Texture2D:
	var overlay := car_wear_overlay_for_key(visual_key, wear_level, pixel_scale, display_height)
	if overlay == null:
		return null
	var entry: Dictionary = _car_wear_cache[visual_key][_wear_variant_key(wear_level, pixel_scale, display_height)]
	if not entry.has("car"):
		var base: Texture2D
		if pixel_scale == NATIVE_PIXEL_SCALE:
			base = car_texture_for_key(visual_key)
		elif wear_level == "clean":
			base = CAR_SPRITES.car_texture(car_payload_for_key(visual_key), pixel_scale)
		else:
			base = car_texture_with_wear_for_key(visual_key, "clean", pixel_scale, display_height)
		if wear_level == "clean":
			entry["car"] = base
		else:
			var image := base.get_image().duplicate() as Image
			image.blend_rect(overlay.get_image(), Rect2i(Vector2i.ZERO, image.get_size()), Vector2i.ZERO)
			entry["car"] = ImageTexture.create_from_image(image)
	return entry["car"]


## Race sprites can keep their wheel/steer animation and draw this body-only
## layer above it, with the same transform, dimensions and white modulation.
## display_height is the drawn canvas height, not the source texture resolution.
static func car_wear_overlay_for_key(visual_key: String, wear_level: String, pixel_scale: int = NATIVE_PIXEL_SCALE, display_height: int = 32) -> Texture2D:
	var variant_key := _wear_variant_key(wear_level, pixel_scale, display_height)
	var variants: Dictionary = _car_wear_cache.get(visual_key, {})
	if variants.has(variant_key):
		return variants[variant_key]["overlay"]
	var payload := car_payload_for_key(visual_key)
	if payload.is_empty():
		return null
	if not CAR_WEAR.supports_request(wear_level, pixel_scale):
		push_error("Unsupported car wear level or pixel scale: %s / %d" % [wear_level, pixel_scale])
		return null
	var mask_key := "mask:%d" % pixel_scale
	if wear_level != "clean" and not variants.has(mask_key):
		variants[mask_key] = CAR_WEAR.make_paint_mask(payload, pixel_scale)
	var image := CAR_WEAR.overlay_image(payload, wear_level, pixel_scale, display_height, variants.get(mask_key))
	if image == null:
		return null
	variants[variant_key] = {"overlay": ImageTexture.create_from_image(image)}
	_car_wear_cache[visual_key] = variants
	return variants[variant_key]["overlay"]


static func _wear_variant_key(wear_level: String, pixel_scale: int, display_height: int) -> String:
	if wear_level != "clean" and display_height <= CAR_WEAR.MINIMUM_MARK_HEIGHT:
		return "%s:%d:minimum" % [wear_level, pixel_scale]
	var detailed := wear_level == "dented" and display_height > CAR_WEAR.DETAIL_HEIGHT
	return "%s:%d:%s" % [wear_level, pixel_scale, "detail" if detailed else "token"]


static func _texture_for_spin_pose(key: String, spin: int, pose: int) -> Texture2D:
	var per_spin: Dictionary = _ensure_spin_entry(key)
	if not per_spin.has(spin):
		var empty: Array = []
		empty.resize(5)
		per_spin[spin] = empty
	var textures: Array = per_spin[spin]
	pose = clampi(pose, 0, textures.size() - 1)
	if textures[pose] == null:
		if spin == 0 and pose == REST_STEER_POSE:
			textures[pose] = car_texture_for_key(key)
			return textures[pose]
		var payload := car_payload_for_key(key)
		if payload.is_empty():
			return null
		var image := CAR_SPRITES.car_pose_image(payload, spin, pose, NATIVE_PIXEL_SCALE)
		if image != null:
			textures[pose] = ImageTexture.create_from_image(image)
			motion_image_generations += 1
	return textures[pose]


static func motion_preparation_plan(vehicle_id: String) -> Dictionary:
	return motion_preparation_plan_for_key(vehicle_id)


static func render_motion_plan(checkpoint: Callable, plan: Dictionary) -> Dictionary:
	var images: Array[Image] = []
	for job: Vector2i in plan["jobs"]:
		if checkpoint.is_valid() and not await checkpoint.call():
			return {}
		images.append(CAR_SPRITES.car_pose_image(plan["payload"], job.x, job.y, NATIVE_PIXEL_SCALE))
	return {"jobs": plan["jobs"], "images": images}


static func install_motion_image(vehicle_id: String, frame: Vector2i, image: Image) -> bool:
	return install_motion_image_for_key(vehicle_id, frame, image)


static func install_motion_image_for_key(visual_key: String, frame: Vector2i, image: Image) -> bool:
	if image == null:
		return false
	var texture := ImageTexture.create_from_image(image)
	var per_spin: Dictionary = _ensure_spin_entry(visual_key)
	if not per_spin.has(frame.x):
		var frames: Array = []
		frames.resize(5)
		per_spin[frame.x] = frames
	per_spin[frame.x][frame.y] = texture
	if frame.x == 0 and frame.y == REST_STEER_POSE:
		_car_texture_cache[visual_key] = texture
	motion_image_generations += 1
	return true


static func resolve_visual_key(vehicle_id: String, driver_id: String = "") -> String:
	if driver_id.is_empty():
		return _register_visual_key(vehicle_id, {})
	return _register_visual_key(vehicle_id, _effective_livery_for(vehicle_id, driver_id))


static func resolve_field_visual_keys(racers: Array[Dictionary]) -> Dictionary:
	# racers entries: {"vehicle_id": String, "driver_id": String, "slot": int (optional)}
	# Uniqueness is tracked by the realised look (chassis + cosmetic signature), not
	# by cache key, so two entries that would render identically still separate.
	var result: Dictionary = {}
	var used_looks: Dictionary = {}
	for i in racers.size():
		var r: Dictionary = racers[i]
		var vid := String(r.get("vehicle_id", "rustbug"))
		var did := String(r.get("driver_id", ""))
		var slot := int(r.get("slot", i))
		var base_cosmetic := _effective_livery_for(vid, did)
		var cosmetic := base_cosmetic
		var look := _look_signature(vid, cosmetic)
		var shift := maxi(1, slot if slot > 0 else i + 1)
		while used_looks.has(look) and shift < 128:
			cosmetic = _shift_cosmetic(base_cosmetic, shift)
			look = _look_signature(vid, cosmetic)
			shift += 1
		used_looks[look] = true
		result[i] = _register_visual_key(vid, cosmetic)
	return result


static func possible_field_visual_keys() -> Array[String]:
	# The looks a normal race field realises:
	# - generated opponents have no car_livery, so they resolve through
	#   _effective_livery_for to the vehicle's catalog default cosmetics
	#   (a bare vehicle id is NOT the key the race uses);
	# - the player is always "rae" (with its livery, or the vehicle default
	#   when rae has none) on whatever vehicle_id is chosen;
	# - when the player and an opponent share a vehicle, resolve_field_visual_keys
	#   shifts the opponent's cosmetics (slot 1..3), so the shifted variants
	#   must be warm too or that car re-renders at race start.
	# Quick-race rosters are re-rolled after circuit preview, so we prewarm the
	# superset here. Championship rosters are known at event focus time.
	var keys: Array[String] = []
	var vids: Array[String] = CATALOG.vehicle_ids()
	for vid: String in vids:
		var base := _effective_livery_for(vid, "")
		var cosmetics: Array[Dictionary] = [base]
		for shift in [1, 2, 3]:
			cosmetics.append(_shift_cosmetic(base, shift))
		for cosmetic: Dictionary in cosmetics:
			var k := _register_visual_key(vid, cosmetic)
			if not keys.has(k):
				keys.append(k)
	for vid: String in vids:
		var k := resolve_visual_key(vid, "rae")
		if not keys.has(k):
			keys.append(k)
	return keys


static func _register_visual_key(vehicle_id: String, cosmetic: Dictionary) -> String:
	var key := vehicle_id
	if not cosmetic.is_empty():
		key = "%s|%s" % [vehicle_id, _livery_signature(cosmetic)]
	if not _visual_resolutions.has(key):
		_visual_resolutions[key] = {"vehicle_id": vehicle_id, "cosmetic": cosmetic.duplicate()}
	return key


static func _look_signature(vehicle_id: String, cosmetic: Dictionary) -> String:
	return "%s|%s" % [vehicle_id, _livery_signature(cosmetic)]


static func car_payload_for_key(visual_key: String) -> Dictionary:
	if _car_payload_cache.has(visual_key):
		return (_car_payload_cache[visual_key] as Dictionary).duplicate(true)
	var cfg: Dictionary = _visual_resolutions.get(visual_key, {"vehicle_id": visual_key, "cosmetic": {}})
	var vid := String(cfg.get("vehicle_id", visual_key))
	var cosmetic: Dictionary = cfg.get("cosmetic", {})
	var vehicle := CATALOG.get_vehicle(vid)
	var art: Dictionary = vehicle.get("car_art", {})
	if art.is_empty():
		push_error("No procedural car art is configured for visual key '%s' (vehicle '%s')." % [visual_key, vid])
		return {}
	var base_opts: Dictionary = art.get("options", {}).duplicate(true)
	var merged := _merge_cosmetic(base_opts, cosmetic)
	var payload := CAR_GENERATOR.generate(int(art.get("seed", 0)), String(art.get("type", "")), merged)
	var payload_error := CAR_SPRITES.validate_payload(payload)
	if not payload_error.is_empty():
		push_error("Car art for visual key '%s' is invalid: %s" % [visual_key, payload_error])
		return {}
	_car_payload_cache[visual_key] = payload
	_note_car_entry(visual_key)
	return payload.duplicate(true)


static func car_texture_for_key(visual_key: String) -> Texture2D:
	if _car_texture_cache.has(visual_key):
		return _car_texture_cache[visual_key]
	var payload := car_payload_for_key(visual_key)
	if payload.is_empty():
		return null
	var texture := CAR_SPRITES.car_texture(payload, NATIVE_PIXEL_SCALE)
	if texture:
		_car_texture_cache[visual_key] = texture
	return texture


static func car_motion_texture_for_key(visual_key: String, travel: float, steer: float) -> Texture2D:
	var spin := 0
	if travel > 0.0:
		spin = posmod(int(floor(travel / RACE_WHEEL_ROLL_DISTANCE)), CAR_SPRITES.WHEEL_FRAME_COUNT)
	return _texture_for_spin_pose(visual_key, spin, CAR_SPRITES.steer_pose_index(steer))


static func motion_preparation_plan_for_key(visual_key: String) -> Dictionary:
	var per_spin: Dictionary = _ensure_spin_entry(visual_key)
	var jobs: Array[Vector2i] = []
	for spin in CAR_SPRITES.WHEEL_FRAME_COUNT:
		if not per_spin.has(spin):
			var frames: Array = []
			frames.resize(5)
			per_spin[spin] = frames
		for pose in 5:
			if spin == 0 and pose == REST_STEER_POSE and _car_texture_cache.has(visual_key):
				per_spin[spin][pose] = _car_texture_cache[visual_key]
			if per_spin[spin][pose] == null:
				jobs.append(Vector2i(spin, pose))
	return {"payload": car_payload_for_key(visual_key), "jobs": jobs}


static func _merge_cosmetic(base_options: Dictionary, cosmetic: Dictionary) -> Dictionary:
	if cosmetic.is_empty():
		return base_options.duplicate(true)
	var opts := base_options.duplicate(true)
	if cosmetic.has("palette"):
		opts["palette"] = cosmetic["palette"]
	var parts: Dictionary = (opts.get("parts", {}) as Dictionary).duplicate(true)
	for slot in ["livery", "wheels", "spoiler"]:
		if cosmetic.has(slot):
			parts[slot] = cosmetic[slot]
	opts["parts"] = parts
	# chassis invariants untouched: type/hood/cabin/bumpers
	return opts


static func _effective_livery_for(vehicle_id: String, driver_id: String) -> Dictionary:
	var drv_liv: Dictionary = CATALOG.get_driver(driver_id).get("car_livery", {})
	if not drv_liv.is_empty():
		return drv_liv.duplicate()
	var veh := CATALOG.get_vehicle(vehicle_id)
	var art: Dictionary = veh.get("car_art", {})
	var opts: Dictionary = art.get("options", {})
	var parts: Dictionary = opts.get("parts", {})
	return {
		"palette": String(opts.get("palette", "")),
		"livery": String(parts.get("livery", "")),
		"wheels": String(parts.get("wheels", "")),
		"spoiler": String(parts.get("spoiler", "")),
	}


static func _shift_cosmetic(livery: Dictionary, shift: int) -> Dictionary:
	if shift <= 0:
		return livery.duplicate()
	var res := livery.duplicate()
	var pals: Array = CAR_GENERATOR.available_palette_ids()
	if res.has("palette") and pals.size() > 0:
		var cur := String(res["palette"])
		var idx := pals.find(cur)
		res["palette"] = pals[(idx + shift) % pals.size()] if idx >= 0 else pals[shift % pals.size()]
	var part_map: Dictionary = CAR_GENERATOR.available_parts()
	for f in ["livery", "wheels", "spoiler"]:
		if res.has(f):
			var allowed: Array = part_map.get(f, []) as Array
			if allowed.size() > 0:
				var cur := String(res[f])
				var idx := allowed.find(cur)
				res[f] = allowed[(idx + shift) % allowed.size()] if idx >= 0 else allowed[shift % allowed.size()]
	return res


static func _livery_signature(livery: Dictionary) -> String:
	if livery.is_empty():
		return ""
	var p := String(livery.get("palette", ""))
	var ly := String(livery.get("livery", ""))
	var w := String(livery.get("wheels", ""))
	var s := String(livery.get("spoiler", ""))
	return "p%s_l%s_w%s_s%s" % [p, ly, w, s]

class_name RacerTagLayer
extends Control
## Driver name tags, laid out in screen space. Each tag takes the clearer side
## of its car and fades out as its clearance to any car, HUD card, callout or
## higher-priority tag closes, so tags never cover each other or a car. The
## player's tag goes first, then rivals nearest to the player; near rivals read
## larger than far ones. With reduced motion, tags hold one size and appear
## without a fade-in.

const SKIN := preload("res://scripts/ui/motorsport_skin.gd")
const RACE_VEHICLES := &"race_vehicle"
const PLAYER_VEHICLE := &"player_vehicle"
const FONT_SIZE := SKIN.TYPE_CAPTION
const PADDING := Vector2(SKIN.SPACE_2, SKIN.SPACE_1)
const CAR_GAP := float(SKIN.SPACE_1)
## A tag is fully opaque with at least this much clear space around it.
const FADE_CLEARANCE := float(SKIN.SPACE_3)
const FADE_IN_SECONDS := 0.15
## World distances from the player over which a rival's tag shrinks.
const NEAR_DISTANCE := 160.0
const FAR_DISTANCE := 900.0
const FAR_SCALE := 0.75
const ABOVE := -1

## Returns the screen rects tags must keep clear of (HUD cards, callouts).
var reserved_rects := Callable()
## Returns whether the player asked for reduced motion.
var reduced_motion_enabled := Callable()
var minimum_scale := 0.0
var _tags := {}


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(delta: float) -> void:
	var cars := {}
	for node: Node in get_tree().get_nodes_in_group(RACE_VEHICLES):
		var vehicle := node as VehicleController
		if vehicle != null and not vehicle.racer_tag_text.is_empty():
			cars[vehicle] = vehicle.screen_rect()
	for vehicle: Variant in _tags.keys():
		if not cars.has(vehicle):
			(_tags[vehicle] as Tag).queue_free()
			_tags.erase(vehicle)
	var player := get_tree().get_first_node_in_group(PLAYER_VEHICLE) as Node2D
	var reduced := reduced_motion_enabled.is_valid() and bool(reduced_motion_enabled.call())
	var placed: Array[Rect2] = []
	if reserved_rects.is_valid():
		placed.assign(reserved_rects.call())
	for vehicle: VehicleController in _priority_order(cars.keys(), player):
		var tag := _tag_for(vehicle)
		var distance := 0.0 if player == null else vehicle.global_position.distance_to(player.global_position)
		var obstacles: Array[Rect2] = placed.duplicate()
		for other: VehicleController in cars:
			if other != vehicle:
				obstacles.append(cars[other])
		var tag_scale := maxf(minimum_scale, 1.0 if reduced else _scale_for(distance))
		var rect := tag.place(cars[vehicle], tag_scale, obstacles, get_viewport_rect(), delta, reduced)
		if tag.visible:
			placed.append(rect)


func tag_rects() -> Dictionary:
	var rects := {}
	for vehicle: VehicleController in _tags:
		var tag := _tags[vehicle] as Tag
		if tag.visible:
			rects[vehicle] = Rect2(tag.position, tag.size * tag.scale)
	return rects


static func clearance(rect: Rect2, obstacles: Array[Rect2], bounds: Rect2) -> float:
	var result := minf(minf(rect.position.x - bounds.position.x, bounds.end.x - rect.end.x), minf(rect.position.y - bounds.position.y, bounds.end.y - rect.end.y))
	for obstacle: Rect2 in obstacles:
		var gap := Vector2(
			maxf(0.0, maxf(obstacle.position.x - rect.end.x, rect.position.x - obstacle.end.x)),
			maxf(0.0, maxf(obstacle.position.y - rect.end.y, rect.position.y - obstacle.end.y))
		)
		result = minf(result, gap.length())
	return maxf(0.0, result)


func _priority_order(vehicles: Array, player: Node2D) -> Array:
	var ordered := vehicles.duplicate()
	if player == null:
		return ordered
	ordered.sort_custom(func(a: Node2D, b: Node2D) -> bool:
		if a == player or b == player:
			return a == player
		return a.global_position.distance_squared_to(player.global_position) < b.global_position.distance_squared_to(player.global_position)
	)
	return ordered


func _scale_for(distance: float) -> float:
	return lerpf(1.0, FAR_SCALE, clampf(inverse_lerp(NEAR_DISTANCE, FAR_DISTANCE, distance), 0.0, 1.0))


func _tag_for(vehicle: VehicleController) -> Tag:
	if not _tags.has(vehicle):
		var tag := Tag.new()
		tag.configure(vehicle.racer_tag_text, vehicle.is_in_group(PLAYER_VEHICLE))
		add_child(tag)
		_tags[vehicle] = tag
	return _tags[vehicle]


class Tag:
	extends Control

	var _text := ""
	var _fill := SKIN.CREAM
	var _side := ABOVE
	var _alpha := 0.0

	func configure(text: String, player: bool) -> void:
		_text = text
		_fill = SKIN.YELLOW if player else SKIN.CREAM
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		size = SKIN.display_font().get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE) + PADDING * 2.0 + Vector2.ONE * SKIN.PRESS
		visible = false

	## Puts the tag on the clearer side of its car and returns its screen rect.
	func place(car: Rect2, tag_scale: float, obstacles: Array[Rect2], bounds: Rect2, delta: float, reduced: bool) -> Rect2:
		var scaled := size * tag_scale
		var best := _rect_on(_side, car, scaled)
		var best_clearance := RacerTagLayer.clearance(best, obstacles, bounds)
		if best_clearance < FADE_CLEARANCE:
			var flipped := _rect_on(-_side, car, scaled)
			var flipped_clearance := RacerTagLayer.clearance(flipped, obstacles, bounds)
			if flipped_clearance > best_clearance:
				_side = -_side
				best = flipped
				best_clearance = flipped_clearance
		# Fading out follows clearance directly so a tag is gone before it touches anything.
		var fade_in := 1.0 if reduced else minf(1.0, _alpha + delta / FADE_IN_SECONDS)
		_alpha = minf(best_clearance / FADE_CLEARANCE, fade_in)
		position = best.position
		scale = Vector2.ONE * tag_scale
		modulate.a = _alpha
		visible = _alpha > 0.0
		return best

	func _rect_on(side: int, car: Rect2, scaled: Vector2) -> Rect2:
		var y := car.position.y - CAR_GAP - scaled.y if side == ABOVE else car.end.y + CAR_GAP
		return Rect2(Vector2(car.get_center().x - scaled.x * 0.5, y), scaled)

	func _draw() -> void:
		var chip := Rect2(Vector2.ZERO, size - Vector2.ONE * SKIN.PRESS)
		SKIN.draw_plate(self, chip, _fill, SKIN.RADIUS_CHIP, SKIN.PRESS)
		SKIN.draw_text(self, PADDING + Vector2(0.0, SKIN.display_font().get_ascent(FONT_SIZE)), _text, FONT_SIZE, SKIN.INK)

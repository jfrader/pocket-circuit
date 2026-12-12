class_name CircuitPreviewControl
extends Control

const SKIN := preload("res://scripts/ui/motorsport_skin.gd")
const STAGE := preload("res://scripts/ui/app_shell_stage.gd")
const SOURCE_SIZE := Vector2(420.0, 190.0)
const GRID_CELL := 20.0
const ROAD_WIDTH := 11.0
const START_MARKER := 14.0
const INSET := 18.0
const ROOM_RADIUS := 16.0
const ROOM_TAG_SIZE := Vector2(116.0, 28.0)
const ROOM_ARROW := 28.0
const CAR_LENGTH := 44.0

var points := PackedVector2Array()
## A strip runs from one room to the next, so its road does not close.
var open_route := false
var waiting_text := "PREPARING ROUTE PREVIEW…"
## The rooms the route runs through, stuck along the paper's top edge.
var rooms: PackedStringArray = []
## The car the player brings, parked on the start line once the route is in.
var vehicle_id := ""


func _ready() -> void:
	custom_minimum_size = SOURCE_SIZE
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_preview(preview: Dictionary) -> void:
	points = (preview.get("points", PackedVector2Array()) as PackedVector2Array).duplicate()
	open_route = String(preview.get("route_shape", "circuit")) == "strip"
	queue_redraw()


func _draw() -> void:
	var card := Rect2(Vector2.ZERO, size - Vector2.ONE * SKIN.SHADOW)
	SKIN.draw_plate(self, card, SKIN.CREAM)
	SKIN.draw_grid(self, card.grow(-SKIN.LINE - 4.0), GRID_CELL)
	var field := card.grow(-INSET)
	if not rooms.is_empty():
		_draw_rooms(field.position + Vector2(ROOM_RADIUS, ROOM_RADIUS))
		var band := ROOM_RADIUS * 2.0 + INSET
		field = Rect2(field.position + Vector2(0.0, band), field.size - Vector2(0.0, band))
	if points.size() < 3:
		SKIN.draw_text(self, Vector2(field.position.x, field.get_center().y + SKIN.TYPE_LABEL * 0.36), waiting_text, SKIN.TYPE_LABEL, SKIN.INK_SOFT, field.size.x, HORIZONTAL_ALIGNMENT_CENTER)
		return
	# Fit the route itself inside the field without stretching it.
	var bounds := Rect2(points[0], Vector2.ZERO)
	for point: Vector2 in points:
		bounds = bounds.expand(point)
	var span := bounds.size.max(Vector2.ONE)
	var fit := field.grow(-ROAD_WIDTH)
	var scale_factor := minf(fit.size.x / span.x, fit.size.y / span.y)
	var offset := fit.get_center() - bounds.get_center() * scale_factor
	var scaled := PackedVector2Array()
	for point: Vector2 in points:
		scaled.append(offset + point * scale_factor)
	if not open_route:
		scaled.append(scaled[0])
	draw_polyline(scaled, SKIN.INK, ROAD_WIDTH + SKIN.LINE * 2.0, true)
	draw_polyline(scaled, SKIN.ASPHALT, ROAD_WIDTH, true)
	draw_polyline(scaled, Color(SKIN.CREAM, 0.55), 1.5, true)
	var marker := Vector2.ONE * START_MARKER
	SKIN.draw_flag(self, Rect2(scaled[0] - marker * 0.5, marker), START_MARKER * 0.25)
	if open_route:
		SKIN.draw_flag(self, Rect2(scaled[-1] - marker * 0.5, marker), START_MARKER * 0.25)
	if not vehicle_id.is_empty():
		var heading := (scaled[1] - scaled[0]).normalized()
		STAGE.draw_car(self, scaled[0] + heading * (START_MARKER + CAR_LENGTH * 0.5), CAR_LENGTH, vehicle_id, heading.angle() - Vector2.UP.angle())


## Each room as the map draws it: its stop disc and a tag, joined by arrows.
func _draw_rooms(origin: Vector2) -> void:
	var x := origin.x
	for index in rooms.size():
		var room := rooms[index]
		if index > 0:
			var tip := Vector2(x - ROOM_RADIUS - SKIN.LINE - SKIN.SPACE_1, origin.y)
			draw_line(tip - Vector2(ROOM_ARROW - SKIN.SPACE_2, 0.0), tip, SKIN.INK, SKIN.LINE, true)
			draw_colored_polygon(PackedVector2Array([tip, tip + Vector2(-8.0, -6.0), tip + Vector2(-8.0, 6.0)]), SKIN.INK)
		STAGE.draw_room_stop(self, Vector2(x, origin.y), ROOM_RADIUS, room)
		var tag := Rect2(Vector2(x + ROOM_RADIUS + SKIN.SPACE_2, origin.y - ROOM_TAG_SIZE.y * 0.5), ROOM_TAG_SIZE)
		SKIN.draw_tag(self, tag, room.to_upper(), SKIN.CREAM, SKIN.TYPE_CAPTION)
		x = tag.end.x + ROOM_ARROW + ROOM_RADIUS

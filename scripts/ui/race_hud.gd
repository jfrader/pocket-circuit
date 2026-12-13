class_name RaceHUD
extends Control

const SKIN := preload("res://scripts/ui/motorsport_skin.gd")
const TOUCH_CONTROLS := preload("res://scripts/ui/touch_driving_controls.gd")
# A 12-unit caption clears 12 CSS px on the 390 px landscape frame.
const TOUCH_SCALE := 1.9
const CLOCK_HEIGHT := 64.0
const CLOCK_NOTICE_GAP := 6.0
const CLOCK_NOTICE_HEIGHT := 32.0
const HINT_SECONDS := 10.0
const KMH_AT_FULL_SPEED := 180.0
## The widest reading the speedo shows; its width is reserved so digits never shift.
const SPEED_WIDEST := "888"
const SPEED_UNIT := "KM/H"
const SPEED_FONT_SIZE := 26
const CAPTION_FONT_SIZE := SKIN.TYPE_CAPTION
const SPEED_PADDING := 14.0
const BOOST_TUBE_HEIGHT := 32.0
const SPEED_CARD_SIZE := Vector2(280.0, 80.0)
const NITRO_ROW_HEIGHT := 30.0
const NITRO_PIPS := 3
const NITRO_PIP_RADIUS := 6.0
const NITRO_LABEL := "NITRO"
const NITRO_KEYS := "N / X"

var race_position := 1
var racer_count := 4
var current_lap := 1
var lap_total := 3
var elapsed_seconds := 0.0
var speed_ratio := 0.0
var boost_ratio := 0.0
var event_name := "HOUSEHOLD CIRCUIT"
var vehicle_name := "RUSTBUG"
var wrong_way := false
var route_progress := PackedFloat32Array()
var player_progress_index := 0
var next_checkpoint := 0
var strip_mode := false
var nitro_count := -1
var touch_mode := false


func set_nitro_count(count: int) -> void:
	if nitro_count != count:
		nitro_count = count
		queue_redraw()


func set_strip_mode(enabled: bool) -> void:
	strip_mode = enabled
	queue_redraw()


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	queue_redraw()


func set_context(next_event_name: String, next_vehicle_name: String) -> void:
	event_name = next_event_name.to_upper()
	vehicle_name = next_vehicle_name.to_upper()
	queue_redraw()


func set_telemetry(position_value: int, racer_count_value: int, lap_value: int, lap_total_value: int, elapsed_value: float, speed_value: float, boost_value: float) -> void:
	race_position = maxi(1, position_value)
	racer_count = maxi(1, racer_count_value)
	current_lap = maxi(1, lap_value)
	lap_total = maxi(1, lap_total_value)
	elapsed_seconds = maxf(0.0, elapsed_value)
	speed_ratio = clampf(speed_value, 0.0, 1.2)
	boost_ratio = clampf(boost_value, 0.0, 1.0)
	queue_redraw()


func set_wrong_way(enabled: bool) -> void:
	wrong_way = enabled
	queue_redraw()


func set_route_progress(progress: PackedFloat32Array, player_index: int, checkpoint: int) -> void:
	route_progress = progress
	player_progress_index = player_index
	next_checkpoint = checkpoint
	queue_redraw()


func _draw() -> void:
	if size.x < 640.0 or size.y < 360.0:
		return
	var layout := get_layout_rects()
	if not strip_mode:
		_draw_instrument(layout["position"], _draw_position)
		_draw_instrument(layout["lap"], _draw_lap)
	_draw_instrument(layout["clock"], _draw_clock)
	_draw_instrument(layout["speed"], _draw_speed)
	_draw_instrument(layout["progress"], _draw_route_progress)
	if not touch_mode and elapsed_seconds < HINT_SECONDS:
		var hint_rect: Rect2 = layout["controls_hint"]
		SKIN.draw_plate(self, hint_rect, SKIN.INK, 4, 0.0)
		SKIN.draw_text(self, hint_rect.position + Vector2(10.0, 17.0), "R / Y  RECOVER   ·   ESC / START  PAUSE", 12, SKIN.CREAM, hint_rect.size.x - 16.0)
	if wrong_way:
		_draw_instrument(layout["warning"], _draw_wrong_way)


func _draw_instrument(rect: Rect2, painter: Callable) -> void:
	if touch_mode:
		draw_set_transform(rect.position, 0.0, Vector2.ONE * TOUCH_SCALE)
		painter.call(Rect2(Vector2.ZERO, rect.size / TOUCH_SCALE))
		draw_set_transform(Vector2.ZERO)
	else:
		painter.call(rect)


func get_layout_rects() -> Dictionary:
	if touch_mode:
		var edge: float = TOUCH_CONTROLS.EDGE
		var gap: float = TOUCH_CONTROLS.GAP
		var progress_size := Vector2(340, 40) * TOUCH_SCALE
		progress_size.x = minf(progress_size.x, size.x - 2.0 * (TOUCH_CONTROLS.RIGHT_CLUSTER_WIDTH + gap))
		var speed_size := _speed_card_rect().size * TOUCH_SCALE
		var progress_top := size.y - edge - progress_size.y
		var warning_top := edge + (CLOCK_HEIGHT + CLOCK_NOTICE_GAP + CLOCK_NOTICE_HEIGHT) * TOUCH_SCALE + gap
		return {
			"position": Rect2(Vector2(edge, edge), Vector2(150, 76) * TOUCH_SCALE),
			"lap": Rect2(Vector2(edge + 150 * TOUCH_SCALE + gap, edge), Vector2(150, 64) * TOUCH_SCALE),
			"clock": _clock_rect(180),
			"speed": Rect2(Vector2((size.x - speed_size.x) * 0.5, progress_top - gap - speed_size.y), speed_size),
			"progress": Rect2(Vector2((size.x - progress_size.x) * 0.5, progress_top), progress_size),
			"warning": Rect2(Vector2((size.x - 300 * TOUCH_SCALE) * 0.5, warning_top), Vector2(300, 52) * TOUCH_SCALE),
		}
	return {
		"position": Rect2(24, 24, 150, 76),
		"lap": Rect2(184, 30, 150, 64),
		"clock": _clock_rect(180),
		"speed": _speed_card_rect(),
		"progress": Rect2(size.x * 0.5 - 170, size.y - 64, 340, 40),
		"warning": Rect2(size.x * 0.5 - 150, 116, 300, 52),
		"controls_hint": Rect2(24, size.y - 48, 380, 24),
	}


func _clock_rect(width: float) -> Rect2:
	if touch_mode:
		var clock_size := Vector2(width, CLOCK_HEIGHT) * TOUCH_SCALE
		return Rect2(Vector2(size.x - TOUCH_CONTROLS.PAUSE_CLEARANCE - clock_size.x, TOUCH_CONTROLS.EDGE), clock_size)
	return Rect2(size.x - width - 24, 24, width, CLOCK_HEIGHT)


## The instruments on screen right now, which world-anchored HUD (tags) keeps clear of.
func drawn_rects() -> Array[Rect2]:
	var layout := get_layout_rects()
	var keys: Array[String] = ["clock", "speed"]
	if not strip_mode:
		keys.append_array(["position", "lap"])
	if not route_progress.is_empty():
		keys.append("progress")
	if not touch_mode and elapsed_seconds < HINT_SECONDS:
		keys.append("controls_hint")
	if wrong_way:
		keys.append("warning")
	var rects: Array[Rect2] = []
	for key: String in keys:
		rects.append(layout[key])
	return rects


## The speed card grows a nitro row while a run tracks bottled nitro.
func _speed_card_rect() -> Rect2:
	var card := SPEED_CARD_SIZE + Vector2(0.0, NITRO_ROW_HEIGHT if nitro_count >= 0 else 0.0)
	return Rect2(size - card - Vector2(24.0, 24.0), card)


func _draw_position(rect: Rect2) -> void:
	SKIN.draw_plate(self, rect, SKIN.CREAM)
	var flag_height := rect.size.y - 24.0
	SKIN.draw_flag(self, Rect2(rect.position + Vector2(12.0, 12.0), Vector2(18.0, flag_height)), 6.0)
	var origin := rect.position + Vector2(42.0, 0.0)
	if racer_count <= 1:
		_caption(origin + Vector2(0.0, 22.0), "TIME TRIAL")
		SKIN.draw_text(self, origin + Vector2(0.0, 58.0), "SOLO", 30, SKIN.INK)
		return
	_caption(origin + Vector2(0.0, 22.0), "POSITION")
	var place := str(race_position)
	SKIN.draw_figures(self, origin + Vector2(0.0, 64.0), place, 42, SKIN.INK)
	var place_width := SKIN.figures_font().get_string_size(place, HORIZONTAL_ALIGNMENT_LEFT, -1, 42).x
	SKIN.draw_text(self, origin + Vector2(place_width + 6.0, 62.0), "/%d" % racer_count, 22, SKIN.INK_SOFT)


func _draw_lap(rect: Rect2) -> void:
	var final_lap := current_lap == lap_total
	SKIN.draw_plate(self, rect, SKIN.YELLOW if final_lap else SKIN.CREAM)
	_caption(rect.position + Vector2(16.0, 22.0), "LAP")
	var lap_hint := "TO FINISH" if next_checkpoint == 0 else ("FINAL" if final_lap else "")
	if not lap_hint.is_empty():
		SKIN.draw_text(self, rect.position + Vector2(16.0, 22.0), lap_hint, CAPTION_FONT_SIZE, SKIN.ORANGE.darkened(0.35), rect.size.x - 32.0 - SKIN.SHADOW, HORIZONTAL_ALIGNMENT_RIGHT)
	SKIN.draw_figures(self, rect.position + Vector2(16.0, 52.0), "%d / %d" % [current_lap, lap_total], 26, SKIN.INK)


func _draw_clock(rect: Rect2) -> void:
	SKIN.draw_plate(self, rect, SKIN.CREAM)
	_caption(rect.position + Vector2(16.0, 22.0), "TIME")
	SKIN.draw_figures(self, rect.position + Vector2(16.0, 52.0), _format_time(elapsed_seconds), 26, SKIN.INK, rect.size.x - 32.0 - SKIN.SHADOW, HORIZONTAL_ALIGNMENT_RIGHT)


func _draw_speed(rect: Rect2) -> void:
	SKIN.draw_plate(self, rect, SKIN.CREAM)
	var face := Rect2(rect.position, rect.size - Vector2.ONE * SKIN.SHADOW).grow(-SPEED_PADDING)
	var gauge := Rect2(face.position, Vector2(face.size.x, SPEED_CARD_SIZE.y - SKIN.SHADOW - SPEED_PADDING * 2.0))
	var font := SKIN.figures_font()
	var readout_width := maxf(
		font.get_string_size(SPEED_WIDEST, HORIZONTAL_ALIGNMENT_LEFT, -1, SPEED_FONT_SIZE).x,
		font.get_string_size(SPEED_UNIT, HORIZONTAL_ALIGNMENT_LEFT, -1, CAPTION_FONT_SIZE).x
	)
	SKIN.draw_figures(self, Vector2(gauge.position.x, rect.position.y + 38.0), str(roundi(speed_ratio * KMH_AT_FULL_SPEED)), SPEED_FONT_SIZE, SKIN.INK, readout_width, HORIZONTAL_ALIGNMENT_RIGHT)
	_caption(Vector2(gauge.position.x, rect.position.y + 58.0), SPEED_UNIT)
	var tube_left := gauge.position.x + readout_width + SPEED_PADDING
	SKIN.draw_tube(self, Rect2(tube_left, gauge.get_center().y - BOOST_TUBE_HEIGHT * 0.5, gauge.end.x - tube_left, BOOST_TUBE_HEIGHT), boost_ratio)
	if nitro_count >= 0:
		_draw_nitro(Rect2(gauge.position.x, gauge.end.y + SPEED_PADDING * 0.5, gauge.size.x, face.end.y - gauge.end.y - SPEED_PADDING * 0.5), tube_left)


## Bottled nitro as pips, YELLOW while charged; a count past the pips reads as +N.
func _draw_nitro(row: Rect2, pips_left: float) -> void:
	draw_line(Vector2(row.position.x, row.position.y), Vector2(row.end.x, row.position.y), SKIN.CARD_RULE, 2.0)
	var font := SKIN.display_font()
	var center_y := row.get_center().y
	var baseline := center_y + (font.get_ascent(CAPTION_FONT_SIZE) - font.get_descent(CAPTION_FONT_SIZE)) * 0.5
	_caption(Vector2(row.position.x, baseline), NITRO_LABEL)
	var step := NITRO_PIP_RADIUS * 2.0 + SKIN.SPACE_3
	for pip in NITRO_PIPS:
		var charged := pip < nitro_count
		SKIN.draw_disc(self, Vector2(pips_left + NITRO_PIP_RADIUS + step * pip, center_y), NITRO_PIP_RADIUS, SKIN.YELLOW if charged else SKIN.CREAM, 0.0)
	var keys_left := pips_left + step * NITRO_PIPS
	if nitro_count > NITRO_PIPS:
		SKIN.draw_figures(self, Vector2(keys_left, baseline), "+%d" % (nitro_count - NITRO_PIPS), CAPTION_FONT_SIZE, SKIN.INK)
	if not touch_mode:
		SKIN.draw_text(self, Vector2(keys_left, baseline), NITRO_KEYS, CAPTION_FONT_SIZE, SKIN.INK_SOFT, row.end.x - keys_left, HORIZONTAL_ALIGNMENT_RIGHT)


func _draw_route_progress(rect: Rect2) -> void:
	if route_progress.is_empty():
		return
	SKIN.draw_plate(self, rect, SKIN.CREAM, roundi(rect.size.y * 0.5))
	var line_y := rect.position.y + (rect.size.y - SKIN.SHADOW) * 0.5 + 1.0
	var start := Vector2(rect.position.x + 22.0, line_y)
	var length := rect.size.x - 60.0
	draw_line(start, start + Vector2(length, 0.0), SKIN.INK_SOFT, 3.0, true)
	SKIN.draw_flag(self, Rect2(start + Vector2(length + 6.0, -8.0), Vector2(12.0, 16.0)), 4.0)
	for index in route_progress.size():
		if index != player_progress_index:
			SKIN.draw_disc(self, start + Vector2(clampf(route_progress[index], 0.0, 1.0) * length, 0.0), 4.0, SKIN.BLUE, 0.0)
	if player_progress_index >= 0 and player_progress_index < route_progress.size():
		SKIN.draw_disc(self, start + Vector2(clampf(route_progress[player_progress_index], 0.0, 1.0) * length, 0.0), 7.0, SKIN.ORANGE, 2.0)


func _draw_wrong_way(rect: Rect2) -> void:
	SKIN.draw_plate(self, rect, SKIN.RED)
	SKIN.draw_text(self, rect.position + Vector2(0.0, 36.0), "WRONG WAY", 28, SKIN.CREAM, rect.size.x - SKIN.SHADOW, HORIZONTAL_ALIGNMENT_CENTER)


func _caption(text_position: Vector2, text: String) -> void:
	SKIN.draw_text(self, text_position, text, CAPTION_FONT_SIZE, SKIN.INK_SOFT)


func _format_time(total_seconds: float) -> String:
	return "%02d:%04.1f" % [int(total_seconds / 60.0), fmod(total_seconds, 60.0)]

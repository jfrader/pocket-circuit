class_name RaceCallout
extends Label
## A race headline (countdown digit, GO!, lap flash) in the skin's display type.
## It sits on the upper third and drops to the lower third when the upper slot
## would cover the player's car.

const SKIN := preload("res://scripts/ui/motorsport_skin.gd")
## Vertical centres of the two slots, as fractions of the viewport height.
const SLOT_ANCHORS: Array[float] = [0.25, 0.75]
const CAR_CLEARANCE := float(SKIN.SPACE_4)
## Headline moments land with a stamp from this scale (skin motion token).
const STAMP_SCALE := 1.24
const TAPE_MARGIN := Vector2(SKIN.SPACE_5, SKIN.SPACE_1)
const SHADOW_OVERRIDES: Array[StringName] = [&"shadow_offset_x", &"shadow_offset_y", &"shadow_outline_size"]

var font_size := SKIN.TYPE_DISPLAY


func configure(callout_name: String, size_px: int) -> RaceCallout:
	name = callout_name
	font_size = size_px
	horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	return self


## Shows `value`, on YELLOW tape when `taped`, in the slot clear of `avoid`
## (the player's car in viewport pixels).
func present(value: String, taped: bool, avoid: Rect2) -> void:
	text = value
	_restyle(taped)
	size = Vector2.ZERO
	size = get_minimum_size()
	position = slot_for(size, get_viewport_rect(), avoid).position
	pivot_offset = size * 0.5
	visible = true


static func slot_for(callout_size: Vector2, viewport: Rect2, avoid: Rect2) -> Rect2:
	# Clear of the car even at the stamp's peak, which grows around the centre.
	var overshoot := callout_size * (STAMP_SCALE - 1.0) * 0.5
	var keep_clear := avoid.grow_individual(CAR_CLEARANCE + overshoot.x, CAR_CLEARANCE + overshoot.y, CAR_CLEARANCE + overshoot.x, CAR_CLEARANCE + overshoot.y)
	var best := Rect2()
	var best_gap := -INF
	for anchor: float in SLOT_ANCHORS:
		var slot := Rect2(viewport.position + Vector2(viewport.size.x * 0.5, viewport.size.y * anchor) - callout_size * 0.5, callout_size)
		if not slot.intersects(keep_clear):
			return slot
		var gap := absf(slot.get_center().y - keep_clear.get_center().y)
		if gap > best_gap:
			best = slot
			best_gap = gap
	return best


func _restyle(taped: bool) -> void:
	remove_theme_stylebox_override(&"normal")
	uppercase = false
	remove_theme_color_override(&"font_shadow_color")
	for constant: StringName in SHADOW_OVERRIDES:
		remove_theme_constant_override(constant)
	if not taped:
		SKIN.style_label(self, font_size, SKIN.CREAM, true)
		return
	SKIN.style_tape(self, SKIN.YELLOW, font_size)
	var tape := get_theme_stylebox(&"normal") as StyleBoxFlat
	tape.content_margin_left = TAPE_MARGIN.x
	tape.content_margin_right = TAPE_MARGIN.x
	tape.content_margin_top = TAPE_MARGIN.y
	tape.content_margin_bottom = TAPE_MARGIN.y

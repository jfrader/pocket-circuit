extends Control

const SKIN := preload("res://scripts/ui/motorsport_skin.gd")
const EDGE := 20.0
const GAP := 14.0
const PAD := 104.0
const PEDAL := 144.0
const ACCELERATOR := 176.0
const PAUSE_WIDTH := 112.0
const PAUSE_CLEARANCE := EDGE + PAUSE_WIDTH + GAP
const STEERING := [&"steer_left", &"steer_right"]
const LABELS := {
	&"accelerate": "Gas",
	&"brake": "Brake",
	&"handbrake": "Handbrake",
	&"boost": "Boost",
	&"reset": "Recover",
	&"pause": "Pause",
}

var _plates: Dictionary[StringName, Rect2] = {}
var _fingers: Dictionary[int, StringName] = {}
var _steering_fingers: Array[int] = []
var _actions: Array[StringName] = []
var _touch_device: bool


static func is_touch_device() -> bool:
	return OS.has_feature("web_android") or OS.has_feature("web_ios") or DisplayServer.is_touchscreen_available()


func _init(touch_device: bool = is_touch_device()) -> void:
	_touch_device = touch_device
	visible = _touch_device
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	resized.connect(_layout)
	visibility_changed.connect(_on_visibility_changed)
	_layout()


func _layout() -> void:
	_release_all()
	var bottom := size.y - EDGE - PAD
	var upper := bottom - PAD - GAP
	var gas := size.x - EDGE - ACCELERATOR
	var brake := gas - GAP - PEDAL
	_plates = {
		&"steer_left": Rect2(EDGE, bottom, PAD, PAD),
		&"steer_right": Rect2(EDGE + PAD + GAP, bottom, PAD, PAD),
		&"reset": Rect2(EDGE, upper, PAD + GAP, PAD),
		&"brake": Rect2(brake, bottom, PEDAL, PAD),
		&"accelerate": Rect2(gas, bottom, ACCELERATOR, PAD),
		&"handbrake": Rect2(brake, upper, PEDAL, PAD),
		&"boost": Rect2(gas, upper, ACCELERATOR, PAD),
		&"pause": Rect2(size.x - EDGE - PAUSE_WIDTH, EDGE, PAUSE_WIDTH, PAD),
	}
	queue_redraw()


func reserved_rects() -> Array[Rect2]:
	var rects: Array[Rect2] = []
	if is_visible_in_tree():
		rects.assign(_plates.values())
	return rects


func _draw() -> void:
	for action: StringName in _plates:
		var rect := _plates[action]
		var active := action in _fingers.values()
		var fill := SKIN.YELLOW if active or action == &"accelerate" else SKIN.CREAM
		SKIN.draw_plate(self, rect, fill, SKIN.RADIUS, 0.0 if active else SKIN.SHADOW)
		if action in STEERING:
			var direction := -1.0 if action == &"steer_left" else 1.0
			var center := rect.get_center()
			draw_polyline(PackedVector2Array([
				center + Vector2(-direction * 10.0, -20.0),
				center + Vector2(direction * 10.0, 0.0),
				center + Vector2(-direction * 10.0, 20.0),
			]), SKIN.INK, 7.0, true)
		else:
			const TYPE_SIZE := 24
			var font := SKIN.display_font()
			var baseline := rect.get_center().y + (font.get_ascent(TYPE_SIZE) - font.get_descent(TYPE_SIZE)) * 0.5
			SKIN.draw_text(self, Vector2(rect.position.x, baseline), LABELS[action], TYPE_SIZE, SKIN.INK, rect.size.x, HORIZONTAL_ALIGNMENT_CENTER)


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventScreenTouch:
		_handle_touch(event)
	elif event is InputEventScreenDrag and _fingers.has(event.index):
		if event.index in _steering_fingers:
			var action := _plate_at(make_input_local(event).position)
			_fingers[event.index] = action if action in STEERING else &""
			_sync_actions()
		get_viewport().set_input_as_handled()


func _handle_touch(event: InputEventScreenTouch) -> void:
	var action := _plate_at(make_input_local(event).position)
	if event.pressed and not event.canceled:
		if action == &"":
			return
		_fingers[event.index] = action
		if action in STEERING:
			_steering_fingers.append(event.index)
		_sync_actions()
	elif _fingers.has(event.index):
		var pause_tapped := not event.canceled and action == &"pause" and _fingers[event.index] == &"pause"
		_fingers.erase(event.index)
		_steering_fingers.erase(event.index)
		_sync_actions()
		if pause_tapped:
			_send_action(&"pause", true)
			_send_action(&"pause", false)
	else:
		return
	get_viewport().set_input_as_handled()


func _plate_at(touch_position: Vector2) -> StringName:
	for action: StringName in _plates:
		if _plates[action].has_point(touch_position):
			return action
	return &""


func _sync_actions() -> void:
	var next: Array[StringName] = []
	for action: StringName in _fingers.values():
		if action != &"" and action != &"pause" and action not in next:
			next.append(action)
	# The existing boost needs throttle; the right thumb can move to Boost on its own.
	if &"boost" in next and &"accelerate" not in next:
		next.append(&"accelerate")
	for action in _actions:
		if action not in next:
			_send_action(action, false)
	for action in next:
		if action not in _actions:
			_send_action(action, true)
	_actions = next
	queue_redraw()


func _send_action(action: StringName, pressed: bool) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = pressed
	event.strength = 1.0 if pressed else 0.0
	Input.parse_input_event(event)


func _release_all() -> void:
	_fingers.clear()
	_steering_fingers.clear()
	_sync_actions()


func _on_visibility_changed() -> void:
	if not is_visible_in_tree():
		_release_all()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_PAUSED:
			hide()
		NOTIFICATION_UNPAUSED:
			visible = _touch_device
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			_release_all()


func _exit_tree() -> void:
	_release_all()

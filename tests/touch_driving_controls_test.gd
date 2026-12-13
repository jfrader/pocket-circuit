extends SceneTree

const CONTROLS := preload("res://scripts/ui/touch_driving_controls.gd")

var _pause_presses := 0


func _initialize() -> void:
	root.window_input.connect(_on_input)
	call_deferred("_run")


func _run() -> void:
	var desktop := CONTROLS.new(false)
	root.add_child(desktop)
	_touch(0, Vector2(1150, 660), true)
	if not _expect(not desktop.visible and not Input.is_action_pressed("accelerate"), "desktop overlay must be hidden and inert"):
		return
	_touch(0, Vector2(1150, 660), false)
	desktop.free()

	var controls := CONTROLS.new(true)
	root.add_child(controls)
	await process_frame
	var gas := Vector2(1150, 660)
	var left := Vector2(60, 660)
	var right := Vector2(180, 660)
	_touch(1, left, true)
	_touch(2, gas, true)
	if not _expect(Input.get_axis("steer_left", "steer_right") == -1.0 and Input.is_action_pressed("accelerate"), "steering and gas must be held together"):
		return
	var drag := InputEventScreenDrag.new()
	drag.index = 1
	drag.position = right
	_send(drag)
	if not _expect(Input.get_axis("steer_left", "steer_right") == 1.0 and Input.is_action_pressed("accelerate"), "one thumb must be able to switch steering pads without affecting gas"):
		return
	_touch(1, right, false, true)
	if not _expect(Input.get_axis("steer_left", "steer_right") == 0.0 and Input.is_action_pressed("accelerate"), "cancel must release only the affected touch"):
		return

	var key := InputEventKey.new()
	key.keycode = KEY_W
	key.pressed = true
	_send(key)
	_touch(2, gas, false)
	if not _expect(Input.is_action_pressed("accelerate"), "releasing touch gas must preserve a held keyboard accelerator"):
		return
	var key_release := key.duplicate() as InputEventKey
	key_release.pressed = false
	_send(key_release)
	if not _expect(not Input.is_action_pressed("accelerate"), "both released input sources must leave gas neutral"):
		return

	var initial_size := controls.size
	_touch(10, gas, true)
	_touch(11, left, true)
	controls.size += Vector2(20, 10)
	Input.flush_buffered_events()
	if not _expect(Input.is_action_pressed("accelerate") and Input.is_action_pressed("steer_left"), "a resize must preserve contacts still inside their pads"):
		return
	_touch(10, gas, false)
	if not _expect(not Input.is_action_pressed("accelerate") and Input.is_action_pressed("steer_left"), "a preserved contact must release independently after a resize"):
		return
	_touch(12, gas, true)
	controls.size.x += 140
	Input.flush_buffered_events()
	if not _expect(not Input.is_action_pressed("accelerate") and Input.is_action_pressed("steer_left"), "a resize must release only a contact outside its relocated pad"):
		return
	_touch(11, left, false)
	controls.size = initial_size

	_touch(13, left - Vector2(0, 105), true)
	if not _expect(not Input.is_action_pressed("reset"), "the area just above left steering must not reset the car"):
		return
	_touch(13, left - Vector2(0, 105), false)
	for action: StringName in [&"brake", &"handbrake", &"boost", &"reset"]:
		var plate: Rect2 = controls.get("_plates")[action]
		_touch(3, plate.get_center(), true)
		if not _expect(Input.is_action_pressed(action), "%s plate must press its action" % action):
			return
		if action == &"boost" and not _expect(Input.is_action_pressed("accelerate"), "boost must also apply throttle"):
			return
		_touch(3, plate.get_center(), false)
		if not _expect(not Input.is_action_pressed(action) and not Input.is_action_pressed("accelerate"), "%s must release cleanly" % action):
			return

	var pause_plate := Vector2(1200, 70)
	_touch(4, pause_plate, true)
	_touch(4, pause_plate, false, true)
	_touch(4, pause_plate, true)
	_touch(4, pause_plate, false)
	if not _expect(_pause_presses == 1 and not Input.is_action_pressed("pause"), "only a completed pause tap must dispatch an action event"):
		return

	_touch(5, gas, true)
	paused = true
	Input.flush_buffered_events()
	if not _expect(not controls.visible and not Input.is_action_pressed("accelerate"), "pausing must clear controls and held actions"):
		return
	paused = false
	_touch(6, gas, true)
	controls.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	Input.flush_buffered_events()
	if not _expect(not Input.is_action_pressed("accelerate"), "focus loss must clear held actions"):
		return
	_touch(7, gas, true)
	controls.hide()
	Input.flush_buffered_events()
	if not _expect(not Input.is_action_pressed("accelerate"), "hiding the race HUD must clear held actions"):
		return
	controls.show()
	_touch(8, gas, true)
	_touch(9, left, true)
	root.remove_child(controls)
	controls.free()
	Input.flush_buffered_events()
	if not _expect(not Input.is_action_pressed("accelerate") and not Input.is_action_pressed("steer_left"), "leaving the race must clear all held actions"):
		return
	print("TOUCH_DRIVING_CONTROLS_TEST PASS multitouch_resize_cancel_pause_focus_exit_keyboard")
	quit(0)


func _touch(index: int, point: Vector2, pressed: bool, canceled: bool = false) -> void:
	var event := InputEventScreenTouch.new()
	event.index = index
	event.position = point
	event.pressed = pressed
	event.canceled = canceled
	_send(event)


func _send(event: InputEvent) -> void:
	if event is InputEventScreenTouch or event is InputEventScreenDrag:
		root.push_input(event, true)
	else:
		Input.parse_input_event(event)
	Input.flush_buffered_events()


func _on_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		_pause_presses += 1


func _expect(ok: bool, message: String) -> bool:
	if not ok:
		push_error("TOUCH_DRIVING_CONTROLS_TEST FAIL: " + message)
		quit(1)
	return ok

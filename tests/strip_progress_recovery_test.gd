extends SceneTree

## A strip is a line, not a loop. Leaving the road and re-entering beyond a gate
## used to leave the expected checkpoint behind: wrong way latched for the rest
## of the race, the finish gate refused the crossing, and the chaser could never
## share the player's section. The route arc recovers the progress instead.

const MANAGER := preload("res://scripts/race/race_manager.gd")
const BUILDER := preload("res://scripts/race/track_builder_core.gd")
const GATE_SPACING := 600.0
const FINISH_INDEX := 3

class Gate extends Area2D:
	var checkpoint_index: int
	var is_finish_line := false

	func _init(index: int) -> void:
		checkpoint_index = index
		is_finish_line = index == 3
		position = Vector2(index * 600.0, 0.0)

	func get_recovery_transform() -> Transform2D:
		return Transform2D(0.0, position)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var manager := MANAGER.new() as RaceManager
	manager.add_to_group("race_manager")
	root.add_child(manager)
	var gates: Array = []
	for index in FINISH_INDEX + 1:
		var gate := Gate.new(index)
		root.add_child(gate)
		gates.append(gate)
	manager.configure_checkpoints(gates)
	manager.configure_strip_route(1, FINISH_INDEX)
	manager.configure_route_reference(
		PackedVector2Array([Vector2.ZERO, Vector2(FINISH_INDEX * GATE_SPACING, 0.0)]),
		BUILDER.HALF_WIDTH,
		true
	)
	var player := RigidBody2D.new()
	player.position = Vector2(100.0, 0.0)
	root.add_child(player)
	manager.register_racer(player, "Player", "Car", true)
	manager.prepare_race()
	manager.start_race()

	# Drive backwards long enough to latch the warning.
	player.linear_velocity = Vector2(-300.0, 0.0)
	for tick in 40:
		manager.advance_race_time(1.0 / 60.0)
	if not _expect(manager.is_racer_wrong_way(player), "backwards travel latches wrong way"):
		_fail(manager, player, gates)
		return

	# Re-enter the road past gate 2 without touching it, now driving forward.
	player.position = Vector2(1300.0, 0.0)
	player.linear_velocity = Vector2(300.0, 0.0)
	manager.advance_race_time(1.0 / 60.0)
	if not _expect(manager.get_expected_checkpoint(player) == FINISH_INDEX, "a passed gate advances from the route arc"):
		_fail(manager, player, gates)
		return
	if not _expect(not manager.is_racer_wrong_way(player), "wrong way clears when the section follows the car"):
		_fail(manager, player, gates)
		return

	# Past the finish sensor without touching it: finish at the line.
	player.position = Vector2(1840.0, 0.0)
	manager.advance_race_time(1.0 / 60.0)
	if not _expect(not manager.is_running, "past the finish line the sprint finishes"):
		_fail(manager, player, gates)
		return
	if not _expect(bool(manager.get_racer_state(player).get("finished", false)), "the finish fallback marks the racer finished"):
		_fail(manager, player, gates)
		return
	print("STRIP_PROGRESS_RECOVERY_TEST PASS missed_gate_wrong_way_finish")
	manager.free()
	player.free()
	for gate: Node in gates:
		gate.free()
	quit(0)


func _expect(condition: bool, message: String) -> bool:
	if condition:
		return true
	push_error("STRIP_PROGRESS_RECOVERY_TEST FAIL: " + message)
	return false


func _fail(manager: Node, player: Node, gates: Array) -> void:
	manager.free()
	player.free()
	for gate: Node in gates:
		gate.free()
	quit(1)

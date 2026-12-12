extends SceneTree

## GURI-1740d race-outcome slice: a `race` node hands over to the real race flow
## and the reported result resolves back into the run (points, wear, persist,
## and the route back to the board).

const SAVE_STORE := preload("res://scripts/persistence/save_store.gd")
const GENERATED_CIRCUITS := preload("res://scripts/race/generated_circuit_identity.gd")
const RUN_WALK := preload("res://tests/support/run_walk.gd")
const RACE_SCENE := "res://scenes/race/prototype_race.tscn"
## Generous: the scene builds a generated circuit before its countdown.
const RACE_SCENE_FRAME_LIMIT := 3000

var _failed := false

class FakeSteam extends Node:
	var requests := 0

	func trigger_car_drop() -> void:
		requests += 1

class ReceiptFailingSaveStore extends SaveStore:
	func save_data(_data: Dictionary) -> bool:
		last_save_error = "Injected receipt save failure"
		return false

class FailingSaveStore extends SaveStore:
	func _init(path: String) -> void:
		super(path)

	func save_data(_data: Dictionary) -> bool:
		if not (_data.get("pending_outcome", {}) as Dictionary).is_empty():
			return super(_data)
		last_save_error = "Injected run result save failure"
		return false


func _initialize() -> void:
	call_deferred("_run_test")


func _run_test() -> void:
	var app := root.get_node_or_null("App")
	if not _expect(app != null, "App autoload must exist"):
		return
	var boot := (preload("res://scenes/boot/boot.tscn") as PackedScene).instantiate()
	root.add_child(boot)
	current_scene = boot
	for frame in 3:
		await process_frame
	var sess: RunSession = app.call("start_new_run") as RunSession
	if not _expect(sess != null, "start_new_run must create a session"):
		return

	# Walk position-only until a race node becomes available (bounded).
	var race_id := ""
	var steps := 0
	while race_id.is_empty() and steps < 40:
		steps += 1
		var options: Array[Dictionary] = sess.available_nodes()
		if options.is_empty():
			break
		for entry: Dictionary in options:
			var nid := String(entry.get("id", ""))
			var node: Dictionary = sess.current_map.get_node(nid) as Dictionary
			var ntype := String(node.get("type", ""))
			if ntype == "race":
				race_id = nid
				break
		if not race_id.is_empty():
			break
		if not bool(app.call("enter_run_node", String(options[0].get("id", "")))):
			break
	if not _expect(not race_id.is_empty(), "a race node must become available within the walk (steps=%d)" % steps):
		return

	if not _expect(bool(app.call("start_run_race", race_id)), "start_run_race must accept an available race node"):
		return
	if not _expect(String(sess.current_node_id) == race_id, "the race node must be entered"):
		return
	var race_session: Dictionary = app.get("current_race_session")
	if not _expect(String(race_session.get("mode", "")) == "run", "the race session must be a run race"):
		return
	if not _expect(String(race_session.get("run_node_id", "")) == race_id, "the race session must carry the run node"):
		return

	# Drive the real report seam: third place scores points and wears the car.
	var points_before: int = sess.run_points
	var wear_before: String = sess.run_state.get_car_wear(sess.current_car_id)
	var results_presenter := (load("res://scripts/race/prototype_race.gd") as Script).new() as Node2D
	var night_before: Dictionary = results_presenter.call("_night_result_snapshot", sess)
	if not _expect(bool(app.call("report_race_result", 3, 42.0, [], false, {})), "reporting a run race result must succeed"):
		return
	var consequences := String(results_presenter.call("_night_result_consequences", night_before, sess, (app.get("current_race_session") as Dictionary)["result"]))
	results_presenter.free()
	var expected_third := int(RunSession.RUN_POINTS_BY_FINISH[3])
	if not _expect(consequences == "+%d POINTS · WEAR: CLEAN -> DUSTY" % expected_third, "results name the actual points and wear from the report seam"):
		return
	if not _expect(sess.run_points > points_before, "the finish position must score run points"):
		return
	if not _expect(sess.run_state.get_car_wear(sess.current_car_id) != wear_before, "a bad finish must wear the car"):
		return
	if not _expect(not sess.failed, "a bad finish on a plain race node must not end the run"):
		return
	var after: Dictionary = app.get("current_race_session")
	if not _expect(String(after.get("post_race_destination", "")) == "run_board", "the run race must route back to the board"):
		return

	# The save follows the resolved run.
	var live_store: Object = app.get("_save_store")
	var path := String(live_store.get("save_path"))
	var saved: Dictionary = SAVE_STORE.new(path).load_data()
	var saved_run: Dictionary = saved.get("current_run", {}) as Dictionary
	if not _expect(int(saved_run.get("run_points", -1)) == sess.run_points, "the save must carry the awarded points"):
		return

	var unrecorded: RunSession = app.call("start_run", 94948)
	app.call("start_run_race", unrecorded.current_node_id)
	app.call("race_started")
	var before_receipt := RunSession.serialize(unrecorded)
	app.set("_save_store", ReceiptFailingSaveStore.new(path))
	if not _expect(not app.call("report_race_result", 1, 2.0, [], false, {}) and RunSession.serialize(unrecorded) == before_receipt, "a failed receipt write must not mutate the live run"):
		return
	app.set("_save_store", live_store)
	if not _expect(app.call("report_race_result", 6, 2.0, [], true, {}) and unrecorded.run_points == int(RunSession.RUN_POINTS_BY_FINISH[1]), "receipt retry keeps the first accepted result"):
		return

	# A failed result save is not a committed result; retry saves the same outcome.
	var blocked: RunSession = app.call("start_run", 94949) as RunSession
	var blocked_node := blocked.current_node_id
	app.call("start_run_race", blocked_node)
	app.call("race_started")
	app.set("_save_store", FailingSaveStore.new(path))
	if not _expect(not bool(app.call("report_race_result", 3, 42.0, [], false, {})), "an unsaved run result reports failure"):
		return
	var pending: Dictionary = app.get("current_race_session")
	if not _expect(not bool(pending.get("result_committed", false)) and not String(pending.get("save_error", "")).is_empty(), "an unsaved result retains its save error"):
		return
	var applied := RunSession.serialize(blocked)
	if not _expect(not bool(app.call("report_race_result", 1, 1.0, [], false, {})) and RunSession.serialize(blocked) == applied, "repeated failed saves cannot award points or wear twice"):
		return
	app.set("_save_store", live_store)
	if not _expect(bool(app.call("report_race_result", 1, 1.0, [], false, {})) and RunSession.serialize(blocked) == applied, "retry saves the originally resolved outcome once"):
		return
	var committed: Dictionary = app.get("current_race_session")
	if not _expect(bool(committed.get("result_committed", false)) and not committed.has("save_error") and int((committed.get("result", {}) as Dictionary).get("position", 0)) == 3, "successful retry clears the warning without replacing the result"):
		return
	var retried := RunSession.deserialize(SAVE_STORE.new(path).load_data()["current_run"])
	if not _expect(retried != null and retried.run_points == blocked.run_points and retried.resolved_nodes.has(blocked_node) and retried.race_in_flight.is_empty() and retried.run_state.get_car_wear(retried.current_car_id) == blocked.run_state.get_car_wear(blocked.current_car_id), "the retried result reaches disk"):
		return
	var countdown_run: RunSession = app.call("start_run", 95959) as RunSession
	app.call("start_run_race", countdown_run.current_node_id)
	app.set("_save_store", FailingSaveStore.new(path))
	if not _expect(app.call("race_started") == false and countdown_run.race_in_flight.is_empty(), "a failed countdown write does not start an unrecorded race"):
		return
	app.set("_save_store", live_store)
	if not _expect(bool(app.call("race_started")), "the countdown can retry after storage recovers"):
		return

	# Every stop races its own circuit, in the act's room, and keeps it.
	var tour: RunSession = app.call("start_run", 74747) as RunSession
	var first_stop := tour.current_node_id
	var first := _run_circuit(app, first_stop)
	if not _expect(String(first.get("theme", "")) == "kitchen", "act 1 races in the kitchen"):
		return
	var tour_reloaded := RunSession.deserialize(RunSession.serialize(tour))
	app.set("_current_run_session", tour_reloaded)
	if not _expect(String(_run_circuit(app, first_stop).get("fingerprint", "")) == String(first["fingerprint"]), "a stop keeps its circuit after the run is saved and loaded"):
		return
	app.set("_current_run_session", tour)
	# Across a run's stops the draw varies the room and the direction independently.
	var rooms := {}
	var directions := {}
	var combos := {}
	for stop: String in tour.current_map.nodes:
		var draw := GENERATED_CIRCUITS.create(&"kitchen", GENERATED_CIRCUITS.room_for_route_seed(tour.circuit_seed(stop)), tour.circuit_seed(stop), tour.circuit_reversed(stop), 1)
		rooms[String(draw["room"])] = true
		directions[bool(draw["reverse"])] = true
		combos["%s|%s" % [draw["room"], draw["reverse"]]] = true
	if not _expect(rooms.size() > 2 and directions.size() == 2 and combos.size() > rooms.size(), "stops draw several rooms, both directions, and a room is not tied to one direction (rooms %d, combos %d)" % [rooms.size(), combos.size()]):
		return
	RUN_WALK.settle(app, tour)
	if not _expect(RUN_WALK.walk_to(app, tour, "race"), "a second race is reachable in act 1"):
		return
	var second := _run_circuit(app, tour.current_node_id)
	if not _expect(String(second["fingerprint"]) != String(first["fingerprint"]), "a different stop races a different circuit"):
		return
	if not _expect(RUN_WALK.walk_to(app, tour, "act_rival"), "the act rival is reachable"):
		return
	RUN_WALK.settle(app, tour)
	var act_two := _run_circuit(app, tour.current_node_id)
	if not _expect(tour.current_map.act == 2 and String(act_two.get("theme", "")) == "workshop", "act 2 races in the workshop"):
		return
	var duel_run: RunSession = null
	for attempt in 12:
		duel_run = app.call("start_run", 85858 + attempt * 29) as RunSession
		if RUN_WALK.walk_to(app, duel_run, "rival"):
			break
		duel_run = null
	if not _expect(duel_run != null and bool(app.call("start_run_rival", duel_run.current_node_id)), "a rival duel is reachable and starts"):
		return
	var duel_event: Dictionary = (app.get("current_race_session") as Dictionary).get("event", {})
	if not _expect(String(duel_event.get("race_format", "")) == "rival_duel" and int(duel_event.get("opponent_count", 0)) == 1 and duel_event.has("generated_circuit_identity"), "a duel stays one on one on its generated circuit"):
		return
	var cars_before_duel := duel_run.won_cars().size()
	var live_steam: Node = app.get("steam")
	var fake_steam := FakeSteam.new()
	app.set("steam", fake_steam)
	app.set("_save_store", FailingSaveStore.new(path))
	if not _expect(not bool(app.call("report_race_result", 1, 2.0, [], false, {})), "an unsaved rival reward reports failure"):
		return
	var duel_applied := RunSession.serialize(duel_run)
	app.set("_save_store", live_store)
	if not _expect(bool(app.call("report_race_result", 1, 2.0, [], false, {})) and RunSession.serialize(duel_run) == duel_applied and duel_run.won_cars().size() == cars_before_duel + 1, "retrying a rival reward does not deal another car"):
		return
	app.call("report_race_result", 1, 2.0, [], false, {})
	if not _expect(fake_steam.requests == 1, "optional rival prize requests exactly one drop across retries"):
		return
	duel_run = app.call("start_run", 74747) as RunSession
	if not _expect(RUN_WALK.walk_to(app, duel_run, "act_rival"), "the next run reaches the act rival"):
		return
	var next_act := duel_run.current_map.act + 1
	fake_steam.requests = 0
	app.call("start_run_race", duel_run.current_node_id)
	app.set("_save_store", FailingSaveStore.new(path))
	if not _expect(not bool(app.call("report_race_result", 1, 2.0, [], false, {})), "an unsaved act advance reports failure"):
		return
	if not _expect(fake_steam.requests == 0, "act rival prize does not request a drop before commit"):
		return
	var advanced := RunSession.serialize(duel_run)
	app.set("_save_store", live_store)
	var advance_saved: bool = app.call("report_race_result", 1, 2.0, [], false, {})
	if not _expect(advance_saved and RunSession.serialize(duel_run) == advanced and duel_run.current_map.act == next_act, "retry saves an advanced act without resolving its opening race"):
		return
	app.call("report_race_result", 1, 2.0, [], false, {})
	if not _expect(fake_steam.requests == 1, "act rival prize requests exactly one drop across retries"):
		return
	if not _expect(RUN_WALK.walk_to(app, duel_run, "act_rival"), "the advanced run reaches its next act rival"):
		return
	app.call("start_run_race", duel_run.current_node_id)
	fake_steam.requests = 0
	app.set("_save_store", FailingSaveStore.new(path))
	if not _expect(not bool(app.call("report_race_result", 2, 2.0, [], false, {})) and duel_run.is_failed(), "an unsaved terminal result reports failure and retains its ended run"):
		return
	app.set("_save_store", live_store)
	if not _expect(bool(app.call("report_race_result", 2, 2.0, [], false, {})) and app.call("current_run_session") == null, "retry saves the terminal result and releases the active run"):
		return
	if not _expect(fake_steam.requests == 0, "non-winning act rival result requests no drop"):
		return
	app.set("_run_drop_pending", true)
	app.call("abandon_run")
	if not _expect(not bool(app.get("_run_drop_pending")) and fake_steam.requests == 0, "abandoning discards a stale uncommitted drop without dispatch"):
		return
	var fresh: RunSession = app.call("start_run", 74747)
	app.call("start_run_race", fresh.current_node_id)
	app.call("report_race_result", 1, 2.0, [], false, {})
	if not _expect(fake_steam.requests == 0, "an ordinary win in the next run cannot dispatch the abandoned prize"):
		return
	if not _expect(RUN_WALK.walk_to(app, fresh, "act_rival"), "new run reaches a different car prize"):
		return
	fake_steam.requests = 0
	app.call("start_run_race", fresh.current_node_id)
	if not _expect(bool(app.call("report_race_result", 1, 2.0, [], false, {})) and fake_steam.requests == 1, "new car win requests only its own drop after abandoning a stale prize"):
		return
	app.set("_run_drop_pending", true)
	app.call("start_run", 74748)
	if not _expect(not bool(app.get("_run_drop_pending")) and fake_steam.requests == 1, "starting a fresh run clears pending drops without dispatch"):
		return
	app.set("steam", live_steam)
	fake_steam.free()
	print("RUN_CAR_DROPS PASS optional=1 act_rival=1 non_win=0")

	# A started run race is marked in the save, cannot be restarted or retried,
	# and quitting it is a did-not-finish that resolves the stop for good.
	var quit_run: RunSession = app.call("start_run", 52525) as RunSession
	var opening := quit_run.current_node_id
	# A loading screen that fails and is backed out of costs nothing.
	app.call("start_run_race", opening)
	app.set("_transitioning_to_race", true)
	app.call("fail_race_loading", "test: the circuit did not build")
	app.call("_cancel_race_loading")
	for frame in 3:
		await process_frame
	if not _expect(quit_run.is_race_pending() and quit_run.race_in_flight.is_empty(), "a race that never left its loading screen is still there to race"):
		return

	# The race scene itself marks the race when its countdown begins.
	app.call("start_run_race", opening)
	var race := (load(RACE_SCENE) as PackedScene).instantiate()
	root.add_child(race)
	race.call("_show_pause_menu")
	var return_warning := race.find_child("PauseReturnWarning", true, false) as Label
	if not _expect(return_warning != null and not return_warning.visible, "returning before the countdown marks the race shows no loss warning"):
		return
	var waited := 0
	while quit_run.race_in_flight.is_empty() and waited < RACE_SCENE_FRAME_LIMIT:
		waited += 1
		await process_frame
	if not _expect(String(quit_run.race_in_flight.get("node", "")) == opening, "the race scene's countdown marks the run race as running"):
		return
	race.call("_set_paused", true)
	if not _expect(return_warning.is_visible_in_tree() and return_warning.text == "RETURNING COUNTS THIS RACE AS A LOSS", "pausing an in-flight run race warns that returning counts as a loss"):
		return
	race.call("_set_paused", false)
	race.set("_results_finalized", true)
	race.set("_save_error", "Injected display failure")
	race.set("_result_save_failed", true)
	var continue_action := race.get("_continue_button") as Button
	continue_action.disabled = true
	race.call("_update_results", [])
	var result_copy := "\n".join(_card_lines(race)).to_upper()
	if not _expect(result_copy.contains("RETRY SAVE") and not result_copy.contains("CONTINUE"), "unsaved results must not offer a disabled continue action"):
		return
	continue_action.disabled = false
	race.call("_update_results", [])
	result_copy = "\n".join(_card_lines(race)).to_upper()
	if not _expect(result_copy.contains("RESULT PENDING") and not result_copy.contains("NOT SAVED") and not result_copy.contains("CONTINUE"), "an unsaved run outcome is pending, never a final unsaved result"):
		return
	var copy_run: RunSession = app.call("start_run", 51515) as RunSession
	app.call("start_run_race", copy_run.current_node_id)
	var scripted_results: Array = [{"vehicle": race.get("_player_vehicle"), "position": 1, "time": 42.0, "dnf": false,
		"driver_name": "Player", "vehicle_name": "Car", "finished": true}]
	race.set("_session", app.get("current_race_session"))
	app.set("_save_store", ReceiptFailingSaveStore.new(path))
	race.call("_attempt_result_commit", scripted_results)
	race.call("_present_results_panel")
	var blocked_view: Dictionary = race.call("_results_view", scripted_results)
	if not _expect(not blocked_view["won"] and blocked_view["rows"].is_empty() and blocked_view["status"] == "RETRY SAVE" and not continue_action.visible and continue_action.disabled, "initial receipt failure blocks victory, standings and Continue"):
		return
	var retry_action := race.get("_retry_button") as Button
	var right_target := retry_action.get_node(retry_action.focus_neighbor_right) as Control
	if not _expect(right_target.is_visible_in_tree(), "blocked retry's right focus target remains visible"):
		return
	race.call("request_return")
	if not _expect(not bool(race.get("_left_results")), "pending outcome cannot return around the save gate"):
		return
	app.set("_save_store", live_store)
	race.call("_attempt_result_commit", scripted_results)
	if not _expect(continue_action.visible and not continue_action.disabled and String(race.get("_save_error")).is_empty(), "explicit retry unlocks results only after saving"):
		return
	if not _expect(bool(race.call("_report_result_to_app", scripted_results)), "the results presenter commits a scripted win"):
		return
	race.call("_update_results", [])
	var win_award := 6 if String(copy_run.current_node().get("type", "")) == "rival" else int(RunSession.RUN_POINTS_BY_FINISH[1])
	if not _expect(_card_lines(race).has("+%d POINTS" % win_award), "the results panel displays the exact night consequences line"):
		return
	var copy_applied := RunSession.serialize(copy_run)
	if not _expect(bool(race.call("_report_result_to_app", scripted_results)) and RunSession.serialize(copy_run) == copy_applied and String(race.get("_night_consequences")) == "+%d POINTS" % win_award, "repeated reports retain the first consequences without applying twice"):
		return
	if not _expect(String(copy_run.get_meta("night_result_consequences", "")) == String(race.get("_night_consequences")), "the board receives the race's exact consequence breakdown"):
		return
	var logical_session: Dictionary = app.get("current_race_session")
	logical_session["result_committed"] = false
	logical_session.erase("run_result_applied")
	app.set("_current_run_session", null)
	race.call("_attempt_result_commit", scripted_results)
	var logical_view: Dictionary = race.call("_results_view", scripted_results)
	if not _expect(logical_view["explanation"] == "NO ACTIVE RUN RACE" and logical_view["status"] == "RESULT ERROR" and retry_action.text == "RETRY RESULT" and not bool(race.get("_result_save_failed")), "logic refusal retains its own error instead of save-failure copy"):
		return
	app.set("_current_run_session", copy_run)
	race.queue_free()
	await process_frame
	quit_run = app.call("start_run", 52525) as RunSession
	quit_run.race_in_flight = {}
	if not _expect(bool(app.call("start_run_race", opening)), "the opening race starts"):
		return
	app.call("race_started")
	if not _expect(not quit_run.race_in_flight.is_empty(), "a started race is marked"):
		return
	var on_disk: Dictionary = SAVE_STORE.new(path).load_data().get("current_run", {}) as Dictionary
	if not _expect(String((on_disk.get("race_in_flight", {}) as Dictionary).get("node", "")) == opening, "a started race is in the save before it is driven"):
		return
	if not _expect(not bool(app.call("can_retry_race")), "a run race offers no restart or retry"):
		return
	app.call("retry_race", false)
	if not _expect(quit_run.race_in_flight.get("node", "") == opening and not quit_run.resolved_nodes.has(opening), "retry does nothing in a run"):
		return
	app.call("abandon_race")
	for frame in 3:
		await process_frame
	if not _expect(quit_run.resolved_nodes.has(opening) and quit_run.race_in_flight.is_empty(), "quitting a run race resolves it"):
		return
	if not _expect(quit_run.run_points == 0 and quit_run.run_state.get_car_wear(quit_run.current_car_id) != "clean", "a quit race scores nothing and wears the car"):
		return
	if not _expect(not bool(app.call("start_run_race", opening)), "a quit race cannot be started again"):
		return

	# A race left running when the game closed resolves the same way on boot.
	var closed: RunSession = app.call("start_run", 63636) as RunSession
	app.call("start_run_race", closed.current_node_id)
	app.call("race_started")
	var reloaded := RunSession.deserialize(SAVE_STORE.new(path).load_data().get("current_run", {}) as Dictionary)
	app.set("_current_run_session", reloaded)
	app.set("_save_store", FailingSaveStore.new(path))
	app.call("_settle_race_in_flight")
	if not _expect(reloaded.resolved_nodes.has(reloaded.current_node_id) and reloaded.race_in_flight.is_empty(), "a race interrupted by a closed game resolves on boot"):
		return
	var recovered := RunSession.serialize(reloaded)
	app.call("_settle_race_in_flight")
	if not _expect(RunSession.serialize(reloaded) == recovered and not String(app.get("run_save_error")).is_empty(), "failed recovery saves retain the resolved outcome without a second penalty"):
		return
	app.set("_save_store", live_store)
	app.call("persist_current_run")
	var recovered_disk := RunSession.deserialize(SAVE_STORE.new(path).load_data()["current_run"])
	if not _expect(recovered_disk != null and recovered_disk.resolved_nodes.has(reloaded.current_node_id) and recovered_disk.race_in_flight.is_empty(), "SAVE AGAIN persists a recovered DNF without racing it again"):
		return

	app.call("abandon_run")
	if _failed:
		return
	print("RUN_RACE_OUTCOME_TEST PASS")
	quit(0)


## Starts the stop's race (test mode: no scene change) and returns its circuit.
func _run_circuit(app: Object, stop_id: String) -> Dictionary:
	if not _expect(bool(app.call("start_run_race", stop_id)), "the run race at %s starts" % stop_id):
		return {}
	var event: Dictionary = (app.get("current_race_session") as Dictionary).get("event", {})
	return event.get("generated_circuit_identity", {})


## Every line the results card shows, in reading order.
func _card_lines(race: Node) -> Array[String]:
	var lines: Array[String] = []
	for label: Label in (race.get("_results_panel") as Node).find_children("*", "Label", true, false):
		if label.visible:
			lines.append(label.text)
	return lines


func _expect(condition: bool, message: String) -> bool:
	if condition:
		return true
	_failed = true
	push_error("RUN_RACE_OUTCOME_TEST FAIL: " + message)
	quit(1)
	return false

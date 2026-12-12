extends SceneTree

const STORE := preload("res://scripts/persistence/save_store.gd")
const WALK := preload("res://tests/support/run_walk.gd")
var directory: String
var cut: String
var app: Node

class PromotionFailureStore extends SaveStore:
	var lose_primary := false

	func _promote_staged(_source: String, _destination: String) -> Error:
		if lose_primary:
			_remove_if_present(save_path)
		return ERR_CANT_CREATE

class UnlinkDeniedStore extends PromotionFailureStore:
	func _remove_staged(_path: String) -> Error:
		return ERR_UNAUTHORIZED

class ResetShell extends CanvasLayer:
	func show_map() -> void:
		pass

class BlockFinalization extends SaveStore:
	func save_data(data: Dictionary) -> bool:
		if (data.get("pending_outcome", {}) as Dictionary).is_empty():
			last_save_error = "Injected replay finalization failure"
			return false
		return super(data)

class BlockOutcome extends SaveStore:
	func save_data(_data: Dictionary) -> bool:
		last_save_error = "Injected initial receipt failure"
		return false


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	directory = args[1]
	cut = args[3]
	app = root.get_node("App")
	# App's normal script-test cleanup owns a different path. Neither boot nor
	# shutdown may delete the subprocess fixture shared with the next reader.
	var store := STORE.new(directory + "/save.json")
	app.set("_save_store", store)
	if args[0] == "setup":
		app.set("_save_data", store.default_data())
		var session: RunSession = app.call("start_run", 74747)
		if args[2] == "rival":
			var found := false
			for attempt in 12:
				session = app.call("start_run", 85858 + attempt * 29)
				if WALK.walk_to(app, session, "rival"):
					found = true
					break
			_check(found, "reach optional rival")
		elif args[2] != "race":
			_check(WALK.walk_to(app, session, "act_rival"), "reach act rival")
			if args[2] == "terminal":
				WALK.settle(app, session)
				_check(WALK.walk_to(app, session, "act_rival"), "reach second act rival")
				WALK.settle(app, session)
				_check(WALK.walk_to(app, session, "act_rival"), "reach final act rival")
		app.call("start_run_rival" if args[2] == "rival" else "start_run_race", session.current_node_id)
		_check(app.call("race_started"), "countdown")
		_write("before.json", store.load_data())
		_write("race.json", app.get("current_race_session"))
		_check(app.call("report_race_result", 1, 2.0, [], false, {}), "fixture win")
		_write("expected.json", store.load_data())
		store.remove_save()
		_check(store.save_data(_read("before.json")), "restore baseline")
	else:
		var data := store.load_data()
		app.set("_save_data", data)
		app.set("_current_run_session", RunSession.deserialize(data["current_run"]) if not data["current_run"].is_empty() else null)
		if args[0] == "failed_writer":
			var failing := UnlinkDeniedStore.new(store.save_path) if args[2] == "unlink_denied" else PromotionFailureStore.new(store.save_path)
			failing.lose_primary = args[2] == "missing_primary"
			var candidate := data.duplicate(true)
			match cut:
				"settings": candidate["difficulty"] = "clockwork"
				"championship": candidate["championship_started"] = true
				"receipt": candidate["pending_outcome"] = preload("res://scripts/persistence/run_outcome_receipt.gd").create(app.get("_current_run_session"), String(data["current_run"]["current_node_id"]), 1, false, 6)
			_check(not failing.save_data(candidate), "promotion failure is reported to caller")
			_check(failing.last_save_error.begins_with("Could not finalize save:"), "the injected promotion fault, not validation, caused failure")
			if args[2] == "unlink_denied":
				_check(FileAccess.file_exists(store.save_path + ".tmp") and store.call("_read_candidate", store.save_path + ".tmp")["status"] != "ok", "denied unlink invalidates the staged file before reporting failure")
		elif args[0] == "failure_reader":
			var expected: Dictionary = store.call("_normalize", _read("before.json"))
			_check(data == expected, "reported failure never becomes live after restart")
		elif args[0] == "writer":
			app.set("current_race_session", _read("race.json"))
			app.set("outcome_barrier", _barrier)
			# Storage cuts target finalization, after the receipt is already saved.
			store.write_barrier = func(point: String) -> void:
				if app.get("_pending_outcome_applied"):
					if point == "promotion" and cut == "promotion_gap":
						# Emulate the remove/move gap inside Godot's Windows rename.
						store.call("_remove_if_present", store.save_path)
						_barrier("promotion_gap")
					_barrier(point)
				else:
					_barrier("receipt_" + point)
			_barrier("before_receipt")
			_check(app.call("report_race_result", 1, 2.0, [], false, {}), "writer commit")
			_check(false, "writer missed barrier")
		elif args[0] == "blocked_writer":
			app.set("current_race_session", _read("race.json"))
			app.set("_save_store", BlockOutcome.new(store.save_path))
			var presenter := Node2D.new()
			root.add_child(presenter)
			presenter.set_script(load("res://scripts/race/prototype_race.gd"))
			presenter.set("_session", _read("race.json"))
			var player := VehicleController.new()
			presenter.set("_player_vehicle", player)
			var results := [{"vehicle": player, "position": 1, "time": 2.0, "dnf": false,
				"driver_name": "Player", "vehicle_name": "Car", "finished": true}]
			_check(not presenter.call("_report_result_to_app", results), "initial receipt write fails")
			var view: Dictionary = presenter.call("_results_view", results)
			_check(not view["won"] and view["rows"].is_empty() and view["title"] == "RESULT PENDING"
				and view["status"] == "RETRY SAVE", "failed receipt blocks final win and offers retry")
			_check(store.load_data() == data, "failed receipt leaves only interrupted race on disk")
			print("BLOCKED_PRESENTATION PASS " + args[2])
			_barrier(cut)
			_check(false, "blocked writer missed barrier")
		elif args[0] == "replay_writer":
			store.write_barrier = func(point: String) -> void: _barrier("replay_" + point)
			app.call("_settle_race_in_flight")
			_check(false, "replay missed barrier")
		elif args[0] in ["blocked_reader", "championship_reader"]:
			app.set("_save_store", BlockFinalization.new(store.save_path))
			app.call("_settle_race_in_flight")
			_check(not String(app.get("run_save_error")).is_empty(), "replay failure surfaced")
			var applied: RunSession = app.get("_current_run_session")
			var once := RunSession.serialize(applied)
			app.call("_settle_race_in_flight")
			_check(once == RunSession.serialize(applied), "failed replay retry is idempotent")
			_check(not store.load_data()["pending_outcome"].is_empty(), "failed replay retains receipt")
			if args[0] == "championship_reader":
				app.set("_save_store", store)
				var shell := ResetShell.new()
				app.add_child(shell)
				app.set("_shell", shell)
				_check(app.call("confirm_new_championship"), "new championship saves")
				_check(store.load_data()["pending_outcome"] == data["pending_outcome"], "new championship preserves immutable receipt")
		else:
			if args[0] == "conflicting_reader":
				var race := _read("race.json")
				race["result"] = {"position": 6, "dnf": true}
				app.set("current_race_session", race)
				_check(app.call("report_race_result", 6, 2.0, [], true, {}), "existing receipt wins over conflicting report")
			else:
				app.call("_settle_race_in_flight")
			var actual := store.load_data()
			var expected: Dictionary = store.call("_normalize", _read("expected.json"))
			if cut in ["before_receipt", "initial_failure"]:
				var resolved := RunSession.deserialize(actual["current_run"])
				if args[2] in ["act_rival", "terminal"]:
					_check(resolved == null, "unreported act rival is a terminal DNF")
				else:
					_check(resolved != null and resolved.run_points < int(expected["current_run"]["run_points"]) and resolved.race_in_flight.is_empty(), "unreported race remains a DNF")
			else:
				_check(actual["current_run"] == expected["current_run"], "exact winning run, points, cars, wear and act")
				# JSON sorts owned-car dictionary keys; collection iteration order is
				# not reward identity. Sorting arrays still detects duplicate cars.
				actual["garage_cars"].sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["id"] < b["id"])
				expected["garage_cars"].sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["id"] < b["id"])
				_check(actual["garage_cars"] == expected["garage_cars"], "exact garage rewards")
			_check(actual["pending_outcome"].is_empty(), "receipt consumed")
	print("CRASH_WORKER PASS " + args[0])
	app.set("_save_store", null)
	quit(0)


func _barrier(point: String) -> void:
	if point != cut:
		return
	print("CRASH_BARRIER " + point)
	# Parent observes the explicit stdout marker and SIGKILLs this exact PID.
	OS.delay_msec(120000)
	_check(false, "parent did not kill blocked writer")


func _write(name: String, data: Dictionary) -> void:
	var file := FileAccess.open(directory + "/" + name, FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()


func _read(name: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(directory + "/" + name))


func _check(condition: bool, message: String) -> void:
	if not condition:
		push_error("CRASH_WORKER FAIL: " + message)
		OS.kill(OS.get_process_id())

extends SceneTree

const RECEIPT := preload("res://scripts/persistence/run_outcome_receipt.gd")
const CATALOG := preload("res://data/championship/catalog.gd")
const TEST_PATH := "user://tests/save_boundary_test.json"

class UndiscardableStore extends SaveStore:
	var locked := false
	var read_denials := 0

	func _promote_staged(_source: String, _destination: String) -> Error:
		locked = true
		return ERR_CANT_CREATE

	func _remove_staged(_path: String) -> Error:
		return ERR_UNAUTHORIZED

	func _open_staged_for_discard(_path: String) -> FileAccess:
		return null

	func _read_candidate(path: String) -> Dictionary:
		if locked and path == save_path + ".tmp":
			read_denials += 1
			return {"status": "invalid", "diagnostic": "Injected sharing lock denies reads"}
		return super(path)

class RecordingStore extends SaveStore:
	var candidate := {}

	func save_data(data: Dictionary) -> bool:
		candidate = data.duplicate(true)
		return super(data)

class ResetShell extends CanvasLayer:
	func show_map() -> void:
		pass

class BrowserStore extends SaveStore:
	signal snapshot_submitted(snapshot: String)

	func _init(path: String) -> void:
		super(path)
		_submit_browser_snapshot = snapshot_submitted.emit

	func acknowledge(error: String) -> void:
		_on_browser_commit([error])


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	for check: Callable in [_receipt_bounds, _receipt_salvage, _undiscardable_write, _championship_reset]:
		if not check.call():
			quit(1)
			return
	if not await _browser_commit_boundary():
		quit(1)
		return
	print("SAVE_BOUNDARY_TEST PASS")
	quit(0)


func _browser_commit_boundary() -> bool:
	var store := BrowserStore.new(TEST_PATH)
	store.remove_save()
	var data := store.default_data()
	var outcomes: Array[bool] = []
	var invalid := data.duplicate(true)
	invalid["current_run"] = "invalid"
	if not _expect(not await store.commit_data(invalid) and not store.browser_commit_failed(), "validation failure permits a corrected browser save"):
		return false
	_record_commit(store, data, outcomes)
	var snapshot: String = await store.snapshot_submitted
	var staged: Dictionary = JSON.parse_string(snapshot)
	if not _expect(outcomes.is_empty() and staged.has(""), "staged browser writes must wait for storage acknowledgement"):
		return false
	if not _expect(not await store.commit_data(data), "overlapping writes cannot share an acknowledgement"):
		return false
	store.acknowledge("")
	if not _expect(outcomes == [true], "a completed browser transaction publishes success"):
		return false
	data["reduced_motion"] = true
	_record_commit(store, data, outcomes, false)
	await store.snapshot_submitted
	store.acknowledge("Save timed out")
	if not _expect(outcomes == [true, false] and not store.browser_commit_failed(), "a background timeout leaves the browser session writable"):
		return false
	if not _expect(not store.load_data()["reduced_motion"], "a failed background save restores the last committed files"):
		return false
	_record_commit(store, data, outcomes)
	await store.snapshot_submitted
	store.acknowledge("Browser storage is full")
	if not _expect(outcomes == [true, false, false] and store.last_save_error == "Browser storage is full", "a failed critical browser transaction publishes its error"):
		return false
	var can_save := await store.commit_data(data)
	store.remove_save()
	return _expect(not can_save, "a blocked browser session cannot stage more changes")


func _record_commit(store: SaveStore, data: Dictionary, outcomes: Array[bool], critical: bool = true) -> void:
	var saved := await store.commit_data(data, critical)
	outcomes.append(saved)


func _receipt_bounds() -> bool:
	var session := RunSession.create(74747)
	var pre := RunSession.serialize(session)
	var receipt := RECEIPT.create(session, session.current_node_id, 1, false, 6)
	for field in range(1, 7):
		for position in range(1, field + 1):
			receipt["field"] = field
			receipt["position"] = position
			if not _expect(RECEIPT.valid(receipt, pre), "legal finish and field validate"):
				return false
	for field: Variant in [0, 7, 6.5, "6"]:
		receipt["field"] = field
		receipt["position"] = 1
		if not _expect(not RECEIPT.valid(receipt, pre), "corrupt field is rejected"):
			return false
	receipt["field"] = 6
	for position: Variant in [0, 7, 1.5, "1"]:
		receipt["position"] = position
		if not _expect(not RECEIPT.valid(receipt, pre), "corrupt finish is rejected"):
			return false
	return true


func _receipt_salvage() -> bool:
	var store := SaveStore.new(TEST_PATH)
	store.remove_save()
	if not _expect(store.save_data(store.default_data()), "salvage baseline saves"):
		return false
	var session := RunSession.create(74747)
	if not _expect(session.start_race(session.current_node_id, 6), "salvage fixture marks an unfinished race"):
		return false
	var pre := RunSession.serialize(session)
	var data := store.default_data()
	data["difficulty"] = "sunday_drive"
	data["current_run"] = pre
	if not _expect(store.save_data(data), "newer pre-outcome profile saves"):
		return false
	var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TEST_PATH))
	raw["pending_outcome"] = {"id": "corrupt"}
	_write(raw)
	var loaded := SaveStore.new(TEST_PATH).load_data()
	if not _expect(_wire(loaded["current_run"]) == _wire(pre) and loaded["difficulty"] == "sunday_drive" and loaded["pending_outcome"].is_empty(), "invalid receipt drops only itself, retaining the exact pre-outcome run and newest settings"):
		return false
	# The salvaged profile can be saved again, including staging its backup.
	if not _expect(store.save_data(loaded), "receipt salvage does not prevent the next save"):
		return false
	# Without the in-flight proof, do not assume a corrupt receipt is unapplied.
	raw["current_run"]["race_in_flight"] = {}
	_write(raw)
	loaded = SaveStore.new(TEST_PATH).load_data()
	var safe: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TEST_PATH + ".bak"))
	if not _expect(_wire(loaded["current_run"]) == _wire(safe["current_run"]), "ambiguous invalid receipt falls back rather than inventing replay state"):
		return false
	store.remove_save()
	return true


func _undiscardable_write() -> bool:
	var store := SaveStore.new(TEST_PATH)
	for kind: String in ["settings", "championship", "receipt"]:
		store.remove_save()
		var data := store.default_data()
		var session := RunSession.create(74747)
		data["current_run"] = RunSession.serialize(session)
		if not _expect(store.save_data(data), "rollback fixture saves"):
			return false
		match kind:
			"settings": data["difficulty"] = "clockwork"
			"championship": data["championship_started"] = true
			"receipt": data["pending_outcome"] = RECEIPT.create(session, session.current_node_id, 1, false, 6)
		var failing := UndiscardableStore.new(TEST_PATH)
		if not _expect(failing.save_data(data) and failing.last_save_error.is_empty(), "an unabortable validated write reports committed success, never false failure"):
			return false
		if not _expect(failing.read_denials == 0, "an unreadable locked staging file is not mistaken for an aborted write"):
			return false
		if not _expect(_wire(SaveStore.new(TEST_PATH).load_data()) == _wire(data), "committed recovery candidate agrees with the caller after reopening"):
			return false
	store.remove_save()
	return true


func _championship_reset() -> bool:
	var app := root.get_node("App")
	var old_store: SaveStore = app.get("_save_store")
	var old_data: Dictionary = app.get("_save_data")
	var old_shell: CanvasLayer = app.get("_shell")
	var store := RecordingStore.new(TEST_PATH)
	store.remove_save()
	var data := CATALOG.apply_event_result(store.default_data(), "kitchen_crumb_rush", 1)["save"] as Dictionary
	data["mastery_circuit_metrics"] = {"previous_championship": {}}
	data["ending_seen"] = true
	data["steam_cars"] = [SteamCars.car_from_item(SteamCars.CAR_ITEM_IDS["coupe"], 99, "pace:b4;bite:b4;punch:b4")]
	# Unknown keys stand in for future profile namespaces at the App boundary;
	# SaveStore still owns which fields the installed schema puts on disk.
	data["future_non_championship"] = {"inventory": ["retained"]}
	data["difficulty"] = "clockwork"
	var shell := ResetShell.new()
	app.add_child(shell)
	app.set("_save_store", store)
	app.set("_save_data", data)
	app.set("_shell", shell)
	var ok: bool = app.call("confirm_new_championship")
	var defaults := store.default_data()
	for key: String in ["best_event_finishes", "best_event_points", "completed_events", "completed_acts", "unlocked_vehicles", "selected_vehicle", "mastery_circuit_metrics", "ending_seen"]:
		ok = ok and store.candidate.get(key) == defaults[key]
	ok = ok and store.candidate.get("future_non_championship") == data["future_non_championship"]
	ok = ok and store.candidate.get("steam_cars") == data["steam_cars"]
	ok = ok and store.load_data()["steam_cars"] == data["steam_cars"]
	ok = ok and store.candidate.get("difficulty") == "clockwork"
	app.set("_save_store", old_store)
	app.set("_save_data", old_data)
	app.set("_shell", old_shell)
	shell.free()
	store.remove_save()
	return _expect(ok, "championship fields reset while Steam inventory, settings and future App namespaces survive")


func _write(data: Dictionary) -> void:
	var file := FileAccess.open(TEST_PATH, FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()


func _wire(value: Variant) -> Variant:
	return JSON.parse_string(JSON.stringify(value))


func _expect(condition: bool, message: String) -> bool:
	if not condition:
		push_error("SAVE_BOUNDARY_TEST FAIL: " + message)
	return condition

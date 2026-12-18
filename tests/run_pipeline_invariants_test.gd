extends SceneTree

const RUN_SESSION := preload("res://scripts/progression/run_session.gd")
const RUN_MAP := preload("res://scripts/progression/run_map.gd")
const RUN_STATE := preload("res://scripts/progression/run_state.gd")
const APP := preload("res://scripts/autoload/app.gd")
const SAVE_STORE := preload("res://scripts/persistence/save_store.gd")
const TEST_SAVE_PATH := "user://tests/run_pipeline_invariants_save.json"

var _failed := false
func _expect(cond: bool, msg: String) -> bool:
	if not cond:
		printerr("FAIL: " + msg)
		_failed = true
	return cond

func _initialize() -> void:
	call_deferred("_run_test")

func _run_test() -> void:
	await _test_assigned_races()
	if _failed: quit(1); return
	_test_map_invariants()
	if _failed: quit(1); return
	
	_test_double_resolutions()
	if _failed: quit(1); return
	
	await _test_save_failures()
	if _failed: quit(1); return
	
	_test_deserialize_mismatch()
	if _failed: quit(1); return
	
	print("RUN_PIPELINE_INVARIANTS_TEST PASS")
	quit(0)

func _test_assigned_races() -> void:
	var app = APP.new()
	app._test_mode = true
	for legacy: bool in [false, true]:
		var session := RUN_SESSION.create(900001)
		if legacy:
			var snapshot := RUN_SESSION.serialize(session)
			snapshot.erase("node_opponents")
			session = RUN_SESSION.deserialize(snapshot)
		app._current_run_session = session
		for kind: String in ["race", "rival", "act_rival"]:
			_move_to_type(session, kind)
			var assigned: Dictionary = app.run_stop_opponents(session.current_node_id)
			var expected: Array = APP._roster_ids(assigned)
			var launched: bool
			if kind == "rival":
				launched = await app.start_run_rival()
			else:
				launched = await app.start_run_race()
			_expect(launched and app.current_race_session["event"]["opponents"] == expected, "launch consumes board's assigned " + kind)
			if kind == "act_rival":
				session.resolve_race(session.current_node_id, 1, expected.size() + 1)
			app._install_active_roster()
			var race := preload("res://scripts/race/prototype_race.gd").new()
			race._session = app.current_race_session
			var field: Array[Dictionary] = race._build_field_racers_for_preparation()
			_expect(field.size() == expected.size() + 1, "race prepares the assigned field size")
			for index: int in expected.size():
				_expect(field[index + 1]["driver_id"] == expected[index] and field[index + 1]["vehicle_id"] == assigned["opponents"][index]["vehicle_id"], "race driver and car match assigned payload")
			race.free()
	app.free()

## Every stop of every act leads to the act rival: no dead ends, no way around it.
func _test_map_invariants() -> void:
	for act in range(1, 4):
		for seed_idx in range(200):
			var rm = RUN_MAP.generate(seed_idx, act)
			if not _expect(rm != null, "map generated (seed %d, act %d)" % [seed_idx, act]):
				return
			var boss_id := String(rm.get_end_node().get("id", ""))
			if not _expect(String(rm.get_end_node().get("type", "")) == "act_rival", "the act ends on the act rival (seed %d, act %d)" % [seed_idx, act]):
				return
			var reaches: Dictionary = {boss_id: true}
			for row in range(rm.num_rows - 2, -1, -1):
				for node: Dictionary in rm.get_nodes_in_row(row):
					var nid := String(node["id"])
					var kids: Array = rm.children.get(nid, [])
					var ok := not kids.is_empty()
					for kid: String in kids:
						ok = ok and reaches.has(kid)
					if not _expect(ok, "stop %s must lead only to stops that reach the act rival (seed %d, act %d)" % [nid, seed_idx, act]):
						return
					reaches[nid] = true

func _test_double_resolutions() -> void:
	# Test spend
	var sess1 = RUN_SESSION.create(100)
	_move_to_type(sess1, "parts_van")
	sess1.run_points = 60
	var stock: Array[Dictionary] = sess1.van_stock()
	var s1 = sess1.buy_part(String(stock[0]["part"]))
	if not _expect(s1, "first spend ok"): return
	if not _expect(sess1.run_points == 60 - RunParts.cost(stock[0]), "points reduced"): return
	var s2 = sess1.buy_part(String(stock[1]["part"]))
	if not _expect(not s2, "second spend refused"): return
	if not _expect(sess1.run_points == 60 - RunParts.cost(stock[0]), "points not reduced again"): return
	
	var sess_saved = RUN_SESSION.deserialize(RUN_SESSION.serialize(sess1))
	var s3 = sess_saved.buy_part(String(stock[1]["part"]))
	if not _expect(not s3, "spend still refused after save/load roundtrip"): return
	
	# Test resolve_race
	var sess2 = RUN_SESSION.create(101)
	var r1 = sess2.resolve_race(sess2.current_node_id, 1, 4)
	if not _expect(not r1.has("error"), "first race resolve ok"): return
	if not _expect(sess2.run_points == 6, "points awarded"): return
	var r2 = sess2.resolve_race(sess2.current_node_id, 1, 4)
	if not _expect(r2.has("error"), "second race resolve refused"): return
	if not _expect(sess2.run_points == 6, "points not awarded again"): return

func _test_save_failures() -> void:
	var app = APP.new()
	var store = SAVE_STORE.new(TEST_SAVE_PATH)
	app._save_store = store
	app._current_run_session = RUN_SESSION.create(200)
	app._current_run_session.run_points = 60
	
	# Test refused node (wrong type)
	var ok = await app.run_buy_part("short_gears", "")
	if not _expect(not ok, "seam refused due to wrong type"): return
	if not _expect(app.last_run_error != "", "last_run_error is non-empty on refusal: " + app.last_run_error): return
	
	_move_to_type(app._current_run_session, "parts_van")
	var van_part := String(app._current_run_session.van_stock()[0]["part"])
	ok = await app.run_buy_part(van_part, "")
	if not _expect(ok, "seam accepted"): return
	if not _expect(app.last_run_error == "", "last_run_error cleared on success"): return
	
	# Test read-only save
	store.is_read_only = true
	app._current_run_session.resolved_nodes.clear()
	ok = await app.run_buy_part(van_part, "")
	if not _expect(ok, "seam accepted logically"): return
	if not _expect(app.last_run_error != "", "last_run_error is non-empty on read-only save: " + app.last_run_error): return
	
	app.free()

func _move_to_type(session: RunSession, kind: String) -> void:
	for node: Dictionary in session.current_map.nodes.values():
		if node["type"] == kind:
			session.current_node_id = node["id"]
			session.run_state.row = node["row"]
			return
	_expect(false, "generated fixture contains " + kind)

func _test_deserialize_mismatch() -> void:
	var data = {"schema_version": 9999}
	var res1 = RUN_MAP.deserialize(data)
	if not _expect(res1 == null, "RunMap deserialize mismatch returns null"): return
	var res2 = RUN_STATE.deserialize(data)
	if not _expect(res2 == null, "RunState deserialize mismatch returns null"): return
	var res3 = RUN_SESSION.deserialize(data)
	if not _expect(res3 == null, "RunSession deserialize mismatch returns null"): return

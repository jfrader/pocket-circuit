class_name SaveStore
extends RefCounted

## One game process owns a save root. Concurrent writers are not supported.
const CURRENT_VERSION := 6
## Player portrait seed. 91001 is the shipped driver-cast seed, so an untouched
## save keeps rendering the original player portrait.
const PLAYER_AVATAR_DEFAULT_SEED := 91001
const PLAYER_AVATAR_MAX_SEED := 0x7FFFFFFF
const DEFAULT_PATH := "user://pocket_circuit_save.json"
const SAVE_SUFFIXES := ["", ".tmp", ".bak", ".bak.tmp"]
const WEB_STAGING_DIRECTORY := "/pocket-circuit-save/"
const VALID_DIFFICULTIES := ["sunday_drive", "club_circuit", "clockwork"]
const CATALOG := preload("res://data/championship/catalog.gd")
const CIRCUIT_IDENTITIES := preload("res://scripts/progression/championship_circuit_identity.gd")
const MASTERY := preload("res://scripts/progression/mastery_run.gd")
const PERSONAL_GHOST := preload("res://scripts/race/personal_ghost.gd")
const CIRCUIT_LIBRARY := preload("res://scripts/persistence/circuit_library.gd")
const RUN_SESSION := preload("res://scripts/progression/run_session.gd")
const RECEIPT := preload("res://scripts/persistence/run_outcome_receipt.gd")

var save_path: String
var last_load_error: String = ""
var last_save_error: String = ""
var is_read_only := false
var recovery_message: String = ""
## Injectable deterministic crash barriers; never installed by gameplay.
var write_barrier: Callable
var _browser_storage: JavaScriptObject
var _browser_acknowledge: JavaScriptObject
var _submit_browser_snapshot: Callable
var _browser_error := ""
var _browser_commit_error := ""
var _browser_commit_pending := false
var _browser_commit_critical := false
signal browser_commit_finished


func _init(injected_path: String = DEFAULT_PATH) -> void:
	save_path = injected_path


## The legacy IDBFS mount is read only. All browser writes stay in memory until
## the shell commits the same validated files in one IndexedDB transaction.
func open_browser_storage() -> bool:
	_browser_storage = JavaScriptBridge.get_interface("pocketCircuitStorage")
	if _browser_storage == null:
		push_error("Browser save bridge is unavailable")
		return false
	_browser_acknowledge = JavaScriptBridge.create_callback(_on_browser_commit)
	_submit_browser_snapshot = _send_browser_commit
	var snapshot: String = _browser_storage.snapshot
	var files := {}
	if snapshot.is_empty():
		if not OS.is_userfs_persistent():
			_browser_storage.fail("Save storage is unavailable. Allow site storage and reload.")
			return false
		files = _snapshot_files()
	else:
		var parsed: Variant = JSON.parse_string(snapshot)
		if parsed is not Dictionary:
			_browser_storage.fail("The browser save could not be read.")
			return false
		files = parsed
	save_path = WEB_STAGING_DIRECTORY + save_path.get_file()
	if _restore_browser_files(files):
		return true
	_browser_storage.fail("The browser save could not be read.")
	return false


func pending_browser_settings() -> Dictionary:
	var parsed: Variant = JSON.parse_string(String(_browser_storage.pendingSettings))
	return parsed if parsed is Dictionary else {}


func stage_browser_setting(key: String, value: Variant) -> bool:
	return bool(_browser_storage.stageSetting(key, value))


func commit_data(data: Dictionary, critical: bool = true) -> bool:
	if not _browser_error.is_empty():
		last_save_error = _browser_error
		return false
	if _browser_commit_pending:
		last_save_error = "A browser save is already in progress"
		return false
	var previous := _snapshot_files() if _submit_browser_snapshot.is_valid() and not critical else {}
	if not save_data(data):
		return false
	if not _submit_browser_snapshot.is_valid():
		return true
	_browser_commit_pending = true
	_browser_commit_critical = critical
	# A JS callback can run synchronously for a denied transaction. Defer
	# dispatch so the waiter is attached before either outcome can arrive.
	_submit_browser_snapshot.call_deferred(JSON.stringify(_snapshot_files()))
	await browser_commit_finished
	_browser_commit_pending = false
	last_save_error = _browser_commit_error
	if last_save_error.is_empty():
		return true
	if critical:
		_browser_error = last_save_error
	elif not _restore_browser_files(previous):
		_browser_error = "Save recovery failed. Reload the game."
		last_save_error = _browser_error
		_browser_storage.fail(_browser_error)
	return false


func browser_commit_failed() -> bool:
	return not _browser_error.is_empty()


func _snapshot_files() -> Dictionary:
	var files := {}
	for suffix: String in SAVE_SUFFIXES:
		if FileAccess.file_exists(save_path + suffix):
			files[suffix] = FileAccess.get_file_as_string(save_path + suffix)
	return files


func _restore_browser_files(files: Dictionary) -> bool:
	if not files.is_empty() and DirAccess.make_dir_recursive_absolute(_absolute_path(save_path.get_base_dir())) != OK:
		return false
	for suffix: String in SAVE_SUFFIXES:
		var path := save_path + suffix
		if not files.has(suffix):
			if FileAccess.file_exists(path) and _remove_staged(path) != OK:
				return false
			continue
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file == null or not file.store_string(String(files[suffix])):
			return false
		file.close()
	return true


func _send_browser_commit(snapshot: String) -> void:
	_browser_storage.commit(snapshot, _browser_acknowledge, _browser_commit_critical)


func _on_browser_commit(arguments: Array) -> void:
	_browser_commit_error = String(arguments[0])
	browser_commit_finished.emit()


func default_data() -> Dictionary:
	return {
		"version": CURRENT_VERSION,
		"championship_started": false,
		"championship_circuit": CIRCUIT_IDENTITIES.create_championship(CIRCUIT_IDENTITIES.LEGACY_MIGRATION_SEED),
		"best_event_finishes": {},
		"best_event_points": {},
		"completed_events": [],
		"completed_acts": [],
		"unlocked_vehicles": ["rustbug"],
		"selected_vehicle": "rustbug",
		"player_avatar_seed": PLAYER_AVATAR_DEFAULT_SEED,
		"driver_roster": {},
		"mastery_circuit_metrics": {},
		"mastery_records": [],
		"personal_ghosts": [],
		"circuit_history": [],
		"favorite_circuits": [],
		"ending_seen": false,
		"difficulty": "club_circuit",
		"master_volume": 1.0,
		"music_volume": 0.8,
		"sfx_volume": 0.9,
		"engine_volume": 0.9,
		"tyre_volume": 0.9,
		"fullscreen": false,
		"reduced_camera_shake": false,
		"reduced_motion": false,
		"first_run": true,
		"run_intro_seen": false,
		"current_run": {},
		"pending_outcome": {},
		"garage_cars": [],
		"steam_cars": [],
	}


func load_data() -> Dictionary:
	last_load_error = ""
	is_read_only = false
	recovery_message = ""
	var primary := _read_candidate(save_path)
	var recovered := _newest_candidate()
	if String(primary["status"]) != "future" and not recovered.is_empty():
		if recovered["path"] != save_path:
			last_load_error = "Recovered validated backup or interrupted save"
			recovery_message = "Save recovered from backup"
		_report_run_recovery(recovered)
		return recovered["data"] as Dictionary
	if String(primary["status"]) == "ok":
		_report_run_recovery(primary)
		return primary["data"] as Dictionary
	if String(primary["status"]) == "future":
		recovery_message = "Save is from a newer version (v%d) — running read-only" % int(primary["version"])
		return _future_version_defaults(int(primary["version"]), "primary")

	var backup_path := save_path + ".bak"
	var backup := _read_candidate(backup_path)
	if String(backup["status"]) == "ok":
		last_load_error = "%s; recovered validated backup" % String(primary["diagnostic"])
		recovery_message = "Save recovered from backup"
		_report_run_recovery(backup)
		return backup["data"] as Dictionary
	if String(backup["status"]) == "future":
		recovery_message = "Save is from a newer version (v%d) — running read-only" % int(backup["version"])
		return _future_version_defaults(int(backup["version"]), "backup")
	if String(primary["status"]) != "missing":
		last_load_error = "%s; no valid backup was available" % String(primary["diagnostic"])
	elif String(backup["status"]) != "missing":
		last_load_error = "%s; defaults restored" % String(backup["diagnostic"])
	return default_data()


func save_data(data: Dictionary) -> bool:
	last_save_error = ""
	if is_read_only:
		last_save_error = "Saving is disabled because this file was created by a newer Pocket Circuit version"
		return false
	var normalized := _canonicalize_for_disk(data)
	if normalized.is_empty():
		last_save_error = "Temporary save failed validation"
		return false
	var newest := _newest_candidate()
	var generation := int(newest.get("generation", 0)) + 1
	# Preserve a recovered temporary before opening the staging path again.
	if not newest.is_empty() and newest["path"] == save_path + ".tmp":
		if DirAccess.rename_absolute(_absolute_path(save_path + ".tmp"), _absolute_path(save_path)) != OK:
			last_save_error = "Could not promote recovered temporary save"
			return false
	var base_dir := save_path.get_base_dir()
	if not base_dir.is_empty():
		var directory_error := DirAccess.make_dir_recursive_absolute(_absolute_path(base_dir))
		if directory_error != OK and directory_error != ERR_ALREADY_EXISTS:
			last_save_error = "Could not create save directory: %s" % error_string(directory_error)
			return false

	var temp_path := save_path + ".tmp"
	_remove_if_present(temp_path)
	var file := FileAccess.open(temp_path, FileAccess.WRITE)
	if file == null:
		last_save_error = "Could not open temporary save: %s" % error_string(FileAccess.get_open_error())
		return false
	var envelope := normalized.duplicate(true)
	envelope["_generation"] = generation
	file.store_string(JSON.stringify(envelope, "\t"))
	file.flush()
	file.close()
	var temp_candidate := _read_candidate(temp_path)
	if String(temp_candidate["status"]) != "ok" or temp_candidate["data"] != normalized:
		last_save_error = "Temporary save failed validation"
		_remove_if_present(temp_path)
		return false
	_barrier("temp_validated")

	var temp_absolute := _absolute_path(temp_path)
	var save_absolute := _absolute_path(save_path)
	var backup_path := save_path + ".bak"
	var backup_absolute := _absolute_path(backup_path)
	var primary_candidate := _read_candidate(save_path)
	if String(primary_candidate["status"]) == "ok" and not primary_candidate.get("run_recovered", false):
		var backup_temp_path := backup_path + ".tmp"
		_remove_if_present(backup_temp_path)
		if not _copy_file(save_path, backup_temp_path):
			return _fail_staged_write(temp_path, "Could not stage the previous save backup")
		var staged_backup := _read_candidate(backup_temp_path)
		if String(staged_backup["status"]) != "ok" or staged_backup["data"] != primary_candidate["data"]:
			_remove_if_present(backup_temp_path)
			return _fail_staged_write(temp_path, "Previous save backup failed validation")
		var backup_error := DirAccess.rename_absolute(_absolute_path(backup_temp_path), backup_absolute)
		if backup_error != OK:
			_remove_if_present(backup_temp_path)
			return _fail_staged_write(temp_path, "Could not finalize save backup: %s" % error_string(backup_error))
	_barrier("backup")

	_barrier("promotion")
	var replace_error := _promote_staged(temp_absolute, save_absolute)
	if replace_error != OK:
		return _fail_staged_write(temp_path, "Could not finalize save: %s" % error_string(replace_error))
	_barrier("promoted")
	var saved_candidate := _read_candidate(save_path)
	if String(saved_candidate["status"]) != "ok" or saved_candidate["data"] != normalized:
		_remove_if_present(save_path)
		_restore_backup(backup_path)
		last_save_error = "Replacement save failed validation"
		return false
	return true


func remove_save() -> void:
	_remove_if_present(save_path)
	_remove_if_present(save_path + ".tmp")
	_remove_if_present(save_path + ".bak")
	_remove_if_present(save_path + ".bak.tmp")
	is_read_only = false
	recovery_message = ""


func _canonicalize_for_disk(raw: Dictionary) -> Dictionary:
	if _invalid_run(raw.get("current_run", {})) or not RECEIPT.valid(raw.get("pending_outcome", {}), raw.get("current_run", {})):
		return {}
	var normalized := _normalize(raw)
	var parsed: Variant = JSON.parse_string(JSON.stringify(normalized))
	if parsed is not Dictionary:
		return {}
	return _normalize(parsed as Dictionary)


func _normalize(raw: Dictionary) -> Dictionary:
	var normalized := default_data()
	var intro_seen: Variant = raw.get("run_intro_seen")
	normalized["run_intro_seen"] = intro_seen if intro_seen is bool else true
	var raw_finishes: Dictionary = {}
	var supplied_finishes: Variant = raw.get("best_event_finishes")
	if supplied_finishes is Dictionary:
		raw_finishes = supplied_finishes as Dictionary
	var derived := _derive_progress(raw_finishes)
	for key: String in ["best_event_finishes", "best_event_points", "completed_events", "completed_acts", "unlocked_vehicles"]:
		normalized[key] = derived[key]
	normalized["ending_seen"] = (
		raw.get("ending_seen") is bool
		and bool(raw["ending_seen"])
		and "office" in (derived["completed_acts"] as Array)
	)
	normalized["mastery_circuit_metrics"] = MASTERY.normalize_circuit_metrics_map(raw.get("mastery_circuit_metrics"))
	normalized["mastery_records"] = MASTERY.normalize_records(raw.get("mastery_records"))
	normalized["personal_ghosts"] = PERSONAL_GHOST.normalize_ghosts(raw.get("personal_ghosts"))
	normalized["circuit_history"] = CIRCUIT_LIBRARY.normalize_history(raw.get("circuit_history"))
	normalized["favorite_circuits"] = CIRCUIT_LIBRARY.normalize_favorites(raw.get("favorite_circuits"))
	var started: Variant = raw.get("championship_started")
	normalized["championship_started"] = (started is bool and bool(started)) or not derived["completed_events"].is_empty()
	normalized["championship_circuit"] = CIRCUIT_IDENTITIES.normalize_championship(
		raw.get("championship_circuit"),
		CIRCUIT_IDENTITIES.LEGACY_MIGRATION_SEED
	)

	var unlocked: Array = normalized["unlocked_vehicles"]
	var selected: Variant = raw.get("selected_vehicle", "rustbug")
	normalized["selected_vehicle"] = str(selected) if selected is String and selected in unlocked else "rustbug"
	normalized["player_avatar_seed"] = _bounded_int(raw.get("player_avatar_seed"), 0, PLAYER_AVATAR_MAX_SEED, PLAYER_AVATAR_DEFAULT_SEED)
	# The stored shape is validated where the roster model lives, so persistence
	# only guarantees it is a dictionary rather than inventing domain rules.
	var stored_roster: Variant = raw.get("driver_roster")
	normalized["driver_roster"] = (stored_roster as Dictionary).duplicate(true) if stored_roster is Dictionary else {}

	normalized["garage_cars"] = _normalize_cars(raw.get("garage_cars"), [RUN_SESSION.CAR_ORIGIN_RIVAL, RUN_SESSION.CAR_ORIGIN_LOCKUP])
	normalized["steam_cars"] = _normalize_cars(raw.get("steam_cars"), [SteamCars.ORIGIN])

	var stored_run: Variant = raw.get("current_run")
	normalized["current_run"] = (stored_run as Dictionary).duplicate(true) if stored_run is Dictionary else {}
	var receipt: Variant = raw.get("pending_outcome", {})
	normalized["pending_outcome"] = receipt.duplicate(true) if receipt is Dictionary else {}

	var difficulty: Variant = raw.get("difficulty", "club_circuit")
	if difficulty is String and difficulty in VALID_DIFFICULTIES:
		normalized["difficulty"] = difficulty
	normalized["master_volume"] = _bounded_float(raw.get("master_volume"), 0.0, 1.0, 1.0)
	normalized["music_volume"] = _bounded_float(raw.get("music_volume"), 0.0, 1.0, 0.8)
	normalized["sfx_volume"] = _bounded_float(raw.get("sfx_volume"), 0.0, 1.0, 0.9)
	var sfx_volume := float(normalized["sfx_volume"])
	normalized["engine_volume"] = _bounded_float(raw.get("engine_volume"), 0.0, 1.0, sfx_volume)
	normalized["tyre_volume"] = _bounded_float(raw.get("tyre_volume"), 0.0, 1.0, sfx_volume)
	for key: String in ["fullscreen", "reduced_camera_shake", "reduced_motion", "first_run"]:
		if raw.get(key) is bool:
			normalized[key] = raw[key]
	return normalized


## Stored cars from `origins` (won in runs, or the last Steam inventory read),
## each validated by the run model, without duplicate ids.
func _normalize_cars(value: Variant, origins: Array) -> Array:
	var garage: Array = []
	var seen := {}
	if value is not Array:
		return garage
	for entry: Variant in value as Array:
		var car := RUN_SESSION.normalize_car(entry, origins)
		if car.is_empty() or seen.has(car["id"]):
			continue
		seen[car["id"]] = true
		garage.append(car)
	return garage


func _derive_progress(raw_finishes: Dictionary) -> Dictionary:
	var progress := {
		"best_event_finishes": {},
		"best_event_points": {},
		"completed_events": [],
		"completed_acts": [],
		"unlocked_vehicles": ["rustbug"],
		"ending_seen": false,
	}
	for event: Dictionary in CATALOG.EVENTS:
		var event_id := String(event["id"])
		# The event's declared field size survives a roster that supplies the
		# drivers, so a stored finish is bounded by the race, not by the lineup.
		var declared := maxi((event.get("opponents", []) as Array).size(), int(event.get("opponent_count", 0)))
		var racer_count := clampi(declared + 1, 1, 4)
		var finish := _bounded_int(raw_finishes.get(event_id), 1, racer_count, 0)
		if finish == 0 or not CATALOG.is_event_unlocked(event_id, progress):
			continue
		progress = CATALOG.apply_event_result(progress, event_id, finish)["save"]
	return progress


func _read_candidate(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"status": "missing", "diagnostic": "Save file is missing"}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {
			"status": "invalid",
			"diagnostic": "Could not open %s: %s" % [path, error_string(FileAccess.get_open_error())],
		}
	var json_text := file.get_as_text()
	file.close()
	var json := JSON.new()
	var parse_error := json.parse(json_text)
	if parse_error != OK or json.data is not Dictionary:
		return {"status": "invalid", "diagnostic": "Malformed save at %s" % path}
	var raw := json.data as Dictionary
	var raw_version: Variant = raw.get("version", 1)
	if raw_version is int or raw_version is float:
		var version := int(raw_version)
		if version > CURRENT_VERSION:
			return {"status": "future", "version": version, "diagnostic": "Unsupported save version %d" % version}
	var normalized := _normalize(raw)
	var invalid_run := _invalid_run(raw.get("current_run", {}))
	var receipt_recovered := false
	if not invalid_run and not RECEIPT.valid(raw.get("pending_outcome", {}), raw.get("current_run", {})):
		if path == save_path + ".tmp" or not RECEIPT.is_pre_outcome(raw.get("current_run", {})):
			return {"status": "invalid", "diagnostic": "Invalid outcome receipt at %s" % path}
		normalized["pending_outcome"] = {}
		receipt_recovered = true
	if path == save_path + ".tmp":
		var staged := raw.duplicate(true)
		staged.erase("_generation")
		# Receipts are additive: pre-receipt staging files remain recoverable.
		if not staged.has("pending_outcome"):
			staged["pending_outcome"] = {}
		var canonical: Variant = JSON.parse_string(JSON.stringify(normalized))
		if staged != canonical or _invalid_run(raw.get("current_run", {})):
			return {"status": "invalid", "diagnostic": "Invalid staged save at %s" % path}
	var stored_run: Variant = raw.get("current_run", {})
	if invalid_run:
		var cars: Array = normalized["garage_cars"]
		if stored_run is Dictionary:
			cars.append_array(RUN_SESSION.salvage_won_cars(stored_run))
		normalized["garage_cars"] = _normalize_cars(cars, [RUN_SESSION.CAR_ORIGIN_RIVAL, RUN_SESSION.CAR_ORIGIN_LOCKUP])
		normalized["current_run"] = {}
		normalized["pending_outcome"] = {}
		return {"status": "ok", "data": normalized, "generation": int(raw.get("_generation", 0)), "run_recovered": true, "diagnostic": "Unreadable active run at %s; remaining save data preserved" % path}
	return {"status": "ok", "data": normalized, "generation": int(raw.get("_generation", 0)), "receipt_recovered": receipt_recovered}


func _newest_candidate() -> Dictionary:
	var newest := {}
	for suffix: String in SAVE_SUFFIXES:
		if suffix.begins_with(".bak") and not newest.is_empty() and newest["path"] in [save_path, save_path + ".tmp"]:
			continue
		var candidate := _read_candidate(save_path + suffix)
		if candidate["status"] != "ok":
			continue
		if newest.is_empty() or int(candidate.get("generation", 0)) > int(newest.get("generation", 0)):
			newest = candidate
			newest["path"] = save_path + suffix
	return newest


func _barrier(point: String) -> void:
	if write_barrier.is_valid():
		write_barrier.call(point)


func _promote_staged(source: String, destination: String) -> Error:
	return DirAccess.rename_absolute(source, destination)


## A reported failure must never leave this write eligible for recovery.
## If storage denies both removal and invalidation, the validated recovery
## candidate is already committed: report success so RAM adopts it as well.
## This rule is identical for receipts, settings and all other save types.
func _fail_staged_write(path: String, message: String) -> bool:
	if not _discard_staged_save(path):
		last_save_error = ""
		recovery_message = "Save committed to recovery file"
		return true
	if not FileAccess.file_exists(save_path):
		_restore_backup(save_path + ".bak")
	last_save_error = message
	return false


func _discard_staged_save(path: String) -> bool:
	if _remove_staged(path) == OK:
		return true
	# A read-only directory may prevent unlink while its file remains writable.
	var file := _open_staged_for_discard(path)
	if file == null:
		return false
	file.flush()
	file.close()
	# A failed read is not proof of invalidation (e.g. a Windows sharing lock).
	# WRITE truncates on successful open; no read probe is needed or trusted.
	return true


func _remove_staged(path: String) -> Error:
	return DirAccess.remove_absolute(_absolute_path(path))


func _open_staged_for_discard(path: String) -> FileAccess:
	return FileAccess.open(path, FileAccess.WRITE)


func _invalid_run(value: Variant) -> bool:
	if value is not Dictionary:
		return true
	return not value.is_empty() and RUN_SESSION.deserialize(value) == null


func _report_run_recovery(candidate: Dictionary) -> void:
	if candidate.get("receipt_recovered", false):
		last_load_error = "Invalid outcome receipt removed; unfinished run preserved"
		recovery_message = "Invalid outcome receipt removed; unfinished run preserved"
		return
	if not candidate.get("run_recovered", false):
		return
	var diagnostic: String = candidate["diagnostic"]
	last_load_error = diagnostic if last_load_error.is_empty() else last_load_error + "; " + diagnostic
	var message := "Unreadable active run removed; remaining save data preserved"
	recovery_message = message if recovery_message.is_empty() else recovery_message + "; " + message


func _future_version_defaults(version: int, source: String) -> Dictionary:
	is_read_only = true
	last_load_error = "Unsupported future save version %d in %s; save was left unchanged" % [version, source]
	var fallback := default_data()
	fallback["first_run"] = false
	fallback["run_intro_seen"] = true
	return fallback


func _copy_file(source_path: String, destination_path: String) -> bool:
	var source := FileAccess.open(source_path, FileAccess.READ)
	if source == null:
		return false
	var contents := source.get_as_text()
	source.close()
	var destination := FileAccess.open(destination_path, FileAccess.WRITE)
	if destination == null:
		return false
	destination.store_string(contents)
	destination.flush()
	destination.close()
	return true


func _restore_backup(backup_path: String) -> void:
	var backup := _read_candidate(backup_path)
	if String(backup["status"]) == "ok":
		_copy_file(backup_path, save_path)


func _valid_string_array(value: Variant, allowed: Array) -> Array:
	var output: Array = []
	if value is not Array:
		return output
	for item: Variant in value:
		if item is String and item in allowed and not item in output:
			output.append(item)
	return output


func _bounded_int(value: Variant, minimum: int, maximum: int, fallback: int) -> int:
	if value is not int and value is not float:
		return fallback
	var integer := int(value)
	return integer if integer >= minimum and integer <= maximum else fallback


func _bounded_float(value: Variant, minimum: float, maximum: float, fallback: float) -> float:
	if value is not int and value is not float:
		return fallback
	return clampf(float(value), minimum, maximum)


func _absolute_path(path: String) -> String:
	return ProjectSettings.globalize_path(path) if path.begins_with("user://") or path.begins_with("res://") else path


func _remove_if_present(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(_absolute_path(path))

extends Node

## A race scene load that has not finished by then fails instead of leaving
## the loading screen waiting forever.
const RACE_LOAD_TIMEOUT_MSEC := 60000
const THREAD_SUPPORT := preload("res://scripts/utilities/thread_support.gd")
const BOOT_SCENE := "res://scenes/boot/boot.tscn"
const RACE_SCENE := "res://scenes/race/prototype_race.tscn"
const CATALOG := preload("res://data/championship/catalog.gd")
const SAVE_STORE_SCRIPT := preload("res://scripts/persistence/save_store.gd")
const OUTCOME_RECEIPT := preload("res://scripts/persistence/run_outcome_receipt.gd")
const CIRCUIT_IDENTITIES := preload("res://scripts/progression/championship_circuit_identity.gd")
const MASTERY := preload("res://scripts/progression/mastery_run.gd")
const PERSONAL_GHOST := preload("res://scripts/race/personal_ghost.gd")
const RACE_PREPARATION := preload("res://scripts/race/race_preparation.gd")
const TRACK_BUILDER := preload("res://scripts/race/track_builder_core.gd")
const GENERATED_CIRCUITS := preload("res://scripts/race/generated_circuit_identity.gd")
const GENERATED_RULES := preload("res://scripts/race/generated_circuit_rules.gd")
const CIRCUIT_LIBRARY := preload("res://scripts/persistence/circuit_library.gd")
const CIRCUIT_PREVIEW_QUEUE := preload("res://scripts/race/circuit_preview_queue.gd")
const CIRCUIT_ROUTE_PREVIEW := preload("res://scripts/race/circuit_route_preview.gd")
const RACE_ASSET_PRELOADER := preload("res://scripts/race/race_asset_preloader.gd")
const STEAM_SERVICE := preload("res://scripts/steam/steam_service.gd")
const IDENTITIES := preload("res://scripts/presentation/procedural_identity_library.gd")
const DRIVER_ROSTER := preload("res://scripts/progression/driver_roster.gd")
const DRIVER_DIRECTORY := preload("res://scripts/progression/driver_directory.gd")
const RUN_SESSION := preload("res://scripts/progression/run_session.gd")
const RUN_FINALE := preload("res://scripts/race/run_finale_circuit.gd")
## Every race fields the player plus three opponents.
const ROSTER_SIZE := 3
const RUN_ACT_RIVAL_DIFFICULTY := "clockwork"
const RUN_SEED_MAX := 0x7FFFFFFF
## A run race finished this far down the field (or not at all) costs wear.
const RUN_CRASH_FINISH_POSITION := 3
const RUN_CRASH_SEVERITY := 0.6

signal joypad_connection_changed(connected: bool)
signal _web_background_save_finished

var current_race_session: Dictionary = {}
## Active roguelike run, restored from the save on boot (null when there is none).
var _current_run_session: RunSession = null
## Presentation only: never resumed, persisted or used to transfer rewards.
var _ended_run_board: RunSession = null
var last_run_error: String = ""
## Why the run is not on disk yet ("" once a run save lands); the board shows it.
var run_save_error := ""
var run_haul_note := ""
var _run_sprint_destination := ""
var _quick_roster: Dictionary = {}


## The championship's saved roster. An older save has none, so it falls back to a
## roster derived from that championship's own circuit seed: stable, never written
## from a read path, and different for every championship.
func _championship_roster() -> Dictionary:
	var vehicle_ids: Array = CATALOG.championship_vehicle_ids()
	var stored := DRIVER_ROSTER.normalize(_save_data.get("driver_roster"), vehicle_ids, ROSTER_SIZE)
	if not stored.is_empty():
		return stored
	var championship: Dictionary = _save_data.get("championship_circuit", {})
	var seed := int(championship.get("seed", 0))
	if seed <= 0:
		seed = DRIVER_ROSTER.MAX_SEED
	return DRIVER_ROSTER.create(seed, vehicle_ids, ROSTER_SIZE)


## A quick race rolls a fresh lineup each time it starts; a retry reuses the
## session's own event, so its lineup is kept.
func _roll_quick_roster() -> void:
	_quick_roster = _new_quick_roster()


func _new_quick_roster() -> Dictionary:
	return DRIVER_ROSTER.create(
		_random_seed(DRIVER_ROSTER.MAX_SEED),
		CATALOG.quick_race_vehicle_ids(),
		ROSTER_SIZE
	)


## Generated opponents replace the shipped cast for the current race or campaign.
static func _roster_ids(roster: Dictionary) -> Array:
	var ids: Array = []
	for opponent: Variant in roster.get("opponents", []):
		if opponent is Dictionary:
			ids.append(String((opponent as Dictionary).get("id", "")))
	return ids


## Generated opponents replace the shipped cast for the current race or campaign.
## Race starts install explicitly, because the session is assigned after the
## event is built; screen syncs can use the session's own mode.
func _install_roster_for(mode: String) -> void:
	var roster := _quick_roster if mode == "quick" else _championship_roster()
	if mode == "run":
		roster = current_race_session.get("driver_roster", {})
	DRIVER_DIRECTORY.install_opponents(roster.get("opponents", []))


func _install_active_roster() -> void:
	var mode := String(current_race_session.get("mode", ""))
	_install_roster_for("quick" if mode == "strip" else mode)


## Points the event at its roster slots and names the rival in the story. Slots
## are derived from the roster and the event, so a retry faces the same drivers.
func _event_with_roster(event: Dictionary, roster: Dictionary) -> Dictionary:
	var opponents: Array = roster.get("opponents", [])
	if event.is_empty() or opponents.is_empty():
		return event
	var count := clampi(int(event.get("opponent_count", opponents.size())), 0, ROSTER_SIZE)
	var updated := event.duplicate(true)
	var ids: Array = []
	var lead := ""
	if count == 1:
		# A duel picks one rival per act, so acts do not all face the same driver.
		var slot := (maxi(1, int(event.get("act", 1))) - 1) % opponents.size()
		ids.append(String((opponents[slot] as Dictionary)["id"]))
		lead = String((opponents[slot] as Dictionary)["name"])
	else:
		for index in mini(count, opponents.size()):
			ids.append(String((opponents[index] as Dictionary)["id"]))
		lead = String((opponents[0] as Dictionary)["name"])
	updated["opponents"] = ids
	updated["opponent_count"] = ids.size()
	for key: String in ["story", "rival_line"]:
		var text := String(updated.get(key, ""))
		if text.contains(CATALOG.RIVAL_TOKEN):
			updated[key] = text.replace(CATALOG.RIVAL_TOKEN, lead)
	return updated
var reduced_camera_shake := false
var reduced_motion := false
var audio_director: Node

var _save_store: SaveStore
var _pending_outcome_applied := false
var _run_drop_pending := false
var outcome_barrier: Callable
var _save_data: Dictionary
var _web_settings := {}
var _web_save_dirty := false
var _web_background_saving := false
var _web_foreground_saving := false
var _shell: CanvasLayer
var _shell_script: Script
var _loading_script: Script
var _last_scene: Node
var _destination := "title"
var _last_result_summary: Dictionary = {}
var _test_mode := false
var _last_save_error := ""
var _transitioning_to_race := false
var _loading_screen: CanvasLayer
var _loading_cancelled := false
var _loading_failed := false
var loading_metrics: Dictionary = {}
var _mastery_calibration_queue: Array[String] = []
var _mastery_calibration_active := false
var _mastery_calibration_worker: Node
var _mastery_calibration_failures: Dictionary = {}
var _circuit_preview_queue: Node
var _race_asset_preloader: Node
## Steam's inventory, when Steam is there; see SteamService.
var steam: Node
## Cars Steam dropped for this night's wins, until a run screen shows them.
var steam_drops: Array[Dictionary] = []


func _enter_tree() -> void:
	_ensure_joypad_button(&"ui_accept", JOY_BUTTON_A)
	_ensure_joypad_button(&"ui_cancel", JOY_BUTTON_B)
	_ensure_key(&"pause", KEY_ESCAPE)
	_ensure_joypad_button(&"pause", JOY_BUTTON_START)

	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	# Emit initial state once at startup if a pad is already present (Godot does not
	# emit joy_connection_changed for pads that were connected before the game launched).
	if not Input.get_connected_joypads().is_empty():
		joypad_connection_changed.emit(true)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_test_mode = "--script" in OS.get_cmdline_args() or "--release-smoke" in OS.get_cmdline_user_args()
	# Autoload parsing also happens before a clean editor import has created
	# image/audio resources. Load presentation scripts only when the game runs.
	_shell_script = load("res://scripts/ui/app_shell.gd") as Script
	_loading_script = load("res://scripts/ui/race_loading_screen.gd") as Script
	var audio_script := load("res://scripts/audio/audio_director.gd") as Script
	audio_director = audio_script.new()
	audio_director.name = "AudioDirector"
	add_child(audio_director)
	_circuit_preview_queue = CIRCUIT_PREVIEW_QUEUE.new()
	_circuit_preview_queue.name = "CircuitPreviewQueue"
	add_child(_circuit_preview_queue)
	_race_asset_preloader = RACE_ASSET_PRELOADER.new()
	_race_asset_preloader.name = "RaceAssetPreloader"
	add_child(_race_asset_preloader)
	_race_asset_preloader.call("start", self)
	var active_save_path: String = "user://tests/coffee_touring_app_autoload_test.json" if _test_mode else SaveStore.DEFAULT_PATH
	_save_store = SAVE_STORE_SCRIPT.new(active_save_path)
	if OS.has_feature("web"):
		set_process(false)
		if not _save_store.open_browser_storage():
			get_viewport().gui_disable_input = true
			return
	if _test_mode:
		_save_store.remove_save()
	_save_data = _save_store.load_data()
	var boot_save_needed := false
	if OS.has_feature("web") and not is_save_read_only():
		var pending_settings := _save_store.pending_browser_settings()
		for key: String in pending_settings:
			var value: Variant = _normalized_setting(key, pending_settings[key])
			if value != null:
				_web_settings[key] = value
		_save_data.merge(_web_settings, true)
		boot_save_needed = not _web_settings.is_empty()
	var stored_run: Variant = _save_data.get("current_run", {})
	if stored_run is Dictionary and not (stored_run as Dictionary).is_empty():
		_current_run_session = RUN_SESSION.deserialize(stored_run as Dictionary)
		if _current_run_session == null:
			# The run cannot be resumed; the cars it won still go to the garage.
			_save_data["garage_cars"] = _garage_with(RUN_SESSION.salvage_won_cars(stored_run as Dictionary))
			_save_data["current_run"] = {}
			if not is_save_read_only():
				boot_save_needed = true
	steam = STEAM_SERVICE.new()
	steam.name = "SteamService"
	add_child(steam)
	steam.cars_changed.connect(_on_steam_cars_changed)
	steam.car_dropped.connect(_on_steam_car_dropped)
	if not _test_mode and steam.connect_steam():
		steam.refresh()
	_install_held_vehicles()
	await _settle_race_in_flight()
	reduced_camera_shake = bool(_save_data["reduced_camera_shake"])
	reduced_motion = bool(_save_data["reduced_motion"])
	_apply_settings()
	_install_player_avatar()
	_install_active_roster()
	if bool(_save_data["first_run"]):
		_save_data["first_run"] = false
		boot_save_needed = boot_save_needed or not _test_mode
	if boot_save_needed:
		if OS.has_feature("web"):
			_queue_web_save()
		else:
			await _save_candidate(_save_data)
	set_process(true)
	call_deferred("_sync_current_scene")
	if "--release-smoke" in OS.get_cmdline_user_args():
		call_deferred("_run_release_smoke")


func _exit_tree() -> void:
	if Input.joy_connection_changed.is_connected(_on_joy_connection_changed):
		Input.joy_connection_changed.disconnect(_on_joy_connection_changed)
	# The prewarm builds the room off-tree; free it if the app is torn down mid-build.
	if _prewarm_room_root != null and is_instance_valid(_prewarm_room_root):
		_prewarm_room_root.free()
	_prewarm_room_root = null
	# A race scene load still running is waited for, like the prewarm workers.
	if _race_scene_thread != null and _race_scene_thread.is_started():
		_race_scene_thread.wait_to_finish()
	_race_scene_thread = null
	_race_scene = null
	if _test_mode and _save_store:
		_save_store.remove_save()


func _process(_delta: float) -> void:
	var scene := get_tree().current_scene
	if scene != _last_scene:
		_sync_current_scene()


func _unhandled_input(event: InputEvent) -> void:
	if _transitioning_to_race:
		return
	if _shell == null or not _shell.visible or get_tree().current_scene == null:
		return
	if event.is_action_pressed("ui_cancel"):
		_shell.call("go_back")
		get_viewport().set_input_as_handled()


func has_championship_progress() -> bool:
	return CATALOG.has_progress(_save_data)


func is_save_read_only() -> bool:
	return _save_store != null and _save_store.is_read_only


func get_save_recovery_message() -> String:
	return _save_store.recovery_message if _save_store != null else ""


func get_last_save_error() -> String:
	return _last_save_error


func get_save_data() -> Dictionary:
	return _save_data.duplicate(true)


func get_championship_event(event_id: String) -> Dictionary:
	return _event_with_roster(CATALOG.get_event(event_id), _championship_roster())


func has_joypad() -> bool:
	# Returns true if at least one joypad is currently connected.
	return not Input.get_connected_joypads().is_empty()


## The player drives one cast slot; only its portrait seed is customizable.
func get_player_avatar_seed() -> int:
	return int(_save_data.get("player_avatar_seed", SAVE_STORE_SCRIPT.PLAYER_AVATAR_DEFAULT_SEED))


## Shows a candidate portrait without writing it to the save.
func preview_player_avatar(seed: int) -> void:
	var player_id := CATALOG.player_driver_id()
	if player_id.is_empty():
		return
	IDENTITIES.set_avatar_seed_override(player_id, _bounded_avatar_seed(seed), _player_cast_avatar_seed(player_id))


func save_player_avatar(seed: int) -> bool:
	if is_save_read_only():
		return false
	var candidate := _save_data.duplicate(true)
	candidate["player_avatar_seed"] = _bounded_avatar_seed(seed)
	if candidate == _save_data:
		_install_player_avatar()
		return true
	if not await _save_candidate(candidate):
		return false
	_save_data = candidate
	_install_player_avatar()
	return true


func random_player_avatar_seed() -> int:
	return _random_seed(SAVE_STORE_SCRIPT.PLAYER_AVATAR_MAX_SEED)


## Mirrors the save store's rule so an accepted seed always round-trips exactly.
func _bounded_avatar_seed(seed: int) -> int:
	if seed < 0 or seed > SAVE_STORE_SCRIPT.PLAYER_AVATAR_MAX_SEED:
		return get_player_avatar_seed()
	return seed


func _player_cast_avatar_seed(player_id: String) -> int:
	var art: Dictionary = CATALOG.get_driver(player_id).get("avatar_art", {})
	return int(art.get("seed", SAVE_STORE_SCRIPT.PLAYER_AVATAR_DEFAULT_SEED))


func _install_player_avatar() -> void:
	var player_id := CATALOG.player_driver_id()
	if player_id.is_empty():
		return
	IDENTITIES.set_avatar_seed_override(player_id, get_player_avatar_seed(), _player_cast_avatar_seed(player_id))


func get_current_race_session() -> Dictionary:
	return current_race_session.duplicate(true)


func request_new_championship() -> void:
	if has_championship_progress():
		_shell.call("show_reset_confirmation")
	else:
		await confirm_new_championship()


func confirm_new_championship() -> bool:
	# Reset championship state only. Other modes own their complete state,
	# including an outstanding run outcome and its pre-result snapshot.
	var candidate := _save_data.duplicate(true)
	var defaults := _save_store.default_data()
	for key: String in ["best_event_finishes", "best_event_points", "completed_events", "completed_acts", "unlocked_vehicles", "selected_vehicle", "mastery_circuit_metrics", "ending_seen"]:
		candidate[key] = defaults[key]
	candidate["first_run"] = false
	candidate["championship_started"] = true
	candidate["championship_circuit"] = CIRCUIT_IDENTITIES.create_championship(_random_seed(CIRCUIT_IDENTITIES.MAX_SEED))
	candidate["driver_roster"] = DRIVER_ROSTER.create(
		_random_seed(DRIVER_ROSTER.MAX_SEED),
		CATALOG.championship_vehicle_ids(),
		ROSTER_SIZE
	)
	if not await _save_candidate(candidate):
		_show_save_error(
			"Championship not started",
			Callable(self, "confirm_new_championship"),
			Callable(_shell, "show_title")
		)
		return false
	_save_data = candidate
	_install_active_roster()
	_shell.call("show_map")
	return true


func continue_championship() -> void:
	if CATALOG.is_ending_pending(_save_data):
		_shell.call("show_ending")
	else:
		_shell.call("show_map")


func finish_ending(destination: String = "map") -> bool:
	if not destination in ["map", "title"]:
		return false
	var candidate := _save_data.duplicate(true)
	if CATALOG.is_ending_pending(candidate):
		candidate["ending_seen"] = true
		if not await _save_candidate(candidate):
			_show_save_error(
				"Championship ending not saved",
				Callable(self, "finish_ending").bind(destination),
				Callable(_shell, "show_ending")
			)
			return false
		_save_data = candidate
	if destination == "map":
		_shell.call("show_map")
	else:
		_shell.call("show_title")
	return true


func open_quick_race() -> void:
	_shell.call("show_quick_race")


func open_quick_strip() -> void:
	_shell.call("show_quick_strip")


func open_discovery() -> void:
	_shell.call("show_discovery")


func start_race(event_id: String, vehicle_id: String, quick_race: bool = false, mastery_run: bool = false) -> void:
	if _transitioning_to_race or _web_foreground_saving:
		return
	var event := CATALOG.get_event(event_id)
	if event.is_empty():
		return
	if not quick_race and not CATALOG.is_event_unlocked(event_id, _save_data):
		return
	if mastery_run and not event_id in _save_data.get("completed_events", []):
		return
	var event_theme := StringName(event.get("theme", "kitchen"))
	if event_theme in [&"kitchen", &"workshop", &"office"]:
		if quick_race:
			var circuit_draw := random_circuit_seed(event_theme)
			var generated_identity := GENERATED_CIRCUITS.create(
				event_theme,
				StringName(circuit_draw.get("room", "classic")),
				int(circuit_draw.get("seed", 0)),
				bool(event.get("reverse", false)),
				int(event.get("act", 0))
			)
			event = _event_with_generated_identity(event, generated_identity)
		else:
			var identity := get_championship_circuit_identity(event_id)
			if identity.is_empty():
				return
			event = CIRCUIT_IDENTITIES.apply_to_event(event, identity)
	if not quick_race and not vehicle_id in _save_data["unlocked_vehicles"]:
		vehicle_id = "rustbug"
	if quick_race:
		_roll_quick_roster()
	_install_roster_for("quick" if quick_race else "")
	if not mastery_run:
		event = _event_with_roster(event, _quick_roster if quick_race else _championship_roster())
	var mastery_context := {}
	if mastery_run:
		event = _mastery_solo_event(event)
		var mastery_metrics := MASTERY.metrics_for_event(_save_data.get("mastery_circuit_metrics"), event)
		if mastery_metrics.is_empty():
			_queue_mastery_calibration(event_id)
			return
		mastery_context = MASTERY.create_context(event, vehicle_id, mastery_metrics)
		if (mastery_context.get("identity", {}) as Dictionary).is_empty() or (mastery_context.get("targets", {}) as Dictionary).is_empty():
			return
	var candidate := _save_data.duplicate(true)
	candidate["selected_vehicle"] = vehicle_id
	if quick_race and event.has("generated_circuit_identity"):
		candidate["circuit_history"] = CIRCUIT_LIBRARY.add_recent(candidate.get("circuit_history"), event["generated_circuit_identity"])
	if candidate != _save_data:
		if await _save_candidate(candidate):
			_save_data = candidate
		elif _save_store.browser_commit_failed():
			return
		elif not quick_race:
			_show_save_error(
				"Vehicle choice not saved",
				Callable(self, "start_race").bind(event_id, vehicle_id, quick_race, mastery_run),
				Callable(_shell, "show_vehicle_select").bind(event_id, quick_race)
			)
			return
	current_race_session = {
		"mode": "quick" if quick_race else ("mastery" if mastery_run else "championship"),
		"event_id": event_id,
		"event": event,
		"vehicle_id": vehicle_id,
		"difficulty": CATALOG.race_difficulty(event, quick_race, mastery_run, String(_save_data["difficulty"])),
		"result_committed": false,
	}
	if mastery_run:
		var mastery_identity: Dictionary = mastery_context["identity"]
		current_race_session["mastery_identity"] = mastery_identity
		current_race_session["mastery_targets"] = (mastery_context["targets"] as Dictionary).duplicate(true)
		current_race_session["best_ghost"] = PERSONAL_GHOST.compatible_best(_save_data.get("personal_ghosts"), mastery_identity)
	_begin_race_transition(vehicle_id)


func start_mastery_run(event_id: String, vehicle_id: String) -> void:
	await start_race(event_id, vehicle_id, false, true)


func get_mastery_state(event_id: String, vehicle_id: String = "") -> Dictionary:
	var event := CATALOG.get_event(event_id)
	var available: bool = not event.is_empty() and event_id in _save_data.get("completed_events", [])
	if event.is_empty():
		return {"available": false, "identity": {}, "record": {}, "targets": {}}
	var selected := vehicle_id if not vehicle_id.is_empty() else String(_save_data.get("selected_vehicle", "rustbug"))
	if not selected in _save_data.get("unlocked_vehicles", ["rustbug"]):
		selected = "rustbug"
	var identity := get_championship_circuit_identity(event_id)
	if identity.is_empty():
		return {"available": false, "identity": {}, "record": {}, "targets": {}}
	event = CIRCUIT_IDENTITIES.apply_to_event(event, identity)
	var metrics := MASTERY.metrics_for_event(_save_data.get("mastery_circuit_metrics"), event)
	if metrics.is_empty():
		var calibration_failed := available and _mastery_calibration_failures.has(event_id)
		if available and not calibration_failed:
			_queue_mastery_calibration(event_id)
		return {
			"available": false,
			"calibrating": available and not calibration_failed,
			"calibration_failed": calibration_failed,
			"identity": {},
			"record": {},
			"targets": {},
			"vehicle_id": selected,
			"ghost_available": false,
		}
	var context := MASTERY.create_context(event, selected, metrics)
	var mastery_identity: Dictionary = context["identity"]
	var state := MASTERY.state(_save_data.get("mastery_records"), mastery_identity, context["targets"])
	state["available"] = available and not mastery_identity.is_empty()
	state["calibrating"] = false
	state["calibration_failed"] = false
	state["vehicle_id"] = selected
	state["ghost_available"] = not PERSONAL_GHOST.compatible_best(_save_data.get("personal_ghosts"), mastery_identity).is_empty()
	return state


func record_prepared_mastery_metrics(event: Dictionary, prepared_metrics: Dictionary) -> bool:
	var metrics := MASTERY.circuit_metrics_from_prepared(event, prepared_metrics)
	if metrics.is_empty():
		return false
	current_race_session["mastery_circuit_metrics"] = metrics.duplicate(true)
	return true


func retry_mastery_calibration(event_id: String) -> void:
	_queue_mastery_calibration(event_id)


func _queue_mastery_calibration(event_id: String) -> void:
	if event_id.is_empty() or event_id in _mastery_calibration_queue:
		return
	if _mastery_calibration_active and String(get_meta("mastery_calibration_event", "")) == event_id:
		return
	_mastery_calibration_failures.erase(event_id)
	_mastery_calibration_queue.append(event_id)
	call_deferred("_run_next_mastery_calibration")


func _run_next_mastery_calibration() -> void:
	if _mastery_calibration_active or _mastery_calibration_queue.is_empty():
		return
	_mastery_calibration_active = true
	var event_id: String = _mastery_calibration_queue.pop_front()
	set_meta("mastery_calibration_event", event_id)
	var event := CATALOG.get_event(event_id)
	var circuit_identity := get_championship_circuit_identity(event_id)
	if event_id in _save_data.get("completed_events", []) and not event.is_empty() and not circuit_identity.is_empty():
		event = CIRCUIT_IDENTITIES.apply_to_event(event, circuit_identity)
		var worker := RACE_PREPARATION.new()
		_mastery_calibration_worker = worker
		add_child(worker)
		var metrics: Dictionary = await worker.run_sliced_data_job(MASTERY.prepare_circuit_metrics_sliced.bind(event))
		_mastery_calibration_worker.queue_free()
		_mastery_calibration_worker = null
		if await _store_mastery_circuit_metrics(event, metrics):
			_mastery_calibration_failures.erase(event_id)
		else:
			_mastery_calibration_failures[event_id] = true
		if is_instance_valid(_shell) and _shell.has_method("refresh_mastery_calibration"):
			_shell.call("refresh_mastery_calibration", event_id)
	remove_meta("mastery_calibration_event")
	_mastery_calibration_active = false
	if not _mastery_calibration_queue.is_empty():
		call_deferred("_run_next_mastery_calibration")


func _store_mastery_circuit_metrics(event: Dictionary, metrics_value: Variant) -> bool:
	var metrics := MASTERY.normalize_circuit_metrics(metrics_value, event)
	if metrics.is_empty():
		return false
	var current_event := CATALOG.get_event(String(event.get("id", "")))
	var current_identity := get_championship_circuit_identity(String(event.get("id", "")))
	if current_event.is_empty() or current_identity.is_empty():
		return false
	current_event = CIRCUIT_IDENTITIES.apply_to_event(current_event, current_identity)
	if MASTERY.circuit_metrics_key_for_event(current_event) != MASTERY.circuit_metrics_key_for_event(event):
		return false
	var key := MASTERY.circuit_metrics_key_for_event(event)
	var metrics_map: Dictionary = _save_data.get("mastery_circuit_metrics", {}).duplicate(true)
	if metrics_map.get(key) == metrics:
		return true
	metrics_map[key] = metrics.duplicate(true)
	var candidate := _save_data.duplicate(true)
	candidate["mastery_circuit_metrics"] = metrics_map
	if not await _save_candidate(candidate):
		return false
	_save_data = candidate
	return true


func random_circuit_seed(theme: StringName) -> Dictionary:
	var seed_value := _random_seed(999999)
	return {"theme": String(theme), "room": String(circuit_room_for_seed(seed_value)), "seed": seed_value}


func get_championship_circuit_identity(event_id: String) -> Dictionary:
	var championship: Variant = _save_data.get("championship_circuit")
	return CIRCUIT_IDENTITIES.event_identity(championship, event_id) if championship is Dictionary else {}


func circuit_room_for_seed(seed: int) -> StringName:
	return GENERATED_CIRCUITS.room_for_route_seed(seed)


func _random_seed(maximum: int) -> int:
	var random := RandomNumberGenerator.new()
	random.randomize()
	return random.randi_range(0, maximum)


func generated_circuit_identity(theme: StringName, room: StringName, seed: int, reverse: bool = false, length_tier: String = "standard", route_shape: String = "circuit") -> Dictionary:
	return GENERATED_CIRCUITS.create(theme, room, seed, reverse, 0, "", "", {}, length_tier, GENERATED_CIRCUITS.DEFAULT_ROAD_WIDTH, route_shape)



## Off-tree room being built by the prewarm; freed on app teardown if a quit
## happens mid-build.
var _prewarm_room_root: Node = null
## The worker loading the race scene, while it runs; waited for on exit.
var _race_scene_thread: Thread = null
var _race_resource_loader := Callable(self, "_load_scene_resources")
## The loaded race scene, kept so later races start from the cache.
var _race_scene: PackedScene = null
## Circuits waiting to be prewarmed, one job at a time, and the keys queued or running.
var _prewarm_queue: Array[Dictionary] = []
var _prewarm_keys: Dictionary = {}
var _prewarm_running := false
var _selected_web_prewarm: Dictionary = {}


## Queues a generated circuit to be prepared while the player is on a screen
## with idle time: the layout on a data job, then the scenery outlines and the
## packed room. Jobs run one at a time (they share the off-tree room slot), the
## newest request first (it is what the player is looking at), and a circuit is
## queued at most once until it is cached. A failed job is ignored; the race
## path still does any missing work on demand.
func prewarm_generated_circuit(event: Dictionary) -> void:
	if not RACE_ASSET_PRELOADER.allows_speculative_prewarm() or String(event.get("circuit", "")) != "generated":
		return
	var key := TRACK_BUILDER.generated_circuit_cache_key(event)
	if not key.is_empty() and (_prewarm_keys.has(key) or TRACK_BUILDER.has_prepared(key)):
		return
	if not key.is_empty():
		_prewarm_keys[key] = true
	_schedule_prewarm(event, key)


func _schedule_prewarm(event: Dictionary, key: String, selection: Dictionary = {}) -> void:
	_prewarm_queue.push_front({"event": event.duplicate(true), "key": key, "selection": selection})
	if not _prewarm_running:
		_prewarm_running = true
		call_deferred("_run_prewarm_queue")


func clear_selected_web_prewarm() -> void:
	if _selected_web_prewarm.is_empty():
		return
	_selected_web_prewarm["cancellation"].cancel()
	_selected_web_prewarm = {}
	_prewarm_queue.clear()


func prewarm_selected_quick_race(identity: Dictionary, vehicle_id: String) -> void:
	if not RACE_ASSET_PRELOADER.allows_selected_web_prewarm():
		return
	if _matches_web_prewarm(identity, vehicle_id):
		return
	var roster := _new_quick_roster()
	_select_web_prewarm(identity, vehicle_id, roster)
	if not _selected_web_prewarm.is_empty():
		_selected_web_prewarm["quick_roster"] = roster


func prewarm_selected_run_stop(identity: Dictionary, stop_id: String) -> void:
	if not RACE_ASSET_PRELOADER.allows_selected_web_prewarm():
		return
	if _current_run_session == null or _current_run_session.pending_chaser != null or identity.is_empty():
		clear_selected_web_prewarm()
		return
	var vehicle_id := _current_run_session.current_car_id
	if _matches_web_prewarm(identity, vehicle_id) and _selected_web_prewarm.get("stop_id") == stop_id:
		return
	var player_key := IDENTITIES.resolve_visual_key(String(_current_run_session.car_record(vehicle_id)["id"]))
	_select_web_prewarm(identity, vehicle_id, _current_run_session.opponents_for_node(stop_id), player_key)
	if not _selected_web_prewarm.is_empty():
		_selected_web_prewarm["stop_id"] = stop_id


func _matches_web_prewarm(identity: Dictionary, vehicle_id: String) -> bool:
	return not _selected_web_prewarm.is_empty() and _selected_web_prewarm["fingerprint"] == identity.get("fingerprint") and _selected_web_prewarm["vehicle_id"] == vehicle_id


func _select_web_prewarm(identity: Dictionary, vehicle_id: String, roster: Dictionary, player_key: String = "") -> void:
	clear_selected_web_prewarm()
	var event := GENERATED_CIRCUITS.apply_to_event(identity)
	if String(event.get("circuit", "")) != "generated":
		return
	var key := TRACK_BUILDER.generated_circuit_cache_key(event)
	var racers: Array[Dictionary] = [{"vehicle_id": vehicle_id, "driver_id": "rae" if player_key.is_empty() else "", "slot": 0}]
	for opponent: Dictionary in roster.get("opponents", []):
		racers.append({"vehicle_id": opponent["vehicle_id"], "driver_id": opponent["id"], "slot": racers.size()})
	var looks := IDENTITIES.resolve_field_visual_keys(racers)
	if not player_key.is_empty():
		looks[0] = player_key
	_selected_web_prewarm = {
		"key": key, "fingerprint": identity["fingerprint"], "vehicle_id": vehicle_id,
		"layout_pending": true, "cancellation": RACE_PREPARATION.Cancellation.new(),
		"looks": looks.values(),
	}
	_schedule_prewarm(event, key, _selected_web_prewarm)


func await_selected_web_layout(key: String) -> Dictionary:
	var selection := _selected_web_prewarm
	if selection.get("key") != key:
		return {}
	while selection["cancellation"].active() and selection["layout_pending"]:
		if _transitioning_to_race and _loading_cancelled:
			clear_selected_web_prewarm()
			return {}
		await get_tree().process_frame
	return TRACK_BUILDER.cached_prepared(key)


## Warms the circuits of the race-type stops the run board offers right now.
func prewarm_run_stops() -> void:
	if _current_run_session == null:
		return
	for stop: Dictionary in _current_run_session.available_nodes():
		if String(stop.get("type", "")) in RunSession.RACE_NODE_TYPES:
			var circuit := _run_circuit(String(stop["id"]))
			if not circuit.is_empty():
				prewarm_generated_circuit(GENERATED_CIRCUITS.apply_to_event(circuit))


func _run_prewarm_queue() -> void:
	while not _prewarm_queue.is_empty():
		var job: Dictionary = _prewarm_queue.pop_front()
		var key := String(job["key"])
		var selection: Dictionary = job["selection"]
		if not selection.is_empty() or key.is_empty() or not TRACK_BUILDER.has_prepared(key):
			var preparation := RACE_PREPARATION.new()
			add_child(preparation)
			await _execute_prewarm_job(preparation, job["event"], key, selection)
		_prewarm_keys.erase(key)
	_prewarm_running = false


## A race that starts loading takes the CPU: circuits still waiting in the
## prewarm queue are dropped, and the job already running stops after its
## current stage (see _execute_prewarm_job).
func _drop_queued_prewarms() -> void:
	for job: Dictionary in _prewarm_queue:
		_prewarm_keys.erase(String(job["key"]))
		var selection: Dictionary = job["selection"]
		if not selection.is_empty():
			selection["layout_pending"] = false
	_prewarm_queue.clear()


func _execute_prewarm_job(preparation: Node, event: Dictionary, key: String, selection: Dictionary) -> void:
	var cancellable := not selection.is_empty()
	var checkpoint := Callable(selection["cancellation"], "active") if cancellable else Callable()
	var prepared := TRACK_BUILDER.cached_prepared(key) if cancellable else {}
	if prepared.is_empty():
		var layout := TRACK_BUILDER.prepare_layout_sliced.bind(StringName(event.get("theme", "kitchen")), StringName(event.get("room", "classic")), int(event.get("seed", 0)), TRACK_BUILDER.generated_circuit_options(event))
		prepared = await preparation.run_sliced_data_job(layout, Thread.PRIORITY_NORMAL, checkpoint)
	if cancellable:
		selection["layout_pending"] = false
		if not checkpoint.call():
			preparation.queue_free()
			return
	if not prepared.is_empty() and not key.is_empty():
		TRACK_BUILDER.store_prepared(key, prepared)
		# A race that started loading meanwhile needs the main thread more than
		# the room and outlines of a circuit it may not even race.
		if cancellable:
			var still_idle := func() -> bool: return checkpoint.call() and not _transitioning_to_race
			await _warm_scenery_outlines(preparation, prepared, still_idle)
			await RACE_ASSET_PRELOADER.warm_selected_looks(preparation, selection["looks"], still_idle, checkpoint)
		elif not _transitioning_to_race:
			await _warm_scenery_outlines(preparation, prepared)
		if not cancellable and not _transitioning_to_race:
			await _warm_room_if_missing(key, prepared)
		# Motions warmed via separate RaceAssetPreloader pool + roster hooks (see prewarm_championship_event).
	if preparation:
		preparation.queue_free()


func prewarm_championship_event(event_id: String) -> void:
	if event_id.is_empty():
		return
	var identity := get_championship_circuit_identity(event_id)
	if identity.is_empty():
		return
	var event := get_championship_event(event_id)
	event = CIRCUIT_IDENTITIES.apply_to_event(event, identity)
	prewarm_generated_circuit(event)
	# Prewarm the exact roster's car motion looks too (opponents resolve to plain vehicle keys;
	# we also include the currently-selected vehicle + rae livery so the race the player
	# actually enters is warm). Uses the background preloader so work is low-pri data job,
	# yields in menu idle time, idempotent if already cached from the full pool.
	var roster := _championship_roster()
	var looks: Array = []
	for o: Variant in roster.get("opponents", []):
		if o is Dictionary:
			var did := String((o as Dictionary).get("id", ""))
			var vid := String((o as Dictionary).get("vehicle_id", "rustbug"))
			var k := IDENTITIES.resolve_visual_key(vid, did)
			looks.append(k)
	var sel := String(_save_data.get("selected_vehicle", "rustbug"))
	var pk := IDENTITIES.resolve_visual_key(sel, "rae")
	looks.append(pk)
	if is_instance_valid(_race_asset_preloader) and _race_asset_preloader.has_method("prewarm_additional"):
		_race_asset_preloader.call("prewarm_additional", looks)


## The field is only known once the player commits, so warm its looks now: the
## renders overlap the loading screen and land as cache hits in section 2.
## Mirrors PrototypeRace._build_field_racers_for_preparation so the keys (and
## any cosmetic collision shifts) match exactly.
func _prewarm_roster_motions(vehicle_id: String, event: Dictionary) -> void:
	if not RACE_ASSET_PRELOADER.allows_speculative_prewarm():
		return
	if not is_instance_valid(_race_asset_preloader) or not _race_asset_preloader.has_method("prewarm_roster"):
		return
	var racers: Array[Dictionary] = [{"vehicle_id": vehicle_id, "driver_id": "rae", "slot": 0}]
	var opponents: Array = event.get("opponents", [])
	var count := clampi(int(event.get("opponent_count", opponents.size())), 0, 3)
	for i in mini(opponents.size(), count):
		var did := String(opponents[i])
		var record := CATALOG.get_driver(did)
		racers.append({"vehicle_id": String(record.get("vehicle_id", "rustbug")), "driver_id": did, "slot": i + 1})
	var looks: Array = []
	for k: Variant in IDENTITIES.resolve_field_visual_keys(racers).values():
		looks.append(String(k))
	_race_asset_preloader.call("prewarm_roster", looks)


## Safe, no-tree work: mirror the race path's outline prep exactly, on data jobs,
## with yields between textures.
func _warm_scenery_outlines(preparation: Node, prepared: Dictionary, active: Callable = Callable()) -> void:
	if prepared.is_empty():
		return
	var spec: Dictionary = prepared.get("spec", {})
	for texture_path: String in TRACK_BUILDER.preparation_texture_paths(spec):
		if active.is_valid() and not active.call():
			return
		if TRACK_BUILDER.has_prepared_outline_path(texture_path):
			continue
		if not ResourceLoader.exists(texture_path):
			continue
		var texture := load(texture_path) as Texture2D
		if texture != null and not TRACK_BUILDER.has_prepared_outline(texture):
			var outline: Dictionary = await preparation.run_sliced_data_job(
				TrackBuilderCollision.compute_alpha_outline_sliced.bind(texture.get_image(), texture.get_width(), texture.get_height())
			)
			if active.is_valid() and not active.call():
				return
			if not outline.is_empty():
				TRACK_BUILDER.install_prepared_outline(texture, outline)
		if preparation.get_tree():
			await preparation.get_tree().process_frame


## Room prewarm: create_layout_root + assemble_runtime can run with root not
## added to any scene tree (confirmed by build_packed usage, absence of
## get_tree/get_viewport/ready assumptions in builders beyond _ready which
## is deferred until add in race, and pack after free in build_packed).
## We set name="Track" to match the race path's override, use a yielding stage
## to spread the work, then pack+store exactly as race does. Never force-add.
func _warm_room_if_missing(key: String, prepared: Dictionary) -> void:
	if key.is_empty() or prepared.is_empty() or TRACK_BUILDER.cached_room(key) != null:
		return
	if not is_inside_tree():
		return
	var root := TRACK_BUILDER.create_layout_root(prepared)
	root.name = "Track"
	_prewarm_room_root = root
	# Yielding stage spreads the assembly (~0.3s) across frames; Callable()
	# would block one frame.
	await TRACK_BUILDER.assemble_runtime(root, prepared, _prewarm_yield_stage)
	if not is_instance_valid(root):
		_prewarm_room_root = null
		return
	if is_inside_tree():
		TRACK_BUILDER.mark_packed_scene_owners(root)
		var pscene := PackedScene.new()
		if pscene.pack(root) == OK:
			TRACK_BUILDER.store_room(key, pscene)
	root.free()
	_prewarm_room_root = null
	if get_tree():
		await get_tree().process_frame


func _prewarm_yield_stage(_phase: String) -> void:
	await get_tree().process_frame


## Motions are now prewarmed by the full-pool background warmer in RaceAssetPreloader
## (using possible_field_visual_keys) plus explicit roster looks from prewarm_championship_event.
## This covers both the late _roll_quick_roster() case and exact championship rosters.
## The race path still renders anything missing (no change to loading logic).
func _warm_motions_if_reproducible(_preparation: Node, _event: Dictionary) -> void:
	pass


func circuit_share_code(identity: Dictionary) -> Dictionary:
	return GENERATED_CIRCUITS.encode_share_code(identity)


func decode_circuit_share_code(code: String) -> Dictionary:
	return GENERATED_CIRCUITS.decode_share_code(code)


func retier_circuit_identity(identity_value: Dictionary, length_tier: String) -> Dictionary:
	if not GENERATED_RULES.LENGTH_TIERS.has(length_tier):
		return {}
	var identity := GENERATED_CIRCUITS.normalize(identity_value)
	if identity.is_empty():
		return {}
	var sub_seeds: Dictionary = identity["sub_seeds"]
	var overrides := {}
	for domain: String in ["room_composition", "material", "dressing", "obstacle", "hazard"]:
		overrides[domain] = sub_seeds[domain]
	return GENERATED_CIRCUITS.create(
		StringName(identity["theme"]),
		StringName(identity["room"]),
		int(sub_seeds["route"]),
		bool(identity["reverse"]),
		int(identity["danger_level"]),
		String(identity["material_id"]),
		String(identity["palette_id"]),
		overrides,
		length_tier,
		StringName(identity.get("road_width", GENERATED_CIRCUITS.DEFAULT_ROAD_WIDTH)),
		String(identity.get("route_shape", "circuit")),
		String(identity.get("theme_b", ""))
	)


func get_circuit_library() -> Dictionary:
	return {
		"history": CIRCUIT_LIBRARY.normalize_history(_save_data.get("circuit_history")).duplicate(true),
		"favorites": CIRCUIT_LIBRARY.normalize_favorites(_save_data.get("favorite_circuits")).duplicate(true),
	}


func set_circuit_favorite(identity_value: Dictionary, favorite: bool) -> bool:
	var identity := GENERATED_CIRCUITS.normalize(identity_value)
	if identity.is_empty():
		return false
	var candidate := _save_data.duplicate(true)
	var favorites: Variant = candidate.get("favorite_circuits")
	candidate["favorite_circuits"] = CIRCUIT_LIBRARY.add_favorite(favorites, identity) if favorite else CIRCUIT_LIBRARY.remove_favorite(favorites, String(identity["fingerprint"]))
	if candidate == _save_data:
		return true
	if not await _save_candidate(candidate):
		return false
	_save_data = candidate
	return true


func prepare_circuit_preview(identity_value: Dictionary) -> Dictionary:
	var identity := GENERATED_CIRCUITS.normalize(identity_value)
	if identity.is_empty():
		return {}
	if _selected_web_prewarm.get("fingerprint") == identity["fingerprint"]:
		var prepared := await await_selected_web_layout(_selected_web_prewarm["key"])
		if not prepared.is_empty():
			return CIRCUIT_ROUTE_PREVIEW.from_prepared(identity, prepared)
		if _selected_web_prewarm.get("fingerprint") != identity["fingerprint"] or _transitioning_to_race:
			return {}
	return await _circuit_preview_queue.request(identity)


func start_circuit_race(theme: StringName, room: StringName, seed: int, vehicle_id: String, reverse: bool = false, length_tier: String = "standard") -> bool:
	if _transitioning_to_race:
		return false
	if not GENERATED_RULES.LENGTH_TIERS.has(length_tier):
		return false
	var identity := GENERATED_CIRCUITS.create(theme, room, seed, reverse, 0, "", "", {}, length_tier)
	if identity.is_empty():
		_roll_quick_roster()
		_install_roster_for("quick")
		current_race_session = {
			"mode": "quick",
			"event_id": "circuit_%s_%s_%d" % [String(theme), String(room), seed],
			"event": {
				"id": "circuit_%s_%s_%d" % [String(theme), String(room), seed],
				"name": "Invalid Circuit",
				"theme": String(theme),
				"room": String(room),
				"seed": seed,
				"circuit": "generated",
				"race_format": "circuit",
				"reverse": reverse,
				"opponent_count": ROSTER_SIZE,
				"opponents": _roster_ids(_quick_roster),
			},
			"vehicle_id": vehicle_id,
			"difficulty": String(_save_data["difficulty"]),
			"result_committed": false,
		}
		_begin_race_transition(vehicle_id)
		return true
	return await _start_generated_identity_race(identity, vehicle_id, "quick")


func start_strip_race(theme: StringName, room: StringName, seed: int, vehicle_id: String, reverse: bool = false, length_tier: String = "standard", theme_b: StringName = &"") -> bool:
	if _transitioning_to_race or not GENERATED_RULES.LENGTH_TIERS.has(length_tier):
		return false
	var identity := GENERATED_CIRCUITS.create(theme, room, seed, reverse, 0, "", "", {}, length_tier, GENERATED_CIRCUITS.DEFAULT_ROAD_WIDTH, "strip", theme_b)
	if identity.is_empty():
		return false
	return await _start_generated_identity_race(identity, vehicle_id, "strip")


func start_discovery_race(identity_value: Dictionary, vehicle_id: String, preview_fingerprint: String = "") -> bool:
	if _transitioning_to_race or preview_fingerprint.length() != 16:
		return false
	return await _start_generated_identity_race(identity_value, vehicle_id, "discovery", preview_fingerprint)


func _start_generated_identity_race(identity_value: Dictionary, vehicle_id: String, mode: String, preview_fingerprint: String = "") -> bool:
	var identity := GENERATED_CIRCUITS.normalize(identity_value)
	if _transitioning_to_race or _web_foreground_saving or identity.is_empty() or not mode in ["quick", "discovery", "strip"]:
		return false
	if mode == "quick" and _matches_web_prewarm(identity, vehicle_id) and _selected_web_prewarm.has("quick_roster"):
		_quick_roster = _selected_web_prewarm["quick_roster"]
	elif mode in ["quick", "strip"]:
		_roll_quick_roster()
	_install_roster_for("quick" if mode == "strip" else mode)
	var event := _event_with_roster(
		GENERATED_CIRCUITS.apply_to_event(identity, _roster_ids(_quick_roster if mode in ["quick", "strip"] else _championship_roster())),
		_quick_roster if mode in ["quick", "strip"] else _championship_roster()
	)
	if event.is_empty():
		return false
	if mode in ["quick", "strip"]:
		event["id"] = "circuit_%s_%s_%d" % [String(identity["theme"]), String(identity["room"]), int(identity["sub_seeds"]["route"])]
	if mode == "strip":
		event["race_format"] = "strip"
		event["opponent_count"] = 1
		for rival: Dictionary in _quick_roster.get("opponents", []):
			if String(rival.get("vehicle_id", "")) != vehicle_id:
				event["opponents"] = [String(rival["id"])]
				break
		if (event.get("opponents", []) as Array).size() != 1:
			event["opponents"] = [_roster_ids(_quick_roster)[0]]
	var candidate := _save_data.duplicate(true)
	candidate["circuit_history"] = CIRCUIT_LIBRARY.add_recent(candidate.get("circuit_history"), identity)
	if mode == "strip":
		candidate["selected_vehicle"] = vehicle_id
	if candidate != _save_data:
		if is_save_read_only():
			candidate = _save_data
		elif not await _save_candidate(candidate):
			if _save_store.browser_commit_failed():
				return false
			if mode == "discovery":
				_show_save_error(
					"Circuit history not saved",
					Callable(self, "_start_generated_identity_race").bind(identity, vehicle_id, mode, preview_fingerprint),
					Callable(_shell, "show_discovery")
				)
				return false
			candidate = _save_data
		else:
			_save_data = candidate
	if not preview_fingerprint.is_empty():
		event["preview_fingerprint"] = preview_fingerprint
	_prewarm_roster_motions(vehicle_id, event)
	current_race_session = {
		"mode": mode,
		"event_id": event["id"],
		"event": event,
		"vehicle_id": vehicle_id,
		"difficulty": String(_save_data["difficulty"]),
		"result_committed": false,
	}
	_begin_race_transition(vehicle_id)
	return true


## The event's own opponents are replaced by roster slots afterwards, so this
## only needs a legal fallback when a caller supplies none.
func _event_with_generated_identity(base_event: Dictionary, identity_value: Dictionary) -> Dictionary:
	var fallback: Array = base_event.get("opponents", _roster_ids(_championship_roster()))
	var generated := GENERATED_CIRCUITS.apply_to_event(identity_value, fallback)
	if generated.is_empty():
		return {}
	var event := base_event.duplicate(true)
	for key: Variant in generated:
		event[key] = generated[key]
	event["id"] = "circuit_%s_%s_%d" % [String(generated["theme"]), String(generated["room"]), int(generated["seed"])]
	event["generated_circuit_identity"] = (generated["circuit_identity"] as Dictionary).duplicate(true)
	return event


func is_race_loading() -> bool:
	return _transitioning_to_race


func is_menu_visible() -> bool:
	return is_instance_valid(_shell) and _shell.visible


func race_asset_precompute_finished() -> bool:
	return is_instance_valid(_race_asset_preloader) and bool(_race_asset_preloader.call("is_finished"))


func race_asset_precompute_metrics() -> Dictionary:
	if not is_instance_valid(_race_asset_preloader):
		return {}
	return _race_asset_preloader.call("debug_metrics")


func is_race_loading_cancelled() -> bool:
	return _loading_cancelled


func set_loading_section(section: int) -> void:
	if is_instance_valid(_loading_screen):
		_loading_screen.call("set_section", section)


func loading_step(phase: String) -> void:
	if is_instance_valid(_loading_screen):
		_loading_screen.call("set_phase", phase)
	await _yield_loading_frame()


func _yield_loading_frame() -> void:
	await get_tree().process_frame
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw


func _begin_race_transition(vehicle_id: String = "") -> void:
	_transitioning_to_race = true
	if not _selected_web_prewarm.is_empty() and _selected_web_prewarm["key"] != TRACK_BUILDER.generated_circuit_cache_key(current_race_session.get("event", {})):
		clear_selected_web_prewarm()
	_drop_queued_prewarms()
	_loading_cancelled = false
	_loading_failed = false
	get_tree().paused = false
	if is_instance_valid(_loading_screen):
		_loading_screen.queue_free()
	_loading_screen = _loading_script.new()
	_loading_screen.name = "RaceLoading"
	_loading_screen.set("reduced_motion", reduced_motion)
	_loading_screen.connect("cancel_requested", _cancel_race_loading)
	_loading_screen.connect("retry_requested", _retry_race_loading)
	add_child(_loading_screen)
	if _shell:
		_shell.visible = false
	var previous := get_tree().current_scene
	if previous != null:
		previous.process_mode = Node.PROCESS_MODE_DISABLED
	await loading_step("Loading race resources")
	if _loading_cancelled:
		_leave_race_loading()
		return
	var packed := await _load_race_scene()
	if _loading_cancelled:
		_leave_race_loading()
		return
	if packed == null:
		fail_race_loading("Race resources could not be loaded")
		return
	# Synthesize this car's engine voice and crash/boost one-shots behind the
	# loading screen; the race scene would otherwise pay for them on its first
	# live frame.
	await loading_step("Tuning the engine")
	if _loading_cancelled:
		_leave_race_loading()
		return
	if is_instance_valid(audio_director):
		await audio_director.call("warm_vehicle_audio", vehicle_id, loading_step.bind("Tuning the engine"))
		for opponent_id in _opponent_audio_vehicle_ids():
			if _loading_cancelled:
				_leave_race_loading()
				return
			await loading_step("Tuning the engine")
			await audio_director.call("warm_vehicle_audio", opponent_id, loading_step.bind("Tuning the engine"))
	await loading_step("Opening the circuit")
	if _loading_cancelled:
		_leave_race_loading()
		return
	if packed == null or get_tree().change_scene_to_packed(packed) != OK:
		fail_race_loading("The race scene could not be opened")


func _opponent_audio_vehicle_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	if String(current_race_session.get("mode", "")) == "mastery":
		return ids
	var event: Dictionary = current_race_session.get("event", {})
	var opponent_ids: Array = event.get("opponents", [])
	var count := clampi(int(event.get("opponent_count", opponent_ids.size())), 0, 3)
	for index in mini(opponent_ids.size(), count):
		var driver: Dictionary = CATALOG.get_driver(String(opponent_ids[index]))
		var vehicle_id := String(driver.get("vehicle_id", ""))
		if vehicle_id.is_empty() or vehicle_id in ids:
			continue
		ids.append(vehicle_id)
	return ids


## Loads the race scene and everything it depends on on a worker thread,
## painting loading frames while it compiles: the race script alone is a
## ~190 ms compile, too long for one frame. Returns null when the player
## cancels, or the load fails or outlasts RACE_LOAD_TIMEOUT_MSEC; a load left
## running finishes in the background and the next race joins it.
func _load_race_scene() -> PackedScene:
	var deadline := Time.get_ticks_msec() + RACE_LOAD_TIMEOUT_MSEC
	var packed := await _load_race_scene_once(deadline, ResourceLoader.CACHE_MODE_REUSE)
	if packed != null or _loading_cancelled or Time.get_ticks_msec() >= deadline:
		return packed
	return await _load_race_scene_once(deadline, ResourceLoader.CACHE_MODE_IGNORE)


func _load_race_scene_once(deadline: int, cache_mode: ResourceLoader.CacheMode) -> PackedScene:
	if not THREAD_SUPPORT.available():
		await _yield_loading_frame()
		if _loading_cancelled or Time.get_ticks_msec() > deadline:
			return null
		_load_race_scene_inline(cache_mode)
		return _race_scene if Time.get_ticks_msec() <= deadline else null
	_start_race_scene_load(cache_mode)
	while _race_scene_thread != null and _race_scene_thread.is_alive():
		if _loading_cancelled or Time.get_ticks_msec() > deadline:
			return null
		await _yield_loading_frame()
	_collect_race_scene_load()
	return _race_scene


## Loads the race scene on the same worker during menu idle, so the first race
## starts from it. A race started meanwhile joins this load.
func warm_race_scene() -> void:
	if not THREAD_SUPPORT.available():
		await _yield_loading_frame()
		if not _transitioning_to_race:
			_load_race_scene_inline()
		return
	_start_race_scene_load()
	while _race_scene_thread != null and _race_scene_thread.is_alive():
		await get_tree().process_frame
	_collect_race_scene_load()


func _load_race_scene_inline(cache_mode: ResourceLoader.CacheMode = ResourceLoader.CACHE_MODE_REUSE) -> void:
	if _race_scene == null:
		_race_scene = _race_resource_loader.call(RACE_SCENE, cache_mode) as PackedScene


func _start_race_scene_load(cache_mode: ResourceLoader.CacheMode = ResourceLoader.CACHE_MODE_REUSE) -> void:
	if _race_scene != null or _race_scene_thread != null:
		return
	_race_scene_thread = Thread.new()
	if _race_scene_thread.start(_race_resource_loader.bind(RACE_SCENE, cache_mode)) != OK:
		_race_scene_thread = null
		_load_race_scene_inline(cache_mode)


## Takes a finished load's scene; a failed load leaves none, so the next race
## starts a new one.
func _collect_race_scene_load() -> void:
	if _race_scene_thread != null and not _race_scene_thread.is_alive():
		_race_scene = _race_scene_thread.wait_to_finish() as PackedScene
		_race_scene_thread = null


static func _load_scene_resources(path: String, cache_mode: ResourceLoader.CacheMode) -> Resource:
	return ResourceLoader.load(path, "PackedScene", cache_mode)


func complete_race_loading() -> bool:
	if _loading_cancelled:
		_leave_race_loading()
		return false
	if is_instance_valid(_loading_screen):
		loading_metrics = _loading_screen.call("metrics")
		_loading_screen.queue_free()
	_loading_screen = null
	_transitioning_to_race = false
	return true


func fail_race_loading(message: String) -> void:
	if _loading_cancelled:
		_leave_race_loading()
		return
	_loading_failed = true
	if is_instance_valid(_loading_screen):
		_loading_screen.call("fail", message)


func _retry_race_loading() -> void:
	if _transitioning_to_race and _loading_failed and not _loading_cancelled:
		_begin_race_transition(String(current_race_session.get("vehicle_id", "")))


func _cancel_race_loading() -> void:
	if not _transitioning_to_race:
		return
	_loading_cancelled = true
	if _loading_failed:
		_leave_race_loading()
	elif is_instance_valid(_loading_screen):
		_loading_screen.call("cancel")


func _leave_race_loading() -> void:
	if is_instance_valid(_loading_screen):
		_loading_screen.queue_free()
	_loading_screen = null
	_transitioning_to_race = false
	_loading_failed = false
	var mode := String(current_race_session.get("mode", "quick"))
	_destination = "run_board" if mode == "run" else ("discovery" if mode == "discovery" else ("title" if mode == "quick" else "map"))
	current_race_session.clear()
	get_tree().change_scene_to_file(BOOT_SCENE)


func report_race_result(player_position: int, total_time: float, results: Array, player_dnf: bool = false, performance: Dictionary = {}) -> bool:
	if current_race_session.is_empty():
		return false
	if bool(current_race_session.get("result_committed", false)):
		return true
	var event: Dictionary = current_race_session.get("event", {})
	var racer_count := _field_size(event)
	if String(current_race_session.get("mode", "")) != "run" or not current_race_session.has("result"):
		current_race_session["result"] = {
			"position": clampi(player_position, 1, racer_count),
			"time": maxf(0.0, total_time),
			"results": results,
			"dnf": player_dnf,
		}
	var mode := String(current_race_session["mode"])
	if mode in ["quick", "discovery"]:
		current_race_session["result_committed"] = true
		current_race_session.erase("save_error")
		return true

	if mode == "run":
		var res: Dictionary = current_race_session.get("result", {}) as Dictionary
		current_race_session["result_save_failed"] = false
		var pos: int = int(res.get("position", 4))
		var dnf_flag: bool = bool(res.get("dnf", false))
		var node_id: String = String(current_race_session.get("run_node_id", ""))
		# An act advance clears resolved_nodes; retain the pending result's
		# application state until its save lands, including terminal results.
		if not bool(current_race_session.get("run_result_applied", false)):
			if not await _record_run_outcome(node_id, pos, dnf_flag, racer_count):
				current_race_session["save_error"] = last_run_error
				return false
			var receipt: Dictionary = _save_data["pending_outcome"]
			pos = int(receipt["position"])
			dnf_flag = bool(receipt["dnf"])
			racer_count = int(receipt["field"])
			res["position"] = pos
			res["dnf"] = dnf_flag
			if not _commit_run_result(node_id, pos, dnf_flag, racer_count):
				current_race_session["save_error"] = last_run_error
				return false
			current_race_session["run_result_applied"] = true
			_pending_outcome_applied = true
			_outcome_barrier("mutation")
		current_race_session["result_summary"] = {
			"run": true,
			"position": pos,
			"node_id": node_id,
		}
		current_race_session["post_race_destination"] = "run_board"
		await persist_current_run(true)
		if not run_save_error.is_empty():
			current_race_session["save_error"] = run_save_error
			current_race_session["result_save_failed"] = true
			return false
		current_race_session["result_committed"] = true
		_outcome_barrier("acknowledgement")
		_deliver_run_drop()
		current_race_session.erase("save_error")
		return true

	var result_save := _result_save_candidate_with_session_metrics(event) if not player_dnf else _save_data.duplicate(true)
	var summary := {
		"save": result_save,
		"event_id": String(current_race_session["event_id"]),
		"new_best": false,
		"points_gained": 0,
		"act_completed": false,
		"ending_unlocked": false,
		"unlocked_vehicles": [],
		"mastery": mode == "mastery",
	}
	if mode == "mastery":
		summary["mastery_targets"] = (current_race_session.get("mastery_targets", {}) as Dictionary).duplicate(true)
		summary["mastery_dnf"] = player_dnf
	if mode == "mastery" and not player_dnf:
		var identity: Dictionary = current_race_session.get("mastery_identity", {})
		var targets: Dictionary = current_race_session.get("mastery_targets", {})
		var laps := maxi(1, int(event.get("laps", 1)))
		var best_lap := float(performance.get("best_lap", total_time / float(laps)))
		var mastery_result := MASTERY.apply_result(result_save.get("mastery_records"), identity, targets, best_lap, total_time)
		var candidate: Dictionary = summary["save"]
		candidate["mastery_records"] = mastery_result["records"]
		var ghost_result := PERSONAL_GHOST.store_best(
			candidate.get("personal_ghosts"),
			identity,
			total_time,
			performance.get("ghost_samples", [])
		)
		candidate["personal_ghosts"] = ghost_result["ghosts"]
		summary["save"] = candidate
		summary["mastery_record"] = mastery_result["record"]
		summary["mastery_targets"] = (current_race_session.get("mastery_targets", {}) as Dictionary).duplicate(true)
		summary["new_best_lap"] = mastery_result["new_best_lap"]
		summary["new_best_race"] = mastery_result["new_best_race"]
		summary["medal_improved"] = mastery_result["medal_improved"]
		summary["ghost_saved"] = ghost_result["saved"]
	elif mode == "championship" and not player_dnf:
		summary = CATALOG.apply_event_result(
			result_save,
			String(current_race_session["event_id"]),
			int(current_race_session["result"]["position"])
		)
	var candidate: Dictionary = summary["save"]
	if candidate != _save_data and not await _save_candidate(candidate, true):
		if mode == "mastery":
			var records_only: Dictionary = candidate.duplicate(true)
			records_only["personal_ghosts"] = (_save_data.get("personal_ghosts", []) as Array).duplicate(true)
			summary["ghost_saved"] = false
			if records_only != _save_data and await _save_candidate(records_only, true):
				candidate = records_only
			else:
				current_race_session["save_error"] = _last_save_error
				current_race_session["result_summary"] = summary
				current_race_session["post_race_destination"] = "map"
				return false
		else:
			current_race_session["save_error"] = _last_save_error
			return false
	_save_data = candidate
	current_race_session["result_summary"] = summary
	current_race_session["post_race_destination"] = "ending" if mode == "championship" and CATALOG.is_ending_pending(candidate) else "map"
	current_race_session["result_committed"] = true
	current_race_session.erase("save_error")
	return true


func _result_save_candidate_with_session_metrics(event: Dictionary) -> Dictionary:
	var candidate := _save_data.duplicate(true)
	var metrics := MASTERY.normalize_circuit_metrics(current_race_session.get("mastery_circuit_metrics"), event)
	if metrics.is_empty():
		return candidate
	var key := MASTERY.circuit_metrics_key_for_event(event)
	var metrics_map: Dictionary = candidate.get("mastery_circuit_metrics", {}).duplicate(true)
	metrics_map[key] = metrics.duplicate(true)
	candidate["mastery_circuit_metrics"] = metrics_map
	return candidate


func continue_after_race(transition_scene: bool = true) -> void:
	if String(current_race_session.get("mode", "")) == "strip":
		current_race_session.clear()
		_destination = "title"
		if transition_scene:
			get_tree().change_scene_to_file(BOOT_SCENE)
		return
	if current_race_session.is_empty() or not current_race_session.has("result"):
		return
	if String(current_race_session["mode"]) in ["quick", "discovery"]:
		var return_mode := String(current_race_session["mode"])
		current_race_session.clear()
		_destination = "discovery" if return_mode == "discovery" else "title"
		get_tree().change_scene_to_file(BOOT_SCENE)
		return
	if String(current_race_session.get("mode", "")) == "mastery" and not bool(current_race_session.get("result_committed", false)):
		current_race_session.clear()
		_destination = "map"
		if transition_scene:
			get_tree().change_scene_to_file(BOOT_SCENE)
		return
	if not bool(current_race_session.get("result_committed", false)):
		return
	_last_result_summary = current_race_session.get("result_summary", {}).duplicate(true)
	_destination = String(current_race_session.get("post_race_destination", "map"))
	if transition_scene:
		get_tree().change_scene_to_file(BOOT_SCENE)


## The declared field size is authoritative: a session may carry its opponents
## from a saved roster, but the event always states how many cars it fields.
static func _field_size(event: Dictionary) -> int:
	var declared := maxi((event.get("opponents", []) as Array).size(), int(event.get("opponent_count", 0)))
	return clampi(declared + 1, 1, 6)


## A run race is raced once: no restart mid-race and no retry after it.
func can_retry_race() -> bool:
	return String(current_race_session.get("mode", "")) != "run"


func retry_race(reload_scene: bool = true) -> void:
	if current_race_session.is_empty() or _transitioning_to_race or not can_retry_race():
		return
	if String(current_race_session.get("mode", "")) == "mastery":
		var identity: Dictionary = current_race_session.get("mastery_identity", {})
		current_race_session["best_ghost"] = PERSONAL_GHOST.compatible_best(_save_data.get("personal_ghosts"), identity)
	_reset_race_attempt()
	if reload_scene:
		_begin_race_transition(String(current_race_session.get("vehicle_id", "")))


func can_start_mastery_rematch() -> bool:
	if current_race_session.is_empty() or not bool(current_race_session.get("result_committed", false)):
		return false
	if String(current_race_session.get("mode", "")) != "championship" or CATALOG.is_ending_pending(_save_data):
		return false
	return String(current_race_session.get("event_id", "")) in _save_data.get("completed_events", [])


func start_mastery_rematch(reload_scene: bool = true) -> bool:
	if not can_start_mastery_rematch() or _transitioning_to_race:
		return false
	var event := _mastery_solo_event(current_race_session.get("event", {}))
	var vehicle_id := String(current_race_session.get("vehicle_id", "rustbug"))
	var metrics: Dictionary = current_race_session.get("mastery_circuit_metrics", {})
	if metrics.is_empty():
		metrics = MASTERY.metrics_for_event(_save_data.get("mastery_circuit_metrics"), event)
	var context := MASTERY.create_context(event, vehicle_id, metrics)
	var identity: Dictionary = context["identity"]
	if identity.is_empty():
		return false
	current_race_session["mode"] = "mastery"
	current_race_session["event"] = event
	current_race_session["difficulty"] = "club_circuit"
	current_race_session["mastery_identity"] = identity
	current_race_session["mastery_targets"] = (context["targets"] as Dictionary).duplicate(true)
	current_race_session["best_ghost"] = PERSONAL_GHOST.compatible_best(_save_data.get("personal_ghosts"), identity)
	_reset_race_attempt()
	if reload_scene:
		_begin_race_transition(vehicle_id)
	return true


func _reset_race_attempt() -> void:
	current_race_session.erase("result")
	current_race_session.erase("result_summary")
	current_race_session.erase("post_race_destination")
	current_race_session.erase("save_error")
	current_race_session["result_committed"] = false


func _mastery_solo_event(event: Dictionary) -> Dictionary:
	var solo := event.duplicate(true)
	solo["opponent_count"] = 0
	solo["opponents"] = []
	return solo


func abandon_race() -> void:
	if current_race_session.is_empty() or current_race_session.has("result"):
		return
	var mode := String(current_race_session.get("mode", "quick"))
	if mode == "chase_sprint":
		await resolve_run_sprint("CAUGHT", {"terminal": true})
		return
	if mode == "run":
		await _settle_race_in_flight()
		if _save_store.browser_commit_failed():
			return
	_destination = "run_board" if mode == "run" else ("discovery" if mode == "discovery" else ("title" if mode in ["quick", "strip"] else "map"))
	current_race_session.clear()
	get_tree().change_scene_to_file(BOOT_SCENE)


## The active roguelike run, or null. Only this path writes the run; Quick Race
## never writes back to it.
func current_run_session() -> RunSession:
	return _current_run_session


func run_board_session() -> RunSession:
	return _current_run_session if _current_run_session != null else _ended_run_board


func dismiss_run_intro() -> bool:
	if bool(_save_data.get("run_intro_seen", true)):
		return true
	_save_data["run_intro_seen"] = true
	return await _save_candidate(_save_data)


## Starts a fresh run for the seed and persists its opening state.
func start_run(run_seed: int) -> RunSession:
	if _current_run_session != null:
		await abandon_run()
		if _current_run_session != null and not is_save_read_only():
			# The old night could not be saved; it stays until it can. A read-only
			# save never will, so there the new night simply replaces it.
			return null
	_ended_run_board = null
	_run_drop_pending = false
	_current_run_session = RUN_SESSION.create(run_seed)
	steam_drops.clear()
	await persist_current_run()
	if _save_store.browser_commit_failed():
		return null
	return _current_run_session


## Persists the active run. A run that has ended (won or lost) is written out
## in the same save as the cars it won joining the garage (one-way); the run is
## only dropped once that save lands, so a failed write loses nothing.
func persist_current_run(outcome_critical: bool = false) -> void:
	last_run_error = ""
	var ended := _current_run_session != null and (_current_run_session.is_complete() or _current_run_session.is_failed())
	var candidate := _save_data.duplicate(true)
	if _pending_outcome_applied:
		candidate["pending_outcome"] = {}
	if ended:
		candidate["garage_cars"] = _garage_with(_current_run_session.collection_safe_cars())
		candidate["current_run"] = {}
	else:
		candidate["current_run"] = RUN_SESSION.serialize(_current_run_session) if _current_run_session != null else {}
	if candidate != _save_data:
		if is_save_read_only():
			last_run_error = "save is read-only"
		elif not await _save_candidate(candidate, outcome_critical or ended):
			last_run_error = "save failed"
		else:
			_save_data = candidate
			_pending_outcome_applied = false
	run_save_error = last_run_error
	if ended and last_run_error.is_empty():
		_ended_run_board = _current_run_session
		_current_run_session = null
	_install_held_vehicles()


## Abandoning is losing the night: the run ends like any failed run, so the
## cars it won still join the garage and the saved run is cleared.
func abandon_run() -> void:
	_run_drop_pending = false
	if _current_run_session != null:
		_current_run_session.failed = true
	await persist_current_run()


## Every car in the garage plus the ones this night won (append only, no duplicates).
func _garage_with(won: Array[Dictionary]) -> Array:
	var garage: Array = (_save_data.get("garage_cars", []) as Array).duplicate(true)
	var held := {}
	for car: Dictionary in garage:
		held[String(car["id"])] = true
	for car: Dictionary in won:
		if not held.has(String(car["id"])):
			garage.append(car)
	return garage


## Installs every generated car the player holds (the garage, their Steam cars
## and the active run) so they resolve by id like shipped cars.
func _install_held_vehicles() -> void:
	var cars: Array = (_save_data.get("garage_cars", []) as Array).duplicate(true)
	cars.append_array(_save_data.get("steam_cars", []))
	if _current_run_session != null:
		cars.append_array(_current_run_session.car_records())
	elif _ended_run_board != null:
		var held := {}
		for car: Dictionary in cars:
			held[String(car["id"])] = true
		for car: Dictionary in _ended_run_board.car_records():
			if not held.has(String(car["id"])):
				cars.append(car)
	VehicleDirectory.install(cars.map(func(car: Dictionary) -> Dictionary: return CATALOG.generated_vehicle(car)))


## Quick Race is the garage: the shipped cars plus every car won, in garage order.
func quick_race_roster() -> Array[String]:
	var ids := CATALOG.quick_race_vehicle_ids()
	ids.append_array(garage_car_ids())
	for car: Dictionary in _save_data.get("steam_cars", []):
		ids.append(String(car["id"]))
	var held := {}
	for id: String in ids:
		held[id] = true
	ids.assign(held.keys())
	return CATALOG.garage_order(ids)


## The Steam inventory as read: it replaces the cached copy, which offline
## play keeps showing. A cache that cannot be saved still installs.
func _on_steam_cars_changed(cars: Array[Dictionary]) -> void:
	var candidate := _save_data.duplicate(true)
	candidate["steam_cars"] = cars.duplicate(true)
	if candidate == _save_data:
		return
	# The live inventory still updates if its local cache could not be saved.
	if not is_save_read_only():
		await _save_candidate(candidate)
	_save_data["steam_cars"] = cars.duplicate(true)
	_install_held_vehicles()


func _on_steam_car_dropped(car: Dictionary) -> void:
	steam_drops.append(car.duplicate(true))
	if is_instance_valid(_shell):
		_shell.call("show_steam_drops")


## The garage's won cars, newest last.
func garage_car_ids() -> Array[String]:
	var ids: Array[String] = []
	for car: Dictionary in _save_data.get("garage_cars", []):
		ids.append(String(car["id"]))
	return ids


## Starts a new run on a random seed (every NEW RUN is a different night).
## Tests and reproducible cases use start_run(fixed_seed) directly.
func start_new_run() -> RunSession:
	return await start_run(_random_seed(RUN_SEED_MAX))


## Delegates to the session to move to a child node (if allowed), then persists
## the run. Returns true on success. Real per-node outcomes (races, benches,
## rivals, etc) are resolved in later slices; this slice only advances position.
func enter_run_node(node_id: String) -> bool:
	if _current_run_session == null:
		return false
	var ok: bool = _current_run_session.enter_node(node_id)
	if ok:
		await persist_current_run()
	else:
		last_run_error = "refused"
	return ok and not _save_store.browser_commit_failed()

func _advance_or_check_node(node_id: String, allowed_types: Array) -> bool:
	if _current_run_session == null:
		last_run_error = "no active run"
		return false
	var target_id := node_id
	if target_id.is_empty():
		target_id = String(_current_run_session.current_node().get("id", ""))
	if target_id == String(_current_run_session.current_node().get("id", "")):
		var ntype := String(_current_run_session.current_node().get("type", ""))
		if not allowed_types.has(ntype):
			last_run_error = "wrong node type"
			return false
		return true
	var allowed := false
	for entry: Dictionary in _current_run_session.available_nodes():
		if String(entry.get("id", "")) == target_id:
			allowed = true
			break
	if not allowed:
		last_run_error = "node not an available child"
		return false
	var node: Dictionary = _current_run_session.current_map.get_node(target_id) if _current_run_session.current_map != null else {}
	var ntype: String = String(node.get("type", ""))
	if not allowed_types.has(ntype):
		last_run_error = "wrong node type"
		return false
	if not _current_run_session.enter_node(target_id):
		last_run_error = "failed to enter node"
		return false
	await persist_current_run()
	return not _save_store.browser_commit_failed()

func start_run_race(node_id: String = "") -> bool:
	return await _start_run_event(node_id, ["race", "act_rival"])


func start_run_rival(node_id: String = "") -> bool:
	return await _start_run_event(node_id, ["rival"])


func start_run_sprint(node_id: String) -> bool:
	var sess := _current_run_session
	if sess == null or sess.pending_chaser == null or _transitioning_to_race or not _run_sprint_destination.is_empty():
		return false
	var available := false
	for node: Dictionary in sess.available_nodes():
		if String(node["id"]) == node_id:
			available = true
	if not available:
		return false
	var seed := sess.circuit_seed(node_id)
	var identity := GENERATED_CIRCUITS.create(StringName(CATALOG.get_act(sess.current_map.act)["id"]), GENERATED_CIRCUITS.room_for_route_seed(seed), seed, false, sess.current_map.act, "", "", {}, "standard", GENERATED_CIRCUITS.DEFAULT_ROAD_WIDTH, "strip")
	var chaser: Dictionary = sess.pending_chaser.duplicate(true)
	chaser["vehicle_id"] = chaser["chase_vehicle_id"]
	DRIVER_DIRECTORY.install_opponents([chaser])
	var event := GENERATED_CIRCUITS.apply_to_event(identity, [chaser["id"]])
	if event.is_empty():
		return false
	event["race_format"] = "strip"
	event["opponent_count"] = 1
	_run_sprint_destination = node_id
	current_race_session = {"mode": "chase_sprint", "vehicle_id": sess.current_car_id, "player_visual_key": IDENTITIES.resolve_visual_key(String(sess.car_record(sess.current_car_id)["id"])), "chaser": chaser, "event": event, "difficulty": String(_save_data.get("difficulty", "club_circuit"))}
	if not _test_mode:
		_begin_race_transition(sess.current_car_id)
	return true


func resolve_run_sprint(outcome: String, _data: Dictionary = {}) -> void:
	if outcome not in ["ARRIVED", "CAUGHT"] or _current_run_session == null or _run_sprint_destination.is_empty():
		return
	var stop_id := _run_sprint_destination
	_run_sprint_destination = ""
	if outcome == "ARRIVED":
		_current_run_session.bank_haul()
	else:
		var captured := _current_run_session.impound_haul()
		var names: Array[String] = []
		for vid: String in captured:
			names.append(String(CATALOG.get_vehicle(vid).get("name", vid)))
		run_haul_note = "IMPOUNDED · " + ", ".join(names)
	await persist_current_run()
	if _save_store.browser_commit_failed():
		return
	current_race_session.clear()
	_destination = "run_arrival" if outcome == "ARRIVED" else "run_board"
	if outcome == "ARRIVED":
		_run_sprint_destination = stop_id
	if _test_mode:
		_open_run_sprint_return()
	else:
		get_tree().call_deferred("change_scene_to_file", BOOT_SCENE)


func _open_run_sprint_return() -> void:
	_shell.call("show_run_board")
	if not _run_sprint_destination.is_empty():
		var stop_id := _run_sprint_destination
		_run_sprint_destination = ""
		_shell.call("_on_run_node_pressed", stop_id)


## Enters (or re-checks) a race-type run node and builds its race session: a
## full field for races, the hardest difficulty for the act rival, a one-on-one
## duel for rivals.
func _start_run_event(node_id: String, allowed_types: Array) -> bool:
	if _transitioning_to_race:
		last_run_error = "transitioning to race"
		return false
	if _current_run_session == null:
		last_run_error = "no active run"
		return false
	# Draw the circuit before entering the stop, so a failed draw never leaves
	# the run standing on a stop it cannot race.
	var target_id := node_id if not node_id.is_empty() else _current_run_session.current_node_id
	var circuit := _run_circuit(target_id)
	if circuit.is_empty():
		last_run_error = "circuit could not be drawn"
		return false
	if not await _advance_or_check_node(node_id, allowed_types):
		return false
	if not _current_run_session.is_race_pending():
		last_run_error = "already raced"
		return false
	var node: Dictionary = _current_run_session.current_node()
	var node_type := String(node.get("type", ""))
	var duel := node_type == "rival"
	var vehicle_id: String = _current_run_session.current_car_id
	var roster := _current_run_session.opponents_for_node(target_id)
	DRIVER_DIRECTORY.install_opponents(roster.get("opponents", []))
	var opponents: Array = _roster_ids(roster)
	var event_id: String = "run_%s" % target_id
	var finale := RUN_FINALE.is_finale(_current_run_session.current_map.act, node)
	var event := RUN_FINALE.event() if finale else _event_with_generated_identity({"opponents": opponents}, circuit)
	if event.is_empty():
		last_run_error = "circuit could not be drawn"
		return false
	# The circuit decides the track; the stop decides who races on it.
	event["id"] = event_id
	event["race_format"] = "rival_duel" if duel else "circuit"
	event["opponents"] = opponents
	event["opponent_count"] = opponents.size()
	current_race_session = {
		"mode": "run",
		"event_id": event_id,
		"event": event,
		"vehicle_id": vehicle_id,
		"player_visual_key": IDENTITIES.resolve_visual_key(String(_current_run_session.car_record(vehicle_id)["id"])),
		"difficulty": RUN_ACT_RIVAL_DIFFICULTY if node_type == "act_rival" else String(_save_data.get("difficulty", "club_circuit")),
		"result_committed": false,
		"run_node_id": target_id,
		"driver_roster": roster,
	}
	if not _test_mode:
		_begin_race_transition(vehicle_id)
	return true


## The circuit a run stop races on, for the board to show before it is raced.
func run_stop_circuit(stop_id: String) -> Dictionary:
	return _run_circuit(stop_id) if _current_run_session != null else {}

## Assigned drivers (id, name, vehicle_id, avatar_art, ai_style); slot 0 leads.
func run_stop_opponents(stop_id: String) -> Dictionary:
	return _current_run_session.opponents_for_node(stop_id) if _current_run_session != null else {}


## The circuit a run stop races on: drawn from the run seed, the act and the
## stop like a Quick Race draw, in the act's room. The same stop always gets the
## same circuit; different stops and acts get different ones.
func _run_circuit(stop_id: String) -> Dictionary:
	var act := _current_run_session.current_map.act
	if RUN_FINALE.is_finale(act, _current_run_session.current_map.get_node(stop_id)):
		return RUN_FINALE.identity()
	var seed := _current_run_session.circuit_seed(stop_id)
	return GENERATED_CIRCUITS.create(
		StringName(CATALOG.get_act(act)["id"]),
		GENERATED_CIRCUITS.room_for_route_seed(seed),
		seed,
		_current_run_session.circuit_reversed(stop_id),
		act
	)


## The race scene calls this when its countdown begins: from here a run race
## counts, so it is marked (and saved) as running until its result lands.
## A race that never got this far (cancelled or failed loading) costs nothing.
func race_started() -> bool:
	if String(current_race_session.get("mode", "")) != "run" or _current_run_session == null:
		return true
	if _current_run_session.start_race(String(current_race_session.get("run_node_id", "")), _field_size(current_race_session.get("event", {}))):
		await persist_current_run()
		if not run_save_error.is_empty():
			_current_run_session.race_in_flight = {}
			return false
		return true
	return false


## A run race that started and was never reported (quit, abandoned, or the game
## closed mid-race) ends as a did-not-finish in last place. A mark that no longer
## matches the run is dropped rather than retried on every boot.
func _settle_race_in_flight() -> void:
	if not await _replay_run_outcome():
		return
	if _current_run_session == null or _current_run_session.race_in_flight.is_empty():
		return
	var flight: Dictionary = _current_run_session.race_in_flight
	var field := int(flight.get("field", 1))
	_commit_run_result(String(flight.get("node", "")), field, true, field)
	if _current_run_session != null and not _current_run_session.race_in_flight.is_empty():
		_current_run_session.race_in_flight = {}
	await persist_current_run(true)


## Applies a run race outcome exactly once: rivals through resolve_rival (which
## owns its own loss penalty), races and the act rival through resolve_race plus
## the crash wear of a poor finish. A refused resolution applies nothing.
func _commit_run_result(node_id: String, position: int, dnf: bool, field_size: int) -> bool:
	if _current_run_session == null or node_id.is_empty():
		last_run_error = "no active run race"
		return false
	var outcome: Dictionary
	if String(_current_run_session.current_node().get("type", "")) == "rival":
		outcome = _current_run_session.resolve_rival(node_id, position == 1 and not dnf)
	else:
		outcome = _current_run_session.resolve_race(node_id, position, field_size)
		if not outcome.has("error") and (dnf or position >= RUN_CRASH_FINISH_POSITION):
			_current_run_session.register_crash(RUN_CRASH_SEVERITY)
	if outcome.has("error"):
		last_run_error = String(outcome["error"])
		return false
	if not (outcome.get("car", {}) as Dictionary).is_empty():
		_run_drop_pending = true
	return true


func _record_run_outcome(node: String, position: int, dnf: bool, field: int) -> bool:
	if _current_run_session == null:
		last_run_error = "no active run race"
		return false
	var pending: Dictionary = _save_data.get("pending_outcome", {})
	if not pending.is_empty():
		if pending["node"] == node and OUTCOME_RECEIPT.valid(pending, RUN_SESSION.serialize(_current_run_session)):
			return true
		last_run_error = "another outcome is pending"
		return false
	var candidate := _save_data.duplicate(true)
	candidate["current_run"] = RUN_SESSION.serialize(_current_run_session)
	candidate["pending_outcome"] = OUTCOME_RECEIPT.create(_current_run_session, node, position, dnf, field)
	if not await _save_candidate(candidate, true):
		last_run_error = "outcome receipt save failed"
		current_race_session["result_save_failed"] = true
		return false
	_save_data = candidate
	_outcome_barrier("receipt")
	return true


func _replay_run_outcome() -> bool:
	var receipt: Dictionary = _save_data.get("pending_outcome", {})
	if receipt.is_empty():
		return true
	if not _pending_outcome_applied:
		if not _commit_run_result(String(receipt["node"]), int(receipt["position"]), bool(receipt["dnf"]), int(receipt["field"])):
			return false
		_pending_outcome_applied = true
	await persist_current_run(true)
	if not run_save_error.is_empty():
		return false
	_deliver_run_drop()
	return true


func _deliver_run_drop() -> void:
	# At most once after local commit, not an external delivery outbox. A crash
	# between committing and this call can miss a Steam drop; replay cannot retry it.
	if _run_drop_pending:
		_run_drop_pending = false
		steam.trigger_car_drop()


func _outcome_barrier(point: String) -> void:
	if outcome_barrier.is_valid():
		outcome_barrier.call(point)


## Run node outcome seams (non-race). Each validates the node, applies the
## session action and persists it. The return value is the logical outcome; a
## failed save is reported through last_run_error, never by undoing the move.
func run_bench_repair(car_key: String, node_id: String = "") -> bool:
	return await _run_seam(node_id, "bench", func() -> bool: return _current_run_session.bench_repair(car_key))


func run_bench_fit(held_index: int, node_id: String = "") -> bool:
	return await _run_seam(node_id, "bench", func() -> bool: return _current_run_session.bench_fit(_current_run_session.current_car_id, held_index))


func run_bench_bank_haul() -> bool:
	return await _run_seam("", "bench", func() -> bool: return _current_run_session.bench_bank_haul())


func run_bench_swap(car_key: String) -> bool:
	return await _run_seam("", "bench", func() -> bool: return _current_run_session.bench_swap(car_key))


func run_ransom_car(vehicle_id: String) -> bool:
	return await _run_seam("", "parts_van", func() -> bool: return _current_run_session.ransom_car(vehicle_id))


func run_race_it_now() -> bool:
	return await _resolve_offer(func() -> bool: return _current_run_session.race_it_now())


func run_send_it_ahead() -> bool:
	return await _resolve_offer(func() -> bool: return _current_run_session.send_it_ahead())


func run_send_it_home() -> bool:
	return await _resolve_offer(func() -> bool: return _current_run_session.send_it_home())


## Drives the car just won from now on; the offer closes.
func run_take_offer() -> bool:
	return await _resolve_offer(func() -> bool: return _current_run_session.take_offer())


## Keeps the current car; the won one stays won and the offer closes.
func run_decline_offer() -> bool:
	return await _resolve_offer(func() -> bool: return _current_run_session.decline_offer())


func _resolve_offer(action: Callable) -> bool:
	if _current_run_session == null or not bool(action.call()):
		last_run_error = "no offer"
		return false
	await persist_current_run()
	return not _save_store.browser_commit_failed()


func run_buy_part(part_id: String, node_id: String = "") -> bool:
	return await _run_seam(node_id, "parts_van", func() -> bool: return _current_run_session.buy_part(part_id))


func run_buy_tow() -> bool:
	return await _run_seam("", "parts_van", func() -> bool: return _current_run_session.buy_tow())


func run_buy_nitro() -> bool:
	return await _run_seam("", "parts_van", func() -> bool: return _current_run_session.buy_nitro())


func run_open_lockup(node_id: String = "") -> bool:
	var opened := await _run_seam(node_id, "lockup", func() -> bool: return not _current_run_session.open_lockup().is_empty())
	if opened:
		steam.trigger_car_drop()
	return opened


func run_resolve_errand(choice: int, node_id: String = "") -> bool:
	return await _run_seam(node_id, "errand", func() -> bool: return not _current_run_session.resolve_errand(choice).has("error"))


func _run_seam(node_id: String, node_type: String, action: Callable) -> bool:
	if not await _advance_or_check_node(node_id, [node_type]):
		return false
	if not bool(action.call()):
		last_run_error = "refused"
		return false
	await persist_current_run()
	return not _save_store.browser_commit_failed()


func update_setting(key: String, value: Variant) -> bool:
	var normalized: Variant = _normalized_setting(key, value)
	if normalized == null:
		return false
	if not is_save_read_only() and normalized != _save_data[key] and not await _persist_setting(key, normalized):
		_show_save_error(
			"Settings not saved",
			Callable(self, "_retry_setting").bind(key, value),
			Callable(_shell, "show_settings")
		)
		return false
	_save_data[key] = normalized
	reduced_camera_shake = bool(_save_data["reduced_camera_shake"])
	reduced_motion = bool(_save_data["reduced_motion"])
	_apply_audio_settings()
	if key == "fullscreen":
		_apply_window_mode()
	return true


static func _normalized_setting(key: String, value: Variant) -> Variant:
	match key:
		"difficulty":
			if value is String and value in SaveStore.VALID_DIFFICULTIES:
				return value
		"master_volume", "music_volume", "sfx_volume", "engine_volume", "tyre_volume":
			if value is float or value is int:
				return clampf(float(value), 0.0, 1.0)
		"fullscreen", "reduced_camera_shake", "reduced_motion":
			if value is bool:
				return value
	return null


func _persist_setting(key: String, value: Variant) -> bool:
	if OS.has_feature("web"):
		if not _save_store.stage_browser_setting(key, value):
			_last_save_error = "Allow site storage to save settings."
			return false
		_web_settings[key] = value
		_queue_web_save()
		return true
	var candidate := _save_data.duplicate(true)
	candidate[key] = value
	return await _save_candidate(candidate)


func _retry_setting(key: String, value: Variant) -> void:
	if await update_setting(key, value):
		_shell.call("show_settings")


func play_sfx(sound_name: StringName, volume_scale: float = 1.0, pitch_scale: float = 1.0) -> bool:
	return audio_director.play_sfx(sound_name, volume_scale, pitch_scale) if is_instance_valid(audio_director) else false


func set_local_race_vehicle(vehicle: Node, vehicle_id: String = "") -> void:
	if is_instance_valid(audio_director):
		audio_director.set_local_vehicle(vehicle, vehicle_id)


func set_race_audio_paused(paused: bool) -> void:
	if is_instance_valid(audio_director):
		audio_director.set_race_paused(paused)


func quit_game() -> void:
	if THREAD_SUPPORT.web():
		if is_instance_valid(_shell):
			_shell.call("show_title")
		return
	get_tree().quit()


func _sync_current_scene() -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return
	if _transitioning_to_race and scene.scene_file_path == BOOT_SCENE:
		return
	_last_scene = scene
	if scene.scene_file_path == BOOT_SCENE:
		if is_instance_valid(audio_director):
			audio_director.play_menu_music()
		_hide_boot_placeholder(scene)
		_ensure_shell()
		current_race_session.clear()
		_quick_roster = {}
		_install_active_roster()
		_shell.visible = true
		match _destination:
			"map":
				_shell.call("show_map", _last_result_summary)
			"discovery":
				_shell.call("show_discovery")
			"run_board":
				_shell.call("show_run_board")
			"run_arrival":
				_open_run_sprint_return()
			"ending":
				_shell.call("show_ending")
			_:
				if CATALOG.is_ending_pending(_save_data):
					_shell.call("show_ending")
				else:
					_shell.call("show_title")
		_last_result_summary = {}
		_destination = "title"
	else:
		if scene.has_signal("sprint_resolved") and not scene.is_connected("sprint_resolved", resolve_run_sprint):
			scene.connect("sprint_resolved", resolve_run_sprint)
		if scene.scene_file_path == RACE_SCENE and is_instance_valid(audio_director) and not _transitioning_to_race:
			audio_director.play_race_music()
		if _shell:
			_shell.visible = false


func _ensure_shell() -> void:
	if is_instance_valid(_shell):
		return
	_shell = _shell_script.new() as CanvasLayer
	_shell.name = "AppShell"
	add_child(_shell)
	_shell.call("configure", self)


func _hide_boot_placeholder(scene: Node) -> void:
	for child: Node in scene.get_children():
		if child is CanvasItem:
			(child as CanvasItem).visible = false
		elif child is CanvasLayer:
			(child as CanvasLayer).visible = false


func _apply_settings() -> void:
	_apply_audio_settings()
	_apply_window_mode()


func _apply_audio_settings() -> void:
	_apply_bus_volume("Master", float(_save_data["master_volume"]))
	_apply_bus_volume("Music", float(_save_data["music_volume"]))
	_apply_bus_volume("SFX", float(_save_data["sfx_volume"]))
	_apply_bus_volume("Engine", float(_save_data["engine_volume"]))
	_apply_bus_volume("Tyre", float(_save_data["tyre_volume"]))


func _apply_window_mode() -> void:
	if DisplayServer.get_name().to_lower() == "headless":
		return
	var mode := DisplayServer.WINDOW_MODE_FULLSCREEN if bool(_save_data["fullscreen"]) else DisplayServer.WINDOW_MODE_WINDOWED
	if DisplayServer.window_get_mode() != mode:
		DisplayServer.window_set_mode(mode)


func _apply_bus_volume(bus_name: String, linear_volume: float) -> void:
	var bus_index := AudioServer.get_bus_index(bus_name)
	if bus_index < 0:
		return
	var decibels := -80.0 if linear_volume <= 0.0001 else linear_to_db(linear_volume)
	AudioServer.set_bus_volume_db(bus_index, decibels)


func _ensure_joypad_button(action: StringName, button_index: JoyButton) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	for event: InputEvent in InputMap.action_get_events(action):
		if event is InputEventJoypadButton and (event as InputEventJoypadButton).button_index == button_index:
			return
	var event := InputEventJoypadButton.new()
	event.button_index = button_index
	InputMap.action_add_event(action, event)


func _ensure_key(action: StringName, keycode: Key) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	for event: InputEvent in InputMap.action_get_events(action):
		if event is InputEventKey and (event as InputEventKey).keycode == keycode:
			return
	var event := InputEventKey.new()
	event.keycode = keycode
	InputMap.action_add_event(action, event)


func _on_joy_connection_changed(device: int, connected: bool) -> void:
	if not connected:
		_release_joypad_actions()
	# Emit live state on every change (connect or disconnect). Callers can react to
	# presence without polling.
	joypad_connection_changed.emit(not Input.get_connected_joypads().is_empty())


func _release_joypad_actions() -> void:
	# Release every action that has a joypad event bound and is currently held.
	# This prevents a disconnected pad from leaving throttle/steer/pause/ui_* stuck.
	for action: StringName in InputMap.get_actions():
		if not Input.is_action_pressed(action):
			continue
		var has_joypad_event := false
		for event: InputEvent in InputMap.action_get_events(action):
			if event is InputEventJoypadButton or event is InputEventJoypadMotion:
				has_joypad_event = true
				break
		if has_joypad_event:
			Input.action_release(action)


func _queue_web_save() -> void:
	_web_save_dirty = true
	if not _web_background_saving and not _web_foreground_saving:
		_flush_web_save.call_deferred()


func _flush_web_save() -> void:
	if not _web_save_dirty or _web_background_saving or _web_foreground_saving or _save_store.browser_commit_failed():
		return
	_web_background_saving = true
	_web_save_dirty = false
	var saved := await _save_store.commit_data(_save_data.duplicate(true), false)
	var newer_save_requested := _web_save_dirty
	if not saved:
		_web_save_dirty = true
		push_warning(_save_store.last_save_error)
	_web_background_saving = false
	_web_background_save_finished.emit()
	# Leave a failed write pending for the next save opportunity without retrying in a loop.
	if newer_save_requested:
		_flush_web_save.call_deferred()


func _save_candidate(candidate: Dictionary, outcome_critical: bool = false) -> bool:
	var saved: bool
	if OS.has_feature("web"):
		if _web_foreground_saving:
			_last_save_error = "A save is already in progress"
			return false
		_web_foreground_saving = true
		var viewport := get_viewport()
		var was_input_disabled := viewport.gui_disable_input
		if outcome_critical:
			viewport.gui_disable_input = true
		if _web_background_saving:
			await _web_background_save_finished
		candidate.merge(_web_settings, true)
		var background_dirty := _web_save_dirty
		_web_save_dirty = false
		saved = await _save_store.commit_data(candidate, outcome_critical)
		_web_save_dirty = _web_save_dirty or (background_dirty and not saved)
		# Settings can change while a noncritical commit is in flight. Preserve
		# the live values when the caller installs its acknowledged candidate.
		candidate.merge(_web_settings, true)
		_web_foreground_saving = false
		_flush_web_save.call_deferred()
		if _save_store.browser_commit_failed():
			get_tree().paused = true
		elif outcome_critical:
			viewport.gui_disable_input = was_input_disabled
	else:
		saved = await _save_store.commit_data(candidate)
	_last_save_error = ""
	if not saved:
		_last_save_error = _save_store.last_save_error
		push_warning(_last_save_error)
		return false
	return true


func _show_save_error(title: String, retry_action: Callable, back_action: Callable) -> void:
	if is_instance_valid(_shell) and _shell.has_method("show_save_error"):
		_shell.call("show_save_error", title, _last_save_error, retry_action, back_action)


func _run_release_smoke() -> void:
	await get_tree().process_frame
	if not await confirm_new_championship():
		_release_smoke_fail("new championship did not persist")
		return
	await start_race("kitchen_crumb_rush", "rustbug", false)
	var startup_deadline := Time.get_ticks_msec() + 45000
	while is_race_loading() and not _loading_failed and Time.get_ticks_msec() < startup_deadline:
		await get_tree().process_frame
	if is_race_loading() or get_tree().current_scene == null or get_tree().current_scene.scene_file_path != RACE_SCENE:
		_release_smoke_fail("race scene did not load")
		return
	var race := get_tree().current_scene
	var race_manager := race.get_node_or_null("RaceManager") as RaceManager
	if race_manager == null:
		_release_smoke_fail("race manager is missing")
		return
	# Keep automated release verification independent from stale host input state.
	if get_tree().paused:
		race.call("_set_paused", false)
	while Time.get_ticks_msec() < startup_deadline and not race_manager.is_running:
		await get_tree().physics_frame
	if not race_manager.is_running:
		_release_smoke_fail("race did not start")
		return
	var player_vehicle := race.get("_player_vehicle") as Node2D
	var player_state := race_manager.get_racer_state(player_vehicle)
	if player_vehicle == null or player_state.is_empty():
		_release_smoke_fail("player racer state is missing")
		return
	race_manager.call("_finish_racer", player_vehicle, player_state)
	race_manager.finalize_remaining_racers_as_dnf()
	await get_tree().process_frame
	if not bool(race.get("_results_finalized")):
		_release_smoke_fail("results screen did not finalize")
		return
	var continue_button := race.get("_continue_button") as Button
	if continue_button == null or continue_button.disabled:
		_release_smoke_fail("committed results did not enable Continue")
		return
	var verification_store := SAVE_STORE_SCRIPT.new(_save_store.save_path)
	var persisted: Dictionary = verification_store.load_data()
	if not bool(persisted["championship_started"]) or int(persisted["best_event_finishes"].get("kitchen_crumb_rush", 0)) != 1:
		_release_smoke_fail("persisted race result could not be reloaded")
		return
	print("RELEASE_RACE_SMOKE PASS")
	get_tree().quit(0)


func _release_smoke_fail(message: String) -> void:
	push_error("RELEASE_RACE_SMOKE FAIL: " + message)
	get_tree().quit(1)

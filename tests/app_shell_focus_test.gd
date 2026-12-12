extends SceneTree

const APP_SHELL_SCRIPT := preload("res://scripts/ui/app_shell.gd")
const GENERATED_CIRCUITS := preload("res://scripts/race/generated_circuit_identity.gd")
const CIRCUIT_CARD := preload("res://scripts/ui/circuit_card.gd")
const SKIN := preload("res://scripts/ui/motorsport_skin.gd")
const CATALOG := preload("res://data/championship/catalog.gd")

class TestApp extends Node:
	var save_read_only := false
	var championship_progress := true
	var launched_vehicle := ""
	var mastery_event := ""
	var mastery_vehicle := ""
	var mastery_calibrating := false
	var active_run: RunSession = null
	var run_calls: Array[String] = []
	var save_data := {
		"best_event_finishes": {
			"kitchen_crumb_rush": 1,
			"kitchen_mug_run": 1,
			"kitchen_clean_line": 1,
			"workshop_screw_loose": 1,
			"workshop_ruler_drop": 1,
			"workshop_heavy_metal": 1,
			"office_paper_trail": 1,
			"office_keyboard_cut": 1,
			"office_last_light": 1,
		},
		"best_event_points": {
			"kitchen_crumb_rush": 10,
			"kitchen_mug_run": 10,
			"kitchen_clean_line": 10,
			"workshop_screw_loose": 10,
			"workshop_ruler_drop": 10,
			"workshop_heavy_metal": 10,
			"office_paper_trail": 10,
			"office_keyboard_cut": 10,
			"office_last_light": 10,
		},
		"completed_events": [
			"kitchen_crumb_rush", "kitchen_mug_run", "kitchen_clean_line",
			"workshop_screw_loose", "workshop_ruler_drop", "workshop_heavy_metal",
			"office_paper_trail", "office_keyboard_cut", "office_last_light",
		],
		"completed_acts": ["kitchen", "workshop", "office"],
		"unlocked_vehicles": ["rustbug", "pinbolt", "scrapjaw", "flicker"],
		"selected_vehicle": "pinbolt",
		"difficulty": "club_circuit",
		"master_volume": 1.0,
		"music_volume": 0.8,
		"sfx_volume": 0.8,
		"engine_volume": 0.8,
		"tyre_volume": 0.8,
		"fullscreen": false,
		"reduced_camera_shake": false,
		"reduced_motion": false,
	}

	func is_save_read_only() -> bool:
		return save_read_only

	func get_save_recovery_message() -> String:
		return ""

	func has_championship_progress() -> bool:
		return championship_progress

	func current_run_session() -> RunSession:
		return active_run

	func abandon_run() -> void:
		run_calls.append("abandon_run")
		active_run = null

	func start_new_run() -> RunSession:
		run_calls.append("start_new_run")
		return null

	func run_board_session() -> RunSession:
		return active_run

	func quick_race_roster() -> Array[String]:
		return preload("res://data/championship/catalog.gd").quick_race_vehicle_ids()

	func get_save_data() -> Dictionary:
		return save_data

	func get_championship_event(event_id: String) -> Dictionary:
		return get_tree().root.get_node("App").call("get_championship_event", event_id)

	func update_setting(key: String, value: Variant) -> bool:
		if key == "difficulty" and value is String:
			save_data["difficulty"] = value
			return true
		return false

	func get_mastery_state(event_id: String, vehicle_id: String = "") -> Dictionary:
		if mastery_calibrating:
			return {
				"available": false,
				"calibrating": true,
				"vehicle_id": vehicle_id if not vehicle_id.is_empty() else save_data["selected_vehicle"],
				"record": {},
				"targets": {},
			}
		return {
			"available": event_id in save_data["completed_events"],
			"calibrating": false,
			"vehicle_id": vehicle_id if not vehicle_id.is_empty() else save_data["selected_vehicle"],
			"record": {
				"best_lap": 39.0,
				"best_race": 82.0,
				"medal": "gold",
			},
			"targets": {"gold": 92.0, "silver": 104.0, "bronze": 118.0},
		}

	func start_race(_event_id: String, _vehicle_id: String, _quick_race: bool) -> void:
		launched_vehicle = _vehicle_id

	func start_mastery_run(event_id: String, vehicle_id: String) -> void:
		mastery_event = event_id
		mastery_vehicle = vehicle_id

	func random_circuit_seed(theme: StringName) -> Dictionary:
		return {"theme": String(theme), "room": String(GENERATED_CIRCUITS.room_for_route_seed(24680)), "seed": 24680}

	func circuit_room_for_seed(seed: int) -> StringName:
		return GENERATED_CIRCUITS.room_for_route_seed(seed)

	func start_circuit_race(_theme: StringName, _room: StringName, _seed: int, _vehicle_id: String, _reverse: bool = false, _length_tier: String = "standard") -> void:
		launched_vehicle = _vehicle_id

	func generated_circuit_identity(theme: StringName, room: StringName, seed: int, reverse: bool = false, length_tier: String = "standard") -> Dictionary:
		return GENERATED_CIRCUITS.create(theme, room, seed, reverse, 0, "", "", {}, length_tier)

	func get_circuit_library() -> Dictionary:
		return {"history": [], "favorites": []}

	func decode_circuit_share_code(code: String) -> Dictionary:
		return GENERATED_CIRCUITS.decode_share_code(code)

	func circuit_share_code(identity: Dictionary) -> Dictionary:
		return GENERATED_CIRCUITS.encode_share_code(identity)

	func set_circuit_favorite(_identity: Dictionary, _favorite: bool) -> bool:
		return true

	func prepare_circuit_preview(_identity: Dictionary) -> Dictionary:
		await get_tree().process_frame
		return {}


func _initialize() -> void:
	call_deferred("_run_test")


func _run_test() -> void:
	var app := TestApp.new()
	var shell := APP_SHELL_SCRIPT.new() as CanvasLayer
	root.add_child(app)
	root.add_child(shell)
	shell.call("configure", app)
	shell.call("show_vehicle_select", "kitchen_crumb_rush", false)
	await process_frame
	await process_frame
	var focus_owner := root.get_viewport().gui_get_focus_owner()
	if focus_owner == null or focus_owner.name != "Vehicle_pinbolt":
		push_error("APP_SHELL_FOCUS_TEST FAIL: persisted selected vehicle should receive focus")
		quit(1)
		return
	var garage_scroll := shell.find_child("GridScroll", true, false) as ScrollContainer
	if garage_scroll == null or garage_scroll.position != Vector2(514, 112) or garage_scroll.size != Vector2(704, 466) or not garage_scroll.follow_focus:
		push_error("APP_SHELL_FOCUS_TEST FAIL: garage must pin the vertically scrolling five-column collection beside the identity stage")
		quit(1)
		return
	var garage := shell.get("_art_menu") as Control
	var garage_stage := garage.get("_stage") as Control
	await _tap_action(&"ui_right")
	if (
		root.gui_get_focus_owner() == null
		or root.gui_get_focus_owner().name != "Vehicle_scrapjaw"
		or String(shell.get("_current_vehicle_select_id")) != "scrapjaw"
		or String(garage_stage.get("vehicle_id")) != "scrapjaw"
	):
		push_error("APP_SHELL_FOCUS_TEST FAIL: Right across small-collection type groups must focus and display Scrapjaw")
		quit(1)
		return
	await _tap_action(&"ui_down")
	if root.gui_get_focus_owner() != shell.find_child("GaragePrimaryAction", true, false):
		push_error("APP_SHELL_FOCUS_TEST FAIL: Down from the final collection row must reach PLAY")
		quit(1)
		return
	await _tap_action(&"ui_left")
	await _tap_action(&"ui_left")
	if root.gui_get_focus_owner() == null or (root.gui_get_focus_owner() as Button).text != "BACK":
		push_error("APP_SHELL_FOCUS_TEST FAIL: the garage action chain must retain BACK")
		quit(1)
		return
	await _tap_action(&"ui_up")
	if root.gui_get_focus_owner() == null or root.gui_get_focus_owner().name != "Vehicle_scrapjaw":
		push_error("APP_SHELL_FOCUS_TEST FAIL: Up from BACK must restore the selected car")
		quit(1)
		return
	(shell.find_child("Vehicle_rustbug", true, false) as Button).pressed.emit()
	if String(shell.get("_current_vehicle_select_id")) != "rustbug" or String(garage_stage.get("vehicle_id")) != "rustbug":
		push_error("APP_SHELL_FOCUS_TEST FAIL: clicking a car must still select and display it")
		quit(1)
		return
	(shell.find_child("Vehicle_pinbolt", true, false) as Button).grab_focus()
	(shell.find_child("GaragePrimaryAction", true, false) as Button).pressed.emit()
	if app.launched_vehicle != "pinbolt":
		push_error("APP_SHELL_FOCUS_TEST FAIL: garage PLAY must launch the selected championship car")
		quit(1)
		return
	shell.call("show_vehicle_select", "kitchen_crumb_rush", false)
	shell.call("go_back")
	if String(shell.get("_screen")) != "briefing":
		push_error("APP_SHELL_FOCUS_TEST FAIL: garage BACK must leave for the event briefing")
		quit(1)
		return
	shell.call("show_vehicle_select", "", true)
	(shell.find_child("GaragePrimaryAction", true, false) as Button).pressed.emit()
	if String(shell.get("_screen")) != "quick_race":
		push_error("APP_SHELL_FOCUS_TEST FAIL: garage NEXT: TRACK must return to Quick Race")
		quit(1)
		return
	app.mastery_calibrating = true
	shell.call("show_briefing", "kitchen_crumb_rush")
	await process_frame
	await process_frame
	var mastery_button := shell.find_child("MasteryRun", true, false) as Button
	var stable_focus: Button
	for node: Node in shell.find_children("*", "Button", true, false):
		var button := node as Button
		if button.text == "CHOOSE VEHICLE":
			stable_focus = button
			break
	if stable_focus == null:
		push_error("APP_SHELL_FOCUS_TEST FAIL: calibration fixture needs a stable neighboring action")
		quit(1)
		return
	stable_focus.grab_focus()
	if not mastery_button.disabled or not (shell.find_child("MasteryTargets", true, false) as Label).text.contains("CALIBRATING"):
		push_error("APP_SHELL_FOCUS_TEST FAIL: migrated briefings should expose a clear non-blocking calibration state")
		quit(1)
		return
	app.mastery_calibrating = false
	shell.call("refresh_mastery_calibration", "kitchen_crumb_rush")
	if root.get_viewport().gui_get_focus_owner() != stable_focus or mastery_button.disabled or (shell.find_child("MasteryTargets", true, false) as Label).text.contains("CALIBRATING"):
		push_error("APP_SHELL_FOCUS_TEST FAIL: completed calibration should refresh targets without rebuilding controls or moving focus")
		quit(1)
		return
	shell.call("show_title")
	await process_frame
	await process_frame
	focus_owner = root.get_viewport().gui_get_focus_owner()
	if focus_owner == null or focus_owner.get("text") != "PLAY":
		push_error("APP_SHELL_FOCUS_TEST FAIL: returning to another screen should focus a live control")
		quit(1)
		return
	await _tap_action(&"ui_down")
	focus_owner = root.get_viewport().gui_get_focus_owner()
	if focus_owner == null or focus_owner.get("text") != "CHAMPIONSHIP":
		push_error("APP_SHELL_FOCUS_TEST FAIL: Down from the primary action should enter the first action row")
		quit(1)
		return
	var championship := focus_owner as Button
	var quick := championship.get_node(championship.focus_neighbor_right) as Button
	var strip := quick.get_node(quick.focus_neighbor_right) as Button
	if quick.text != "QUICK RACE" or strip.text != "QUICK STRIP" or strip.get_global_rect().end.x > 582:
		push_error("APP_SHELL_FOCUS_TEST FAIL: CHAMPIONSHIP, QUICK RACE, QUICK STRIP must stay ordered inside the title column ending at x582")
		quit(1)
		return
	await _tap_action(&"ui_down")
	focus_owner = root.get_viewport().gui_get_focus_owner()
	if focus_owner == null or focus_owner.get("text") != "OPTIONS":
		push_error("APP_SHELL_FOCUS_TEST FAIL: Down should move between rows instead of snaking across siblings")
		quit(1)
		return
	app.active_run = RunSession.create(424242)
	shell.call("show_title")
	await process_frame
	await process_frame
	focus_owner = root.get_viewport().gui_get_focus_owner()
	var new_run := shell.find_child("TitleNewRun", true, false) as Button
	if focus_owner == null or focus_owner.get("text") != "CONTINUE" or new_run == null or new_run.text != "NEW RUN" or (focus_owner as Button).focus_neighbor_right != (focus_owner as Button).get_path_to(new_run) or (focus_owner.get_node((focus_owner as Button).focus_neighbor_bottom) as Button).text != "CHAMPIONSHIP":
		push_error("APP_SHELL_FOCUS_TEST FAIL: an active run puts CONTINUE on the primary plate with NEW RUN beside it, above the action rows")
		quit(1)
		return
	new_run.grab_focus()
	new_run.pressed.emit()
	await process_frame
	var keep_driving := shell.find_child("ActionKeepDriving", true, false) as Button
	if keep_driving == null or root.get_viewport().gui_get_focus_owner() != keep_driving or not app.run_calls.is_empty():
		push_error("APP_SHELL_FOCUS_TEST FAIL: NEW RUN over an active run must ask before the night ends")
		quit(1)
		return
	keep_driving.pressed.emit()
	await process_frame
	if shell.find_child("AbandonConfirm", true, false) != null or root.get_viewport().gui_get_focus_owner() != new_run or not app.run_calls.is_empty():
		push_error("APP_SHELL_FOCUS_TEST FAIL: keeping the night closes the question and returns focus to NEW RUN")
		quit(1)
		return
	new_run.pressed.emit()
	await process_frame
	shell.call("go_back")
	await process_frame
	if shell.find_child("AbandonConfirm", true, false) != null or root.get_viewport().gui_get_focus_owner() != new_run or not app.run_calls.is_empty():
		push_error("APP_SHELL_FOCUS_TEST FAIL: ESC / B on the title's question keeps the night, like KEEP DRIVING")
		quit(1)
		return
	var continue_button := new_run.get_node(new_run.focus_neighbor_left) as Button
	for close_path: String in ["KEEP DRIVING", "ESC / B"]:
		root.get_viewport().gui_release_focus()
		shell.call("_on_art_action", &"replace_run")
		await process_frame
		if close_path == "KEEP DRIVING":
			(shell.find_child("ActionKeepDriving", true, false) as Button).pressed.emit()
		else:
			shell.call("go_back")
		await process_frame
		if shell.find_child("AbandonConfirm", true, false) != null or root.get_viewport().gui_get_focus_owner() != continue_button or continue_button.text != "CONTINUE" or not app.run_calls.is_empty():
			push_error("APP_SHELL_FOCUS_TEST FAIL: %s after a mouse-only NEW RUN returns focus to CONTINUE" % close_path)
			quit(1)
			return
	new_run.pressed.emit()
	await process_frame
	(shell.find_child("ActionConfirmAbandon", true, false) as Button).pressed.emit()
	await process_frame
	if app.run_calls != ["abandon_run", "start_new_run"] or String(shell.get("_screen")) != "run_board":
		push_error("APP_SHELL_FOCUS_TEST FAIL: confirming NEW RUN ends the night, then starts the next on the run board (calls=%s)" % [app.run_calls])
		quit(1)
		return
	app.active_run = null
	app.save_read_only = true
	app.championship_progress = false
	shell.call("show_title")
	await process_frame
	await process_frame
	focus_owner = root.get_viewport().gui_get_focus_owner()
	if focus_owner == null or focus_owner.get("text") != "PLAY" or (focus_owner as Button).disabled or (focus_owner.get_node((focus_owner as Button).focus_neighbor_bottom) as Button).text != "QUICK RACE":
		push_error("APP_SHELL_FOCUS_TEST FAIL: read-only title keeps run PLAY focused while skipping unavailable championship in row navigation")
		quit(1)
		return
	app.save_read_only = false
	app.championship_progress = true
	shell.call("show_quick_race")
	await process_frame
	await process_frame
	var quick_summary := shell.find_child("QuickCircuitSummary", true, false) as Label
	if quick_summary == null or quick_summary.autowrap_mode == TextServer.AUTOWRAP_OFF or quick_summary.custom_minimum_size.y < 76.0:
		push_error("APP_SHELL_FOCUS_TEST FAIL: Quick Race should reserve enough wrapped height for its complete identity summary")
		quit(1)
		return
	focus_owner = root.get_viewport().gui_get_focus_owner()
	if focus_owner == null or focus_owner.get("text") != "PLAY":
		push_error("APP_SHELL_FOCUS_TEST FAIL: Quick Race should open with PLAY focused for a one-click start")
		quit(1)
		return
	var aside := shell.get("_aside") as Control
	var route_preview := shell.find_child("CircuitRoutePreview", true, false) as Control
	if not aside.is_visible_in_tree() or route_preview == null or not aside.is_ancestor_of(route_preview) or (shell.get("_stage") as Control).visible:
		push_error("APP_SHELL_FOCUS_TEST FAIL: Quick Race shows its real route in the right column, not the championship art")
		quit(1)
		return
	var card := CIRCUIT_CARD.new()
	card.show_identity({"fingerprint": "shown", "theme": "office"})
	var card_route := card.find_child("CircuitRoutePreview", true, false) as Control
	var drawn := {"identity_fingerprint": "shown", "points": PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.ONE])}
	card.land_route("earlier", drawn)
	var stale_ignored := (card_route.get("points") as PackedVector2Array).is_empty() and String(card_route.get("waiting_text")) == CIRCUIT_CARD.PREPARING
	card.land_route("shown", {})
	var failure_shown := String(card_route.get("waiting_text")) == CIRCUIT_CARD.FAILED
	card.land_route("shown", drawn)
	var route_drawn := (card_route.get("points") as PackedVector2Array).size() == 3
	card.free()
	if not stale_ignored or not failure_shown or not route_drawn:
		push_error("APP_SHELL_FOCUS_TEST FAIL: a circuit card ignores another circuit's route, says when its own preview fails, and draws it when it lands")
		quit(1)
		return
	var difficulty_picker := shell.find_child("Difficulty", true, false) as OptionButton
	if difficulty_picker == null:
		push_error("APP_SHELL_FOCUS_TEST FAIL: Quick Race should surface the shared difficulty picker")
		quit(1)
		return
	difficulty_picker.select(2)
	difficulty_picker.item_selected.emit(2)
	if app.save_data["difficulty"] != "clockwork":
		push_error("APP_SHELL_FOCUS_TEST FAIL: Quick Race difficulty should persist through update_setting")
		quit(1)
		return
	shell.call("go_back")
	await process_frame
	if String(shell.get("_screen")) != "title":
		push_error("APP_SHELL_FOCUS_TEST FAIL: Quick Race cancel should return to the title screen")
		quit(1)
		return
	var contextual_back := func() -> void:
		shell.call("show_map")
	shell.call("show_save_error", "Test save error", "Injected failure", func() -> void: pass, contextual_back)
	shell.call("go_back")
	await process_frame
	if String(shell.get("_screen")) != "map":
		push_error("APP_SHELL_FOCUS_TEST FAIL: save-error cancel should invoke its contextual back action")
		quit(1)
		return
	shell.call("_clear_content")
	shell.call("_add_section", "ACT 1", "REWARDS AND ACCESS NEVER CHANGE")
	await process_frame
	var metadata_label: Label
	for node: Node in shell.find_children("*", "Label", true, false):
		var label := node as Label
		if label and label.text == "REWARDS AND ACCESS NEVER CHANGE":
			metadata_label = label
			break
	if metadata_label == null or metadata_label.custom_minimum_size.x < 320.0 or metadata_label.autowrap_mode != TextServer.AUTOWRAP_OFF:
		push_error("APP_SHELL_FOCUS_TEST FAIL: section metadata should retain a readable horizontal column")
		quit(1)
		return
	shell.call("show_map", {}, 3)
	await process_frame
	await process_frame
	var completed_event := shell.find_child("Stop_office_last_light", true, false)
	var completed_text := String(completed_event.get("text")) if completed_event != null else ""
	if completed_event == null or not completed_text.contains("1ST · 10 PTS") or not completed_text.contains("MASTERY GOLD"):
		push_error("APP_SHELL_FOCUS_TEST FAIL: completed map events should retain championship finish and points alongside mastery status")
		quit(1)
		return
	for _step in 2:
		await _tap_action(&"ui_down")
	focus_owner = root.get_viewport().gui_get_focus_owner()
	if focus_owner == null or not String(focus_owner.get("text")).begins_with("Last Light"):
		push_error("APP_SHELL_FOCUS_TEST FAIL: the road should move focus to the office final")
		quit(1)
		return
	shell.call("show_map", {}, 2)
	await process_frame
	await process_frame
	var return_button := shell.find_child("ReturnToTitle", true, false) as Button
	var paper := shell.find_child("Stop_office_paper_trail", true, false) as Button
	if return_button == null or paper == null or paper.focus_neighbor_bottom == NodePath():
		push_error("APP_SHELL_FOCUS_TEST FAIL: the route menu should keep a return control and a road focus chain")
		quit(1)
		return
	var scroll := shell.get("_scroll") as ScrollContainer
	if scroll == null or scroll.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED or scroll.scroll_vertical != 0:
		push_error("APP_SHELL_FOCUS_TEST FAIL: release screens must not scroll")
		quit(1)
		return
	shell.call("show_briefing", "kitchen_crumb_rush")
	await process_frame
	await process_frame
	focus_owner = root.get_viewport().gui_get_focus_owner()
	if focus_owner == null or focus_owner.get("text") != "REPLAY EVENT" or scroll.scroll_vertical != 0:
		push_error("APP_SHELL_FOCUS_TEST FAIL: completed briefing should offer an immediate replay with the saved vehicle")
		quit(1)
		return
	mastery_button = shell.find_child("MasteryRun", true, false) as Button
	if mastery_button == null or mastery_button.disabled:
		push_error("APP_SHELL_FOCUS_TEST FAIL: completed briefing should expose a controller-focusable Mastery Run action")
		quit(1)
		return
	mastery_button.pressed.emit()
	if app.mastery_event != "kitchen_crumb_rush" or app.mastery_vehicle != "pinbolt":
		push_error("APP_SHELL_FOCUS_TEST FAIL: Mastery Run should launch the completed event with the selected saved car")
		quit(1)
		return
	for node: Node in shell.find_children("*", "Label", true, false):
		var label := node as Label
		if label and (label.text.contains("Inez rolls") or label.text.begins_with("Juniper:")):
			push_error("APP_SHELL_FOCUS_TEST FAIL: briefing should not render narrative filler")
			quit(1)
			return
	var fixed_screens: Array[Callable] = [
		func() -> void: shell.call("show_title"),
		func() -> void:
			app.save_read_only = true
			shell.call("show_title"),
		func() -> void:
			app.save_read_only = false
			shell.call("show_reset_confirmation"),
		func() -> void: shell.call("show_map", {}, 1),
		func() -> void:
			app.save_data["best_event_finishes"]["kitchen_crumb_rush"] = 0
			shell.call("show_map", {"points_gained": 10, "act_completed": true, "unlocked_vehicles": ["pinbolt"]}, 1),
		func() -> void: shell.call("show_map", {}, 2),
		func() -> void: shell.call("show_map", {}, 3),
		func() -> void: shell.call("show_quick_race", 1),
		func() -> void: shell.call("show_quick_race", 2),
		func() -> void: shell.call("show_quick_race", 3),
		func() -> void: shell.call("show_discovery"),
		func() -> void:
			app.save_data["completed_events"] = []
			shell.call("show_quick_race", 1),
		func() -> void: shell.call("show_briefing", "kitchen_crumb_rush"),
		func() -> void:
			app.save_data["best_event_finishes"]["kitchen_crumb_rush"] = 0
			shell.call("show_briefing", "kitchen_crumb_rush"),
		func() -> void: shell.call("show_vehicle_select", "kitchen_crumb_rush", false),
		func() -> void: shell.call("show_settings"),
		func() -> void: shell.call("show_credits"),
		func() -> void: shell.call("show_save_error", "Championship not saved", "The save file could not be written. Check available disk space and folder permissions.", func() -> void: pass, func() -> void: pass),
		func() -> void: shell.call("show_ending"),
	]
	for show_screen: Callable in fixed_screens:
		show_screen.call()
		await process_frame
		await process_frame
		var content := shell.get("_content") as VBoxContainer
		var footer := shell.get("_footer") as Label
		var viewport_bottom := root.get_viewport().get_visible_rect().end.y
		var content_bottom := content.get_global_rect().end.y if content else INF
		var scroll_bottom := scroll.get_global_rect().end.y
		var footer_bottom := footer.get_global_rect().end.y if footer else INF
		if (
			content == null
			or content.size.y > scroll.size.y + 1.0
			or content_bottom > scroll_bottom + 1.0
			or footer_bottom > viewport_bottom + 1.0
			or scroll.scroll_vertical != 0
		):
			push_error("APP_SHELL_FOCUS_TEST FAIL: %s must fit inside the fixed viewport (content=%.1f scroll=%.1f footer_bottom=%.1f viewport_bottom=%.1f)" % [String(shell.get("_screen")), content.size.y if content else -1.0, scroll.size.y, footer_bottom, viewport_bottom])
			quit(1)
			return
		for node: Node in shell.find_children("*", "Label", true, false):
			var label := node as Label
			if label.is_visible_in_tree() and not label.text.is_empty() and label.get_theme_font_size("font_size") < SKIN.TYPE_CAPTION:
				push_error("APP_SHELL_FOCUS_TEST FAIL: %s sets '%s' at %d px, under the %d px caption floor" % [String(shell.get("_screen")), label.text, label.get_theme_font_size("font_size"), SKIN.TYPE_CAPTION])
				quit(1)
				return
	var standings := shell.find_child("EndingStandings", true, false) as Control
	if standings == null or standings.get_child_count() != CATALOG.EVENTS.size() + 1:
		push_error("APP_SHELL_FOCUS_TEST FAIL: the ending lists every championship event under a header row")
		quit(1)
		return
	root.remove_child(shell)
	root.remove_child(app)
	shell.free()
	app.free()
	print("APP_SHELL_FOCUS_TEST PASS")
	quit(0)


func _tap_action(action: StringName) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	Input.parse_input_event(event)
	await process_frame
	event = event.duplicate()
	event.pressed = false
	Input.parse_input_event(event)
	await process_frame

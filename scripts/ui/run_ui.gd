extends RefCounted

const SKIN := preload("res://scripts/ui/motorsport_skin.gd")
const BUTTON_SCRIPT := preload("res://scripts/ui/motorsport_button.gd")
const MATERIALS := preload("res://scripts/ui/run_scene_materials.gd")
const IDENTITIES := preload("res://scripts/presentation/procedural_identity_library.gd")
const CATALOG := preload("res://data/championship/catalog.gd")
const ROOMS := {1: "Kitchen Counter", 2: "Workshop Bench", 3: "Office Desk"}
const TYPES := {
	"race": {"name": "Race", "cost": "wear", "copy": "Six cars on a rolled circuit.", "icon": preload("res://assets/ui/run_map/node_race.svg")},
	"rival": {"name": "Rival", "cost": "points or wear", "copy": "One on one, with contact. Win and their car is yours.", "icon": preload("res://assets/ui/run_map/node_rival.svg")},
	"bench": {"name": "Bench", "cost": "the visit", "copy": "Repair, fit a part, bank the haul or swap cars. One per visit.", "icon": preload("res://assets/ui/run_map/node_bench.svg")},
	"parts_van": {"name": "Parts van", "cost": "points", "copy": "Buy one part. Every part has a downside.", "icon": preload("res://assets/ui/run_map/node_parts_van.svg")},
	"lockup": {"name": "Lockup", "cost": "free", "copy": "A free car. No race.", "icon": preload("res://assets/ui/run_map/node_lockup.svg")},
	"errand": {"name": "Errand", "cost": "varies", "copy": "Someone wants a favour. Take the pay or a tune-up.", "icon": preload("res://assets/ui/run_map/node_errand.svg")},
	"act_rival": {"name": "Act rival", "cost": "the run", "copy": "The act's hardest drivers. Win to clear the act.", "icon": preload("res://assets/ui/run_map/node_boss.svg")},
}
## What the board's confirm button says for each kind of stop.
const GO_LABELS := {
	"race": "RACE", "rival": "DUEL", "act_rival": "RACE THE ACT RIVAL", "bench": "GO TO THE BENCH",
	"parts_van": "GO TO THE VAN", "lockup": "GO TO THE LOCKUP", "errand": "TAKE THE ERRAND",
}
const BOARD_CONTROLS := "CLICK OR MOVE TO A STOP TO SEE IT · CLICK IT AGAIN, ENTER OR A TO GO"
const NIGHT_WON := "You took the circuit before sunrise."
const NIGHT_LOST := "Cars won tonight are in Quick Race."
## Seconds a changed count ticks, holds its difference, and fades it.
const TICK_TIME := 0.6
const FLASH_HOLD := 0.9
const FLASH_FADE := 0.5
## Seconds between staggered entries, and each one's fade.
const STAGGER := 0.035
const STAGGER_TIME := 0.16
const ENTRANCE_OFFSET := Vector2(-18.0, 0.0)
const ENTRANCE_TIME := 0.18
const ENTRANCE_FADE_TIME := 0.16
## Where a won car came from, as the garage and the run's car offer say it.
const ORIGIN_COPY := {"rival": "WON IN A DUEL · ACT {act}", "lockup": "FOUND IN A LOCKUP · ACT {act}", "steam": "IN YOUR STEAM INVENTORY"}
## The right-hand card of a run screen: the map, or a stop's parts.
const CARD_SIZE := Vector2(520, 516)
const PART_BUTTON_HEIGHT := 92.0
## A stop screen: the run ticket pinned in the top-left corner, the stop's
## heading under it, and its actions in one footer slot along the bottom.
const TICKET_SIZE := Vector2(360, 120)
const TICKET_PADDING := 12
const TICKET_FRAME := 5
const TICKET_FRAME_COLOR := Color("806446")
const TICKET_CAR_WIDTH := 56.0
const STOP_HEADER_WIDTH := 420.0
const STOP_BODY_HEIGHT := 568.0
const FOOTER_HEIGHT := 52.0
const FOOTER_PRIMARY_HEIGHT := 60.0
const FOOTER_PRIMARY_WIDTH := 300.0
const FOOTER_WIDTH := 160.0
const CURRENT_RING := preload("res://assets/ui/run_map/ring_current.svg")
## Marks a caption (a key, state or metadata line) so a surface can quiet it.
const CAPTION := &"run_caption"


## Text on a run screen. `display` sets it in the skin's bold face.
static func label(text: String, font_size: int = SKIN.TYPE_BODY, color: Color = SKIN.CREAM, display: bool = false) -> Label:
	var result := Label.new()
	result.text = text
	result.add_theme_font_override("font", SKIN.display_font() if display else ThemeDB.fallback_font)
	result.add_theme_font_size_override("font_size", font_size)
	result.add_theme_color_override("font_color", color)
	result.add_theme_constant_override("outline_size", 0)
	result.add_theme_constant_override("shadow_outline_size", 0)
	result.add_theme_color_override("font_shadow_color", Color.TRANSPARENT)
	return result


## A caption: the type scale's smallest size, in the bold face.
static func caption(text: String, color: Color = SKIN.CREAM_DIM) -> Label:
	var result := label(text, SKIN.TYPE_CAPTION, color, true)
	result.set_meta(CAPTION, true)
	return result


static func spacer(parent: Node, height: float) -> void:
	var space := Control.new()
	space.custom_minimum_size.y = height
	space.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(space)


static func divider(parent: Node) -> void:
	var line := ColorRect.new()
	line.color = SKIN.CHALK_RULE
	line.custom_minimum_size.y = 1
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(line)


static func icon(kind: String, extent: float = 28.0) -> TextureRect:
	var image := TextureRect.new()
	image.texture = TYPES[kind]["icon"] as Texture2D
	image.custom_minimum_size = Vector2.ONE * extent
	image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return image


## What the run's stats showed, to animate what changed next time.
static func stats_snapshot(session: RunSession) -> Dictionary:
	return {
		"seed": session.run_seed,
		"POINTS": session.run_points,
		"OWNED": session.owned_cars.size(),
		"PARTS": session.parts_held.size(),
		"car": session.current_car_id,
		"wear": session.run_state.get_car_wear(session.current_car_id) if session.run_state != null else "",
	}


## The run's points, cars, parts and current car. Against `previous` (the last
## snapshot shown, same night), changed counts tick to their new value with
## the difference beside them, and a changed car or wear flashes. `compact`
## sets them on the run ticket's single block, without rules or the car caption.
static func stats(host: VBoxContainer, session: RunSession, previous: Dictionary = {}, reduced_motion: bool = true, compact: bool = false) -> void:
	var now := stats_snapshot(session)
	var animate := not reduced_motion and int(previous.get("seed", -1)) == session.run_seed
	var parent := VBoxContainer.new()
	parent.add_theme_constant_override("separation", 2 if compact else 4)
	host.add_child(parent)
	if not compact:
		divider(parent)
		spacer(parent, 4)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", SKIN.SPACE_5 if compact else 38)
	parent.add_child(row)
	for key: String in ["POINTS", "OWNED", "PARTS"]:
		var column := VBoxContainer.new()
		column.add_theme_constant_override("separation", 0 if compact else 4)
		row.add_child(column)
		column.add_child(caption(key))
		var value_row := HBoxContainer.new()
		value_row.add_theme_constant_override("separation", 8)
		column.add_child(value_row)
		var value := label(str(now[key]), SKIN.TYPE_SUBHEAD if compact else SKIN.TYPE_HEADING, SKIN.CREAM, compact)
		value_row.add_child(value)
		if animate and int(previous.get(key, now[key])) != int(now[key]):
			_tick(value, value_row, int(previous[key]), int(now[key]))
	if not compact:
		spacer(parent, 6)
		parent.add_child(caption("CURRENT CAR"))
	var wear := "?"
	if session.run_state != null:
		wear = session.run_state.get_car_wear(session.current_car_id)
	var car_line := label("%s · %s" % [car_name(session.current_car_id), wear], SKIN.TYPE_LABEL if compact else SKIN.TYPE_BODY)
	car_line.name = "RunCarLine"
	if compact:
		car_line.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	parent.add_child(car_line)
	if animate and (previous.get("wear") != now["wear"] or previous.get("car") != now["car"]):
		car_line.add_theme_color_override("font_color", SKIN.ACTION)
		var flash := car_line.create_tween()
		flash.tween_interval(FLASH_HOLD)
		flash.tween_method(func(at: float) -> void: car_line.add_theme_color_override("font_color", SKIN.ACTION.lerp(SKIN.CREAM, at)), 0.0, 1.0, FLASH_FADE)
	var fitted := session.fitted_parts(session.current_car_id).map(func(part: Dictionary) -> String: return RunParts.part_name(part))
	if not fitted.is_empty():
		var fitted_line := caption("FITTED · %s" % ", ".join(PackedStringArray(fitted)).to_upper())
		if compact:
			fitted_line.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		else:
			fitted_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		parent.add_child(fitted_line)
		_fitted_entrance(fitted_line, reduced_motion)
	if not compact:
		spacer(parent, 6)
		divider(parent)


## The run's ticket on a stop: its counts, its car and the car's sprite on a
## chalk card of one fixed size, pinned in the same corner on every stop.
static func ticket(session: RunSession, previous: Dictionary = {}, reduced_motion: bool = true) -> PanelContainer:
	var card := PanelContainer.new()
	card.name = "RunTicket"
	card.custom_minimum_size = TICKET_SIZE
	card.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	card.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	card.clip_contents = true
	var style := StyleBoxFlat.new()
	style.bg_color = SKIN.SURFACE_CHALK
	style.border_color = TICKET_FRAME_COLOR
	style.set_border_width_all(TICKET_FRAME)
	style.set_content_margin_all(TICKET_PADDING)
	card.add_theme_stylebox_override("panel", style)
	MATERIALS.finish_panel(card, true)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", SKIN.SPACE_3)
	card.add_child(row)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(column)
	stats(column, session, previous, reduced_motion, true)
	var car := TextureRect.new()
	car.name = "RunTicketCar"
	car.texture = IDENTITIES.car_texture(session.current_car_id)
	car.custom_minimum_size.x = TICKET_CAR_WIDTH
	car.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	car.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	car.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	car.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(car)
	return card


## A stop's 40 px heading, in the skin's display face.
static func stop_title(text: String) -> Label:
	var title := SKIN.style_label(Label.new(), SKIN.TYPE_TITLE, SKIN.CREAM, true)
	title.name = "RunStopTitle"
	title.text = text
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return title


## Sizes an action for the stop footer: every plate at least FOOTER_HEIGHT,
## and the primary one the largest control on the screen.
static func footer_action(button: Button, primary: bool) -> void:
	button.custom_minimum_size = Vector2(FOOTER_PRIMARY_WIDTH, FOOTER_PRIMARY_HEIGHT) if primary else Vector2(FOOTER_WIDTH, FOOTER_HEIGHT)
	button.size_flags_vertical = Control.SIZE_SHRINK_END
	button.add_theme_font_size_override("font_size", SKIN.TYPE_SUBHEAD if primary else SKIN.TYPE_BODY)


## A card of parts under a header: returns the card and the list to fill. The
## list scrolls to the focused part when the pile outgrows the card.
static func parts_card(header: String) -> Array[Control]:
	var card := PanelContainer.new()
	card.custom_minimum_size = CARD_SIZE
	card.add_theme_stylebox_override("panel", SKIN.card_style(SKIN.SURFACE_PAPER, 22.0))
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 14)
	card.add_child(column)
	column.add_child(caption(header, SKIN.INK))
	var scroll := ScrollContainer.new()
	scroll.follow_focus = true
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 8)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	return [card, list]


## A part as one button: its title, then what it gives and what it takes.
static func part_button(part: Dictionary, title: String, disabled: bool) -> Button:
	var button := action("", false, disabled)
	button.custom_minimum_size.y = PART_BUTTON_HEIGHT
	var lines := VBoxContainer.new()
	lines.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	lines.offset_left = 18
	lines.offset_right = -18
	lines.alignment = BoxContainer.ALIGNMENT_CENTER
	lines.add_theme_constant_override("separation", 4)
	lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lines.modulate.a = 0.45 if disabled else 1.0
	button.add_child(lines)
	for line: Label in [label(title, SKIN.TYPE_BODY, SKIN.INK), label("+ " + RunParts.upside_copy(part), SKIN.TYPE_LABEL, SKIN.UP_ON_CARD), label("− " + RunParts.downside_copy(part), SKIN.TYPE_LABEL, SKIN.DOWN_ON_CARD)]:
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lines.add_child(line)
	return button


## Counts a value from `from` to `to`, with the difference floating beside it.
static func _tick(value: Label, row: HBoxContainer, from: int, to: int) -> void:
	var delta := label(("+%d" if to > from else "%d") % (to - from), SKIN.TYPE_BODY, SKIN.UP_ON_DARK if to > from else SKIN.DOWN_ON_DARK, true)
	row.add_child(delta)
	var tween := value.create_tween()
	tween.tween_method(func(at: float) -> void: value.text = str(roundi(lerpf(from, to, at))), 0.0, 1.0, TICK_TIME)
	tween.tween_interval(FLASH_HOLD)
	tween.tween_property(delta, "modulate:a", 0.0, FLASH_FADE)


## What a stop pays and costs, as label/value rows; race-type stops name their
## circuit.
static func stop_facts(kind: String, session: RunSession, circuit: Dictionary, stop_id: String = "") -> Array:
	var rows: Array = []
	var stop := session.current_map.get_node(stop_id) if not stop_id.is_empty() else session.current_node()
	if kind == "race" and int(stop.get("row", -1)) == 0:
		rows.append(["STOP", "OPENING RACE"])
	if not circuit.is_empty():
		rows.append(["CIRCUIT", "%s · %s" % [String(circuit.get("display_name", "")), "reverse" if bool(circuit.get("reverse", false)) else "forward"]])
		if circuit.has("authored_route"):
			rows.append(["LENGTH", String(circuit.get("length_tier", "standard"))])
	var pays := PackedStringArray()
	for place: int in RunSession.RUN_POINTS_BY_FINISH:
		pays.append(str(RunSession.RUN_POINTS_BY_FINISH[place]))
	match kind:
		"race":
			rows.append(["FIELD", "%d cars" % RunSession.RUN_POINTS_BY_FINISH.size()])
			rows.append(["PAYS", "%s points, 1st to last" % " · ".join(pays)])
			rows.append(["COSTS", "wear at finish %d+ or DNF" % App.RUN_CRASH_FINISH_POSITION])
		"rival":
			rows.append(["FIELD", "one on one, contact"])
			rows.append(["WIN", "their car"])
			rows.append(["LOSE", "%d points; pay what you have, plus wear if short" % RunSession.RIVAL_LOSS_POINTS_COST])
			var wear := session.run_state.get_car_wear(session.current_car_id)
			if session.tow_count == 0 and session.run_points < RunSession.RIVAL_LOSS_POINTS_COST and RunState.is_worn_out(RunState.advance_wear(wear, RunSession.RIVAL_LOSS_SEVERITY)):
				rows.append(["RISK", "A LOSS CAN END THE NIGHT"])
		"act_rival":
			rows.append(["FIELD", "%d cars, hardest drivers" % RunSession.RUN_POINTS_BY_FINISH.size()])
			rows.append(["WIN", "act %d" % (session.current_map.act + 1) if session.current_map.act < RunSession.FINAL_ACT else "the night"])
			rows.append(["LOSE", "the run"])
		"bench":
			rows.append(["REPAIR", "restore to clean"])
			rows.append(["OR FIT", "one of your %d parts" % session.parts_held.size() if not session.parts_held.is_empty() else "no parts held"])
		"parts_van":
			rows.append(["STOCK", "%d parts, one sale" % RunParts.VAN_STOCK])
			rows.append(["YOU HAVE", "%d points" % session.run_points])
		"lockup":
			rows.append(["GIVES", "a free car"])
		"errand":
			rows.append(["CHOICE", "%d points or a tune-up" % RunSession.ERRAND_PAY_POINTS])
			var steps := session.errand_tune_steps()
			rows.append(["TUNE-UP", String(TranslationServer.translate_plural("repair up to %d wear level", "repair up to %d wear levels", steps)) % steps])
	return rows


static func facts(rows: Array) -> GridContainer:
	var grid := GridContainer.new()
	grid.name = "StopFacts"
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 18)
	grid.add_theme_constant_override("v_separation", 4)
	for row: Array in rows:
		grid.add_child(caption(String(row[0])))
		var value := label(String(row[1]))
		value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(value)
	return grid


static func _fitted_entrance(summary: Label, reduced_motion: bool) -> void:
	if reduced_motion or not summary.is_inside_tree():
		return
	summary.modulate.a = 0.0
	var tree := summary.get_tree()
	# Wrapped text can trigger a second container layout pass.
	await tree.process_frame
	await tree.process_frame
	if is_instance_valid(summary) and summary.is_inside_tree():
		slide_in(summary, false)


## Run-screen entrance, after containers have placed the control at rest.
static func slide_in(control: Control, reduced_motion: bool) -> Tween:
	if reduced_motion:
		control.modulate = Color.WHITE
		return null
	var resting_position := control.position
	control.position = resting_position + ENTRANCE_OFFSET
	control.modulate = Color(1.0, 1.0, 1.0, 0.0)
	var tween := control.create_tween().set_parallel(true)
	tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(control, "position", resting_position, ENTRANCE_TIME)
	tween.tween_property(control, "modulate:a", 1.0, ENTRANCE_FADE_TIME)
	return tween


## Fades and lifts controls in one after another; nothing moves with reduced motion.
static func stagger_in(controls: Array, reduced_motion: bool) -> void:
	if reduced_motion:
		return
	var index := 0
	for node: Variant in controls:
		var control := node as Control
		if control == null or not control.is_inside_tree():
			continue
		control.modulate.a = 0.0
		var tween := control.create_tween().set_parallel(true).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tween.tween_property(control, "modulate:a", 1.0, STAGGER_TIME).set_delay(STAGGER * index)
		index += 1


## The tape on a garage card for a car that was won or dropped.
const SHELF_MARKS := {"rival": "WON", "lockup": "WON", "steam": "STEAM"}
const STEAM_DROP_LINE := "STEAM DROP · %s"
## Seconds the Steam drop banner slides in, holds and fades.
const BANNER_IN := 0.25
const BANNER_HOLD := 3.5
const BANNER_OUT := 0.6


## Where a won car came from, or "" for a car that was not won.
static func origin_line(vehicle: Dictionary) -> String:
	return String(ORIGIN_COPY.get(String(vehicle.get("won_from", "")), "")).format({"act": int(vehicle.get("act", 1))})


## A car's display name (generated cars have their own), never its id.
static func car_name(vehicle_id: String) -> String:
	return String(CATALOG.get_vehicle(vehicle_id).get("name", vehicle_id))


## A run screen's button: the skin's plate, as on the title.
static func action(text: String, primary: bool = false, disabled: bool = false) -> Button:
	var button := BUTTON_SCRIPT.new() as Button
	button.text = text
	button.disabled = disabled
	button.focus_mode = Control.FOCUS_NONE if disabled else Control.FOCUS_ALL
	button.custom_minimum_size.y = SKIN.PLATE_SIZE
	button.add_theme_font_size_override("font_size", SKIN.TYPE_BODY)
	SKIN.apply_button(button, primary)
	return button


static func marker(kind: String, current: bool, interactive: bool) -> Button:
	var button := Button.new()
	button.icon = TYPES[kind]["icon"] as Texture2D
	button.expand_icon = true
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.add_theme_constant_override("icon_max_width", 28)
	button.custom_minimum_size = Vector2(38, 38)
	button.size = button.custom_minimum_size
	button.flat = true
	button.disabled = not interactive
	button.add_theme_color_override("icon_normal_color", Color.WHITE)
	button.add_theme_color_override("icon_disabled_color", Color.WHITE if current else Color(0.85, 0.85, 0.85, 0.75))
	button.add_theme_color_override("icon_hover_color", Color.WHITE)
	button.add_theme_color_override("icon_focus_color", Color.WHITE)
	button.add_theme_color_override("icon_pressed_color", Color.WHITE)
	for state: String in ["normal", "disabled", "hover", "pressed", "focus"]:
		var style := StyleBoxFlat.new()
		style.bg_color = Color.TRANSPARENT
		style.set_corner_radius_all(19)
		style.set_content_margin_all(5)
		if state in ["hover", "pressed", "focus"]:
			style.bg_color = Color(SKIN.FOCUS, 0.08)
			# The map draws the picked stop's ring; focus adds none of its own.
			style.border_color = SKIN.CREAM_DIM
			style.set_border_width_all(0 if state == "focus" else 1)
		button.add_theme_stylebox_override(state, style)
	return button


static func legend(map: RunMap) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "RunLegend"
	row.add_theme_constant_override("separation", 18)
	var present: Dictionary = {}
	for node: Dictionary in map.nodes.values():
		present[String(node["type"])] = true
	for kind: String in TYPES:
		if not present.has(kind):
			continue
		var item := HBoxContainer.new()
		item.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		item.add_theme_constant_override("separation", 8)
		item.tooltip_text = String(TYPES[kind]["copy"])
		row.add_child(item)
		item.add_child(icon(kind, 24))
		var text := VBoxContainer.new()
		text.add_theme_constant_override("separation", 1)
		item.add_child(text)
		text.add_child(label(String(TYPES[kind]["name"]), SKIN.TYPE_LABEL))
		text.add_child(label(String(TYPES[kind]["cost"]), SKIN.TYPE_CAPTION, SKIN.CREAM_DIM))
	return row

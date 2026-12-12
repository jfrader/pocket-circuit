extends VBoxContainer
## A generated circuit as the player is about to race it: its real route on
## graph paper over a sticker card of its facts. Quick Race, Quick Strip and
## Circuit Discovery show it beside their controls.

const SKIN := preload("res://scripts/ui/motorsport_skin.gd")
const RUN_UI := preload("res://scripts/ui/run_ui.gd")
const RUN_BOARD_SCENE := preload("res://scripts/ui/run_board_scene.gd")
const PREVIEW_CONTROL := preload("res://scripts/ui/circuit_preview_control.gd")
const RULES := preload("res://scripts/race/generated_circuit_rules.gd")
const PREPARING := "PREPARING ROUTE PREVIEW…"
const FAILED := "PREVIEW FAILED"
## How long the card must keep one circuit before it queues that route's job,
## so stepping through entries or seeds does not queue a job per step.
const ROUTE_SETTLE_SEC := 0.25

## The fingerprint of the circuit on the card; a preview for another is stale.
var fingerprint := ""
var _identity: Dictionary = {}
var _preview: CircuitPreviewControl
var _facts_card: PanelContainer
var _facts: VBoxContainer


func _init() -> void:
	name = "CircuitCard"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", SKIN.SPACE_4)
	_preview = PREVIEW_CONTROL.new() as CircuitPreviewControl
	_preview.name = "CircuitRoutePreview"
	_preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_preview)
	_facts_card = PanelContainer.new()
	_facts_card.name = "CircuitFacts"
	_facts_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_facts_card.add_theme_stylebox_override("panel", SKIN.card_style(SKIN.SURFACE_CARD, SKIN.SPACE_4))
	add_child(_facts_card)
	_facts = VBoxContainer.new()
	_facts.add_theme_constant_override("separation", SKIN.SPACE_2)
	_facts_card.add_child(_facts)


## Shows a circuit's facts at once; its route follows in load_route or
## land_route. A title names the circuit when nothing beside the card does;
## `extra_facts` rows follow the circuit's own. `vehicle_id` parks that car on the start line.
func show_identity(identity: Dictionary, title: String = "", extra_facts: Array = [], vehicle_id: String = "") -> void:
	fingerprint = String(identity.get("fingerprint", ""))
	_identity = identity.duplicate(true)
	_preview.waiting_text = PREPARING
	_preview.rooms = rooms_of(identity)
	_preview.vehicle_id = vehicle_id
	_preview.set_preview({})
	for child: Node in _facts.get_children():
		_facts.remove_child(child)
		child.queue_free()
	if not title.is_empty():
		var heading := RUN_UI.label(title, SKIN.TYPE_SUBHEAD, SKIN.INK, true)
		heading.name = "CircuitTitle"
		heading.clip_text = true
		heading.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_facts.add_child(heading)
	_facts.add_child(RUN_UI.facts(facts_for(identity) + extra_facts))
	RUN_BOARD_SCENE.ink_labels(_facts)
	RUN_BOARD_SCENE.quiet_captions(_facts, SKIN.INK_SOFT)
	_facts_card.show()


## Fetches the shown circuit's route once the card has kept it for a moment.
func load_route(app: Node) -> void:
	var requested := fingerprint
	await get_tree().create_timer(ROUTE_SETTLE_SEC).timeout
	if not is_inside_tree() or requested != fingerprint:
		return
	var preview: Dictionary = await app.call("prepare_circuit_preview", _identity)
	if is_instance_valid(self):
		land_route(requested, preview)


## Lands the preview requested for `requested`: drawn when it belongs to the
## circuit still on the card, a failure line when that circuit's job failed,
## ignored once the card shows another circuit.
func land_route(requested: String, preview: Dictionary) -> void:
	if requested != fingerprint:
		return
	if String(preview.get("identity_fingerprint", "")) == fingerprint:
		_preview.set_preview(preview)
	else:
		_preview.waiting_text = FAILED
		_preview.set_preview({})


## No circuit yet: the graph paper with one line saying how to get one.
func show_empty(text: String) -> void:
	fingerprint = ""
	_identity = {}
	_preview.waiting_text = text
	_preview.rooms = []
	_preview.vehicle_id = ""
	_preview.set_preview({})
	_facts_card.hide()


static func rooms_of(identity: Dictionary) -> PackedStringArray:
	var rooms := PackedStringArray([String(identity.get("theme", ""))])
	if String(identity.get("route_shape", "circuit")) == "strip":
		rooms.append(String(identity.get("theme_b", "")))
	return rooms


static func facts_for(identity: Dictionary) -> Array:
	var strip := String(identity.get("route_shape", "circuit")) == "strip"
	var rooms := " → ".join(PackedStringArray(Array(rooms_of(identity)).map(func(room: String) -> String: return room.capitalize())))
	var length: Dictionary = RULES.length_profile(String(identity.get("length_tier", RULES.DEFAULT_LENGTH_TIER)))
	var rows: Array = [["ROOMS", rooms], ["LENGTH", String(length.get("label", ""))]]
	var setting := String(identity.get("story_id", ""))
	if not setting.is_empty():
		rows.append(["SETTING", setting.capitalize()])
	if not strip:
		rows.append(["DIRECTION", "reverse" if bool(identity.get("reverse", false)) else "forward"])
	var hazards := int((identity.get("danger_profile", {}) as Dictionary).get("obstacle_count", 0))
	if hazards > 0:
		rows.append(["HAZARDS", "up to %d" % hazards])
	return rows

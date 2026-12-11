extends PanelContainer
## A race's result as a sticker card, the pause card's family: the outcome as
## the headline, the field as a table with the player's row on a yellow band,
## then quiet notes, the save state and the actions.
##
## `present` takes a view: `headline` (the place, or a strip's outcome), `won`,
## `title`, `explanation`, `rows` ({position, driver, car, time, player}),
## `notes`, `status` and `unsaved`.

const SKIN := preload("res://scripts/ui/motorsport_skin.gd")
const RESULTS_TABLE := preload("res://scripts/ui/results_table.gd")
const CONTENT_WIDTH := 640.0
const COLUMNS: Array[Dictionary] = [
	{"title": "POS", "width": 44.0},
	{"title": "DRIVER", "width": 0.0},
	{"title": "CAR", "width": 176.0},
	{"title": "TIME", "width": 96.0},
]

## The card's action row; the race scene adds its buttons here.
var actions: HBoxContainer
var _headline: Label
var _title: Label
var _explanation: Label
var _table: RESULTS_TABLE
var _notes: VBoxContainer
var _status: Label


func _init() -> void:
	add_theme_stylebox_override("panel", SKIN.card_style(SKIN.SURFACE_CARD, SKIN.SPACE_6))
	var column := VBoxContainer.new()
	column.custom_minimum_size.x = CONTENT_WIDTH
	column.add_theme_constant_override("separation", SKIN.SPACE_3)
	add_child(column)
	column.add_child(SKIN.flag_strip())
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", SKIN.SPACE_5)
	column.add_child(header)
	_headline = _label(SKIN.TYPE_DISPLAY, SKIN.INK, true)
	_headline.name = "ResultsHeadline"
	_headline.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(_headline)
	var titles := VBoxContainer.new()
	titles.alignment = BoxContainer.ALIGNMENT_CENTER
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(titles)
	_title = _label(SKIN.TYPE_HEADING, SKIN.INK, true)
	_title.name = "ResultsTitle"
	titles.add_child(_title)
	_explanation = _label(SKIN.TYPE_LABEL, SKIN.ACCENT_ON_CARD, true)
	_explanation.name = "ResultsExplanation"
	_explanation.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	titles.add_child(_explanation)
	_table = RESULTS_TABLE.new(COLUMNS)
	_table.name = "ResultsTable"
	column.add_child(_table)
	_notes = VBoxContainer.new()
	_notes.name = "ResultsNotes"
	_notes.add_theme_constant_override("separation", SKIN.SPACE_1)
	column.add_child(_notes)
	_status = _label(SKIN.TYPE_LABEL, SKIN.INK_SOFT, true)
	_status.name = "ResultsStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_status)
	actions = HBoxContainer.new()
	actions.name = "ResultsActions"
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", SKIN.SPACE_5)
	column.add_child(actions)


func present(view: Dictionary) -> void:
	var headline := String(view.get("headline", ""))
	_headline.text = headline
	_headline.visible = not headline.is_empty()
	if bool(view.get("won", false)):
		_headline.add_theme_stylebox_override("normal", SKIN.tape_style(SKIN.YELLOW))
		_headline.add_theme_color_override("font_color", SKIN.INK)
	else:
		_headline.remove_theme_stylebox_override("normal")
		_headline.add_theme_color_override("font_color", SKIN.ACCENT_ON_CARD)
	_show_text(_title, String(view.get("title", "")))
	_show_text(_explanation, String(view.get("explanation", "")))
	_fill_table(view.get("rows", []))
	for note: Node in _notes.get_children():
		_notes.remove_child(note)
		note.queue_free()
	for line: String in view.get("notes", []):
		var note := _label(SKIN.TYPE_BODY, SKIN.INK, true)
		note.text = line
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_notes.add_child(note)
	_notes.visible = _notes.get_child_count() > 0
	_show_text(_status, String(view.get("status", "")))
	_status.add_theme_color_override("font_color", SKIN.DOWN_ON_CARD if bool(view.get("unsaved", false)) else SKIN.INK_SOFT)


func _fill_table(rows: Array) -> void:
	var table_rows: Array[Dictionary] = []
	for result: Dictionary in rows:
		var player := bool(result.get("player", false))
		table_rows.append({
			"cells": [str(result["position"]), String(result["driver"]), String(result["car"]), String(result["time"])],
			"highlight": player,
			"name": "ResultsPlayerRow" if player else "ResultsRow%d" % int(result["position"]),
		})
	_table.fill(table_rows)


func _label(font_size: int, color: Color, display: bool) -> Label:
	var label := SKIN.style_label(Label.new(), font_size, color, display)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _show_text(label: Label, text: String) -> void:
	label.text = text
	label.visible = not text.is_empty()

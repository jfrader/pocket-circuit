extends VBoxContainer
## A table on a sticker card: a caption header row, then body rows whose
## highlighted row sits on the yellow band. The race results card and the
## shell's standings and records share it, so every table reads the same.
##
## Columns are {title, width}: width 0 expands, the first and last columns set
## in tabular figures and the last aligns right. A row is {cells, highlight,
## name}.

const SKIN := preload("res://scripts/ui/motorsport_skin.gd")

var columns: Array[Dictionary] = []
var body_size := SKIN.TYPE_BODY


func _init(table_columns: Array[Dictionary] = [], row_font_size: int = SKIN.TYPE_BODY) -> void:
	columns = table_columns
	body_size = row_font_size
	add_theme_constant_override("separation", 2)


func fill(rows: Array) -> void:
	for row: Node in get_children():
		remove_child(row)
		row.queue_free()
	visible = not rows.is_empty()
	if rows.is_empty():
		return
	var titles: Array = []
	for column: Dictionary in columns:
		titles.append(String(column.get("title", "")))
	add_child(_row(titles, false, SKIN.TYPE_CAPTION, SKIN.INK_SOFT))
	for entry: Dictionary in rows:
		var highlight := bool(entry.get("highlight", false))
		var row := _row(entry["cells"], highlight, body_size, SKIN.INK)
		if entry.has("name"):
			row.name = String(entry["name"])
		add_child(row)


## One table row. Every row has the same insets, so the columns line up
## whether or not it carries the band.
func _row(cells: Array, highlight: bool, font_size: int, color: Color) -> PanelContainer:
	var band := StyleBoxFlat.new()
	band.bg_color = SKIN.YELLOW
	band.draw_center = highlight
	band.set_corner_radius_all(SKIN.RADIUS_CHIP)
	band.content_margin_left = SKIN.SPACE_3
	band.content_margin_right = SKIN.SPACE_3
	band.content_margin_top = SKIN.SPACE_1
	band.content_margin_bottom = SKIN.SPACE_1
	var row := PanelContainer.new()
	row.add_theme_stylebox_override("panel", band)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", SKIN.SPACE_3)
	row.add_child(line)
	for index: int in cells.size():
		var width := float(columns[index].get("width", 0.0))
		var cell := SKIN.style_label(Label.new(), font_size, color, highlight or font_size == SKIN.TYPE_CAPTION)
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.text = String(cells[index])
		cell.custom_minimum_size.x = width
		cell.clip_text = true
		cell.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		if width == 0.0:
			cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if index == 0 or index == cells.size() - 1:
			cell.add_theme_font_override("font", SKIN.figures_font())
		if index == cells.size() - 1:
			cell.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		line.add_child(cell)
	return row

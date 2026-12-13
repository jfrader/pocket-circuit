extends RefCounted

const SKIN := preload("res://scripts/ui/motorsport_skin.gd")
const SAVE_STORE := preload("res://scripts/persistence/save_store.gd")
const THREAD_SUPPORT := preload("res://scripts/utilities/thread_support.gd")
const AUDIO: Array[Dictionary] = [
	{"id": "master_volume", "label": "Master"},
	{"id": "music_volume", "label": "Music"},
	{"id": "sfx_volume", "label": "SFX"},
	{"id": "engine_volume", "label": "Engine", "fallback": "sfx_volume"},
	{"id": "tyre_volume", "label": "Tyres", "fallback": "sfx_volume"},
]
const COMFORT: Array[Dictionary] = [
	{"id": "reduced_camera_shake", "label": "Reduced camera shake", "name": "ReducedCameraShake"},
	{"id": "reduced_motion", "label": "Reduced motion", "name": "ReducedMotion"},
]
const FULLSCREEN := {"id": "fullscreen", "label": "Fullscreen", "name": "Fullscreen"}
const VOLUME_MIN := 0.0
const VOLUME_MAX := 100.0
const VOLUME_STEP := 1.0
const VOLUME_SCALE := 100.0

static var _defaults: Dictionary = SAVE_STORE.new().default_data()


static func value(settings: Dictionary, definition: Dictionary) -> Variant:
	var id := String(definition["id"])
	var fallback := String(definition.get("fallback", id))
	return settings.get(id, settings.get(fallback, _defaults[id]))


## Surface options only describe layout and styling; values always use App's store.
static func add_audio(parent: Control, settings: Dictionary, update: Callable, layout: Dictionary) -> Array[HSlider]:
	var controls: Array[HSlider] = []
	for definition: Dictionary in AUDIO:
		var id := String(definition["id"])
		var row := HBoxContainer.new()
		if layout.has("separation"):
			row.add_theme_constant_override("separation", int(layout["separation"]))
		var label := SKIN.style_label(Label.new(), 18, layout["color"], true)
		label.text = String(definition["label"])
		label.custom_minimum_size = Vector2(float(layout["label_width"]), 0)
		label.autowrap_mode = int(layout.get("wrap", TextServer.AUTOWRAP_OFF))
		row.add_child(label)
		var slider := HSlider.new()
		slider.name = String(layout.get("prefix", "")) + "Setting_" + id
		slider.set_meta("setting_id", id)
		slider.custom_minimum_size = layout["slider_size"]
		if bool(layout.get("expand", false)):
			slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.min_value = VOLUME_MIN
		slider.max_value = VOLUME_MAX
		slider.step = VOLUME_STEP
		slider.value = float(value(settings, definition)) * VOLUME_SCALE
		if THREAD_SUPPORT.web():
			# A drag is one save. Keyboard adjustments still save individually.
			slider.drag_started.connect(func() -> void: slider.set_meta(&"dragging", true))
			slider.drag_ended.connect(func(changed: bool) -> void:
				slider.remove_meta(&"dragging")
				if changed:
					await update.call(id, slider.value / VOLUME_SCALE))
		slider.value_changed.connect(func(new_value: float) -> void:
			if not slider.has_meta(&"dragging"):
				await update.call(id, new_value / VOLUME_SCALE))
		row.add_child(slider)
		parent.add_child(row)
		controls.append(slider)
	return controls


static func add_toggle(parent: Control, settings: Dictionary, definition: Dictionary, update: Callable, prefix: String = "", minimum_height: float = 0.0) -> CheckButton:
	var id := String(definition["id"])
	var toggle := CheckButton.new()
	toggle.name = prefix + String(definition["name"])
	toggle.set_meta("setting_id", id)
	toggle.text = String(definition["label"])
	toggle.custom_minimum_size.y = minimum_height
	toggle.button_pressed = bool(value(settings, definition))
	toggle.toggled.connect(func(enabled: bool) -> void: await update.call(id, enabled))
	parent.add_child(toggle)
	return toggle

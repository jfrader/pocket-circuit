extends Control

signal confirmed(acknowledgement: Dictionary)

var action_store: Node
var action_root: Control
var play_confirm: Callable
var confirmation_pending := false


func finish_confirmation(button: Button, action_pattern: String, animate: Callable, acknowledgement: Dictionary = {}) -> void:
	if confirmation_pending or not is_instance_valid(button):
		return
	confirmation_pending = true
	for action: Node in action_root.find_children(action_pattern, "Button", true, false):
		(action as Button).disabled = true
	var duration := float(animate.call())
	if duration > 0.0:
		await get_tree().create_timer(duration).timeout
	if is_instance_valid(self) and is_inside_tree():
		confirmed.emit(acknowledgement)

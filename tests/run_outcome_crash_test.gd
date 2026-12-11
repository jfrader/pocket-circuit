extends SceneTree


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var output: Array = []
	var result := OS.execute("python3", [ProjectSettings.globalize_path("res://tests/support/run_outcome_crash.py"), ProjectSettings.globalize_path("res://"), OS.get_executable_path()], output, true)
	for line: String in output:
		print(line)
	if result != 0:
		push_error("RUN_OUTCOME_CRASH_TEST FAIL")
		quit(1)
		return
	print("RUN_OUTCOME_CRASH_TEST PASS")
	quit(0)

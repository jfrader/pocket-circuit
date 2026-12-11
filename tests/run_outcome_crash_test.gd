extends SceneTree


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var python := _python_executable()
	if python.is_empty():
		if OS.get_environment("PC_RELEASE_GATE") == "1":
			push_error("RUN_OUTCOME_CRASH_TEST FAIL: python3 is required by the release gate")
			quit(1)
		else:
			print("SKIP RUN_OUTCOME_CRASH_TEST: install python3 to run subprocess crash recovery checks")
			print("RUN_OUTCOME_CRASH_TEST PASS skipped=missing_python3")
			quit(0)
		return
	var output: Array = []
	var result := OS.execute(python, [ProjectSettings.globalize_path("res://tests/support/run_outcome_crash.py"), ProjectSettings.globalize_path("res://"), OS.get_executable_path()], output, true)
	for line: String in output:
		print(line)
	if result != 0:
		push_error("RUN_OUTCOME_CRASH_TEST FAIL")
		quit(1)
		return
	print("RUN_OUTCOME_CRASH_TEST PASS")
	quit(0)


func _python_executable() -> String:
	var windows := OS.get_name() == "Windows"
	for directory: String in OS.get_environment("PATH").split(";" if windows else ":", false):
		var candidate := directory.path_join("python3.exe" if windows else "python3")
		if FileAccess.file_exists(candidate):
			return candidate
	return ""

extends Node

## Emitted every frame while a job runs; run_data_job waits on it so a freed
## worker drops its waiting job instead of resuming into a gone instance.
signal _polled

var _worker: Thread


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)


## Runs `job` on a background Thread. Caller must `await` the result.
## `priority` defaults to LOW to preserve prior behaviour for all existing call sites.
## Pass PRIORITY_NORMAL (or HIGH) explicitly for CPU-bound work that benefits from
## better OS scheduling (e.g. first-load circuit generation).
## Returns {} when the job could not start or `join` abandoned it.
func run_data_job(job: Callable, priority: int = Thread.PRIORITY_LOW) -> Dictionary:
	var thread := Thread.new()
	_worker = thread
	var error := thread.start(job, priority)
	if error != OK:
		_worker = null
		return {}
	set_process(true)
	while thread.is_alive() and _worker == thread:
		await _polled
	if _worker != thread:
		set_process(_worker != null)
		return {}
	set_process(false)
	var result: Variant = thread.wait_to_finish()
	_worker = null
	return result if result is Dictionary else {}


## Blocks until the running job's thread finishes and discards its result; the
## awaiting `run_data_job` then returns {}.
func join() -> void:
	if _worker != null and _worker.is_started():
		_worker.wait_to_finish()
	_worker = null


func _process(_delta: float) -> void:
	_polled.emit()


func _exit_tree() -> void:
	join()

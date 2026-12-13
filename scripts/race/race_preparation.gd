extends Node

## Emitted every frame while a job runs; run_data_job waits on it so a freed
## worker drops its waiting job instead of resuming into a gone instance.
signal _polled

const THREAD_SUPPORT := preload("res://scripts/utilities/thread_support.gd")
const INLINE_SLICE_USEC := 8000

class Cancellation extends RefCounted:
	var _mutex := Mutex.new()
	var _cancelled := false

	func cancel() -> void:
		_mutex.lock()
		_cancelled = true
		_mutex.unlock()

	func active() -> bool:
		_mutex.lock()
		var result := not _cancelled
		_mutex.unlock()
		return result

var _worker: Thread
var _inline_generation := 0
var _inline_slice_started_usec := 0


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)


## Runs `job` on a background Thread. Caller must `await` the result.
## `priority` defaults to LOW to preserve prior behaviour for all existing call sites.
## Pass PRIORITY_NORMAL (or HIGH) explicitly for CPU-bound work that benefits from
## better OS scheduling (e.g. first-load circuit generation).
## Returns {} when the job could not start or `join` abandoned it.
func run_data_job(job: Callable, priority: int = Thread.PRIORITY_LOW, sliced_job: Callable = Callable()) -> Dictionary:
	if not THREAD_SUPPORT.available():
		return await _run_inline(job, sliced_job)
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


func run_sliced_data_job(job: Callable, priority: int = Thread.PRIORITY_LOW, worker_checkpoint: Callable = Callable()) -> Dictionary:
	return await run_data_job(job.bind(worker_checkpoint), priority, job)


func _run_inline(job: Callable, sliced_job: Callable) -> Dictionary:
	_inline_generation += 1
	var generation := _inline_generation
	await get_tree().process_frame
	if generation != _inline_generation:
		return {}
	_inline_slice_started_usec = Time.get_ticks_usec()
	var result: Variant
	if sliced_job.is_valid():
		result = await sliced_job.call(_inline_checkpoint.bind(generation))
	else:
		result = job.call()
	if generation != _inline_generation:
		return {}
	return result if result is Dictionary else {}


func _inline_checkpoint(generation: int) -> bool:
	if generation != _inline_generation:
		return false
	if Time.get_ticks_usec() - _inline_slice_started_usec >= INLINE_SLICE_USEC:
		await get_tree().process_frame
		if generation != _inline_generation:
			return false
		_inline_slice_started_usec = Time.get_ticks_usec()
	return true


## Blocks until the running job's thread finishes and discards its result; the
## awaiting `run_data_job` then returns {}.
func join() -> void:
	_inline_generation += 1
	if _worker != null and _worker.is_started():
		_worker.wait_to_finish()
	_worker = null


func _process(_delta: float) -> void:
	_polled.emit()


func _exit_tree() -> void:
	join()

extends SceneTree

const TEXT_FORMAT := preload("res://scripts/ui/text_format.gd")


func _initialize() -> void:
	var expected := [
		"1ST", "2ND", "3RD", "4TH", "5TH", "6TH", "7TH", "8TH", "9TH", "10TH",
		"11TH", "12TH", "13TH", "14TH", "15TH", "16TH", "17TH", "18TH", "19TH", "20TH",
		"21ST", "22ND", "23RD", "24TH", "25TH",
	]
	for index in expected.size():
		if not _check(index + 1, expected[index]):
			return
	for entry: Array in [[101, "101ST"], [111, "111TH"], [112, "112TH"], [113, "113TH"], [121, "121ST"]]:
		if not _check(entry[0], entry[1]):
			return
	print("TEXT_FORMAT_TEST PASS ordinals=30")
	quit(0)


func _check(place: int, expected: String) -> bool:
	if TEXT_FORMAT.ordinal(place) != expected:
		push_error("TEXT_FORMAT_TEST FAIL: %d expected %s, got %s" % [place, expected, TEXT_FORMAT.ordinal(place)])
		quit(1)
		return false
	return true

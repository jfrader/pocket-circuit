extends RefCounted

## Single locale boundary for ordinal UI copy; the current game ships in English.
static func ordinal(place: int) -> String:
	var suffix := "TH"
	if absi(place) % 100 < 11 or absi(place) % 100 > 13:
		match absi(place) % 10:
			1:
				suffix = "ST"
			2:
				suffix = "ND"
			3:
				suffix = "RD"
	return "%d%s" % [place, suffix]

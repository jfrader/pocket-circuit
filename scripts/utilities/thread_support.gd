extends RefCounted

static var test_override: Variant = null
static var test_web_override: Variant = null


static func available() -> bool:
	return OS.has_feature("threads") if test_override == null else bool(test_override)


static func web() -> bool:
	return OS.has_feature("web") if test_web_override == null else bool(test_web_override)


static func threadless_web() -> bool:
	return web() and not available()

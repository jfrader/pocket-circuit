extends RefCounted

## The enclosing save holds the exact pre-outcome run. Consuming this receipt
## and replacing that run (including terminal garage settlement) is one write.
static func create(session: RunSession, node: String, position: int, dnf: bool, field: int) -> Dictionary:
	return {
		"id": Crypto.new().generate_random_bytes(16).hex_encode(),
		"run_seed": session.run_seed,
		"act": session.current_map.act,
		"node": node,
		"position": position,
		"dnf": dnf,
		"field": field,
	}


static func valid(value: Variant, run: Variant) -> bool:
	if value is not Dictionary:
		return false
	if value.is_empty():
		return true
	if run is not Dictionary:
		return false
	var session := RunSession.deserialize(run)
	if session == null:
		return false
	return (value.get("id") is String and String(value["id"]).length() == 32
		and value.get("dnf") is bool
		and value.get("run_seed") == session.run_seed
		and value.get("act") == session.current_map.act
		and value.get("node") == session.current_node_id
		and not session.resolved_nodes.has(session.current_node_id)
		and String(session.current_node().get("type", "")) in ["race", "rival", "act_rival"]
		and _integer(value.get("field"), 1, 64)
		and _integer(value.get("position"), 1, int(value.get("field", 0))))


static func _integer(value: Variant, minimum: int, maximum: int) -> bool:
	return (value is int or value is float) and value == int(value) and value >= minimum and value <= maximum

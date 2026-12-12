extends SceneTree
## The race's own text stays off the cars: the countdown and lap callouts never
## cover the player's car, and no driver tag covers a car, a HUD card, a callout
## or another tag, from the grid through the first seconds of racing. With
## reduced motion, tags keep that placement at one size and without a fade-in.

const PROTOTYPE_SCENE := preload("res://scenes/race/prototype_race.tscn")
const SKIN := preload("res://scripts/ui/motorsport_skin.gd")
const RACING_FRAMES := 240
## Where the last rival waits, alone, so its tag must stay up while the pack's fade.
const CLEAR_OFFSET := Vector2(260.0, 0.0)
## How far a rival's tag, if left above its car, would run into the player's tag.
const ABREAST_OVERLAP := 6.0
## Far off screen, where a tag has no room at all.
const AWAY_OFFSET := Vector2(0.0, 5000.0)
const PACK_OFFSETS: Array[Vector2] = [Vector2(0.0, -72.0), Vector2(0.0, 72.0), Vector2(-58.0, 0.0), Vector2(58.0, 0.0), Vector2(-58.0, -72.0)]


func _initialize() -> void:
	call_deferred("_run_test")


func _run_test() -> void:
	var race := PROTOTYPE_SCENE.instantiate()
	root.add_child(race)
	current_scene = race
	var manager := race.get_node("RaceManager") as RaceManager
	var hud := race.get("_race_hud") as RaceHUD
	var tags := race.get("_racer_tags") as RacerTagLayer
	var countdown := race.get("_countdown_label") as RaceCallout
	var flash := race.get("_race_flash_label") as RaceCallout
	var player := race.get("_player_vehicle") as VehicleController
	if not _expect(tags != null and countdown != null and flash != null and player != null, "the race should build its tag layer and callouts"):
		return
	var counts := {"countdown": 0, "player_tag": 0, "rival_tags": 0}
	var frames := 0
	while frames < RACING_FRAMES:
		await process_frame
		if manager.is_running:
			frames += 1
		if countdown.visible:
			counts["countdown"] += 1
			if not _expect(countdown.get_theme_font_size(&"font_size") == SKIN.TYPE_COUNTDOWN, "the countdown digit must use the countdown type size"):
				return
			if not _expect(not countdown.get_global_rect().intersects(player.screen_rect()), "the countdown must not cover the player's car (%s over %s)" % [countdown.get_global_rect(), player.screen_rect()]):
				return
			if not _expect(countdown.get_global_rect().get_center().y < countdown.get_viewport_rect().size.y / 3.0, "with the grid below, the countdown must sit in the upper third"):
				return
		if frames == 1:
			race.call("_on_lap_completed", 1)
		if flash.visible and not _expect(not flash.get_global_rect().intersects(player.screen_rect()), "a lap callout must not cover the player's car"):
			return
		# Lay the tags out against this frame's cars, without advancing any fade-in.
		tags._process(0.0)
		if not _check_tags(tags, hud, [countdown, flash], player, counts):
			return
	if not _expect(counts["countdown"] > 0 and counts["player_tag"] > 0 and counts["rival_tags"] > 0, "the run must see the countdown, the player's tag and rival tags (%s)" % counts):
		return
	# A tighter pack than any grid: every rival nose-to-tail or side by side with
	# the player, so some tags have nowhere clear to go and must fade out. One
	# rival waits in the clear, and its tag must stay.
	var rivals: Array[VehicleController] = []
	for node: Node in get_nodes_in_group(&"race_vehicle"):
		if node != player:
			rivals.append(node as VehicleController)
	var packed := rivals.size() - 1
	for index in rivals.size():
		rivals[index].freeze = true
		rivals[index].global_position = player.global_position + (CLEAR_OFFSET if index == packed else PACK_OFFSETS[index % PACK_OFFSETS.size()])
	# Long enough for any tag with room to fade fully in.
	tags._process(RacerTagLayer.FADE_IN_SECONDS)
	if not _check_tags(tags, hud, [], player, counts):
		return
	var survivors := tags.tag_rects()
	if not _expect(survivors.has(rivals[packed]) and survivors.size() < rivals.size() + 1, "a packed field must fade its tags rather than overlap them, and keep the clear rival's (%d of %d)" % [survivors.size(), rivals.size() + 1]):
		return
	if not _expect(_callouts_dodge_the_car(), "a callout must drop to the lower third, stamp included, when the upper slot would cover the car"):
		return
	if not _expect(is_equal_approx(tags._scale_for(RacerTagLayer.NEAR_DISTANCE), 1.0) and is_equal_approx(tags._scale_for(RacerTagLayer.FAR_DISTANCE * 2.0), RacerTagLayer.FAR_SCALE), "far rivals' tags must read smaller than near ones"):
		return
	# Two cars abreast, spaced so only their tags (not the cars) would collide:
	# the rival's tag must take the other side rather than overlap the player's.
	for rival: VehicleController in rivals:
		rival.global_position = player.global_position + AWAY_OFFSET
	# Fresh tags, so both start on their default side.
	for tag: Node in tags._tags.values():
		tag.free()
	tags._tags.clear()
	tags._process(RacerTagLayer.FADE_IN_SECONDS)
	var player_tag: Rect2 = tags.tag_rects()[player]
	var rival_tag_width := (tags._tags[rivals[0]] as Control).size.x
	var screen_step := Vector2(player_tag.get_center().x + (player_tag.size.x + rival_tag_width) * 0.5 - ABREAST_OVERLAP - player.screen_rect().get_center().x, 0.0)
	rivals[0].global_rotation = player.global_rotation
	rivals[0].global_position = player.global_position + player.get_viewport().get_canvas_transform().affine_inverse().basis_xform(screen_step)
	tags._process(RacerTagLayer.FADE_IN_SECONDS)
	if not _check_tags(tags, hud, [], player, counts):
		return
	if not _expect(tags.tag_rects().has(player) and tags.tag_rects().has(rivals[0]), "two cars abreast must both keep their tags, on opposite sides"):
		return
	hud.set_nitro_count(-1)
	var plain: Rect2 = hud.get_layout_rects()["speed"]
	hud.set_nitro_count(2)
	var with_nitro: Rect2 = hud.get_layout_rects()["speed"]
	if not _expect(with_nitro.size.y > plain.size.y and with_nitro.end == plain.end, "bottled nitro must live in the speed card"):
		return
	if not _reduced_motion_tags(tags, hud, player, rivals, counts):
		return
	print("RACE_READABILITY_TEST PASS countdown_clear_of_player tags_clear_of_cars_cards_callouts_tags reduced_motion=static frames=%d %s" % [frames, counts])
	quit(0)


func _check_tags(tags: RacerTagLayer, hud: RaceHUD, callouts: Array, player: VehicleController, counts: Dictionary, reduced: bool = false) -> bool:
	var placed: Dictionary = tags.tag_rects()
	var blocked: Array[Rect2] = []
	blocked.assign(hud.drawn_rects())
	for callout: RaceCallout in callouts:
		if callout.visible:
			blocked.append(callout.get_global_rect())
	var cars := {}
	for node: Node in get_nodes_in_group(&"race_vehicle"):
		cars[node] = (node as VehicleController).screen_rect()
	for vehicle: VehicleController in placed:
		var rect: Rect2 = placed[vehicle]
		counts["player_tag" if vehicle == player else "rival_tags"] += 1
		if placed.has(player) and vehicle != player:
			var expected := (placed[player] as Rect2).size.y * (1.0 if reduced else tags._scale_for(vehicle.global_position.distance_to(player.global_position)))
			if not _expect(absf(rect.size.y - expected) < 0.01, "%s's tag must scale with its distance to the player, or hold one size with reduced motion" % vehicle.racer_tag_text):
				return false
		for car: VehicleController in cars:
			if not _expect(not rect.intersects(cars[car]), "%s's tag must not cover %s's car" % [vehicle.racer_tag_text, car.racer_tag_text]):
				return false
		for other: VehicleController in placed:
			if other != vehicle and not _expect(not rect.intersects(placed[other]), "%s's tag must not cover %s's tag" % [vehicle.racer_tag_text, other.racer_tag_text]):
				return false
		for card: Rect2 in blocked:
			if not _expect(not rect.intersects(card), "%s's tag must keep clear of the HUD and callouts" % vehicle.racer_tag_text):
				return false
	return true


## The packed field again with reduced motion on: fresh tags lay out in one
## zero-time frame at full size and full opacity, with no tween, and still keep
## clear of every car, card and tag.
func _reduced_motion_tags(tags: RacerTagLayer, hud: RaceHUD, player: VehicleController, rivals: Array[VehicleController], counts: Dictionary) -> bool:
	var app := root.get_node("App")
	var original := bool(app.get("reduced_motion"))
	app.set("reduced_motion", true)
	var packed := rivals.size() - 1
	for index in rivals.size():
		rivals[index].global_position = player.global_position + (CLEAR_OFFSET if index == packed else PACK_OFFSETS[index % PACK_OFFSETS.size()])
	if not _expect(tags._scale_for(CLEAR_OFFSET.length()) < 1.0, "the clear rival must sit far enough out that a moving tag would shrink"):
		return false
	for tag: Node in tags._tags.values():
		tag.free()
	tags._tags.clear()
	var tweens_before := get_processed_tweens().size()
	tags._process(0.0)
	var tweens_after := get_processed_tweens().size()
	app.set("reduced_motion", original)
	if not _check_tags(tags, hud, [], player, counts, true):
		return false
	var placed := tags.tag_rects()
	if not _expect(placed.has(rivals[packed]) and placed.size() < rivals.size() + 1, "reduced motion must still fade the packed tags and keep the clear rival's (%d of %d)" % [placed.size(), rivals.size() + 1]):
		return false
	for vehicle: VehicleController in placed:
		var tag := tags._tags[vehicle] as Control
		if not _expect(tag.scale == Vector2.ONE, "%s's tag must not scale with reduced motion (%s)" % [vehicle.racer_tag_text, tag.scale]):
			return false
	if not _expect(is_equal_approx((tags._tags[rivals[packed]] as Control).modulate.a, 1.0), "the clear rival's tag must appear at once with reduced motion"):
		return false
	return _expect(tweens_after == tweens_before, "reduced-motion tags must not start a tween (%d -> %d)" % [tweens_before, tweens_after])


func _callouts_dodge_the_car() -> bool:
	var viewport := Rect2(Vector2.ZERO, Vector2(1280.0, 720.0))
	var callout := Vector2(240.0, 160.0)
	var upper := RaceCallout.slot_for(callout, viewport, Rect2())
	# A car just below the upper slot: clear of the resting callout, inside its stamp.
	var car := Rect2(upper.get_center().x - 20.0, upper.end.y + RaceCallout.CAR_CLEARANCE + 1.0, 40.0, 60.0)
	var slot := RaceCallout.slot_for(callout, viewport, car)
	var stamped := Rect2(slot.get_center() - callout * RaceCallout.STAMP_SCALE * 0.5, callout * RaceCallout.STAMP_SCALE)
	return slot.get_center().y > viewport.size.y * 0.5 and not stamped.intersects(car.grow(RaceCallout.CAR_CLEARANCE))


func _expect(condition: bool, message: String) -> bool:
	if condition:
		return true
	push_error("RACE_READABILITY_TEST FAIL: " + message)
	quit(1)
	return false

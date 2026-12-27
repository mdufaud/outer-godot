extends SceneTree

# The Cyclops storms, stated as behaviour: every tornado stands from the water and flares through the
# cloud deck, they never overlap each other or the landing rocks, and the funnel that swallows the player
# lifts them along its axis and lets go under the crown. Nothing here depends on the authored radius
# or ocean level: the same run is repeated at other sizes.

const ReportScript := preload("res://tests/shared/test_report.gd")
const VariantsScript := preload("res://tests/shared/config_variants.gd")
const TestWorldScript := preload("res://tests/shared/test_world.gd")
const GeometryScript := preload("res://game/planets/cyclops/cyclops_geometry.gd")
const StormsScript := preload("res://game/planets/cyclops/cyclops_storms.gd")
const RocksScript := preload("res://game/planets/cyclops/cyclops_rocks.gd")

const BODY_ID := &"Cyclops"
const MOTION_STEPS := 600
const MOTION_DELTA := 1.0 / 60.0
const CATCH_MAX_MULTIPLE := 2.0
# Over the sea radius: 0.25 m on the authored Cyclops.
const FIELD_STEP_RATIO := 0.0015
# Largest change of the push between two points one field step apart, in surface gravities.
const FIELD_MAX_JUMP := 0.1
const CAMERA_STEP := 0.5

var report := ReportScript.new()


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	for variant in VariantsScript.build(BODY_ID):
		var label := "Cyclops storms %s" % variant.label
		var body := TestWorldScript.spawn_body(self, variant.config)
		var rocks := RocksScript.new()
		rocks.setup(body)
		body.attach_rock_feature(rocks)
		var storms := StormsScript.new()
		storms.setup(body)
		body.attach_weather_feature(storms)
		var states: Array[Dictionary] = storms._storm_states

		_test_roster(body, states, report, label)
		_test_water_to_sky(body, storms, states, label)
		_test_bounds(storms, label)
		_test_foot_under_sea(body, storms, states, label)
		_test_separation(body, storms, states, label, "at rest")
		_test_silhouettes(body, states, label)
		_test_drift(body, storms, states, label)
		_test_separation(body, storms, states, label, "after drifting")
		_test_barrier(body, storms, states, label)
		_test_force_field(body, storms, states, label)
		_test_catch_bounds(body, storms, states, label)
		_test_force_continuity(body, storms, states, label)
		_test_carried_through_deck(body, storms, states, label)
		_test_contact_upload(body, storms, states, label)
		body.queue_free()
	_test_force_scales_with_gravity()
	_test_lightning()
	report.finish("Cyclops storms tests", self)


func _test_roster(body: PlanetBody, states: Array[Dictionary], report_value: RefCounted, label: String) -> void:
	report_value.expect(states.size() == StormsScript.TORNADO_COUNT + 2, "%s: storm count changed to %d" % [label, states.size()])
	var polar: Array[Dictionary] = []
	var drifting: Array[Dictionary] = []
	for state in states:
		if bool(state.static):
			polar.append(state)
		else:
			drifting.append(state)
	report_value.expect(polar.size() == 2, "%s: the two polar tornadoes are gone" % label)
	report_value.expect(drifting.size() == StormsScript.TORNADO_COUNT, "%s: the drifting tornado count changed" % label)
	var polar_axes := 0
	for state in polar:
		if absf(absf((state.direction as Vector3).y) - 1.0) < 0.001:
			polar_axes += 1
		report_value.expect(is_zero_approx(float(state.bend_scale)), "%s: a polar tornado started bending" % label)
	report_value.expect(polar_axes == 2, "%s: the polar tornadoes left the poles" % label)
	var widest_drifting := 0.0
	for state in drifting:
		widest_drifting = maxf(widest_drifting, float(state.crown_radius))
	report_value.expect(float(polar[0].crown_radius) > widest_drifting, "%s: the polar tornadoes are no longer the wide ones" % label)
	report_value.expect(body.get_weather_deck_gap() > 0.0, "%s: there is no room between the sea and the deck" % label)


# The invariant that makes a Cyclops tornado read as a tornado: it stands on the water and its
# trumpet runs into the sky, the rim just beyond the shell all the way round, at every planet size.
func _test_water_to_sky(body: PlanetBody, storms: Node, states: Array[Dictionary], label: String) -> void:
	var sea := body.sea_level()
	var deck_center := body.get_weather_deck_center()
	var deck_outer := body.get_weather_deck_outer_radius()
	for index in states.size():
		var state: Dictionary = states[index]
		var height := float(state.funnel_height)
		var arrays := (storms._funnel_meshes[index] as ArrayMesh).surface_get_arrays(0)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var rim_radius := 0.0
		for vertex_index in vertices.size():
			var vertex := vertices[vertex_index]
			var lateral := Vector2(vertex.x, vertex.z).length()
			var distance := Vector2(sea + height * 0.5 + vertex.y, lateral).length()
			if uvs[vertex_index].y >= 0.75 and weights[vertex_index * 4 + 2] < 0.999:
				report.expect(false, "%s: the top of a funnel still follows a moving bone" % label)
				return
			if uvs[vertex_index].y < 1.0:
				continue
			rim_radius = maxf(rim_radius, lateral)
			if distance <= deck_center or distance >= deck_outer:
				report.expect(false, "%s: a rim vertex at %f is not just beyond the deck mesh at %f" % [label, distance, deck_center])
				return
		if rim_radius >= sea * (0.85 if bool(state.static) else 0.5) or (not bool(state.static) and rim_radius <= float(state.trunk_radius) * 2.0):
			report.expect(false, "%s: a rim of %f is not a trumpet over a trunk of %f" % [label, rim_radius, state.trunk_radius])
			return
		var contact_radius := float(state.contact_radius)
		if contact_radius <= float(state.base_radius) or contact_radius >= sea * 0.5:
			report.expect(false, "%s: a funnel foot of %f no longer fits a base of %f" % [label, contact_radius, state.base_radius])
			return


# The sea sinks around a foot: the lower edge of the funnel must stay under it, curve of the sea included.
func _test_foot_under_sea(body: PlanetBody, storms: Node, states: Array[Dictionary], label: String) -> void:
	var sea := body.sea_level()
	for index in states.size():
		var arrays := (storms._funnel_meshes[index] as ArrayMesh).surface_get_arrays(0)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var highest := 0.0
		# The first ring of the funnel is its lower edge.
		var base: float = sea + float(states[index].funnel_height) * 0.5
		for segment in 65:
			var vertex := vertices[segment]
			highest = maxf(highest, Vector2(base + vertex.y, Vector2(vertex.x, vertex.z).length()).length())
		report.expect(highest <= sea * 0.975, "%s: the foot of storm %d ends %.1f m from the sea level" % [label, index, highest - sea])


# Drawn bounds that miss the trumpet would make whole crowns blink out at the screen edge.
func _test_bounds(storms: Node, label: String) -> void:
	storms._build_storm_interior()
	for rig in storms._storm_rigs:
		report.expect(rig.get_bone_pose(2).is_equal_approx(rig.get_bone_rest(2)), "%s: the top of a funnel is not held at rest" % label)
		var core := rig.get_child(0) as MeshInstance3D
		report.expect(core.custom_aabb.encloses(core.mesh.get_aabb()), "%s: a funnel outgrows its bounds" % label)


func _test_separation(body: PlanetBody, storms: Node, states: Array[Dictionary], label: String, stage: String) -> void:
	for first_index in states.size():
		for second_index in range(first_index + 1, states.size()):
			var first: Dictionary = states[first_index]
			var second: Dictionary = states[second_index]
			var reach := 0.0
			for storm: Dictionary in [first, second]:
				reach += float(storm.contact_radius) * (1.5 if bool(storm.static) else 1.9)
			var footprint := clampf((float(first.crown_radius) + float(second.crown_radius) + body.sea_level() * GeometryScript.SEPARATION_MARGIN_RATIO) / body.get_weather_deck_center(), 0.0, 0.95)
			var required := maxf(maxf(StormsScript.STORM_MIN_SEPARATION, asin(footprint)), reach / body.sea_level())
			var angle: float = (first.direction as Vector3).angle_to(second.direction as Vector3)
			if angle < required - 0.0001:
				report.expect(false, "%s %s: two tornadoes overlap, %f apart with %f required" % [label, stage, angle, required])
				return
	var rock_directions := body.get_landing_rock_directions()
	var rock_radii := body.get_landing_rock_radii()
	for state in states:
		for rock_index in rock_directions.size():
			var required: float = storms._storm_rock_minimum_angle(float(state.contact_radius), rock_radii[rock_index])
			var angle: float = (state.direction as Vector3).angle_to(rock_directions[rock_index])
			if angle < required - 0.0001:
				report.expect(false, "%s %s: a tornado stands on a landing rock, %f apart with %f required" % [label, stage, angle, required])
				return


# Thin ropes to fat wedges: the sizes are spread, not clustered.
func _test_silhouettes(body: PlanetBody, states: Array[Dictionary], label: String) -> void:
	var sea := body.sea_level()
	var trunks: Array[float] = []
	for state in states:
		if not bool(state.static):
			trunks.append(float(state.trunk_radius) / sea)
		else:
			report.expect(float(state.trunk_radius) >= sea * 0.3 and float(state.crown_radius) >= sea * 0.6, "%s: a polar tornado is not a giant" % label)
	trunks.sort()
	report.expect(trunks[0] < 0.031 and trunks[-1] > 0.132, "%s: trunks only span %.3f to %.3f of the sea radius" % [label, trunks[0], trunks[-1]])
	var gaps := 0.0
	for index in range(1, trunks.size()):
		gaps = maxf(gaps, trunks[index] - trunks[index - 1])
	report.expect(gaps < 0.05 and trunks[7] - trunks[3] > 0.02, "%s: the trunk sizes cluster" % label)


# Five simulated minutes: storms visibly wander, never jam, never overlap and never jump.
func _test_drift(body: PlanetBody, storms: Node, states: Array[Dictionary], label: String) -> void:
	const STEPS := 9000
	const DELTA := 1.0 / 30.0
	var sea := body.sea_level()
	var travelled := PackedFloat64Array()
	travelled.resize(states.size())
	var longest := 0.0
	for step in STEPS:
		var before: Array[Vector3] = []
		for state in states:
			before.append(state.direction)
		storms._storm_elapsed += DELTA
		storms._update_storm_motion(DELTA)
		for index in states.size():
			var arc := before[index].angle_to(states[index].direction) * sea
			travelled[index] += arc
			longest = maxf(longest, arc / DELTA)
		if step % 300 == 299:
			_test_separation(body, storms, states, label, "after %d s" % int((step + 1) * DELTA))
	var slowest := INF
	var fastest := 0.0
	var mean := 0.0
	for index in range(2, states.size()):
		var speed := travelled[index] / (STEPS * DELTA) / sea
		slowest = minf(slowest, speed)
		fastest = maxf(fastest, speed)
		mean += speed / (states.size() - 2)
	print("%s drift: mean %.1f, slowest %.1f, fastest %.1f, peak step %.1f m/s" % [label, mean * sea, slowest * sea, fastest * sea, longest])
	report.expect(slowest > 0.025 and fastest < 0.062, "%s: storms drift at %.1f to %.1f m/s" % [label, slowest * sea, fastest * sea])
	report.expect(longest < sea * 0.12, "%s: a storm jerks at %.1f m/s" % [label, longest])
	report.expect(is_zero_approx(travelled[0] + travelled[1]), "%s: a polar tornado moved" % label)


# Full thrust at the pole, gravity included: nothing gets through the wall.
func _charge(body: PlanetBody, storms: Node, gravity: GravityService, axis: Vector3, start: Vector3, speed: float, thrust: float) -> Dictionary:
	var position := body.global_position + start
	var aim := (body.global_position + axis * body.sea_level() - position).normalized()
	var velocity := aim * speed
	var closest := INF
	var hardest := 0.0
	for _step in 960:
		var offset := position - body.global_position
		var toward := -(offset - axis * offset.dot(axis)).normalized()
		var push := toward * thrust if offset.dot(axis) > 0.0 else Vector3.ZERO
		if offset.length() > body.get_weather_deck_outer_radius() + 8.0 and toward.dot(offset.normalized()) > -0.2 and (offset - axis * offset.dot(axis)).length() < 40.0:
			push = -offset.normalized() * thrust
		# The ship is constrained before its thrust is integrated: the wall must hold in that order too.
		var before := velocity
		velocity = body.constrain_velocity(position, velocity)
		hardest = maxf(hardest, (velocity - before).length())
		velocity += (push + storms.get_environment_force(position) + gravity.get_gravity_from(body, position)) * MOTION_DELTA
		position += velocity * MOTION_DELTA
		offset = position - body.global_position
		# Sea floor.
		if offset.length() < body.sea_level() * 0.85:
			position = body.global_position + offset.normalized() * body.sea_level() * 0.85
			velocity -= offset.normalized() * minf(velocity.dot(offset.normalized()), 0.0)
			offset = position - body.global_position
		if offset.dot(axis) > 0.0 and offset.length() < body.get_weather_deck_outer_radius() + 3.0:
			closest = minf(closest, (offset - axis * offset.dot(axis)).length() - float(storms._storm_states[0].contact_radius))
	return {"closest": closest, "hardest": hardest}


func _test_barrier(body: PlanetBody, storms: Node, states: Array[Dictionary], label: String) -> void:
	var sea := body.sea_level()
	var top := body.get_weather_deck_outer_radius()
	var gravity := TestWorldScript.spawn_gravity(body)
	for index in 2:
		var axis: Vector3 = states[index].direction
		var tangent := axis.cross(Vector3.RIGHT).normalized()
		var starts := {
			"side": (axis * 0.45 + tangent * 0.89).normalized() * (sea + 5.0),
			"under water": (axis * 0.6 + tangent * 0.8).normalized() * (sea * 0.9),
			"high side": (axis * 0.4 + tangent * 0.9).normalized() * (sea + 70.0),
			"above": (axis + tangent * 0.12).normalized() * (top + 150.0),
			"diagonal": (axis * 0.7 + tangent * 0.7).normalized() * (top + 90.0),
		}
		for rider: Array in [["player", 60.0, 22.0], ["ship", 200.0, 60.0]]:
			for from: String in starts:
				var run := _charge(body, storms, gravity, axis, starts[from], rider[1], rider[2])
				report.expect(float(run.closest) > 0.0, "%s: a %s from %s gets %.1f m inside the polar wall" % [label, rider[0], from, -float(run.closest)])
		for lateral: float in [0.0, 1.0, 40.0]:
			_test_polar_roof(body, storms, gravity, axis, tangent * lateral, label)
		# A teleport inside the wall, on the axis included, is thrown out.
		for lateral: float in [0.0, 20.0]:
			var position: Vector3 = body.global_position + axis * (sea + 20.0) + tangent * lateral
			var velocity := Vector3.ZERO
			for _step in 900:
				velocity = body.constrain_velocity(position, velocity * 0.98)
				position += velocity * MOTION_DELTA
			var offset := position - body.global_position
			report.expect(position.is_finite() and (offset - axis * offset.dot(axis)).length() > float(states[index].contact_radius), "%s: a teleport %.0f m off the pole axis stays inside" % [label, lateral])
	for direction in body.get_landing_rock_directions():
		report.expect(_free(body, direction * (sea + 8.0)), "%s: a landing rock stands in a polar zone" % label)
	for step in 36:
		var sun := body.global_position + (Vector3.RIGHT.rotated(Vector3.UP, step * TAU / 36.0) + Vector3.UP * 0.2) * sea * 40.0
		var spawn := body.get_sunlit_spawn_direction(sun)
		report.expect(_free(body, spawn * (sea + 3.0)), "%s: a spawn lands in a polar zone" % label)
	gravity.free()


# Whoever lands or dives on top of a polar storm stays out of it and slides off, never flung to space.
func _test_polar_roof(body: PlanetBody, storms: Node, gravity: GravityService, axis: Vector3, lateral: Vector3, label: String) -> void:
	var roof: float = body.get_weather_deck_outer_radius() + body.sea_level() * storms.WALL_CEILING_RATIO
	for thrust: float in [0.0, 120.0]:
		var position := body.global_position + axis * (roof + 20.0) + lateral
		var velocity := Vector3.ZERO
		var lowest := INF
		var fastest := 0.0
		for _step in 1200:
			var offset := position - body.global_position
			velocity = body.constrain_velocity(position, velocity)
			velocity += (gravity.get_gravity_from(body, position) - offset.normalized() * thrust) * MOTION_DELTA
			position += velocity * MOTION_DELTA
			offset = position - body.global_position
			if (offset - axis * offset.dot(axis)).length() > body.sea_level() * 0.5:
				break
			lowest = minf(lowest, offset.length())
			var fall := minf(velocity.dot(offset.normalized()), 0.0)
			fastest = maxf(fastest, (velocity - offset.normalized() * fall).length())
		report.expect(lowest > roof - storms.WALL_MARGIN, "%s: thrust %.0f sinks %.1f m through the top of a polar storm" % [label, thrust, roof - lowest])
		report.expect(fastest < 25.0, "%s: the top of a polar storm flings a rider at %.0f m/s" % [label, fastest])


func _free(body: PlanetBody, offset: Vector3) -> bool:
	var velocity := -offset.normalized() + offset.cross(Vector3.UP).normalized()
	return body.constrain_velocity(body.global_position + offset, velocity).is_equal_approx(velocity)


# A tornado swallows the player instead of walling them out: inside the funnel it sucks them towards
# the axis, spins them around it and lifts them, then drops the lift under the crown.
func _test_force_field(body: PlanetBody, storms: Node, states: Array[Dictionary], label: String) -> void:
	var sea := body.sea_level()
	var deck_gap := body.get_weather_deck_gap()
	for state in states:
		var axis: Vector3 = (state.direction as Vector3).normalized()
		var height := float(state.funnel_height)
		if bool(state.static):
			report.expect(is_zero_approx(storms.get_environment_force(body.global_position + axis * (sea + height * 0.5)).length()), "%s: a polar tornado still sucks or lifts" % label)
			continue
		var tangent := axis.cross(Vector3.UP if absf(axis.y) < 0.9 else Vector3.RIGHT).normalized()

		report.expect(is_zero_approx(storms.get_environment_force(body.global_position + axis * (sea - deck_gap)).length()), "%s: a tornado still pulls deep under water" % label)
		report.expect(is_zero_approx(storms.get_environment_force(body.global_position + axis * (sea + height * 1.05)).length()), "%s: a tornado still pulls above its crown" % label)
		var catch_radius: float = storms._storm_catch_radius(state, 0.5)
		var outside := body.global_position + axis * (sea + height * 0.5) + tangent * catch_radius * 1.2
		report.expect(is_zero_approx(storms.get_environment_force(outside).length()), "%s: a tornado grabs from outside its catch radius" % label)

		var on_axis := body.global_position + axis * (sea + height * 0.5)
		var centre_force: Vector3 = storms.get_environment_force(on_axis)
		report.expect(centre_force.dot(axis) > 0.0, "%s: the funnel no longer lifts along its axis" % label)
		report.expect(centre_force.cross(axis).length() < centre_force.length() * 0.01, "%s: the middle of the funnel is not a clean updraft" % label)

		var wall := on_axis + tangent * catch_radius * 0.5
		var wall_force: Vector3 = storms.get_environment_force(wall)
		var inward := -tangent
		report.expect(wall_force.dot(inward) > 0.0, "%s: the funnel wall stopped sucking towards the axis" % label)
		report.expect(absf(wall_force.dot(axis.cross(inward).normalized())) > 0.0, "%s: the funnel wall stopped spinning" % label)

		var release: Vector3 = storms.get_environment_force(body.global_position + axis * (sea + height * 0.995))
		report.expect(release.dot(axis) < centre_force.dot(axis), "%s: the lift is not released under the crown" % label)


# The grab is wider than what is drawn, but stays close to it and short of the next funnel.
func _test_catch_bounds(body: PlanetBody, storms: Node, states: Array[Dictionary], label: String) -> void:
	for state in states:
		if bool(state.static):
			continue
		for step in 21:
			var fraction := float(step) / 20.0
			var drawn := 0.0
			for segment in 64:
				drawn = maxf(drawn, storms._tornado_ring_radius(fraction, TAU * segment / 64.0, state.base_radius, state.trunk_radius, state.crown_radius, state.phase, state.shape_kind, state.shape_seed, not state.static))
			var widest := maxf(drawn, float(state.contact_radius))
			var catch_radius: float = storms._storm_catch_radius(state, fraction)
			if catch_radius <= widest or catch_radius > widest * CATCH_MAX_MULTIPLE:
				report.expect(false, "%s: a catch radius of %f does not fit a funnel of %f" % [label, catch_radius, widest])
				return
			for other in states:
				if other == state:
					continue
				var apart: float = (state.direction as Vector3).angle_to(other.direction) * (body.sea_level() + fraction * float(state.funnel_height))
				if catch_radius >= apart - float(other.trunk_radius):
					report.expect(false, "%s: a catch radius of %f reaches the axis of a neighbour %f away" % [label, catch_radius, apart])
					return


func _storm_point(body: PlanetBody, state: Dictionary, azimuth: float, lateral: float, altitude: float) -> Vector3:
	var axis: Vector3 = (state.direction as Vector3).normalized()
	var tangent := axis.cross(Vector3.UP if absf(axis.y) < 0.9 else Vector3.RIGHT).normalized().rotated(axis, azimuth)
	var distance := body.sea_level() + altitude
	return body.global_position + axis * sqrt(distance * distance - lateral * lateral) + tangent * lateral


func _worst_jump(body: PlanetBody, storms: Node, points: PackedVector3Array) -> float:
	var worst := 0.0
	for index in range(1, points.size()):
		var change: Vector3 = storms.get_environment_force(points[index]) - storms.get_environment_force(points[index - 1])
		worst = maxf(worst, change.length() / body.surface_gravity)
	return worst


# The push has no edge anywhere: not along the sea, not up through the deck, and none above it.
func _test_force_continuity(body: PlanetBody, storms: Node, states: Array[Dictionary], label: String) -> void:
	var sea := body.sea_level()
	var deck_top := body.get_weather_deck_outer_radius() - sea
	var field_step := sea * FIELD_STEP_RATIO
	for index: int in [0, 2]:
		var state: Dictionary = states[index]
		var reach: float = storms._storm_catch_radius(state, 0.0) * 1.3
		for azimuth: float in [0.0, PI * 0.5, PI, PI * 1.5]:
			var line := PackedVector3Array()
			for step in int(reach / field_step):
				line.append(_storm_point(body, state, azimuth, sin(step * field_step / sea) * sea, 0.0))
			var worst := _worst_jump(body, storms, line)
			report.expect(worst <= FIELD_MAX_JUMP, "%s: storm %d push jumps %.2f g along the sea" % [label, index, worst])
		for fraction: float in [0.0, 0.4, 0.8, 1.2, 1.8]:
			var lateral := fraction * float(state.contact_radius)
			var line := PackedVector3Array()
			for step in int((deck_top + 30.0) / field_step):
				line.append(_storm_point(body, state, 0.0, lateral, step * field_step - 20.0))
			var worst := _worst_jump(body, storms, line)
			report.expect(worst <= FIELD_MAX_JUMP, "%s: storm %d push jumps %.2f g going up at lateral %.0f" % [label, index, worst, lateral])
	for state in states:
		for step in 40:
			var lateral := step * 2.5
			for above: float in [0.01, 1.0, 4.0]:
				var push: Vector3 = storms.get_environment_force(_storm_point(body, state, 0.0, lateral, deck_top + above))
				if push.length() > 0.0:
					report.expect(false, "%s: a tornado pushes %.2f g above the deck at lateral %.0f" % [label, push.length() / body.surface_gravity, lateral])
					return


func _test_carried_through_deck(body: PlanetBody, storms: Node, states: Array[Dictionary], label: String) -> void:
	var sea := body.sea_level()
	var gravity := TestWorldScript.spawn_gravity(body)
	for index in states.size():
		var state: Dictionary = states[index]
		if bool(state.static):
			continue
		var position := _storm_point(body, state, 0.0, float(state.contact_radius) * 0.7, 1.0)
		var velocity := Vector3.ZERO
		var height := 1.0
		for _step in 3600:
			velocity += (storms.get_environment_force(position) + gravity.get_gravity_from(body, position)) * MOTION_DELTA
			position += velocity * MOTION_DELTA
			height = position.distance_to(body.global_position) - sea
			if height >= body.get_weather_deck_gap() or height < 0.0:
				break
		report.expect(height >= body.get_weather_deck_gap(), "%s: storm %d leaves a body at altitude %.0f under the deck" % [label, index, height])
	gravity.free()


func _uploaded_radii(body: PlanetBody) -> Dictionary:
	var radii := {}
	for slot in body.weather_contact_count:
		var offset := 44 + slot * 4
		if body._ocean_params[offset + 3] > 0.0:
			radii[Vector3(body._ocean_params[offset], body._ocean_params[offset + 1], body._ocean_params[offset + 2])] = body._ocean_params[offset + 3]
	return radii


# The sea only carves the nearest whirlpools: the list follows the camera without popping.
func _test_contact_upload(body: PlanetBody, storms: Node, states: Array[Dictionary], label: String) -> void:
	body._build_ocean()
	storms._build_storm_interior()
	storms._set_storm_visibility(1.0)
	var contacts: Array[Area3D] = storms.get_contacts()
	body._upload_weather_contacts()
	var blind := _uploaded_radii(body)
	report.expect(blind.size() == body.weather_contact_count, "%s: %d whirlpools uploaded without a camera" % [label, blind.size()])
	for contact in contacts:
		if blind.has(contact.global_position):
			report.expect_close(blind[contact.global_position], float(contact.get_meta("radius")), 0.001, "%s: a whirlpool fades without a camera" % label)

	var camera := Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	var from: Vector3 = (states[2].direction as Vector3).normalized()
	var turn := from.cross(Vector3.UP if absf(from.y) < 0.9 else Vector3.RIGHT).normalized()
	var height := body.sea_level() + 5.0
	var previous := {}
	var changes := 0
	var worst := 0.0
	for step in int(PI * height / CAMERA_STEP):
		camera.global_position = body.global_position + from.rotated(turn, step * CAMERA_STEP / height) * height
		body._upload_weather_contacts()
		var uploaded := _uploaded_radii(body)
		var nearest: Array[Vector3] = []
		for contact in contacts:
			nearest.append(contact.global_position)
		var viewpoint := camera.global_position
		nearest.sort_custom(func(a: Vector3, b: Vector3) -> bool: return viewpoint.distance_squared_to(a) < viewpoint.distance_squared_to(b))
		nearest.resize(body.weather_contact_count)
		for point: Vector3 in uploaded:
			if not nearest.has(point):
				report.expect(false, "%s: a whirlpool outside the %d nearest is uploaded" % [label, body.weather_contact_count])
				camera.free()
				return
		if step == 0:
			report.expect(uploaded.has(contacts[2].global_position), "%s: the whirlpool under the camera is missing" % label)
		else:
			for contact in contacts:
				var point := contact.global_position
				worst = maxf(worst, absf(float(uploaded.get(point, 0.0)) - float(previous.get(point, 0.0))) / float(contact.get_meta("radius")))
			changes += int(uploaded.keys() != previous.keys())
		previous = uploaded
	report.expect(changes > 0, "%s: the camera path never changed the whirlpool list" % label)
	report.expect(worst <= CAMERA_STEP * 2.0 / PlanetBody.CONTACT_FADE_DISTANCE + 0.001, "%s: a whirlpool pops by %.2f of its radius" % [label, worst])
	camera.free()
	storms._clear_storm_interior()
	body._upload_weather_contacts()
	report.expect(_uploaded_radii(body).is_empty(), "%s: a slot without a whirlpool keeps a radius" % label)


# Doubling the surface gravity must double the ride: the storm forces are written as multiples of it,
# so a heavier Cyclops still throws the player the same way.
func _test_force_scales_with_gravity() -> void:
	var base := _sampled_force(1.0)
	var heavy := _sampled_force(2.0)
	report.expect(base.length() > 0.0, "The storm force field went silent")
	report.expect_close(heavy.length(), base.length() * 2.0, base.length() * 0.001, "Storm force no longer scales with surface gravity")


func _sampled_force(gravity_scale: float) -> Vector3:
	var config := TestWorldScript.authored_config(BODY_ID)
	config.surface_gravity *= gravity_scale
	var body := TestWorldScript.spawn_body(self, config)
	var rocks := RocksScript.new()
	rocks.setup(body)
	body.attach_rock_feature(rocks)
	var storms := StormsScript.new()
	storms.setup(body)
	body.attach_weather_feature(storms)
	var state: Dictionary = storms._storm_states[2]
	var axis: Vector3 = (state.direction as Vector3).normalized()
	var force: Vector3 = storms.get_environment_force(body.global_position + axis * (body.sea_level() + float(state.funnel_height) * 0.4))
	body.queue_free()
	return force


# A strike joins the deck to the sea, lights up at once and leaves nothing behind.
func _test_lightning() -> void:
	report.expect(CyclopsLightning.flash_at(0.0) > 0.9 and is_zero_approx(CyclopsLightning.flash_at(CyclopsLightning.LIFETIME)), "A strike must flash at once, then die")
	var body := TestWorldScript.spawn_body(self, TestWorldScript.authored_config(BODY_ID))
	var lightning := CyclopsLightning.new()
	body.add_child(lightning)
	lightning.setup(body)
	for index in 12:
		var viewer := Vector3(sin(index), cos(index), 0.4).normalized() * (body.sea_level() + 2.0)
		lightning.strike(viewer, Vector3.FORWARD)
		var lowest := INF
		var highest := 0.0
		for vertex in (lightning._bolt.mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array:
			lowest = minf(lowest, vertex.length())
			highest = maxf(highest, vertex.length())
		report.expect(lowest < body.sea_level() and highest > body.get_weather_deck_inner_radius(), "A strike spans %.0f to %.0f instead of sea to deck" % [lowest, highest])
	lightning.stop()
	report.expect(is_zero_approx(lightning.flash) and not lightning._bolt.visible, "A stopped storm still flashes")
	body.queue_free()

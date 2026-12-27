class_name CyclopsStorms
extends WeatherFeature

const GeometryScript := preload("res://game/planets/cyclops/cyclops_geometry.gd")
const TORNADO_COUNT := 14
# Pace of the bone sway.
const STORM_MOTION_SCALE := 0.5
# Silhouette of each drifting storm from the thinnest to the fattest.
const SHAPE_BY_RANK: Array[int] = [0, 0, 0, 0, 2, 1, 2, 1, 2, 1, 2, 3, 3, 3]
const POLAR_SHAPE := 4
# Seconds after which TIME starts again in the shaders: turns must close by then.
const CLOCK_ROLLOVER := 3600.0
# The polar walls are black, cut by cyan streaks.
const POLAR_DARK := Color(0.03, 0.09, 0.09)
const POLAR_LIGHT := Color(0.20, 0.62, 0.59)
# Per silhouette: trunk snake in sea radii, its period and wave count, then spin, helix twist and bands.
const WRITHE_RATIOS: Array[float] = [0.036, 0.030, 0.026, 0.020, 0.0]
const WRITHE_PERIODS: Array[float] = [4.2, 5.0, 5.6, 6.8, 6.0]
const WRITHE_WAVES: Array[float] = [0.9, 0.75, 0.7, 0.6, 1.0]
const SPIN_RATES: Array[float] = [3.2, 2.3, 1.7, 1.15, 0.5]
const SPIN_TWISTS: Array[float] = [26.0, 20.0, 20.0, 14.0, 4.0]
const SPIN_BANDS: Array[int] = [2, 2, 3, 3, 3]
const BEND_BY_SHAPE: Array[float] = [1.3, 0.9, 0.7, 0.35, 0.12]
# Wander speed in sea radii per second, thinnest to fattest.
const DRIFT_SPEED_RANGE := Vector2(0.053, 0.032)
const DRIFT_WANDER_TURN := 0.22
# Storms start steering away this many radians before their limit.
const DRIFT_AVOID_BAND := 0.22
const DRIFT_AVOID_TURN := 1.6
# Water drawn up into a funnel, as in ocean_effect.glsl: height over the contact radius, start and curve.
const LIFT_HEIGHT := 0.42
const LIFT_FOOT := 0.85
const LIFT_FOOT_POLAR := 1.05
const LIFT_CURVE := 2.6
const WHIRL_ARMS := 5.0
const WHIRL_TWIST := 2.2
const WHIRL_TURN := 7.0
const WHIRL_REFERENCE := Vector3(0.31, 0.90, 0.29)
# Sea reach of the whirlpool over the contact radius.
const WHIRL_REACH := 1.9
const POLAR_WHIRL_REACH := 1.75
# Polar wall: braking band, ceiling over the deck and swirl speed, all in sea radii.
const WALL_BAND_RATIO := 0.24
const WALL_CEILING_RATIO := 0.05
const WALL_SWIRL_RATIO := 0.12
const WALL_DRAWN_SCALE := 1.1
const WALL_MARGIN := 2.0
# Allowed closing speed per metre left.
const WALL_BRAKE_RATE := 5.0
const WALL_EJECT_SPEED := 4.0
# Speed at which the top of a polar storm slides whatever lands there outwards.
const WALL_SLIDE_SPEED := 12.0
const STORM_MIN_SEPARATION := 0.453786
const STORM_ROCK_MIN_SEPARATION := 0.383972
const STORM_LIFT_GRAVITY_SCALE := 2.1
const STORM_SWIRL_GRAVITY_SCALE := 1.7
const STORM_SUCTION_GRAVITY_SCALE := 1.2
const STORM_CATCH_MARGIN := 1.4
const STORM_LIFT_RELEASE_FRACTION := 0.85
# Band over which the push fades out, under the sea and under the deck outer face, over the sea radius.
const STORM_FADE_RATIO := 0.1
# Reach of the cyclone wound into the deck, over the crown it feeds.
const CYCLONE_REACH := 1.9
# Funnel radius over the sea radius from which the folds stop growing with it.
const FOLD_RADIUS_RATIO := 0.06
# Share of a strike that reaches the sea as extra ambient light.
const FLASH_ON_SEA := 1.6

var body: PlanetBody
var _storm_interior: Node3D
var _storm_orbits: Array[Node3D] = []
var _storm_rigs: Array[Skeleton3D] = []
var _storm_contacts: Array[Area3D] = []
var _storm_funnel_materials: Array[ShaderMaterial] = []
var _storm_glows: Array[GeometryInstance3D] = []
var _storm_lights: Array[OmniLight3D] = []
var _cloud_material := ShaderMaterial.new()
var _lightning: CyclopsLightning
var _lit_by_flash := false
var _storm_elapsed := 0.0
var _storm_visibility := 0.0
var _storm_states: Array[Dictionary] = []
var _funnel_meshes: Array[ArrayMesh] = []
var _pair_minimum_angles := PackedFloat64Array()
var _rock_minimum_angles := PackedFloat64Array()


func setup(next_body: PlanetBody) -> void:
	body = next_body


func _ready() -> void:
	_build_storm_system()


func _process(delta: float) -> void:
	_update_storms(delta)


func get_contacts() -> Array[Area3D]:
	return _storm_contacts


func get_visibility() -> float:
	return _storm_visibility


func get_environment_force(world_position: Vector3) -> Vector3:
	return _get_storm_push(world_position)


func _build_storm_system() -> void:
	if not body.weather_enabled or body.config.weather.cloud_shader == null:
		return
	# One opaque shell: cull_disabled means it already flips from exterior cloud ball to interior
	# ceiling when the camera crosses it, and the screen tint is opaque at that crossing.
	var cloud_shell := MeshInstance3D.new()
	cloud_shell.name = "StormCloudShell"
	var cloud_mesh := SphereMesh.new()
	cloud_mesh.radius = body.get_weather_deck_center()
	cloud_mesh.height = cloud_mesh.radius * 2.0
	cloud_mesh.radial_segments = 192
	cloud_mesh.rings = 96
	_cloud_material.shader = body.config.weather.cloud_shader
	cloud_shell.mesh = cloud_mesh
	cloud_shell.material_override = _cloud_material
	cloud_shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(cloud_shell)
	_lightning = CyclopsLightning.new()
	_lightning.name = "Lightning"
	add_child(_lightning)
	_lightning.setup(body)
	_initialize_storm_states()
	# Built once behind the loading screen: these loops take ~140 ms and froze the approach when
	# they ran on entering the preload radius. Shapes never change, so every reload reuses them.
	for state in _storm_states:
		var funnel_height := float(state.funnel_height)
		var base_radius := float(state.base_radius)
		var trunk_radius := float(state.trunk_radius)
		var crown_radius := float(state.crown_radius)
		var phase := float(state.phase)
		var shape_kind := int(state.shape_kind)
		var shape_seed := float(state.shape_seed)
		var randomize_shape := not bool(state.static)
		_funnel_meshes.append(_build_tornado_mesh(funnel_height, base_radius, trunk_radius, crown_radius, phase, shape_kind, shape_seed, randomize_shape))


func _initialize_storm_states() -> void:
	if not _storm_states.is_empty():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = body.rng_seed * 3571 + 91
	_storm_states.append(_make_storm_state(rng, Vector3.UP, true, POLAR_SHAPE, 1.0, "NorthPolarTornado"))
	_storm_states.append(_make_storm_state(rng, Vector3.DOWN, true, POLAR_SHAPE, 1.0, "SouthPolarTornado"))
	# Fattest first: the ropes fit in what is left.
	for index in TORNADO_COUNT:
		var rank := TORNADO_COUNT - 1 - index
		var size := (rank + rng.randf()) / TORNADO_COUNT
		var shape_kind := SHAPE_BY_RANK[rank]
		# Spread inside the silhouette too, so two of a kind never match.
		var same := SHAPE_BY_RANK.count(shape_kind)
		var place := SHAPE_BY_RANK.slice(0, rank).count(shape_kind)
		var roll := (place + rng.randf()) / same
		var state := _make_storm_state(rng, Vector3.FORWARD, false, shape_kind, roll, "TornadoOrbit%d" % index)
		state.direction = _choose_storm_direction(state, rng)
		var direction: Vector3 = state.direction
		var heading := Vector3(
			rng.randf_range(-1.0, 1.0),
			rng.randf_range(-1.0, 1.0),
			rng.randf_range(-1.0, 1.0)
		)
		state.heading = (heading - direction * heading.dot(direction)).normalized()
		state.speed = lerpf(DRIFT_SPEED_RANGE.x, DRIFT_SPEED_RANGE.y, size)
		state.turn_rate = rng.randf_range(0.12, 0.3)
		state.wander_phase = rng.randf_range(0.0, TAU)
		_storm_states.append(state)
	for first in _storm_states:
		for second in _storm_states:
			_pair_minimum_angles.append(_storm_minimum_angle(first, second))
		for rock_radius in body.get_landing_rock_radii():
			_rock_minimum_angles.append(_storm_rock_minimum_angle(float(first.contact_radius), rock_radius))


func _make_storm_state(rng: RandomNumberGenerator, direction: Vector3, is_static: bool, shape_kind: int, size_roll: float, state_name: String) -> Dictionary:
	# The foot is pinned to body.sea_level() and the rim ends just beyond the shell, at any planet size.
	var sea := body.sea_level()
	var funnel_height: float = GeometryScript.funnel_height(sea, rng.randf())
	var roll := rng.randf_range(0.0, TAU)
	var phase := rng.randf_range(0.0, TAU)
	var trunk_range: Vector2 = GeometryScript.TRUNK_RADIUS_RANGES[shape_kind]
	var base_range: Vector2 = GeometryScript.BASE_RADIUS_RANGES[shape_kind]
	var crown_range: Vector2 = GeometryScript.CROWN_RADIUS_RANGES[shape_kind]
	var contact_range: Vector2 = GeometryScript.CONTACT_RADIUS_RANGES[shape_kind]
	var trunk_radius := lerpf(trunk_range.x, trunk_range.y, size_roll) * sea
	var base_radius := lerpf(base_range.x, base_range.y, size_roll) * sea
	var crown_radius := lerpf(crown_range.x, crown_range.y, size_roll) * sea
	var contact_radius := lerpf(contact_range.x, contact_range.y, size_roll) * sea
	var shape_seed := 0.0 if is_static else rng.randf_range(0.0, 100.0)
	var bend_scale := 0.0 if is_static else rng.randf_range(0.85, 1.75)
	var bend_speed := 1.0 if is_static else rng.randf_range(0.72, 1.38)
	var sway_strength := 1.0 if is_static else rng.randf_range(0.8, 1.45)
	var pulse_strength := 0.0 if is_static else rng.randf_range(0.06, 0.16)
	return {
		"name": state_name,
		"direction": direction,
		"static": is_static,
		"shape_kind": shape_kind,
		"roll": roll,
		"phase": phase,
		"shape_seed": shape_seed,
		"bend_scale": bend_scale,
		"bend_speed": bend_speed,
		"sway_strength": sway_strength,
		"pulse_strength": pulse_strength,
		"funnel_height": funnel_height,
		"base_radius": base_radius,
		"trunk_radius": trunk_radius,
		"crown_radius": crown_radius,
		"contact_radius": contact_radius,
		"heading": Vector3.ZERO,
		"speed": 0.0,
		"turn_rate": 0.0,
		"wander_phase": 0.0,
		"orbit": null,
		"contact": null,
	}


func _choose_storm_direction(storm: Dictionary, rng: RandomNumberGenerator) -> Vector3:
	var best := Vector3.FORWARD
	var best_clearance := -INF
	for _attempt in 512:
		var candidate := Vector3(
			rng.randf_range(-1.0, 1.0),
			rng.randf_range(-1.0, 1.0),
			rng.randf_range(-1.0, 1.0)
		).normalized()
		var clearance := INF
		for state in _storm_states:
			var required := _storm_minimum_angle(storm, state)
			clearance = minf(clearance, candidate.angle_to(state.direction) - required)
		for rock_index in body.get_landing_rock_directions().size():
			var required := _storm_rock_minimum_angle(float(storm.contact_radius), body.get_landing_rock_radii()[rock_index])
			clearance = minf(clearance, candidate.angle_to(body.get_landing_rock_directions()[rock_index]) - required)
		if clearance > best_clearance:
			best = candidate
			best_clearance = clearance
	return best


# The crowns must not merge in the deck, nor the whirlpools on the sea.
func _storm_minimum_angle(first: Dictionary, second: Dictionary) -> float:
	var margin: float = body.sea_level() * GeometryScript.SEPARATION_MARGIN_RATIO
	var footprint := clampf((float(first.crown_radius) + float(second.crown_radius) + margin) / body.get_weather_deck_center(), 0.0, 0.95)
	var reach := 0.0
	for storm: Dictionary in [first, second]:
		reach += float(storm.contact_radius) * (POLAR_WHIRL_REACH if bool(storm.static) else WHIRL_REACH)
	return maxf(maxf(STORM_MIN_SEPARATION, asin(footprint)), reach / body.sea_level())


func _storm_rock_minimum_angle(contact_radius: float, rock_radius: float) -> float:
	var margin: float = body.sea_level() * GeometryScript.SEPARATION_MARGIN_RATIO
	var footprint := clampf((contact_radius + rock_radius + margin) / body.sea_level(), 0.0, 0.95)
	return maxf(STORM_ROCK_MIN_SEPARATION, asin(footprint))


func _build_storm_interior() -> void:
	if _storm_interior != null:
		return
	_storm_interior = Node3D.new()
	_storm_interior.name = "StormInterior"
	add_child(_storm_interior)
	var storm_rng := RandomNumberGenerator.new()
	storm_rng.seed = body.rng_seed * 3571 + 1901
	for index in _storm_states.size():
		var state: Dictionary = _storm_states[index]
		var shape_kind := int(state.shape_kind)
		var orbit := Node3D.new()
		orbit.name = String(state.name)
		orbit.basis = _storm_basis_for_direction(state.direction, float(state.roll))
		orbit.set_meta("shape_kind", shape_kind)
		orbit.set_meta("static", bool(state.static))
		_storm_interior.add_child(orbit)
		var funnel_height := float(state.funnel_height)
		var funnel_root := Node3D.new()
		funnel_root.name = "Tornado"
		funnel_root.position = Vector3(body.sea_level() + funnel_height * 0.5, 0.0, 0.0)
		funnel_root.rotation_degrees.z = -90.0
		orbit.add_child(funnel_root)
		var base_phase := float(state.phase)
		var shape_seed := float(state.shape_seed)
		var base_radius := float(state.base_radius)
		var crown_radius := float(state.crown_radius)
		var skeleton := Skeleton3D.new()
		skeleton.name = "TornadoRig"
		skeleton.set_meta("phase", base_phase)
		skeleton.set_meta("static", bool(state.static))
		skeleton.set_meta("funnel_height", funnel_height)
		skeleton.set_meta("motion_length", body.sea_level() * GeometryScript.MOTION_LENGTH_RATIO)
		var bend_scale: float = BEND_BY_SHAPE[shape_kind] * (1.0 if bool(state.static) else float(state.bend_scale))
		var writhe := WRITHE_RATIOS[shape_kind] * body.sea_level()
		skeleton.set_meta("bend_scale", bend_scale)
		skeleton.set_meta("bend_speed", float(state.bend_speed))
		for bone_index in 3:
			skeleton.add_bone(["Lower", "Middle", "Crown"][bone_index])
			var bone_height := lerpf(-funnel_height * 0.5, funnel_height * 0.5, float(bone_index) * 0.5)
			skeleton.set_bone_rest(bone_index, Transform3D(Basis.IDENTITY, Vector3(0.0, bone_height, 0.0)))
		# A bone pose starts at identity, not at rest, and the top bone is never posed afterwards.
		skeleton.reset_bone_poses()
		funnel_root.add_child(skeleton)
		var funnel_mesh := _funnel_meshes[index]
		var skin := skeleton.create_skin_from_rest_transforms()
		var funnel := MeshInstance3D.new()
		funnel.name = "Funnel"
		var funnel_material := ShaderMaterial.new()
		funnel_material.shader = body.config.weather.funnel_shader
		funnel_material.set_shader_parameter("phase", base_phase)
		funnel_material.set_shader_parameter("shape_seed", shape_seed)
		funnel_material.set_shader_parameter("shape_change_amount", 0.0 if bool(state.static) else 1.0)
		funnel_material.set_shader_parameter("sway_strength", float(state.sway_strength))
		funnel_material.set_shader_parameter("pulse_strength", float(state.pulse_strength))
		funnel_material.set_shader_parameter("funnel_height", funnel_height)
		funnel_material.set_shader_parameter("writhe_amplitude", writhe)
		funnel_material.set_shader_parameter("writhe_period", CLOCK_ROLLOVER / roundf(CLOCK_ROLLOVER / WRITHE_PERIODS[shape_kind]))
		funnel_material.set_shader_parameter("writhe_waves", WRITHE_WAVES[shape_kind])
		funnel_material.set_shader_parameter("writhe_phase", base_phase)
		funnel_material.set_shader_parameter("spin_rate", snappedf(SPIN_RATES[shape_kind], TAU / CLOCK_ROLLOVER))
		funnel_material.set_shader_parameter("spin_twist", SPIN_TWISTS[shape_kind])
		funnel_material.set_shader_parameter("spin_bands", float(SPIN_BANDS[shape_kind]))
		funnel_material.set_shader_parameter("streak_scale", clampf(float(state.trunk_radius) / 16.0, 0.5, 2.6))
		funnel_material.set_shader_parameter("foot_lift", LIFT_HEIGHT * float(state.contact_radius) if body.has_drawn_waves() else 0.0)
		if bool(state.static):
			funnel_material.set_shader_parameter("dark_color", POLAR_DARK)
			funnel_material.set_shader_parameter("light_color", POLAR_LIGHT)
			funnel_material.set_shader_parameter("veil_edges", Vector2(0.36, 0.78))
		funnel_material.set_shader_parameter("deck_radius", body.get_weather_deck_center())
		funnel_material.set_shader_parameter("opacity", _storm_visibility)
		funnel.mesh = funnel_mesh
		funnel.skin = skin
		funnel.skeleton = NodePath("..")
		funnel.material_override = funnel_material
		var extent := crown_radius * 1.75 + writhe
		funnel.custom_aabb = AABB(
			Vector3(-extent, -funnel_height * 0.7, -extent),
			Vector3(extent * 2.0, funnel_height * 1.3, extent * 2.0)
		)
		funnel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		skeleton.add_child(funnel)
		_storm_funnel_materials.append(funnel_material)
		var contact := Area3D.new()
		contact.name = "WaterDisplacementVolume"
		contact.position.y = -funnel_height * 0.5 + body.sea_level() * GeometryScript.CONTACT_LIFT_RATIO
		contact.collision_layer = 0
		contact.collision_mask = 0
		contact.monitoring = false
		contact.set_meta("radius", float(state.contact_radius))
		var contact_shape := CollisionShape3D.new()
		var contact_cylinder := CylinderShape3D.new()
		contact_cylinder.radius = float(state.contact_radius)
		contact_cylinder.height = body.sea_level() * GeometryScript.CONTACT_HEIGHT_RATIO
		contact_shape.shape = contact_cylinder
		contact.add_child(contact_shape)
		funnel_root.add_child(contact)
		_storm_orbits.append(orbit)
		_storm_rigs.append(skeleton)
		_storm_contacts.append(contact)
		state.orbit = orbit
		state.contact = contact
		_storm_states[index] = state
	_build_abyss_lights(storm_rng)
	_set_storm_visibility(_storm_visibility)


func _storm_basis_for_direction(direction: Vector3, roll: float) -> Basis:
	var reference := Vector3.UP if absf(direction.y) < 0.92 else Vector3.FORWARD
	var tangent := reference.cross(direction).normalized()
	var binormal := direction.cross(tangent).normalized()
	return Basis(direction, tangent, binormal).rotated(direction, roll)


func _build_tornado_mesh(funnel_height: float, base_radius: float, trunk_radius: float, crown_radius: float, phase: float, shape_kind: int, shape_seed: float, randomize_shape: bool) -> ArrayMesh:
	const RADIAL_SEGMENTS := 64
	const HEIGHT_SEGMENTS := 72
	const SUNK_SEGMENTS := 4
	const SUNK_NARROWING := 0.15
	var sea := body.sea_level()
	var gap: float = GeometryScript.deck_gap(sea)
	# A wide foot gets no wide apron: flat over the sunk dish, it would read as a floating sheet.
	var flare_scale: float = 1.0 + minf(1.2, sea * GeometryScript.FOOT_SPREAD_RATIO / base_radius)
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var indices := PackedInt32Array()
	for ring in SUNK_SEGMENTS + HEIGHT_SEGMENTS + 1:
		var height_fraction := float(maxi(ring - SUNK_SEGMENTS, 0)) / float(HEIGHT_SEGMENTS)
		var sunk := float(maxi(SUNK_SEGMENTS - ring, 0)) / float(SUNK_SEGMENTS)
		var foot := clampf(1.0 - height_fraction * gap / (sea * GeometryScript.FOOT_HEIGHT_RATIO), 0.0, 1.0)
		var flare := lerpf(1.0, flare_scale, pow(foot, 2.8)) * (1.0 - SUNK_NARROWING * sunk)
		var depth: float = sunk * sea * GeometryScript.FOOT_DEPTH_RATIO
		var crown_blend := _tornado_profile_blends(height_fraction, shape_kind).y
		var centre := _tornado_centre_offset(height_fraction, phase, shape_kind, shape_seed, randomize_shape)
		var distance: float = sea + GeometryScript.funnel_rise(sea, funnel_height, height_fraction)
		var follow := smoothstep(0.35, GeometryScript.TRUMPET_START, height_fraction)
		# The top bone never moves, so the top quarter stays put against the shell.
		var lower_weight := clampf(1.0 - height_fraction * 2.0, 0.0, 1.0)
		var upper_weight := smoothstep(0.5, 0.75, height_fraction)
		var middle_weight := 1.0 - lower_weight - upper_weight
		for segment in RADIAL_SEGMENTS + 1:
			var radial_fraction := float(segment) / float(RADIAL_SEGMENTS)
			var angle := radial_fraction * TAU
			var ring_radius := _tornado_ring_radius(height_fraction, angle, base_radius, trunk_radius, crown_radius, phase, shape_kind, shape_seed, randomize_shape) * flare
			var radial := Vector3(cos(angle), 0.0, sin(angle))
			var point := Vector3(centre.x, 0.0, centre.y) + radial * ring_radius
			# Wide rings follow the curve of the deck: every rim vertex ends at the same planet radius.
			var axial := lerpf(distance, sqrt(distance * distance - point.length_squared()), follow)
			# The foot follows the curve of the sea, easing into the flat rings above it.
			var sag := sea - sqrt(maxf(sea * sea - point.length_squared(), 0.0))
			point.y = axial - sag * foot - depth - sea - funnel_height * 0.5
			vertices.append(point)
			normals.append(radial)
			colors.append(Color(lower_weight, middle_weight, upper_weight, crown_blend))
			uvs.append(Vector2(radial_fraction, height_fraction - depth / gap))
			bones.append_array(PackedInt32Array([0, 1, 2, 0]))
			weights.append_array(PackedFloat32Array([lower_weight, middle_weight, upper_weight, 0.0]))
	for ring in SUNK_SEGMENTS + HEIGHT_SEGMENTS:
		for segment in RADIAL_SEGMENTS:
			var first := ring * (RADIAL_SEGMENTS + 1) + segment
			var next := first + RADIAL_SEGMENTS + 1
			indices.append_array(PackedInt32Array([first, next, first + 1, first + 1, next, next + 1]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_BONES] = bones
	arrays[Mesh.ARRAY_WEIGHTS] = weights
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _tornado_profile_blends(height_fraction: float, shape_kind: int) -> Vector2:
	match shape_kind:
		0:
			return Vector2(smoothstep(0.0, 0.3, height_fraction), _flare(height_fraction, 0.42, 2.8))
		1:
			return Vector2(smoothstep(-0.2, 0.7, height_fraction), _flare(height_fraction, 0.35, 2.4))
		2:
			return Vector2(smoothstep(0.0, 0.45, height_fraction), _flare(height_fraction, 0.34, 2.0))
		3:
			return Vector2(smoothstep(0.0, 0.4, height_fraction), _flare(height_fraction, 0.4, 2.3))
	return Vector2(smoothstep(0.0, 0.3, height_fraction), _flare(height_fraction, 0.5, 1.7))


func _flare(height_fraction: float, start: float, power: float) -> float:
	return pow(clampf((height_fraction - start) / (1.0 - start), 0.0, 1.0), power)


# Funnel radius around its centre line, lobes included.
func _tornado_ring_radius(height_fraction: float, angle: float, base_radius: float, trunk_radius: float, crown_radius: float, phase: float, shape_kind: int, shape_seed: float, randomize_shape: bool) -> float:
	var blends := _tornado_profile_blends(height_fraction, shape_kind)
	var profile_radius := lerpf(lerpf(base_radius, trunk_radius, blends.x), crown_radius, blends.y)
	var broad_lobe := sin(angle * 2.0 + height_fraction * 8.0 + phase) * lerpf(0.025, 0.11, blends.y)
	var fine_lobe := sin(angle * 7.0 - height_fraction * 19.0 + phase * 2.3) * 0.045
	var vertical_bulge := 0.0
	if randomize_shape:
		broad_lobe = sin(angle * roundf(lerpf(1.5, 3.5, _tornado_shape_random(shape_seed, 4.0))) + height_fraction * lerpf(5.0, 12.0, _tornado_shape_random(shape_seed, 5.0)) + phase) * lerpf(0.035, 0.16, blends.y)
		fine_lobe = sin(angle * roundf(lerpf(5.0, 10.0, _tornado_shape_random(shape_seed, 6.0))) - height_fraction * lerpf(14.0, 27.0, _tornado_shape_random(shape_seed, 7.0)) + phase * 2.3) * lerpf(0.025, 0.075, _tornado_shape_random(shape_seed, 8.0))
		vertical_bulge = sin(height_fraction * lerpf(2.0, 4.5, _tornado_shape_random(shape_seed, 9.0)) * PI + shape_seed) * lerpf(0.015, 0.05, _tornado_shape_random(shape_seed, 10.0))
	vertical_bulge *= 1.0 - smoothstep(GeometryScript.TRUMPET_START, 1.0, height_fraction)
	# Folds keep their size in metres, or a wide funnel crumples like cloth.
	var fold := minf(1.0, body.sea_level() * FOLD_RADIUS_RATIO / profile_radius)
	# Drifting funnels are smooth columns, only the polar walls are rugged.
	if randomize_shape:
		fold *= 0.35
	return profile_radius * (1.0 + (broad_lobe + fine_lobe + vertical_bulge) * fold)


func _tornado_shape_random(shape_seed: float, channel: float) -> float:
	return fposmod(sin(shape_seed * 12.9898 + channel * 78.233) * 43758.5453, 1.0)


# Coefficients are fractions of the motion length, applied once at the end. Zero at the rim.
func _tornado_centre_offset(height_fraction: float, phase: float, shape_kind: int, shape_seed: float, randomize_shape: bool) -> Vector2:
	var centre := Vector2.ZERO
	var rise := smoothstep(0.0, 0.3, height_fraction)
	match shape_kind:
		0:
			centre = Vector2(sin(height_fraction * PI * 1.3), cos(height_fraction * PI)) * rise * 0.10
		1:
			centre = Vector2(height_fraction * 0.08, sin(height_fraction * PI) * 0.02)
		2:
			centre = Vector2(sin(height_fraction * PI) * 0.07, 0.0) * rise
		3:
			centre = Vector2(height_fraction * 0.04, 0.0)
		_:
			centre = Vector2(sin(height_fraction * 5.0), cos(height_fraction * 4.0)) * height_fraction * 0.005
	if randomize_shape:
		var irregular_frequency := lerpf(1.7, 3.8, _tornado_shape_random(shape_seed, 0.0))
		var irregular_amplitude := lerpf(0.017, 0.069, _tornado_shape_random(shape_seed, 1.0))
		var irregular := Vector2(
			sin(height_fraction * PI * irregular_frequency + shape_seed),
			cos(height_fraction * PI * (irregular_frequency * 0.73) + shape_seed * 1.37)
		) * pow(height_fraction, 1.25) * irregular_amplitude
		centre += irregular
	return centre.rotated(phase) * body.sea_level() * GeometryScript.MOTION_LENGTH_RATIO * (1.0 - smoothstep(0.75, 1.0, height_fraction))


func _build_abyss_lights(storm_rng: RandomNumberGenerator) -> void:
	var ocean_radius: float = body.sea_level()
	var glow_material := StandardMaterial3D.new()
	glow_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow_material.albedo_color = Color(0.08, 0.8, 0.68)
	glow_material.emission_enabled = true
	glow_material.emission = Color(0.12, 1.0, 0.78)
	glow_material.emission_energy_multiplier = 2.2
	for index in 9:
		var direction := Vector3(
			storm_rng.randf_range(-1.0, 1.0),
			storm_rng.randf_range(-1.0, 1.0),
			storm_rng.randf_range(-1.0, 1.0)
		).normalized()
		var source := Node3D.new()
		source.name = "CoreGlow%d" % index
		source.position = direction * (body.get_core_radius() * storm_rng.randf_range(1.028, 1.110))
		_storm_interior.add_child(source)
		var glow := MeshInstance3D.new()
		var glow_mesh := SphereMesh.new()
		glow_mesh.radius = storm_rng.randf_range(0.005, 0.011) * ocean_radius
		glow_mesh.height = glow_mesh.radius * 2.0
		glow.mesh = glow_mesh
		glow.material_override = glow_material
		glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		glow.transparency = 1.0 - _storm_visibility
		source.add_child(glow)
		_storm_glows.append(glow)
		var light := OmniLight3D.new()
		light.light_color = Color(0.12, 0.95, 0.75)
		var base_energy := storm_rng.randf_range(1.4, 2.3)
		light.set_meta("base_energy", base_energy)
		light.light_energy = base_energy * _storm_visibility
		light.omni_range = storm_rng.randf_range(0.145, 0.218) * ocean_radius
		light.omni_attenuation = 1.35
		light.shadow_enabled = false
		source.add_child(light)
		_storm_lights.append(light)


func _clear_storm_interior() -> void:
	if _storm_interior == null:
		return
	for index in _storm_states.size():
		var state: Dictionary = _storm_states[index]
		state.orbit = null
		state.contact = null
		_storm_states[index] = state
	_storm_interior.queue_free()
	_storm_interior = null
	_storm_orbits.clear()
	_storm_rigs.clear()
	_storm_contacts.clear()
	_storm_funnel_materials.clear()
	_storm_glows.clear()
	_storm_lights.clear()
	_storm_visibility = 0.0


# A drifting tornado swallows whoever comes close instead of walling them out: the funnel sucks the player
# towards its axis, spins them around it and lifts them along it, then releases the lift under the
# crown so the ride ends as a ballistic throw.
func _get_storm_push(world_position: Vector3) -> Vector3:
	if not body.weather_enabled or _storm_states.is_empty():
		return Vector3.ZERO
	var offset := world_position - body.global_position
	if offset.length_squared() < 0.0001:
		return Vector3.ZERO
	var ocean_radius := body.sea_level()
	# Radial, so both ends of the push follow the curve of the sea and of the deck.
	var altitude := offset.length() - ocean_radius
	var fade_depth := ocean_radius * STORM_FADE_RATIO
	var ceiling := body.get_weather_deck_outer_radius() - ocean_radius
	var edge_fade := smoothstep(-fade_depth, 0.0, altitude) * (1.0 - smoothstep(ceiling - fade_depth, ceiling, altitude))
	if edge_fade <= 0.0:
		return Vector3.ZERO
	var result := Vector3.ZERO
	for state in _storm_states:
		if bool(state.static):
			continue
		var axis := (body.global_basis * (state.direction as Vector3)).normalized()
		var along_axis := offset.dot(axis)
		# The far side of the planet is just as close to the axis line.
		if along_axis <= 0.0:
			continue
		var lateral := offset - axis * along_axis
		var height_fraction := clampf(altitude / float(state.funnel_height), 0.0, 1.0)
		var catch_radius := _storm_catch_radius(state, height_fraction)
		var lateral_distance := lateral.length()
		if lateral_distance >= catch_radius:
			continue
		var radial_fraction := lateral_distance / catch_radius
		var grip := 1.0 - smoothstep(0.35, 1.0, radial_fraction)
		var lift_fade := 1.0 - smoothstep(STORM_LIFT_RELEASE_FRACTION, 1.0, height_fraction)
		result += axis * body.surface_gravity * STORM_LIFT_GRAVITY_SCALE * grip * lift_fade
		if lateral_distance <= 0.001:
			continue
		# Suction and swirl have no defined direction on the axis, and both fade to nothing there so
		# the middle of the funnel is a clean updraft.
		var inward := -lateral / lateral_distance
		var wall_fraction := minf(radial_fraction / 0.35, 1.0)
		result += inward * body.surface_gravity * STORM_SUCTION_GRAVITY_SCALE * grip * wall_fraction
		result += axis.cross(inward) * body.surface_gravity * STORM_SWIRL_GRAVITY_SCALE * grip * wall_fraction
	return result * edge_fade


# Follows the drawn silhouette, lobes included in the margin.
func _storm_catch_radius(state: Dictionary, height_fraction: float) -> float:
	return maxf(float(state.contact_radius), _storm_profile_radius(state, height_fraction)) * STORM_CATCH_MARGIN


func _storm_profile_radius(state: Dictionary, height_fraction: float) -> float:
	var blends := _tornado_profile_blends(height_fraction, int(state.shape_kind))
	return lerpf(lerpf(float(state.base_radius), float(state.trunk_radius), blends.x), float(state.crown_radius), blends.y)


func _wall_radius(state: Dictionary, altitude: float) -> float:
	return _storm_profile_radius(state, clampf(altitude / body.get_weather_deck_gap(), 0.0, 1.0)) * WALL_DRAWN_SCALE + WALL_MARGIN


# Repeats whirl_lift() and surface_offset() of ocean_effect.glsl: change both together.
func shape_sea(offset: Vector3, waves: float, time: float) -> float:
	if _storm_visibility <= 0.0:
		return waves
	var up := offset.normalized()
	var calm := 0.0
	var lift := 0.0
	for state in _storm_states:
		var contact_radius := float(state.contact_radius)
		var reach := POLAR_WHIRL_REACH if bool(state.static) else WHIRL_REACH
		var axis := (body.global_basis * (state.direction as Vector3)).normalized()
		var range_ratio := up.distance_to(axis) * body.sea_level() / contact_radius
		if range_ratio >= reach:
			continue
		var climb := pow(minf((reach - range_ratio) / (reach - (LIFT_FOOT_POLAR if bool(state.static) else LIFT_FOOT)), 1.0), LIFT_CURVE)
		var side := axis.cross(WHIRL_REFERENCE).normalized()
		var from_axis := up - axis
		var wound := atan2(from_axis.dot(axis.cross(side)), from_axis.dot(side)) - WHIRL_TWIST * log(range_ratio + 0.3) + TAU * fposmod(time / WHIRL_TURN, 1.0)
		var ribs := sin(wound * WHIRL_ARMS) * 0.17 + sin(wound * 13.0 + range_ratio * 3.0) * 0.05
		calm = maxf(calm, climb)
		lift += LIFT_HEIGHT * contact_radius * climb * (1.0 + ribs)
	return waves * (1.0 - 0.6 * calm) + lift


# The polar giants are walls, not rides: the closing speed shrinks to nothing on the wall, anyone
# inside is thrown out, and the wind sweeps them around it. The velocity is relative to the body.
func constrain_velocity(world_position: Vector3, relative_velocity: Vector3) -> Vector3:
	if not body.weather_enabled or _storm_states.is_empty():
		return relative_velocity
	var sea := body.sea_level()
	var offset := world_position - body.global_position
	var distance := offset.length()
	var ceiling := body.get_weather_deck_outer_radius() + sea * WALL_CEILING_RATIO
	var band := sea * WALL_BAND_RATIO
	if distance > ceiling + band or distance < 0.001:
		return relative_velocity
	for index in 2:
		var state: Dictionary = _storm_states[index]
		var axis := (body.global_basis * (state.direction as Vector3)).normalized()
		var along := offset.dot(axis)
		if along <= 0.0:
			continue
		var lateral := offset - axis * along
		var reach := lateral.length()
		if reach >= float(state.crown_radius) * WALL_DRAWN_SCALE + WALL_MARGIN + band:
			continue
		var out := lateral / reach if reach > 0.001 else axis.cross(Vector3.RIGHT if absf(axis.x) < 0.9 else Vector3.UP).normalized()
		var up := offset / distance
		var altitude := distance - sea
		# A little below the ceiling still counts as above it, so resting there never reads as inside.
		var beside := distance < ceiling - WALL_MARGIN
		var gap := 0.0
		var normal := up
		var slope := 0.0
		if beside:
			gap = reach - _wall_radius(state, altitude)
			slope = _wall_radius(state, altitude + 0.5) - _wall_radius(state, altitude - 0.5)
			normal = out - up * slope
		else:
			var over := maxf(distance - ceiling, 0.0)
			var aside := maxf(reach - _wall_radius(state, ceiling - sea), 0.0)
			gap = sqrt(aside * aside + over * over)
			if gap > 0.001:
				normal = (out * aside + up * over) / gap
		if gap >= band:
			continue
		var result := relative_velocity
		var near := clampf(1.0 - gap / band, 0.0, 1.0)
		if beside and gap < 0.0:
			var climb := result.dot(up)
			if climb < 0.0:
				result -= up * climb
			var wanted := WALL_EJECT_SPEED + minf(-gap * 2.0, sea * 0.25) + slope * maxf(climb, 0.0)
			result += out * maxf(wanted - result.dot(out), 0.0)
		else:
			var closing := -result.dot(normal)
			# On top the floor pushes back up, or thrust added after this call would sink through it.
			var allowed := (gap if beside else gap - WALL_MARGIN) * WALL_BRAKE_RATE
			if closing > allowed:
				result += normal * ((closing - allowed) / normal.length_squared())
			if not beside:
				result += out * maxf(WALL_SLIDE_SPEED * near - result.dot(out), 0.0)
				# No swirl up there: around so short a radius it would fling the rider into space.
				return result
		var tangent := axis.cross(-out).normalized()
		result += tangent * maxf(sea * WALL_SWIRL_RATIO * near - result.dot(tangent), 0.0)
		return result
	return relative_velocity


func _set_storm_visibility(value: float) -> void:
	_storm_visibility = clampf(value, 0.0, 1.0)
	for material in _storm_funnel_materials:
		material.set_shader_parameter("opacity", _storm_visibility)
	for glow in _storm_glows:
		glow.transparency = 1.0 - _storm_visibility
	for light in _storm_lights:
		light.light_energy = float(light.get_meta("base_energy")) * _storm_visibility


func _update_storm_motion(delta: float) -> void:
	var rock_directions := body.get_landing_rock_directions()
	var count := _storm_states.size()
	for index in count:
		var state: Dictionary = _storm_states[index]
		if bool(state.static):
			continue
		var direction: Vector3 = state.direction
		var heading: Vector3 = state.heading
		heading = heading.rotated(direction, sin(_storm_elapsed * float(state.turn_rate) + float(state.wander_phase)) * DRIFT_WANDER_TURN * delta)
		# Steer away before the limit, so the hard separation below only ever nudges.
		var away := Vector3.ZERO
		for other in count:
			if other != index:
				away += _storm_avoidance(direction, _storm_states[other].direction, _pair_minimum_angles[index * count + other])
		for rock_index in rock_directions.size():
			away += _storm_avoidance(direction, rock_directions[rock_index], _rock_minimum_angles[index * rock_directions.size() + rock_index])
		if away.length_squared() > 0.000001:
			var turn := DRIFT_AVOID_TURN * minf(away.length(), 1.0) * delta
			heading = heading.rotated(direction, clampf(heading.signed_angle_to(away, direction), -turn, turn))
		var step := float(state.speed) * delta
		state.direction = (direction * cos(step) + heading * sin(step)).normalized()
		state.heading = (heading - (state.direction as Vector3) * heading.dot(state.direction)).normalized()
		_storm_states[index] = state
	for _iteration in 3:
		for first_index in _storm_states.size():
			for second_index in range(first_index + 1, _storm_states.size()):
				_enforce_storm_pair_separation(first_index, second_index)
		for state_index in _storm_states.size():
			var state: Dictionary = _storm_states[state_index]
			if bool(state.static):
				continue
			var direction: Vector3 = state.direction
			for rock_index in rock_directions.size():
				var required := _rock_minimum_angles[state_index * rock_directions.size() + rock_index]
				var angle := direction.angle_to(rock_directions[rock_index])
				if angle < required:
					direction = _move_direction_away(direction, rock_directions[rock_index], required - angle)
			state.direction = direction
			_storm_states[state_index] = state
	for state in _storm_states:
		var orbit: Node3D = state.orbit as Node3D
		if is_instance_valid(orbit):
			orbit.basis = _storm_basis_for_direction(state.direction, float(state.roll))


func _storm_avoidance(direction: Vector3, anchor: Vector3, required: float) -> Vector3:
	var angle := direction.angle_to(anchor)
	var weight := clampf((required + DRIFT_AVOID_BAND - angle) / DRIFT_AVOID_BAND, 0.0, 1.0)
	if weight <= 0.0:
		return Vector3.ZERO
	return (direction * cos(angle) - anchor).normalized() * weight * weight * 2.0


func _enforce_storm_pair_separation(first_index: int, second_index: int) -> void:
	var first: Dictionary = _storm_states[first_index]
	var second: Dictionary = _storm_states[second_index]
	var first_direction: Vector3 = first.direction
	var second_direction: Vector3 = second.direction
	var required := _pair_minimum_angles[first_index * _storm_states.size() + second_index]
	var angle := first_direction.angle_to(second_direction)
	if angle >= required or (bool(first.static) and bool(second.static)):
		return
	var correction := required - angle
	if bool(first.static):
		second.direction = _move_direction_away(second_direction, first_direction, correction)
	elif bool(second.static):
		first.direction = _move_direction_away(first_direction, second_direction, correction)
	else:
		first.direction = _move_direction_away(first_direction, second_direction, correction * 0.5)
		second.direction = _move_direction_away(second_direction, first_direction, correction * 0.5)
	_storm_states[first_index] = first
	_storm_states[second_index] = second


func _move_direction_away(direction: Vector3, anchor: Vector3, angle: float) -> Vector3:
	var current_angle := direction.angle_to(anchor)
	var away := direction * cos(current_angle) - anchor
	if away.length_squared() < 0.0001:
		away = direction.cross(Vector3.UP if absf(direction.y) < 0.9 else Vector3.RIGHT)
	return (direction * cos(angle) + away.normalized() * sin(angle)).normalized()


func _update_clouds() -> void:
	var sun := get_tree().get_first_node_in_group("sun") as Node3D
	if sun != null:
		_set_deck_parameter("sun_direction", body.global_basis.inverse() * (sun.global_position - body.global_position).normalized())
	var cyclones := PackedVector4Array()
	for state in _storm_states:
		var axis: Vector3 = state.direction
		cyclones.append(Vector4(axis.x, axis.y, axis.z, float(state.crown_radius) * CYCLONE_REACH / body.get_weather_deck_center()))
	_set_deck_parameter("cyclones", cyclones)


# The shell and the funnel cores shade the same deck, so they must always agree.
func _set_deck_parameter(parameter: StringName, value: Variant) -> void:
	_cloud_material.set_shader_parameter(parameter, value)
	for material in _storm_funnel_materials:
		material.set_shader_parameter(parameter, value)


func _update_funnel_frames() -> void:
	for index in _storm_funnel_materials.size():
		var orbit := _storm_orbits[index]
		_storm_funnel_materials[index].set_shader_parameter("funnel_to_planet", orbit.transform * (orbit.get_child(0) as Node3D).transform)


# Strikes stay outside the deck unlit: from space only the glow through the clouds shows.
func _update_lightning(delta: float, camera: Camera3D, visibility: float) -> void:
	var viewer := body.to_local(camera.global_position)
	if visibility > 0.0:
		_lightning.advance(delta, viewer, body.global_basis.inverse() * -camera.global_basis.z)
	else:
		_lightning.stop()
	var flash := _lightning.flash
	body.weather_flash = flash * FLASH_ON_SEA
	if flash <= 0.0 and not _lit_by_flash:
		return
	_lit_by_flash = flash > 0.0
	var direction := _lightning.strike_direction
	_set_deck_parameter("strike", Vector4(direction.x, direction.y, direction.z, flash))
	for material in _storm_funnel_materials:
		material.set_shader_parameter("flash", flash * 0.35)


func _update_storms(delta: float) -> void:
	if not body.weather_enabled:
		return
	_storm_elapsed += delta
	var camera := body.get_viewport().get_camera_3d()
	if camera == null:
		return
	var camera_distance := camera.global_position.distance_to(body.global_position)
	var ocean_radius := body.sea_level()
	var preload_radius: float = GeometryScript.streaming_radius(ocean_radius, GeometryScript.PRELOAD_RATIO)
	var full_visibility_radius: float = GeometryScript.streaming_radius(ocean_radius, GeometryScript.FULL_VISIBILITY_RATIO)
	var fade_radius: float = GeometryScript.streaming_radius(ocean_radius, GeometryScript.FADE_RATIO)
	var unload_radius: float = GeometryScript.streaming_radius(ocean_radius, GeometryScript.UNLOAD_RATIO)
	var loaded_visibility := 1.0 - smoothstep(full_visibility_radius, fade_radius, camera_distance)
	var visibility: float = loaded_visibility * GeometryScript.interior_visibility(ocean_radius, camera_distance)
	_update_clouds()
	# Nobody can tell the storms drift from another world.
	if camera_distance <= unload_radius:
		_update_storm_motion(delta)
	_update_lightning(delta, camera, visibility)
	if camera_distance <= preload_radius and _storm_interior == null:
		_set_storm_visibility(visibility)
		_build_storm_interior()
	elif camera_distance > unload_radius and _storm_interior != null:
		_clear_storm_interior()
	if _storm_interior == null:
		return
	_set_storm_visibility(visibility)
	_storm_interior.visible = visibility > 0.0
	if visibility <= 0.0:
		return
	_update_funnel_frames()
	for rig_index in _storm_rigs.size():
		var rig := _storm_rigs[rig_index]
		var phase := float(rig.get_meta("phase"))
		var bend_scale := float(rig.get_meta("bend_scale"))
		var bend_speed := float(rig.get_meta("bend_speed"))
		var motion_length := float(rig.get_meta("motion_length"))
		# Tilts turn about a longer lever in a taller funnel: scaled so they keep their reach in metres.
		var tilt_scale := motion_length / float(rig.get_meta("funnel_height"))
		for bone_index in 2:
			var height_weight := float(bone_index + 1) / 3.0
			var churn := _storm_elapsed * (1.15 + height_weight * 0.72) * STORM_MOTION_SCALE * bend_speed + phase + float(bone_index) * 1.8
			if bool(rig.get_meta("static")):
				var tilt := Vector3(sin(churn * 0.43), 0.0, cos(churn * 0.37)) * (0.025 + height_weight * 0.055) * bend_scale * tilt_scale
				var twist := Quaternion(Vector3.UP, sin(churn * 0.53) * (0.08 + height_weight * 0.15) * bend_scale)
				rig.set_bone_pose_rotation(bone_index, Basis.from_euler(tilt).get_rotation_quaternion() * twist)
				var rest_position := rig.get_bone_rest(bone_index).origin
				rig.set_bone_pose_position(bone_index, rest_position + Vector3(sin(churn * 0.71), 0.0, cos(churn * 0.57)) * height_weight * 0.007 * bend_scale * motion_length)
				continue
			var secondary_churn := _storm_elapsed * 0.19 * bend_speed + phase * 1.7 + float(bone_index) * 0.9
			var tilt := Vector3(sin(churn * 0.43) + sin(secondary_churn) * 0.45, 0.0, cos(churn * 0.37) + cos(secondary_churn * 0.83) * 0.4) * (0.04 + height_weight * 0.085) * bend_scale * tilt_scale
			var twist := Quaternion(Vector3.UP, sin(churn * 0.53) * (0.1 + height_weight * 0.18) * bend_scale)
			rig.set_bone_pose_rotation(bone_index, Basis.from_euler(tilt).get_rotation_quaternion() * twist)
			var rest_position := rig.get_bone_rest(bone_index).origin
			var sway := Vector3(sin(churn * 0.71) + sin(secondary_churn * 1.13) * 0.65, 0.0, cos(churn * 0.57) + cos(secondary_churn) * 0.6)
			rig.set_bone_pose_position(bone_index, rest_position + sway * height_weight * 0.016 * bend_scale * motion_length)

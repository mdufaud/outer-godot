extends SceneTree

const ReportScript := preload("res://tests/shared/test_report.gd")
const ContractScript := preload("res://tests/shared/planet_contract.gd")
const VariantsScript := preload("res://tests/shared/config_variants.gd")
const TestWorldScript := preload("res://tests/shared/test_world.gd")

const BODY_ID := &"Cyclops"

var report := ReportScript.new()


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	for variant in VariantsScript.build(BODY_ID):
		ContractScript.run(self, variant.config, report, "Cyclops %s" % variant.label)
		_test_storm_world(variant.config, "Cyclops %s" % variant.label)
	_test_drawn_waves()
	_test_moons()
	report.finish("Cyclops tests", self)


# Cyclops is the drowned storm world: the sea covers the terrain everywhere, the sea bed stays a
# real floor above the core, and the cloud deck sits over open water.
func _test_storm_world(config: PlanetConfig, label: String) -> void:
	report.expect(config.ocean.enabled, "%s: the storm ocean is gone" % label)
	report.expect(config.weather.enabled, "%s: the storms are gone" % label)
	report.expect(not config.atmosphere.enabled, "%s: an atmosphere was added over the storm deck" % label)
	report.expect(config.core_radius > 0.0, "%s: the ocean lost its floor" % label)
	report.expect(config.weather.rock_count > 0, "%s: the only dry ground, the landing rocks, is gone" % label)
	var body := TestWorldScript.spawn_body(self, config)
	var sea := body.sea_level()
	var deepest := INF
	for direction in TestWorldScript.sphere_directions():
		deepest = minf(deepest, body.get_surface_radius_towards(direction))
	report.expect(deepest > body.get_core_radius() * 0.5, "%s: the sea bed collapsed towards the core" % label)
	report.expect(sea > body.get_core_radius(), "%s: the abyss has no depth" % label)
	report.expect(body.get_weather_deck_inner_radius() > sea, "%s: the cloud deck dips into the sea" % label)
	report.expect(is_equal_approx(body.global_position.distance_to(body.get_landing_point(Vector3.UP)), sea), "%s: landing no longer happens on the water" % label)
	body.queue_free()


# What floats follows the sea the shader draws: same trains, same constants, and a sea that moves.
func _test_drawn_waves() -> void:
	var shader := FileAccess.get_file_as_string("res://game/rendering/shaders/ocean_effect.glsl")
	for entry: Array in [["WAVE_SHRINK", PlanetBody.WAVE_SHRINK], ["WAVE_FADE", PlanetBody.WAVE_FADE], ["WAVE_WEIGHT", PlanetBody.WAVE_WEIGHT], ["WAVE_MEAN", PlanetBody.WAVE_MEAN], ["WAVE_GAIN", PlanetBody.WAVE_GAIN], ["WAVE_DRAG", PlanetBody.WAVE_DRAG], ["LIFT_HEIGHT", CyclopsStorms.LIFT_HEIGHT], ["WHIRL_ARMS", CyclopsStorms.WHIRL_ARMS], ["WHIRL_TWIST", CyclopsStorms.WHIRL_TWIST], ["WHIRL_TURN", CyclopsStorms.WHIRL_TURN], ["LIFT_CURVE", CyclopsStorms.LIFT_CURVE], ["LIFT_FOOT", CyclopsStorms.LIFT_FOOT], ["LIFT_FOOT_POLAR", CyclopsStorms.LIFT_FOOT_POLAR], ["WHIRL_REACH", CyclopsStorms.WHIRL_REACH], ["WHIRL_REACH_POLAR", CyclopsStorms.POLAR_WHIRL_REACH]]:
		report.expect_close(shader.get_slice("const float %s = " % entry[0], 1).get_slice(";", 0).to_float(), entry[1], 0.00001, "The shader and the physics disagree on %s" % entry[0])
	report.expect(shader.contains("const int WAVE_SHAPE = %d;" % PlanetBody.WAVE_DIRECTIONS.size()), "The physics floats on another number of wave trains than drawn")
	var trains := shader.get_slice("WAVE_DIRECTIONS[10] = vec3[10](", 1)
	for index in PlanetBody.WAVE_DIRECTIONS.size():
		var numbers := trains.get_slice("vec3(", index + 1).get_slice(")", 0).split_floats(",")
		report.expect(Vector3(numbers[0], numbers[1], numbers[2]).is_equal_approx(PlanetBody.WAVE_DIRECTIONS[index]), "Wave train %d heads elsewhere in the shader" % index)
	var body := TestWorldScript.spawn_body(self, TestWorldScript.authored_config(BODY_ID))
	var highest := -INF
	var lowest := INF
	for direction in TestWorldScript.sphere_directions():
		for step in 12:
			var height := body.wave_height(direction * body.sea_level(), step * 0.7)
			highest = maxf(highest, height)
			lowest = minf(lowest, height)
	report.expect(highest < body.ocean_swell_height and lowest > -body.ocean_swell_height, "The storm waves leave their bounds: %.1f to %.1f m" % [lowest, highest])
	report.expect(highest - lowest > 5.0, "The storm sea is calm: %.1f m from trough to crest" % (highest - lowest))
	body.queue_free()


func _test_moons() -> void:
	for moon_id in [&"Tumbling Bean", &"Watchful Eye"]:
		var entry := TestWorldScript.get_entry(moon_id)
		report.expect(entry.orbit_parent_id == &"cyclops", "%s stopped orbiting Cyclops" % moon_id)
		var moon := TestWorldScript.authored_config(moon_id)
		report.expect(not moon.ocean.enabled, "%s must stay dry, Cyclops is the water world" % moon_id)
		report.expect(moon.radius < TestWorldScript.authored_config(BODY_ID).radius, "%s is no longer smaller than Cyclops" % moon_id)

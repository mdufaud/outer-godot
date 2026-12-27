class_name ClimateLens
extends ColorRect

# Heat shimmer and visor frost, driven by the climate of the world underfoot.

const LensShader := preload("res://game/rendering/shaders/climate_lens.gdshader")

const HEAT_RATE := 0.8
# Frost creeps in over half a minute and melts in a few seconds.
const FROST_GROWTH_RATE := 1.0 / 30.0
const FROST_MELT_RATE := 0.25
# The ship is heated and ventilated: only a hint of the climate gets in.
const SHELTERED := 0.3
const BREATH_PERIOD := 4.2

var _heat := 0.0
var _frost := 0.0
var _breath_time := 0.0
var _lens := ShaderMaterial.new()


func _init() -> void:
	_lens.shader = LensShader
	material = _lens
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	visible = false


# 1 on the ground, 0 once the world is out of reach.
static func exposure(altitude: float, radius: float) -> float:
	return 1.0 - smoothstep(radius * 0.2, radius * 0.6, altitude)


func update(delta: float, camera: Camera3D, body: PlanetBody, sheltered: bool, submerged: bool) -> void:
	var heat_target := 0.0
	var frost_target := 0.0
	var up := Vector3.UP
	if body != null:
		var offset := camera.global_position - body.global_position
		up = offset.normalized()
		var reach := exposure(offset.length() - body.radius, body.radius) * (SHELTERED if sheltered else 1.0) * float(not submerged)
		heat_target = body.config.climate.heat * reach
		frost_target = body.config.climate.cold * reach
	_heat = move_toward(_heat, heat_target, delta * HEAT_RATE)
	_frost = move_toward(_frost, frost_target, delta * (FROST_GROWTH_RATE if frost_target > _frost else FROST_MELT_RATE))
	visible = _heat > 0.001 or _frost > 0.001
	if not visible:
		return
	_breath_time = fmod(_breath_time + delta, BREATH_PERIOD)
	var exhale := smoothstep(0.0, 0.5, _breath_time) * (1.0 - smoothstep(0.7, 2.6, _breath_time))
	var half_height := tan(deg_to_rad(camera.fov) * 0.5)
	var screen := get_viewport_rect().size
	_lens.set_shader_parameter("heat", _heat)
	_lens.set_shader_parameter("frost", _frost)
	_lens.set_shader_parameter("breath", exhale * frost_target * float(not sheltered))
	_lens.set_shader_parameter("up", camera.global_basis.inverse() * up)
	_lens.set_shader_parameter("view_tangent", Vector2(half_height * screen.x / maxf(screen.y, 1.0), half_height))

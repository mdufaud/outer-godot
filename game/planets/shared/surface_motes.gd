class_name SurfaceMotes
extends MultiMeshInstance3D

# Embers, driven snow or rain around the viewer. Each mote is a fixed seed wrapped into a cube of air by
# the vertex shader, so the field costs nothing on the CPU and stays put when the viewer moves.

const MotesShader := preload("res://game/planets/shared/shaders/surface_motes.gdshader")

const WIND_AXIS := Vector3(0.28, 0.93, 0.24)

const EMBERS := {"speed": 1.1, "climb": 2.1, "box": 26.0, "count": 900, "color": Color(1.0, 0.36, 0.06), "energy": 4.5, "flicker": 1.0, "size": 0.05, "clearance": 1.3, "stretch": 1.8, "swirl": 0.7}
const SNOW := {"speed": 8.5, "climb": -1.3, "box": 20.0, "count": 5000, "color": Color(0.80, 0.87, 0.95), "energy": 0.85, "flicker": 0.0, "size": 0.02, "clearance": 5.0, "stretch": 13.0, "swirl": 0.25}
const RAIN := {"speed": 13.0, "climb": -34.0, "box": 30.0, "count": 6000, "color": Color(0.22, 0.47, 0.46), "energy": 0.55, "flicker": 0.0, "size": 0.019, "clearance": 4.0, "stretch": 75.0, "swirl": 0.0}

var body: PlanetBody
var _speed := 0.0
var _climb := 0.0
var _box := 24.0
var _drift := Vector3.ZERO
var _motes := ShaderMaterial.new()


func setup(next_body: PlanetBody) -> void:
	body = next_body
	var climate := body.config.climate
	var kind := EMBERS if climate.heat > 0.0 else (SNOW if climate.cold > 0.0 else RAIN)
	_speed = kind.speed
	_climb = kind.climb
	_box = kind.box
	_motes.shader = MotesShader
	for parameter: String in ["color", "energy", "flicker", "size", "clearance", "stretch", "swirl", "box"]:
		_motes.set_shader_parameter(parameter, kind[parameter])
	var quad := QuadMesh.new()
	quad.material = _motes
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = quad
	multimesh.instance_count = kind.count
	for index in multimesh.instance_count:
		multimesh.set_instance_transform(index, Transform3D.IDENTITY)
	custom_aabb = AABB(Vector3.ONE * -body.radius * 2.0, Vector3.ONE * body.radius * 4.0)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visible = false


func _process(delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var viewer := body.to_local(camera.global_position)
	visible = viewer.length() < _ceiling() and viewer.length() > _floor()
	if not visible:
		return
	var up := viewer.normalized()
	var velocity := WIND_AXIS.cross(up).normalized() * _speed + up * _climb
	_drift = (_drift + velocity * delta).posmod(_box)
	_motes.set_shader_parameter("viewer", viewer)
	_motes.set_shader_parameter("drift", _drift)
	_motes.set_shader_parameter("heading", velocity.normalized())


# Rain falls from the cloud deck to the sea; elsewhere the air is alive up to half a radius.
func _ceiling() -> float:
	return body.get_weather_deck_inner_radius() if body.weather_enabled else body.radius * 1.5


func _floor() -> float:
	return body.sea_level() if body.weather_enabled else 0.0

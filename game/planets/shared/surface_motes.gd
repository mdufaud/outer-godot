class_name SurfaceMotes
extends MultiMeshInstance3D

# Embers or driven snow around the viewer. Each mote is a fixed seed wrapped into a cube of air by
# the vertex shader, so the field costs nothing on the CPU and stays put when the viewer moves.

const MotesShader := preload("res://game/planets/shared/shaders/surface_motes.gdshader")

const WIND_AXIS := Vector3(0.28, 0.93, 0.24)

var body: PlanetBody
var _speed := 0.0
var _climb := 0.0
var _box := 24.0
var _drift := Vector3.ZERO
var _motes := ShaderMaterial.new()


func setup(next_body: PlanetBody) -> void:
	body = next_body
	var hot := body.config.climate.heat > 0.0
	_speed = 1.1 if hot else 8.5
	_climb = 2.1 if hot else -1.3
	_box = 26.0 if hot else 20.0
	_motes.shader = MotesShader
	_motes.set_shader_parameter("color", Color(1.0, 0.36, 0.06) if hot else Color(0.80, 0.87, 0.95))
	_motes.set_shader_parameter("energy", 4.5 if hot else 0.85)
	_motes.set_shader_parameter("flicker", 1.0 if hot else 0.0)
	_motes.set_shader_parameter("size", 0.05 if hot else 0.02)
	_motes.set_shader_parameter("clearance", 1.3 if hot else 5.0)
	_motes.set_shader_parameter("stretch", 1.8 if hot else 13.0)
	_motes.set_shader_parameter("swirl", 0.7 if hot else 0.25)
	_motes.set_shader_parameter("box", _box)
	var quad := QuadMesh.new()
	quad.material = _motes
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = quad
	multimesh.instance_count = 900 if hot else 5000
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
	visible = viewer.length() < body.radius * 1.5
	if not visible:
		return
	var up := viewer.normalized()
	var velocity := WIND_AXIS.cross(up).normalized() * _speed + up * _climb
	_drift = (_drift + velocity * delta).posmod(_box)
	_motes.set_shader_parameter("viewer", viewer)
	_motes.set_shader_parameter("drift", _drift)
	_motes.set_shader_parameter("heading", velocity.normalized())

class_name Sun
extends CelestialBody

const SunFXScript := preload("res://game/sun/sun_fx.gd")
const SupernovaScript := preload("res://game/sun/supernova.gd")
const SunShader := preload("res://game/sun/shaders/sun.gdshader")
const CoronaShader := preload("res://game/sun/shaders/corona.gdshader")
const ProminenceShader := preload("res://game/sun/shaders/prominence.gdshader")

const BASE_EMISSION := 9.0
const CORONA_SCALE := 6.0
const PROMINENCE_COUNT := 18

@export var death_radius := 180.0

var supernova: Supernova
@onready var gravity_service: GravityService = get_node("/root/Gravity")


func _init() -> void:
	radius = 120.0
	surface_gravity = 0.2
	influence_radius = 2600.0


func _ready() -> void:
	add_to_group("sun")
	add_to_group("celestial_body")
	var mesh := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 2.0
	sphere.radial_segments = 96
	sphere.rings = 48
	var mat := ShaderMaterial.new()
	mat.shader = SunShader
	mat.set_shader_parameter("pulse_enabled", SunFXScript.PULSE)
	mat.set_shader_parameter("emission_strength", BASE_EMISSION)
	sphere.material = mat
	mesh.mesh = sphere
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mesh)

	# Children of the sphere, so they collapse and vanish with it in the supernova.
	if SunFXScript.HALO:
		mesh.add_child(_build_corona())
	if SunFXScript.PROMINENCES:
		mesh.add_child(_build_prominences())

	var death_zone := Area3D.new()
	var col := CollisionShape3D.new()
	var shape := SphereShape3D.new()
	shape.radius = death_radius
	col.shape = shape
	death_zone.add_child(col)
	death_zone.body_entered.connect(_on_body_entered)
	add_child(death_zone)

	supernova = SupernovaScript.new()
	supernova.name = "Supernova"
	add_child(supernova)
	supernova.setup([mesh] as Array[Node3D], mesh, radius, BASE_EMISSION)
	gravity_service.register(self)


func _build_corona() -> MeshInstance3D:
	var material := ShaderMaterial.new()
	material.shader = CoronaShader
	material.set_shader_parameter("disk_radius", 1.0 / CORONA_SCALE)
	material.set_shader_parameter("fade_near", radius * Main.SUN_GLOW_FADE_NEAR_RADII)
	material.set_shader_parameter("fade_far", radius * Main.SUN_GLOW_FADE_FAR_RADII)
	material.set_shader_parameter("pulse_enabled", SunFXScript.PULSE)
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * radius * 2.0 * CORONA_SCALE
	quad.material = material
	var corona := MeshInstance3D.new()
	corona.mesh = quad
	corona.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	corona.extra_cull_margin = radius * CORONA_SCALE
	return corona


# Plasma loops standing on the surface, their feet buried in the sphere.
func _build_prominences() -> MultiMeshInstance3D:
	var material := ShaderMaterial.new()
	material.shader = ProminenceShader
	var torus := TorusMesh.new()
	torus.inner_radius = 0.9
	torus.outer_radius = 1.1
	torus.rings = 40
	torus.ring_segments = 8
	torus.material = material
	var multi_mesh := MultiMesh.new()
	multi_mesh.transform_format = MultiMesh.TRANSFORM_3D
	multi_mesh.mesh = torus
	multi_mesh.instance_count = PROMINENCE_COUNT
	var rng := RandomNumberGenerator.new()
	rng.seed = 12
	for index in PROMINENCE_COUNT:
		var outward := Vector3(rng.randfn(), rng.randfn() * 0.6, rng.randfn()).normalized()
		var axis := outward.cross(Vector3(rng.randfn(), rng.randfn(), rng.randfn())).normalized()
		var loop_radius := radius * rng.randf_range(0.1, 0.34)
		var basis := Basis(outward.cross(axis), axis, -outward).scaled(Vector3.ONE * loop_radius)
		multi_mesh.set_instance_transform(index, Transform3D(basis, outward * (radius - loop_radius * 0.15)))
	var prominences := MultiMeshInstance3D.new()
	prominences.multimesh = multi_mesh
	prominences.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return prominences


func _exit_tree() -> void:
	gravity_service.unregister(self)


func detonate() -> void:
	supernova.detonate()


func is_exploding() -> bool:
	return supernova != null and supernova.is_active()


func _on_body_entered(_body: Node3D) -> void:
	var main := get_tree().current_scene as Main
	if main != null:
		main.respawn()

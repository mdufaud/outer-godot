class_name IceCrystals
extends MultiMeshInstance3D

# Clusters of giant ice crystals bursting out of the glacier. Solid: their hulls join the planet's
# own collider, since a shape only counts under the body itself.

const CrystalShader := preload("res://game/planets/icey_twin/shaders/ice_crystal.gdshader")

const CLUSTERS := 90
const SHARDS_PER_CLUSTER := 6
const SIDES := 6
# Length of a cluster's main shard over the planet radius.
const MIN_LENGTH_RATIO := 0.035
const MAX_LENGTH_RATIO := 0.24
const BURIED_SHARE := 0.18


func build(body: PlanetBody) -> void:
	var shard := _shard_points()
	var transforms := place(body)
	var material := ShaderMaterial.new()
	material.shader = CrystalShader
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = _shard_mesh(shard, material)
	multimesh.instance_count = transforms.size()
	for index in transforms.size():
		multimesh.set_instance_transform(index, transforms[index])
		var hull := ConvexPolygonShape3D.new()
		hull.points = transforms[index] * shard
		body.shape_owner_add_shape(body.create_shape_owner(self), hull)


static func place(body: PlanetBody) -> Array[Transform3D]:
	var rng := RandomNumberGenerator.new()
	rng.seed = body.rng_seed * 4177 + 61
	var transforms: Array[Transform3D] = []
	for _cluster in CLUSTERS:
		var up := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
		var length := body.radius * lerpf(MIN_LENGTH_RATIO, MAX_LENGTH_RATIO, pow(rng.randf(), 1.8))
		var side := up.cross(Vector3.UP if absf(up.y) < 0.9 else Vector3.RIGHT).normalized().rotated(up, rng.randf() * TAU)
		for index in SHARDS_PER_CLUSTER:
			var around := side.rotated(up, TAU * float(index) / float(SHARDS_PER_CLUSTER - 1) + rng.randf_range(-0.4, 0.4))
			var lean := 0.12 if index == 0 else rng.randf_range(0.3, 0.85)
			var axis := (up + around * lean).normalized()
			var shard_length := length * (1.0 if index == 0 else rng.randf_range(0.35, 0.75))
			var width := shard_length * rng.randf_range(0.11, 0.17)
			var foot := up * body.radius + around * length * (0.0 if index == 0 else 0.13)
			var ground := body.get_collider_surface_radius(foot)
			if body.has_ocean and ground < body.sea_level():
				continue
			var basis := Basis(axis.cross(around).normalized(), axis, Vector3.ZERO)
			basis.z = basis.x.cross(axis)
			transforms.append(Transform3D(basis.scaled_local(Vector3(width, shard_length, width)), foot.normalized() * ground - axis * shard_length * BURIED_SHARE))
	return transforms


# Unit crystal: a hexagonal prism of radius 1 up to a chisel tip at height 1.
static func _shard_points() -> PackedVector3Array:
	var points := PackedVector3Array()
	for ring: Vector2 in [Vector2(0.8, 0.0), Vector2(1.0, 0.72)]:
		for index in SIDES:
			var angle := TAU * float(index) / float(SIDES)
			var stretch := 1.0 + 0.22 * sin(angle * 2.0 + 0.6)
			points.append(Vector3(cos(angle) * ring.x * stretch, ring.y + (0.08 * cos(angle + 0.9) if ring.y > 0.0 else 0.0), sin(angle) * ring.x * stretch))
	points.append(Vector3(0.18, 1.0, -0.12))
	return points


static func _shard_mesh(points: PackedVector3Array, material: Material) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_smooth_group(-1)
	for index in SIDES:
		var next := (index + 1) % SIDES
		for corner: int in [index, SIDES + index, SIDES + next, index, SIDES + next, next, SIDES + index, SIDES * 2, SIDES + next]:
			surface.set_uv(Vector2(0.0, points[corner].y))
			surface.add_vertex(points[corner])
	surface.generate_normals()
	surface.set_material(material)
	return surface.commit()

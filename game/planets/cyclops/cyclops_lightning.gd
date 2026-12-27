class_name CyclopsLightning
extends Node3D

# Strikes from the cloud deck to the sea around the viewer. Each one lights the deck, the sea and
# the funnels through `flash`, and its thunder follows after the time the sound takes.

const BoltShader := preload("res://game/planets/cyclops/shaders/lightning_bolt.gdshader")

const MIN_INTERVAL := 1.6
const MAX_INTERVAL := 6.5
const LIFETIME := 0.55
# Angle around the planet between the viewer and the foot of a strike.
const MIN_ANGLE := 0.22
const MAX_ANGLE := 0.75
const SOUND_SPEED := 90.0
const THUNDER_LENGTH := 4.5
const SAMPLE_RATE := 22050

var body: PlanetBody
var flash := 0.0
var strike_direction := Vector3.UP
var _countdown := MIN_INTERVAL
var _age := INF
var _thunder_delay := -1.0
var _bolt := MeshInstance3D.new()
var _bolt_material := ShaderMaterial.new()
var _light := OmniLight3D.new()
var _thunder := AudioStreamPlayer.new()
var _rng := RandomNumberGenerator.new()


func setup(next_body: PlanetBody) -> void:
	body = next_body
	_rng.seed = body.rng_seed * 911 + 7
	_bolt_material.shader = BoltShader
	_bolt.material_override = _bolt_material
	_bolt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_bolt.visible = false
	add_child(_bolt)
	_light.light_color = Color(0.62, 0.92, 0.88)
	_light.light_energy = 0.0
	_light.omni_range = body.sea_level()
	_light.omni_attenuation = 0.8
	add_child(_light)
	_thunder.stream = _build_thunder_stream()
	add_child(_thunder)


func advance(delta: float, viewer: Vector3, facing: Vector3) -> void:
	_countdown -= delta
	if _countdown <= 0.0:
		_countdown = _rng.randf_range(MIN_INTERVAL, MAX_INTERVAL)
		strike(viewer, facing)
	_age += delta
	flash = flash_at(_age)
	_bolt.visible = flash > 0.02
	_bolt_material.set_shader_parameter("brightness", flash)
	_light.light_energy = flash * 14.0
	if _thunder_delay >= 0.0:
		_thunder_delay -= delta
		if _thunder_delay < 0.0:
			_thunder.play()


func stop() -> void:
	_age = INF
	flash = 0.0
	_bolt.visible = false
	_light.light_energy = 0.0
	_thunder_delay = -1.0


# A first stroke, a dip, then a weaker one that dies away.
static func flash_at(age: float) -> float:
	if age < 0.0 or age >= LIFETIME:
		return 0.0
	return maxf(exp(-age * 16.0), 0.7 * exp(-absf(age - 0.16) * 18.0)) * (1.0 - smoothstep(LIFETIME * 0.6, LIFETIME, age))


func strike(viewer: Vector3, facing: Vector3) -> void:
	var up := viewer.normalized()
	var side := up.cross(facing)
	if side.length() < 0.1:
		side = up.cross(Vector3.UP if absf(up.y) < 0.9 else Vector3.RIGHT)
	# Two strikes out of three fall somewhere the viewer is looking.
	side = side.normalized().rotated(up, _rng.randf_range(-0.7, 0.7) if _rng.randf() < 0.66 else _rng.randf() * TAU)
	var angle := _rng.randf_range(MIN_ANGLE, MAX_ANGLE)
	strike_direction = up.rotated(side, angle)
	var top := strike_direction * body.get_weather_deck_center()
	var foot := strike_direction.rotated(side, _rng.randf_range(-0.05, 0.05)) * (body.sea_level() - 1.0)
	_bolt.mesh = _build_bolt(top, foot, viewer)
	_light.position = top.lerp(foot, 0.45)
	_age = 0.0
	var distance := viewer.distance_to(foot)
	_thunder_delay = distance / SOUND_SPEED
	_thunder.volume_linear = clampf(1.0 - distance / (body.sea_level() * 1.1), 0.12, 0.8)
	_thunder.pitch_scale = _rng.randf_range(0.8, 1.15)


func _build_bolt(top: Vector3, foot: Vector3, viewer: Vector3) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var span := top.distance_to(foot)
	var trunk := _jagged(top, foot, span * 0.16)
	_add_ribbon(surface, trunk, viewer, body.sea_level() * 0.0012)
	for _branch in _rng.randi_range(2, 4):
		var start := _rng.randi_range(4, trunk.size() - 6)
		var heading := (trunk[start + 1] - trunk[start - 1]).normalized()
		var bend := heading.cross(viewer - trunk[start]).normalized() * _rng.randf_range(-0.9, 0.9)
		var tip := trunk[start] + (heading + bend) * span * _rng.randf_range(0.15, 0.35)
		_add_ribbon(surface, _jagged(trunk[start], tip, span * 0.06), viewer, body.sea_level() * 0.00057)
	return surface.commit()


# Midpoint displacement, five times over.
func _jagged(from: Vector3, to: Vector3, spread: float) -> PackedVector3Array:
	var points := PackedVector3Array([from, to])
	for _pass in 5:
		var finer := PackedVector3Array()
		for index in points.size() - 1:
			finer.append(points[index])
			finer.append((points[index] + points[index + 1]) * 0.5 + Vector3(_rng.randfn(), _rng.randfn(), _rng.randfn()) * spread * 0.5)
		finer.append(points[points.size() - 1])
		points = finer
		spread *= 0.52
	return points


func _add_ribbon(surface: SurfaceTool, points: PackedVector3Array, viewer: Vector3, width: float) -> void:
	for index in points.size() - 1:
		var from := points[index]
		var to := points[index + 1]
		var taper := 1.0 - 0.6 * float(index) / float(points.size())
		var across := (to - from).cross(viewer - from).normalized() * width * taper
		for corner: Vector3 in [from - across, to - across, to + across, from - across, to + across, from + across]:
			surface.add_vertex(corner)


# A crack, then low-passed noise rolling away.
func _build_thunder_stream() -> AudioStreamWAV:
	var frames := int(THUNDER_LENGTH * float(SAMPLE_RATE))
	var data := PackedByteArray()
	data.resize(frames * 2)
	var noise := RandomNumberGenerator.new()
	noise.seed = 4411
	var rumble := 0.0
	var deep := 0.0
	for index in frames:
		var t := float(index) / float(SAMPLE_RATE)
		var white := noise.randf_range(-1.0, 1.0)
		rumble = lerpf(rumble, white, 0.055)
		deep = lerpf(deep, rumble, 0.05)
		var roll := 0.55 + 0.45 * sin(t * 5.3) * sin(t * 2.1 + 0.8)
		var sample := white * 0.22 * exp(-t * 14.0) + rumble * 1.5 * exp(-t * 1.9) + deep * 6.0 * roll * exp(-t * 0.85)
		data.encode_s16(index * 2, int(clampf(sample * minf(t / 0.01, 1.0), -1.0, 1.0) * 32767.0))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.data = data
	return stream

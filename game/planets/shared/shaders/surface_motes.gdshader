shader_type spatial;
// Opaque on purpose: the ocean and atmosphere passes paint over anything that leaves no depth.
render_mode unshaded, cull_disabled, shadows_disabled, skip_vertex_transform;

uniform vec3 color: source_color = vec3(1.0);
uniform float energy = 1.0;
uniform float flicker: hint_range(0.0, 1.0) = 0.0;
uniform float size = 0.05;
uniform float stretch = 1.0;
uniform float swirl = 0.5;
// Distance under which a mote shrinks away instead of smearing across the view.
uniform float clearance = 1.3;
// Side of the cube of air that follows the viewer; motes leaving it come back on the far side.
uniform float box = 24.0;
uniform vec3 viewer;
uniform vec3 drift;
uniform vec3 heading = vec3(0.0, 1.0, 0.0);

varying flat float glow;

#include "res://game/shared/shaders/noise.gdshaderinc"

void vertex() {
	float index = float(INSTANCE_ID);
	vec3 seed = vec3(hash1(index + 1.0), hash1(index * 1.31 + 57.0), hash1(index * 1.73 + 131.0));
	vec3 offset = mod(seed * box + drift - viewer, box) - box * 0.5;
	offset += vec3(sin(TIME * (0.7 + seed.y) + seed.x * TAU), sin(TIME * (0.9 + seed.z) + seed.y * TAU), sin(TIME * (0.8 + seed.x) + seed.z * TAU)) * swirl;
	float reach = length(offset);
	float grain = size * mix(0.45, 1.5, seed.x * seed.y + 0.25 * seed.z);
	grain *= (1.0 - smoothstep(0.36, 0.5, reach / box)) * smoothstep(clearance * 0.3, clearance, reach);
	mat4 to_view = VIEW_MATRIX * MODEL_MATRIX;
	vec3 centre = (to_view * vec4(viewer + offset, 1.0)).xyz;
	vec2 along = mat3(to_view)[0].xy * heading.x + mat3(to_view)[1].xy * heading.y + mat3(to_view)[2].xy * heading.z;
	float slant = length(along);
	along = slant > 0.001 ? along / slant : vec2(0.0, 1.0);
	vec2 across = vec2(-along.y, along.x);
	VERTEX = centre + vec3((across * VERTEX.x + along * VERTEX.y * mix(1.0, stretch, slant)) * grain, 0.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
	glow = energy * mix(1.0, 0.35 + 0.65 * sin(TIME * (3.0 + 5.0 * seed.z) + seed.x * 40.0), flicker);
}

void fragment() {
	if (length(UV - 0.5) > 0.5) {
		discard;
	}
	ALBEDO = color * max(glow, 0.05);
}

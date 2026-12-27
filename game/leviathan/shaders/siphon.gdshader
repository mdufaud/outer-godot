shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

// Plasma torn off the sun. The mesh is a unit tube: the stream runs from the sun
// at the origin to `reach` along +Z, arching towards +Y.
uniform vec3 sun_color: source_color = vec3(1.0, 0.72, 0.36);
uniform vec3 throat_color: source_color = vec3(0.88, 0.35, 0.56);
uniform float sun_radius = 345.0;
uniform float reach = 5000.0;
uniform float strength: hint_range(0.0, 1.0) = 0.0;

const float NECK_RADIUS = 110.0;
const float THROAT_RADIUS = 900.0;
// Keeps the stream clear of the straight line to the sun, where the player can stand.
const float BOW = 1300.0;

#include "res://game/shared/shaders/noise.gdshaderinc"

varying float along;

void vertex() {
	// CylinderMesh spends the lower half of the UVs on its caps.
	along = min(UV.y * 2.0, 1.0);
	float turn = UV.x * TAU + along * 9.0 - TIME * 1.6;
	float radius = mix(sun_radius * 0.95, NECK_RADIUS, smoothstep(0.0, 0.2, along)) + THROAT_RADIUS * along * along;
	float arch = 4.0 * along * (1.0 - along);
	vec2 centre = vec2(sin(along * 7.0 - TIME * 0.6) * 160.0, BOW + cos(along * 6.0 - TIME * 0.5) * 160.0) * arch;
	vec2 spoke = vec2(cos(turn), sin(turn));
	VERTEX = vec3(centre + spoke * radius, along * reach);
	NORMAL = vec3(spoke, 0.0);
}

void fragment() {
	float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
	// The seam of the tube has to close, so the noise is sampled around a circle.
	vec2 around = vec2(cos(UV.x * TAU), sin(UV.x * TAU)) * 1.8;
	float strand = smoothstep(0.36, 0.72, fbm(vec3(around, along * 8.0 - TIME * 1.4), 4, 2.2));
	float ends = smoothstep(0.0, 0.04, along) * (1.0 - smoothstep(0.85, 1.0, along));
	ALBEDO = mix(sun_color, throat_color, smoothstep(0.1, 0.9, along)) * strand * facing * ends * mix(1.3, 1.1, along) * strength;
}

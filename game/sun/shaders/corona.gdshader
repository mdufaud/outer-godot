shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, shadows_disabled;

uniform vec3 inner_color: source_color = vec3(1.0, 0.73, 0.41);
uniform vec3 ray_color: source_color = vec3(0.93, 0.51, 0.31);
// Fraction of the quad's half size covered by the sun disk.
uniform float disk_radius: hint_range(0.0, 1.0) = 0.1666667;
// Hands over to the glow painted in the sky, which fades in across the same span.
uniform float fade_near = 4140.0;
uniform float fade_far = 8280.0;
uniform bool pulse_enabled = true;

varying flat float handover;

#include "res://game/shared/shaders/noise.gdshaderinc"

void vertex() {
	float size = length(MODEL_MATRIX[0].xyz);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0] * size, INV_VIEW_MATRIX[1] * size, INV_VIEW_MATRIX[2] * size, MODEL_MATRIX[3]);
	handover = 1.0 - smoothstep(fade_near, fade_far, distance(CAMERA_POSITION_WORLD, MODEL_MATRIX[3].xyz));
}

void fragment() {
	vec2 offset = (UV - 0.5) * 2.0;
	float radius = length(offset);
	float fade = (1.0 - smoothstep(0.5, 1.0, radius)) * handover;
	if (fade <= 0.0) {
		discard;
	}
	float height = max(radius - disk_radius, 0.0);
	float streaks = fbm(vec3(offset / max(radius, 0.001) * 3.2, radius * 1.5 - TIME * 0.05), 3, 2.2);
	float pulse = pulse_enabled ? 0.86 + 0.14 * sin(TIME * 0.62) : 1.0;
	vec3 glow = inner_color * exp(-height * 22.0);
	glow += ray_color * exp(-height * mix(14.0, 4.5, smoothstep(0.3, 0.7, streaks))) * 0.4;
	ALBEDO = glow * fade * pulse;
}

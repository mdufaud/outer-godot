shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

uniform vec3 cool_color: source_color = vec3(1.0, 0.44, 0.15);
uniform vec3 hot_color: source_color = vec3(1.0, 0.81, 0.51);
uniform float cycle = 26.0;

varying flat float seed;
varying flat float life;
varying vec3 outward;

#include "res://game/shared/shaders/noise.gdshaderinc"

void vertex() {
	float offset = hash1(float(INSTANCE_ID) + 3.0);
	float turn = TIME / cycle + offset;
	float phase = fract(turn);
	seed = hash1(floor(turn) + offset * 57.0) * 90.0;
	life = smoothstep(0.0, 0.25, phase) * (1.0 - smoothstep(0.65, 1.0, phase));
	VERTEX *= mix(0.55, 1.0, smoothstep(0.0, 0.8, phase));
	VERTEX += NORMAL * (value_noise(VERTEX * 4.0 + TIME * 0.35 + seed) - 0.5) * 0.16;
	outward = mat3(VIEW_MATRIX) * ((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz - NODE_POSITION_WORLD);
}

void fragment() {
	float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float flow = fbm(vec3(UV.x * 26.0 + TIME * 0.7, UV.y * 4.0, seed), 3, 2.1);
	float strand = smoothstep(0.3, 0.7, flow) * pow(facing, 1.4);
	// Bright against space, faint against the disk, where it would only burn a white patch.
	float limb = 1.0 - 0.85 * smoothstep(0.1, 0.6, dot(normalize(outward), normalize(VIEW)));
	ALBEDO = mix(cool_color, hot_color, strand) * strand * life * limb * 3.0;
}

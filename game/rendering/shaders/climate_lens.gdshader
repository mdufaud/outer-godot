shader_type canvas_item;
render_mode unshaded;

// What a hot or a frozen world does to the view through the visor.
uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;
uniform float heat: hint_range(0.0, 1.0) = 0.0;
uniform float frost: hint_range(0.0, 1.0) = 0.0;
uniform float breath: hint_range(0.0, 1.0) = 0.0;
// Local up in camera space, and the tangents of half the field of view.
uniform vec3 up = vec3(0.0, 1.0, 0.0);
uniform vec2 view_tangent = vec2(1.0);

#include "res://game/shared/shaders/noise.gdshaderinc"

// Ice shards: straight-edged cells, each with its own tone and a bright broken border.
vec2 shards(vec2 p) {
	vec2 cell = floor(p);
	float first = 9.0;
	float second = 9.0;
	float tone = 0.0;
	for (int x = -1; x <= 1; x++) {
		for (int y = -1; y <= 1; y++) {
			vec2 candidate = cell + vec2(float(x), float(y));
			vec2 site = candidate + vec2(hash2(candidate), hash2(candidate + 19.7));
			vec2 away = p - site;
			// Stretched along a random axis: slivers rather than round cells.
			float angle = hash2(candidate + 43.1) * TAU;
			vec2 axis = vec2(cos(angle), sin(angle));
			float reach = abs(dot(away, axis)) * 0.45 + abs(dot(away, vec2(-axis.y, axis.x))) * 1.25;
			if (reach < first) {
				second = first;
				first = reach;
				tone = hash2(candidate + 71.3);
			} else {
				second = min(second, reach);
			}
		}
	}
	return vec2(tone, 1.0 - smoothstep(0.0, 0.10, second - first));
}

void fragment() {
	vec2 centred = SCREEN_UV * 2.0 - 1.0;
	float aspect = SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x;
	vec2 uv = SCREEN_UV;
	vec3 ray = normalize(vec3(centred.x * view_tangent.x, -centred.y * view_tangent.y, -1.0));
	if (heat > 0.0) {
		// Air shimmers where the line of sight grazes the ground, and its cells climb.
		float elevation = dot(ray, up);
		float band = 0.14 + 0.86 * exp(-pow((elevation + 0.05) * 6.0, 2.0));
		vec3 side = normalize(cross(up, vec3(0.0, 0.0, -1.0)) + vec3(0.0001, 0.0, 0.0));
		vec3 cell = vec3(dot(ray, side) * 26.0, elevation * 38.0 - TIME * 2.6, TIME * 0.7);
		vec2 wobble = vec2(value_noise(cell), value_noise(cell + 31.7)) - 0.5;
		wobble += (vec2(value_noise(cell * 2.3 + 5.0), value_noise(cell * 2.3 + 57.0)) - 0.5) * 0.5;
		uv += wobble * vec2(0.009 / aspect, 0.013) * band * heat;
	}

	float rim = pow(pow(abs(centred.x), 3.2) + pow(abs(centred.y), 3.2), 1.0 / 3.2);
	float ice = 0.0;
	float glint = 0.0;
	if (frost > 0.0 && rim > 0.4) {
		vec2 p = centred * vec2(aspect, 1.0);
		vec2 coarse = shards(p * 7.0);
		vec2 fine = shards(p * 21.0 + 3.0);
		float mottle = coarse.x * 0.6 + fine.x * 0.4;
		glint = clamp(mottle * 0.55 + fine.y * 0.22 + coarse.y * 0.12, 0.0, 1.0);
		// Whole shards freeze in turn, so the front advances in broken steps.
		float reach = rim + (mottle - 0.5) * 0.36 + (fbm(vec3(p * 1.6, 8.0), 3, 2.1) - 0.45) * 0.5;
		ice = smoothstep(1.10 - 0.30 * frost, 1.70 - 0.46 * frost, reach) * smoothstep(0.0, 0.15, frost);
		uv += (vec2(coarse.x, fine.x) - 0.5) * 0.05 * ice;
	}

	vec3 view = texture(screen_texture, uv).rgb;
	if (heat > 0.0) {
		float edge = smoothstep(0.55, 1.35, rim) * (0.8 + 0.2 * sin(TIME * 0.9));
		float glow = exp(-pow((dot(ray, up) - 0.02) * 7.0, 2.0));
		view = view * mix(vec3(1.0), vec3(1.05, 0.98, 0.90), heat) + (vec3(0.30, 0.075, 0.012) * edge + vec3(0.16, 0.045, 0.008) * glow) * heat;
	}
	if (frost > 0.0) {
		view = mix(view, view * vec3(0.93, 0.99, 1.05), frost);
		view = mix(view, mix(vec3(0.52, 0.64, 0.76), vec3(0.94, 0.98, 1.0), glint), ice * (0.62 + 0.34 * glint));
	}
	if (breath > 0.0) {
		vec2 mouth = (centred - vec2(0.0, 1.05)) * vec2(aspect * 0.62, 0.95);
		float puff = 1.0 - smoothstep(0.15, 0.95, length(mouth) + (value_noise(vec3(centred * 3.0, TIME * 0.4)) - 0.5) * 0.3);
		view = mix(view, vec3(0.80, 0.86, 0.92), puff * breath * 0.34);
	}
	COLOR = vec4(view, 1.0);
}

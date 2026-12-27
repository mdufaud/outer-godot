shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_prepass_alpha, shadows_disabled, fog_disabled;

uniform vec3 dark_color : source_color = vec3(0.0015, 0.012, 0.014);
uniform vec3 water_color : source_color = vec3(0.008, 0.065, 0.06);
uniform vec3 mist_color : source_color = vec3(0.035, 0.105, 0.098);
uniform float phase = 0.0;
uniform float layer_offset = 0.0;
uniform float radial_scale = 1.0;
uniform float opacity = 0.9;
uniform float shape_seed = 0.0;
uniform float shape_change_amount = 1.0;
uniform float sway_strength = 1.0;
uniform float pulse_strength = 0.1;

uniform vec3 flash_color : source_color = vec3(0.42, 0.72, 0.70);
uniform float flash = 0.0;

#include "res://game/shared/shaders/noise.gdshaderinc"

varying float height_fraction;
// Unit vector rather than an angle: an angle jumps by a full turn between two vertices.
varying vec2 bearing;
varying float churn_value;
varying float crown_mask;

float wave_noise(vec3 value) {
	float first = sin(value.x + sin(value.y * 1.37) * 1.8);
	float second = sin(value.y * 1.91 - value.z * 0.73 + first * 1.2);
	float third = sin(value.z * 2.47 + value.x * 0.61 - second);
	return (first + second + third) / 3.0;
}

void vertex() {
	height_fraction = UV.y;
	crown_mask = COLOR.a;
	float animation_time = TIME;
	float noise_seed = mix(phase, shape_seed, shape_change_amount);
	float angle = atan(VERTEX.z, VERTEX.x);
	float joint_phase = dot(COLOR.rgb, vec3(0.0, 1.7, 3.8));
	float spin = animation_time * (2.35 + layer_offset * 0.64) + phase + height_fraction * 9.0 + joint_phase;
	float coarse = wave_noise(vec3(cos(angle) * 1.9, height_fraction * 8.0 - animation_time * 0.68, noise_seed + layer_offset + sin(angle) * 1.3));
	float fine = wave_noise(vec3(sin(angle * 3.0 + animation_time) * 1.7, height_fraction * 19.0, noise_seed * 1.9 + cos(angle * 2.0) * 1.2));
	float displacement = coarse * mix(0.42, 1.55, crown_mask) + fine * 0.34;
	vec2 radial_direction = normalize(VERTEX.xz);
	VERTEX.xz *= radial_scale;
	VERTEX.xz += radial_direction * displacement;
	float slow_change = wave_noise(vec3(height_fraction * 3.7 + shape_seed, animation_time * 0.24, shape_seed * 0.31));
	VERTEX.xz *= 1.0 + slow_change * pulse_strength * smoothstep(0.05, 0.95, height_fraction) * shape_change_amount;
	vec2 slow_sway = vec2(
		sin(animation_time * 0.43 + height_fraction * 4.1 + shape_seed),
		cos(animation_time * 0.36 + height_fraction * 3.3 + shape_seed * 1.37)
	);
	VERTEX.xz += slow_sway * (0.18 + height_fraction * height_fraction * 1.35) * sway_strength * shape_change_amount;
	VERTEX.xz += vec2(sin(spin), cos(spin * 0.83)) * (0.12 + height_fraction * height_fraction * 0.72);
	bearing = vec2(cos(angle), sin(angle));
	churn_value = coarse * 0.63 + fine * 0.37;
}

void fragment() {
	// Streaks are sampled around a circle, so the turn closes without a seam.
	float spin = TIME * (2.9 + layer_offset * 0.9) + phase + height_fraction * 7.0;
	vec2 heading = normalize(bearing);
	vec2 around = vec2(heading.x * cos(spin) - heading.y * sin(spin), heading.x * sin(spin) + heading.y * cos(spin));
	float height = height_fraction * 7.0;
	float mass = fbm(vec3(around * 1.3, height * 0.55 - TIME * 0.25 + shape_seed), 3, 2.2);
	float streaks = fbm(vec3(around * 3.4, height * 2.6 - TIME * 0.9 + shape_seed), 4, 2.3);
	float density = smoothstep(0.22, 0.72, mass * 0.55 + streaks * 0.5 + churn_value * 0.06);
	float height_fade = smoothstep(0.0, 0.018, height_fraction) * (1.0 - smoothstep(0.90, 1.0, height_fraction));
	float outer_layer = smoothstep(0.25, 0.72, layer_offset);
	float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
	// Vapour thins out edge on: the silhouette dissolves instead of ending on a line.
	// The core keeps some body there, or its folds would open slits onto the sky.
	float edge = mix(mix(0.72, 0.0, outer_layer), 1.0, smoothstep(0.02, mix(0.30, 0.75, outer_layer), facing));
	float spray = 1.0 - smoothstep(0.0, 0.16, height_fraction);
	vec3 body_color = mix(dark_color, water_color * 1.25, density);
	body_color = mix(body_color, mist_color * 1.15, smoothstep(0.55, 0.95, streaks) * 0.75 + spray * density * 0.6);
	body_color *= mix(0.65, 1.25, facing);
	body_color += flash_color * flash * (0.25 + 0.75 * density) * mix(1.0, 0.45, facing);
	float layer_alpha = mix(0.80 + density * 0.20, density * 0.75, outer_layer);
	ALBEDO = body_color;
	ALPHA = opacity * layer_alpha * height_fade * edge;
	ALPHA_SCISSOR_THRESHOLD = mix(0.018, 0.11, outer_layer);
}

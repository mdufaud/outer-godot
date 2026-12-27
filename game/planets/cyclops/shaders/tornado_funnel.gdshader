shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_prepass_alpha, shadows_disabled, fog_disabled;

uniform vec3 dark_color : source_color = vec3(0.045, 0.165, 0.152);
uniform vec3 light_color : source_color = vec3(0.17, 0.46, 0.425);
uniform vec3 sea_color : source_color = vec3(0.004, 0.03, 0.032);
uniform vec3 foam_color : source_color = vec3(0.30, 0.53, 0.51);
uniform float phase = 0.0;
uniform float opacity = 0.9;
uniform float shape_seed = 0.0;
uniform float shape_change_amount = 1.0;
uniform float sway_strength = 1.0;
uniform float pulse_strength = 0.1;

uniform vec3 flash_color : source_color = vec3(0.42, 0.72, 0.70);
uniform float flash = 0.0;
uniform float funnel_height = 44.0;
// Height of the water drawn up around the foot, in metres.
uniform float foot_lift = 10.0;
uniform vec2 veil_edges = vec2(0.20, 0.76);
// Travelling wave up the trunk, in metres.
uniform float writhe_amplitude = 0.0;
uniform float writhe_period = 5.0;
uniform float writhe_waves = 1.0;
uniform float writhe_phase = 0.0;
// Angular speed of the wind in rad/s, its helix in radians per funnel height, and the broad bands.
uniform float spin_rate = 2.0;
uniform float spin_twist = 7.0;
uniform float spin_bands = 3.0;
uniform float streak_scale = 1.0;
// Planet radius of the cloud shell, and this funnel's frame within the planet.
uniform float deck_radius = 0.0;
uniform mat4 funnel_to_planet = mat4(1.0);

#include "res://game/shared/shaders/noise.gdshaderinc"
#include "res://game/planets/cyclops/shaders/storm_deck.gdshaderinc"

// Height in metres of one unit of the streak pattern.
const float GRAIN_METRES = 44.0;
// How far under the shell the funnel starts taking the colour of the sky, and where it has it all.
const float JUNCTION_DEPTH = 30.0;
const float JUNCTION_CLEARANCE = 1.0;
// Metres of spray above the lifted water.
const float SPRAY_CLIMB = 6.0;

varying vec3 planet_position;
varying flat vec3 planet_camera;

varying float height_fraction;
// Unit vector rather than an angle: an angle jumps by a full turn between two vertices.
varying vec2 bearing;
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
	float angle = UV.x * TAU;
	// Constant along a helix that turns with the swirl force, so the pattern also climbs.
	float wind = angle + spin_twist * height_fraction - spin_rate * TIME;
	float joint_phase = dot(COLOR.rgb, vec3(0.0, 1.7, 3.8));
	float grain = height_fraction * funnel_height / GRAIN_METRES;
	// The top stays still against the shell.
	float calm = 1.0 - smoothstep(0.75, 1.0, height_fraction);
	float spin = animation_time * (2.35) + phase + grain * 9.0 + joint_phase;
	float coarse = wave_noise(vec3(cos(wind) * 1.9, grain * 8.0 - animation_time * 0.68, noise_seed + sin(wind) * 1.3));
	float fine = wave_noise(vec3(sin(wind * 3.0) * 1.7, grain * 19.0, noise_seed * 1.9 + cos(wind * 2.0) * 1.2));
	float displacement = (coarse * mix(0.42, 1.55, crown_mask) + fine * 0.34) * calm * 0.45;
	vec2 radial_direction = normalize(NORMAL.xz);
	VERTEX.xz += radial_direction * displacement;
	float slow_change = wave_noise(vec3(grain * 3.7 + shape_seed, animation_time * 0.24, shape_seed * 0.31));
	VERTEX.xz *= 1.0 + slow_change * pulse_strength * smoothstep(0.05, 0.95, height_fraction) * shape_change_amount * calm;
	vec2 slow_sway = vec2(
		sin(animation_time * 0.43 + grain * 4.1 + shape_seed),
		cos(animation_time * 0.36 + grain * 3.3 + shape_seed * 1.37)
	);
	VERTEX.xz += slow_sway * (0.18 + height_fraction * height_fraction * 1.35) * sway_strength * shape_change_amount * calm;
	VERTEX.xz += vec2(sin(spin), cos(spin * 0.83)) * (0.12 + height_fraction * height_fraction * 0.72) * calm;
	// Still at the foot and against the shell.
	float snake = smoothstep(0.0, 0.25, height_fraction) * (1.0 - smoothstep(0.5, 0.75, height_fraction)) * writhe_amplitude;
	float wave = height_fraction * writhe_waves * TAU - TIME * TAU / writhe_period + writhe_phase;
	VERTEX.xz += vec2(sin(wave), 0.6 * cos(wave * 0.83 + writhe_phase)) * snake;
	planet_position = (funnel_to_planet * vec4(VERTEX, 1.0)).xyz;
	planet_camera = (funnel_to_planet * inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
	bearing = vec2(cos(angle), sin(angle));
}

void fragment() {
	// Streaks are sampled around a circle, so the turn closes without a seam.
	float grain = height_fraction * funnel_height / GRAIN_METRES;
	vec2 heading = normalize(bearing);
	float wind = atan(heading.y, heading.x) + spin_twist * height_fraction - spin_rate * TIME;
	vec2 around = vec2(cos(wind + phase), sin(wind + phase));
	float band = smoothstep(-0.7, 0.7, sin(wind * spin_bands + writhe_phase));
	float height = grain * 7.0;
	float mass = fbm(vec3(around * 1.3, height * 0.55 - TIME * 0.25 + shape_seed), 3, 2.2);
	// Long soft streaks lying almost flat, wound up the column.
	float silk = fbm(vec3(around * 1.5 * streak_scale, height * 3.2 - TIME * 0.6 + shape_seed), 4, 2.1);
	float veil = smoothstep(veil_edges.x, veil_edges.y, silk * 0.7 + mass * 0.3);
	float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
	vec3 body_color = mix(dark_color, light_color, veil);
	body_color *= mix(0.92, 1.08, band) * mix(0.8, 1.1, smoothstep(0.0, 0.8, facing));
	float day = smoothstep(-0.75, 0.9, dot(normalize(planet_position), sun_direction));
	vec3 flank = normalize(mat3(funnel_to_planet) * vec3(heading.x, 0.0, heading.y));
	float daylight = mix(0.7, 1.45, day) * (1.0 + 0.55 * dot(flank, sun_direction));
	body_color *= daylight;
	// Air thickens with distance: far columns sink into the colour of the horizon.
	// They also melt into it edge on, which softens their outline.
	float far = smoothstep(50.0, 260.0, length(VERTEX)) * 0.6;
	far = max(far, 0.8 * (1.0 - smoothstep(0.05, 0.5, facing)));
	body_color = mix(body_color, interior_haze_color * daylight, far);
	// Spray torn off the lifted water goes on up the column in shreds.
	float metres = height_fraction * funnel_height;
	float climb = 1.0 - smoothstep(foot_lift * 0.6, foot_lift + SPRAY_CLIMB, metres);
	float shreds = fbm(vec3(around * 5.0 * streak_scale, metres * 0.55 - TIME * 1.4 + shape_seed), 4, 2.2);
	float foam = smoothstep(-0.12, 0.12, shreds - mix(0.84, 0.46, climb)) * smoothstep(0.0, 0.25, climb);
	body_color = mix(body_color, foam_color * mix(0.45, 1.2, smoothstep(0.25, 0.75, shreds)) * mix(0.85, 1.15, day), foam * 0.85);
	// Inside the lifted water it sinks into the dark of the sea, or its foot shows through.
	body_color = mix(body_color, sea_color, 1.0 - smoothstep(foot_lift * 0.3, foot_lift * 0.6, metres));
	body_color += flash_color * flash * (0.25 + 0.75 * veil) * mix(1.0, 0.45, facing);
	float junction = smoothstep(deck_radius - JUNCTION_DEPTH, deck_radius - JUNCTION_CLEARANCE, length(planet_position));
	vec3 sky_emission = vec3(0.0);
	if (junction > 0.0) {
		StormDeck deck = storm_deck(normalize(planet_position), planet_camera, deck_radius, true);
		body_color = mix(body_color, deck.color, junction);
		sky_emission = (deck.color * 0.008 + deck.sheen) * junction;
	}
	ALBEDO = body_color;
	EMISSION = sky_emission;
	// Cut-out, not blended: the sea is painted afterwards by a depth-tested pass.
	ALPHA = opacity;
	ALPHA_SCISSOR_THRESHOLD = 0.02;
}

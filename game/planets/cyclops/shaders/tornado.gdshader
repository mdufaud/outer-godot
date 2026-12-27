shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;

uniform vec3 rim_color: source_color = vec3(0.25, 0.95, 0.82);

varying vec3 v_pos;
varying vec3 v_local_camera;
varying float v_radius;
varying float v_exterior;
varying vec3 v_view_up;

#include "res://game/shared/shaders/noise.gdshaderinc"
#include "res://game/planets/cyclops/shaders/storm_deck.gdshaderinc"

vec3 bolt_reference(vec3 axis) {
	vec3 up = v_view_up;
	if (abs(dot(up, axis)) > 0.94) {
		up = abs(axis.y) > 0.82 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
	}
	return up;
}

vec3 lightning_direction(float seed, vec3 observer_direction) {
	vec3 reference = bolt_reference(observer_direction);
	vec3 tangent_x = normalize(cross(reference, observer_direction));
	vec3 tangent_y = cross(observer_direction, tangent_x);
	float offset_x = (hash1(seed + 1.3) * 2.0 - 1.0) * 0.72;
	float offset_y = (hash1(seed + 5.7) * 2.0 - 1.0) * 0.58;
	return normalize(observer_direction + tangent_x * offset_x + tangent_y * offset_y);
}

vec2 lightning_coordinates(vec3 direction, vec3 strike_direction, vec3 observer_direction, float seed) {
	vec3 reference = bolt_reference(strike_direction);
	vec3 tangent_x = normalize(cross(reference, strike_direction));
	vec3 tangent_y = cross(strike_direction, tangent_x);
	vec2 coordinates = vec2(dot(direction, tangent_x), dot(direction, tangent_y));
	float roll = (hash1(seed + 65.3) * 2.0 - 1.0) * 0.5;
	if (v_exterior > 0.5) {
		vec3 radial = strike_direction - observer_direction * dot(strike_direction, observer_direction);
		float radial_length = length(radial);
		if (radial_length > 0.02) {
			radial /= radial_length;
			roll -= atan(dot(radial, tangent_x), dot(radial, tangent_y));
		} else {
			roll += hash1(seed + 71.9) * 6.2831853;
		}
	}
	float cos_roll = cos(roll);
	float sin_roll = sin(roll);
	return vec2(
		coordinates.x * cos_roll - coordinates.y * sin_roll,
		coordinates.x * sin_roll + coordinates.y * cos_roll
	);
}

float lightning_bolt(vec3 direction, vec3 observer_direction, float seed, out float cloud_glow) {
	vec3 strike_direction = lightning_direction(seed, observer_direction);
	vec2 coordinates = lightning_coordinates(direction, strike_direction, observer_direction, seed);
	float depth = dot(direction, strike_direction);
	float coarse_frequency = mix(18.0, 43.0, hash1(seed + 8.1));
	float fine_frequency = mix(57.0, 109.0, hash1(seed + 11.7));
	float path = (noise1(coordinates.y * coarse_frequency + seed) - 0.5) * mix(0.035, 0.082, hash1(seed + 15.3));
	path += (noise1(coordinates.y * fine_frequency - seed * 1.7) - 0.5) * mix(0.008, 0.024, hash1(seed + 19.9));
	float thickness = mix(0.0025, 0.006, hash1(seed + 23.4));
	float trunk = 1.0 - smoothstep(thickness * 0.25, thickness, abs(coordinates.x - path));
	float vertical_start = mix(-0.38, -0.19, hash1(seed + 27.8));
	float vertical_end = mix(0.12, 0.32, hash1(seed + 31.2));
	float vertical_mask = smoothstep(vertical_start, vertical_start + 0.045, coordinates.y) * (1.0 - smoothstep(vertical_end - 0.055, vertical_end, coordinates.y));
	float branch_origin = mix(-0.08, 0.11, hash1(seed + 35.6));
	float branch_end = min(branch_origin + mix(0.07, 0.19, hash1(seed + 39.1)), vertical_end);
	float branch_side = hash1(seed + 42.5) < 0.5 ? -1.0 : 1.0;
	float branch_path = path + (coordinates.y - branch_origin) * mix(0.2, 0.72, hash1(seed + 46.9)) * branch_side;
	float branch = 1.0 - smoothstep(thickness * 0.2, thickness * 0.78, abs(coordinates.x - branch_path));
	branch *= smoothstep(branch_origin, branch_origin + 0.025, coordinates.y) * (1.0 - smoothstep(branch_end - 0.03, branch_end, coordinates.y));
	float second_origin = mix(-0.14, 0.05, hash1(seed + 50.4));
	float second_end = min(second_origin + mix(0.06, 0.15, hash1(seed + 53.8)), vertical_end);
	float second_path = path - (coordinates.y - second_origin) * mix(0.18, 0.58, hash1(seed + 57.2)) * branch_side;
	float second_branch = 1.0 - smoothstep(thickness * 0.2, thickness * 0.7, abs(coordinates.x - second_path));
	second_branch *= smoothstep(second_origin, second_origin + 0.025, coordinates.y) * (1.0 - smoothstep(second_end - 0.025, second_end, coordinates.y));
	second_branch *= step(0.45, hash1(seed + 61.6));
	float facing_mask = smoothstep(0.72, 0.91, depth);
	cloud_glow = pow(max(depth, 0.0), 16.0);
	return max(trunk * vertical_mask, max(branch * 0.72, second_branch * 0.58)) * facing_mask;
}

void vertex() {
	v_pos = normalize(VERTEX);
	vec3 local_camera = (inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
	v_local_camera = local_camera;
	v_radius = length(VERTEX);
	v_exterior = float(length(local_camera) > length(VERTEX));
	v_view_up = normalize((inverse(MODEL_MATRIX) * vec4(INV_VIEW_MATRIX[1].xyz, 0.0)).xyz);
}

void fragment() {
	vec3 direction = normalize(v_pos);
	bool interior = v_exterior < 0.5;
	StormDeck deck = storm_deck(direction, v_local_camera, v_radius, interior);
	vec3 col = deck.color;
	// Light spread by the clouds stays teal; only the bolt itself burns white.
	vec3 highlight_glow = lightning_color * vec3(0.30, 0.90, 1.0);
	float lightning = 0.0;
	float lightning_glow = 0.0;
	vec3 observer_direction = normalize(v_local_camera);
	// From inside, the flashes are sheet lightning within the deck surface itself.
	for (int channel = 0; channel < 6 && !interior; channel++) {
		float bolt_seed;
		float pulse = channel_flash(channel, bolt_seed);
		// Same for every pixel: an idle channel adds nothing, so skip its bolt.
		if (pulse <= 0.0) {
			continue;
		}
		float bolt_glow = 0.0;
		float bolt = lightning_bolt(direction, observer_direction, bolt_seed, bolt_glow);
		lightning = max(lightning, bolt * pulse);
		lightning_glow = max(lightning_glow, bolt_glow * pulse);
	}
	col += lightning_color * lightning * 1.25 + highlight_glow * lightning_glow * 0.08;
	float rim = interior ? 0.0 : 1.0 - smoothstep(0.03, 0.2, deck.facing);
	rim *= mix(0.10, 1.0, deck.light_wrap);
	col = mix(col, rim_color, rim * 0.5);

	ALBEDO = col;
	EMISSION = col * 0.008 + deck.sheen + rim_color * rim * 0.45;
	EMISSION += (lightning_color * lightning * 1.8 + highlight_glow * lightning_glow * 0.32) * 0.72;
}

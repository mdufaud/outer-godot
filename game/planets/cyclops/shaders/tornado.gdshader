shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;

uniform vec3 deep_color: source_color = vec3(0.004, 0.016, 0.015);
uniform vec3 band_color: source_color = vec3(0.014, 0.048, 0.045);
uniform vec3 storm_color: source_color = vec3(0.03, 0.09, 0.085);
uniform vec3 highlight_color: source_color = vec3(0.07, 0.17, 0.16);
uniform vec3 interior_deep_color: source_color = vec3(0.016, 0.038, 0.036);
uniform vec3 interior_band_color: source_color = vec3(0.048, 0.115, 0.108);
uniform vec3 interior_storm_color: source_color = vec3(0.08, 0.18, 0.17);
uniform vec3 interior_highlight_color: source_color = vec3(0.11, 0.25, 0.235);
uniform vec3 lightning_color: source_color = vec3(0.72, 0.95, 0.9);
uniform vec3 rim_color: source_color = vec3(0.25, 0.95, 0.82);
uniform float swirl_speed = 0.018;
uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
// Axis of each tornado and the angular reach of its cyclone.
uniform vec4 cyclones[16];
// Direction of the strike in progress, and how bright it is.
uniform vec4 strike = vec4(0.0, 1.0, 0.0, 0.0);

varying vec3 v_pos;
varying vec3 v_local_camera;
varying float v_radius;
varying float v_exterior;
varying vec3 v_view_up;

#include "res://game/shared/shaders/noise.gdshaderinc"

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

// Winds the clouds around every tornado. y of the result is the eye wall, x the eye itself.
vec3 wind_up(vec3 direction, out vec2 eye) {
	eye = vec2(0.0);
	for (int index = 0; index < 16; index++) {
		vec4 cyclone = cyclones[index];
		if (cyclone.w <= 0.0) {
			continue;
		}
		float reach = acos(clamp(dot(direction, cyclone.xyz), -1.0, 1.0)) / cyclone.w;
		float grip = exp(-reach * reach * 1.6);
		float angle = grip * 4.2;
		vec3 axis = cyclone.xyz;
		direction = direction * cos(angle) + cross(axis, direction) * sin(angle) + axis * dot(axis, direction) * (1.0 - cos(angle));
		eye.x = max(eye.x, 1.0 - smoothstep(0.10, 0.24, reach));
		eye.y = max(eye.y, exp(-pow((reach - 0.36) * 5.5, 2.0)));
	}
	return normalize(direction);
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
	float time = TIME * swirl_speed;
	vec2 eye;
	vec3 flow = wind_up(direction, eye);
	flow.x += sin(direction.y * 7.0 + direction.z * 3.0 + time * 5.0) * 0.12;
	flow.y += sin(direction.x * 5.0 - direction.z * 4.0 - time * 3.0) * 0.08;
	flow.z += cos(direction.y * 6.0 - direction.x * 3.0 + time * 4.0) * 0.12;
	flow = normalize(flow);

	float broad_noise = offset_fbm(flow * 3.4 + vec3(time * 2.0, -time, time * 0.7), 5, 2.05, 0.48, vec3(17.0, -11.0, 7.0));
	float fine_noise = offset_fbm(flow * 10.0 + vec3(-time * 3.0, time * 1.7, time * 2.2), 5, 2.05, 0.48, vec3(17.0, -11.0, 7.0));
	float ridge_noise = ridged_fbm(flow * 16.0 + vec3(time * 4.0, -time * 2.0, time));
	float broad_clouds = smoothstep(0.22, 0.78, broad_noise * 0.78 + fine_noise * 0.22);
	float cloud_detail = smoothstep(0.38, 0.82, fine_noise * 0.62 + ridge_noise * 0.38);
	float dark_cells = smoothstep(0.5, 0.86, (1.0 - broad_noise) * 0.82 + ridge_noise * 0.18);
	float cloud_highlights = smoothstep(0.68, 0.92, broad_noise * 0.65 + ridge_noise * 0.35);

	bool interior = v_exterior < 0.5;
	// Light spread by the clouds stays teal; only the bolt itself burns white.
	vec3 highlight_glow = lightning_color * vec3(0.30, 0.90, 1.0);
	vec3 base_deep = interior ? interior_deep_color : deep_color;
	vec3 base_band = interior ? interior_band_color : band_color;
	vec3 base_storm = interior ? interior_storm_color : storm_color;
	vec3 base_highlight = interior ? interior_highlight_color : highlight_color;
	vec3 col = mix(base_deep, base_band, broad_clouds * (interior ? 0.62 : 0.72));
	col = mix(col, base_storm, cloud_detail * (interior ? 0.24 : 0.36));
	col += base_highlight * cloud_highlights * (interior ? 0.1 : 0.14);
	col *= 1.0 - dark_cells * (interior ? 0.48 : 0.32);

	float facing = abs(dot(direction, normalize(v_local_camera - direction * v_radius)));
	float limb = smoothstep(0.0, 0.68, facing);
	float light_wrap = smoothstep(-0.35, 0.9, dot(direction, sun_direction));
	float strike_glow = strike.w * exp(-(1.0 - dot(direction, strike.xyz)) * (interior ? 16.0 : 34.0));
	float lightning = 0.0;
	float lightning_glow = 0.0;
	vec3 observer_direction = normalize(v_local_camera);
	float event_cell_duration = 2.5;
	float event_cell = floor(TIME / event_cell_duration);
	float event_cell_time = TIME - event_cell * event_cell_duration;
	for (int channel = 0; channel < 6; channel++) {
		float channel_value = float(channel);
		float channel_seed = channel_value * 47.31 + 8.7;
		float strike_time = 0.5 + hash1(event_cell * 19.73 + channel_seed) * 1.5;
		float local_time = event_cell_time - strike_time;
		float active = step(0.0, local_time) * (1.0 - step(0.25, local_time));
		// Same for every pixel: an idle channel adds nothing, so skip its bolt.
		if (active <= 0.0) {
			continue;
		}
		float bolt_seed = event_cell * 83.17 + channel_seed;
		float primary_flash = exp(-local_time * mix(22.0, 38.0, hash1(bolt_seed + 9.2)));
		float echo_delay = mix(0.05, 0.11, hash1(bolt_seed + 13.5));
		float secondary_flash = exp(-abs(local_time - echo_delay) * mix(42.0, 68.0, hash1(bolt_seed + 17.8))) * mix(0.3, 0.72, hash1(bolt_seed + 21.1));
		float pulse = min(primary_flash + secondary_flash, 1.0) * active;
		float bolt_glow = 0.0;
		float bolt = lightning_bolt(direction, observer_direction, bolt_seed, bolt_glow);
		lightning = max(lightning, bolt * pulse);
		lightning_glow = max(lightning_glow, bolt_glow * pulse);
	}
	if (interior) {
		col *= mix(0.62, 1.05, limb) * mix(0.85, 1.9, light_wrap);
		// Bellies of cloud against the thin places where daylight seeps through.
		col *= mix(0.55, 1.45, smoothstep(0.32, 0.72, broad_noise));
		col += interior_highlight_color * eye.y * (0.10 + 0.16 * cloud_detail);
		col *= 1.0 - eye.x * 0.6;
		col += lightning_color * vec3(0.55, 0.9, 1.0) * strike_glow * (0.12 + 0.75 * broad_clouds * broad_clouds);
		col += interior_storm_color * (0.035 + broad_noise * 0.045);
		col += lightning_color * lightning * 1.8 + highlight_glow * lightning_glow * 0.14;
	} else {
		col *= mix(0.45, 1.0, limb) * mix(0.45, 7.5, light_wrap);
		col += base_highlight * (cloud_detail * 0.35 + eye.y * 0.8) * light_wrap;
		col *= 1.0 - eye.x * 0.75;
		col += lightning_color * vec3(0.45, 0.9, 1.0) * strike_glow * (0.1 + 0.5 * broad_clouds);
		col += lightning_color * lightning * 1.25 + highlight_glow * lightning_glow * 0.08;
	}
	float rim = interior ? 0.0 : 1.0 - smoothstep(0.03, 0.2, facing);
	rim *= mix(0.10, 1.0, light_wrap);
	col = mix(col, rim_color, rim * 0.5);

	ALBEDO = col;
	EMISSION = col * 0.008 + base_highlight * cloud_highlights * 0.008 + rim_color * rim * 0.45;
	float exterior_lightning_filter = interior ? 1.0 : 0.72;
	EMISSION += (lightning_color * lightning * 1.8 + highlight_glow * lightning_glow * 0.32) * exterior_lightning_filter;
}

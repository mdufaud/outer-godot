// Surface of the storm deck, shared by the cloud shell and the tornadoes that melt into it.
// Needs noise.gdshaderinc included first.
uniform vec3 deep_color: source_color = vec3(0.004, 0.016, 0.015);
uniform vec3 band_color: source_color = vec3(0.014, 0.048, 0.045);
uniform vec3 storm_color: source_color = vec3(0.03, 0.09, 0.085);
uniform vec3 highlight_color: source_color = vec3(0.07, 0.17, 0.16);
uniform vec3 interior_deep_color: source_color = vec3(0.007, 0.038, 0.038);
uniform vec3 interior_mid_color: source_color = vec3(0.019, 0.08, 0.076);
uniform vec3 interior_thin_color: source_color = vec3(0.045, 0.158, 0.147);
uniform vec3 interior_break_color: source_color = vec3(0.135, 0.45, 0.41);
uniform vec3 interior_haze_color: source_color = vec3(0.05, 0.175, 0.162);
uniform vec3 lightning_color: source_color = vec3(0.72, 0.95, 0.9);
// The whole sky turns with the planet's winds, whatever the tornadoes do under it: broad masses, the
// ragged detail on them and the scud below each go round their own axis. Periods in seconds divide
// the 3600 s rollover of TIME; 100 s is 16 m/s at the equator.
const float BROAD_TURN = 100.0;
const float DETAIL_TURN = 75.0;
const float SCUD_TURN = 48.0;
// Swing of the slow change of the cloud shapes: it comes back to its start at the rollover.
const float EVOLVE_SPAN = 3.4;
const vec3 DETAIL_AXIS = vec3(0.2822, 0.9407, -0.1882);
const vec3 SCUD_AXIS = vec3(-0.2425, 0.9701, 0.0);
// Spiral caps over the poles.
const float CAP_REACH = 0.52;
const float CAP_WINDING = 1.9;
uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
// Axis of each tornado and the angular reach of its cyclone.
uniform vec4 cyclones[16];
// Direction of the strike in progress, and how bright it is.
uniform vec4 strike = vec4(0.0, 1.0, 0.0, 0.0);

struct StormDeck {
	vec3 color;
	vec3 sheen;
	float facing;
	float light_wrap;
};

vec3 rotate_around(vec3 value, vec3 axis, float angle) {
	return value * cos(angle) + cross(axis, value) * sin(angle) + axis * dot(axis, value) * (1.0 - cos(angle));
}

// Shade of the crowns where the funnels go in: the only mark they leave on the sky.
float crown_shade(vec3 direction, float ragged) {
	float shade = 0.0;
	for (int index = 0; index < 16; index++) {
		vec4 cyclone = cyclones[index];
		if (cyclone.w > 0.0) {
			float reach = acos(clamp(dot(direction, cyclone.xyz), -1.0, 1.0)) / cyclone.w;
			shade = max(shade, 1.0 - smoothstep(0.30, 0.72, reach + (ragged - 0.5) * 0.35));
		}
	}
	return shade;
}

vec3 turned(vec3 direction, vec3 axis, float period) {
	return rotate_around(direction, axis, TAU * fract(TIME / period));
}

// Winds the clouds into one spiral over each pole and leaves the rest of the sky alone.
vec3 cap_spiral(vec3 direction) {
	float span = acos(clamp(abs(direction.y), 0.0, 1.0)) / CAP_REACH;
	return rotate_around(direction, vec3(0.0, 1.0, 0.0), sign(direction.y) * CAP_WINDING * exp(-span * span));
}

vec3 waver(vec3 direction) {
	return vec3(
		sin(direction.y * 7.0 + direction.z * 3.0) * 0.05,
		sin(direction.x * 5.0 - direction.z * 4.0) * 0.04,
		cos(direction.y * 6.0 - direction.x * 3.0) * 0.05
	);
}

// Brightness of one of the six far flashes running inside the clouds, 0 while it is idle.
float channel_flash(int channel, out float bolt_seed) {
	float event_cell_duration = 2.5;
	float event_cell = floor(TIME / event_cell_duration);
	float event_cell_time = TIME - event_cell * event_cell_duration;
	float channel_seed = float(channel) * 47.31 + 8.7;
	float strike_time = 0.5 + hash1(event_cell * 19.73 + channel_seed) * 1.5;
	float local_time = event_cell_time - strike_time;
	bolt_seed = event_cell * 83.17 + channel_seed;
	if (local_time < 0.0 || local_time >= 0.25) {
		return 0.0;
	}
	float primary_flash = exp(-local_time * mix(22.0, 38.0, hash1(bolt_seed + 9.2)));
	float echo_delay = mix(0.05, 0.11, hash1(bolt_seed + 13.5));
	float secondary_flash = exp(-abs(local_time - echo_delay) * mix(42.0, 68.0, hash1(bolt_seed + 17.8))) * mix(0.3, 0.72, hash1(bolt_seed + 21.1));
	return min(primary_flash + secondary_flash, 1.0);
}

// Thickness of the ceiling, about 0.25 to 0.65. The two scales slide over each other: it churns.
float cloud_thickness(vec3 broad_flow, vec3 detail_flow, float time) {
	float broad = offset_fbm(broad_flow * 3.4 + vec3(time * 2.0, -time, time * 0.7), 3, 2.05, 0.48, vec3(17.0, -11.0, 7.0));
	float fine = offset_fbm(detail_flow * 11.0 + vec3(-time * 3.0, time * 1.7, time * 2.2), 3, 2.05, 0.55, vec3(17.0, -11.0, 7.0));
	return broad * 0.7 + fine * 0.34;
}

// Rounded pouches hanging apart from each other.
float cloud_bellies(vec3 position, float time) {
	vec3 sample_point = position * 20.0 + vec3(time * 5.0, time * 2.0, -time * 3.0);
	float large = value_noise(sample_point);
	float small = value_noise(sample_point * 2.13 + vec3(5.0, -9.0, 13.0));
	return smoothstep(0.15, 0.85, large * 0.75 + small * 0.25);
}

// The ceiling seen from under it: thickness lit as a relief, a torn layer below, flashes within.
vec3 storm_ceiling(vec3 direction, vec3 local_camera, float radius) {
	float distance_ratio = length(direction * radius - local_camera) / radius;
	float haze = smoothstep(0.38, 0.78, distance_ratio);
	float sun_facing = dot(direction, sun_direction);
	// Where the sun is overhead it still has to light one flank, or the relief goes flat.
	float overhead = max(sun_facing, 0.0);
	vec3 side_light = normalize(cross(sun_direction, vec3(0.31, 0.9, 0.29)));
	vec3 toward_light = sun_direction - direction * sun_facing + side_light * overhead * overhead;
	float scud_presence = 1.0 - smoothstep(radius * 0.84, radius * 0.915, length(local_camera));
	vec3 below = direction;
	if (scud_presence > 0.0) {
		// Torn scud on a lower sphere, met along the view ray so that it slides against the ceiling.
		float scud_radius = radius * 0.93;
		vec3 ray = normalize(direction * radius - local_camera);
		float along = dot(local_camera, ray);
		float travel = sqrt(max(along * along - dot(local_camera, local_camera) + scud_radius * scud_radius, 0.0)) - along;
		below = normalize(local_camera + ray * travel);
	}

	// Slow drift through the noise, so the shapes evolve and do not only slide.
	float evolve = EVOLVE_SPAN * sin(TAU * TIME / 3600.0);
	vec3 capped = cap_spiral(direction);
	vec3 flow = normalize(capped + waver(capped));
	vec3 broad_flow = turned(flow, vec3(0.0, 1.0, 0.0), BROAD_TURN);
	vec3 detail_flow = turned(flow, DETAIL_AXIS, DETAIL_TURN);
	vec3 broad_light = turned(toward_light, vec3(0.0, 1.0, 0.0), BROAD_TURN);
	vec3 detail_light = turned(toward_light, DETAIL_AXIS, DETAIL_TURN);
	float bellies = cloud_bellies(detail_flow, evolve * 0.6);
	float belly_slope = bellies - cloud_bellies(detail_flow + detail_light * 0.018, evolve * 0.6);
	vec3 ragged = vec3(bellies - 0.35) * 0.03;
	float height = cloud_thickness(broad_flow + ragged, detail_flow + ragged, evolve);
	float slope = height - cloud_thickness(broad_flow + ragged + broad_light * 0.035, detail_flow + ragged + detail_light * 0.035, evolve);
	float grain = value_noise(detail_flow * 52.0 + vec3(evolve * 20.0)) - 0.5;
	float torn = 0.0;
	if (scud_presence > 0.0) {
		vec3 low = turned(below, SCUD_AXIS, SCUD_TURN);
		torn = offset_fbm(low * 9.0 + vec3(evolve * 6.0, -evolve * 4.0, evolve * 3.0), 3, 2.4, 0.6, vec3(5.0, 13.0, -7.0));
		torn += (value_noise(low * 34.0) - 0.5) * 0.14;
	}
	float crown = crown_shade(direction, height * 0.6 + bellies * 0.4);
	float detail = 1.0 - haze * 0.55;
	float belly_weight = mix(0.7, 1.0, smoothstep(0.38, 0.52, height)) * detail;

	vec3 col = mix(interior_thin_color, interior_mid_color, smoothstep(0.30, 0.49, height));
	col = mix(col, interior_deep_color, smoothstep(0.45, 0.64, height));
	// A second shelf edge keeps the spiral arms reading as stacked layers.
	col *= 1.0 + 0.22 * smoothstep(0.43, 0.475, height) * (1.0 - smoothstep(0.475, 0.55, height));
	col *= 1.0 + clamp(slope * 9.0, -0.45, 0.9) * (1.0 - haze * 0.5);
	col *= 1.0 + (clamp(belly_slope * 1.8, -0.35, 0.6) - bellies * 0.14 + 0.04 + grain * 0.2) * belly_weight;

	float day = smoothstep(-0.75, 0.9, sun_facing);
	float exposure = mix(0.78, 1.4, day);
	col = col * exposure + interior_mid_color * (1.0 - day) * 0.68;
	float breaks = (1.0 - smoothstep(0.26, 0.50, height)) * smoothstep(-0.1, 0.8, sun_facing);
	// Daylight comes through a veil of uneven thickness, never as a flat wash.
	float veil = 0.42 + 0.75 * (1.0 - smoothstep(0.22, 0.46, height)) + clamp(slope * 7.0, -0.35, 0.6) + (0.5 - bellies) * 0.2 * detail + grain * 0.12;
	col = mix(col, interior_break_color * max(veil, 0.15), breaks);
	col = mix(col, interior_haze_color * exposure, haze * 0.62);
	col *= 1.0 - crown * 0.45;

	// Sheet lightning: the thin places and the lit flanks of the relief glow from within.
	float relief = 0.2 + 1.3 * (1.0 - smoothstep(0.36, 0.58, height)) + clamp(slope * 6.0, 0.0, 0.6) + belly_weight * (1.0 - bellies) * 0.35;
	float glow = strike.w * exp(-(1.0 - dot(direction, strike.xyz)) * 14.0);
	vec3 observer_direction = normalize(local_camera);
	for (int channel = 0; channel < 6; channel++) {
		float seed;
		float pulse = channel_flash(channel, seed);
		if (pulse <= 0.0) {
			continue;
		}
		vec3 scatter = vec3(hash1(seed + 1.3), hash1(seed + 5.7), hash1(seed + 3.1)) * 2.0 - 1.0;
		vec3 source = normalize(observer_direction + scatter * 0.8);
		glow += pulse * 0.4 * exp(-(1.0 - dot(direction, source)) * 22.0);
	}
	col += lightning_color * vec3(0.22, 0.9, 0.97) * glow * relief * 0.4;

	if (scud_presence > 0.0) {
		float cover = smoothstep(0.42, 0.72, torn) * scud_presence * (1.0 - crown) * (1.0 - haze * 0.5);
		float edge = cover * (1.0 - cover) * 4.0 * clamp(0.5 + slope * 12.0, 0.0, 1.0);
		vec3 shade = mix(interior_deep_color, interior_mid_color, 0.2) * exposure;
		col = mix(col, shade + lightning_color * vec3(0.22, 0.9, 0.97) * glow * 0.04, cover * 0.6);
		col += interior_thin_color * edge * edge * (0.2 + 0.45 * day);
	}
	return col;
}

// direction and local_camera are in planet space; bolts are not part of this surface.
StormDeck storm_deck(vec3 direction, vec3 local_camera, float radius, bool interior) {

	float facing = abs(dot(direction, normalize(local_camera - direction * radius)));
	float light_wrap = smoothstep(-0.35, 0.9, dot(direction, sun_direction));
	if (interior) {
		return StormDeck(storm_ceiling(direction, local_camera, radius), vec3(0.0), facing, light_wrap);
	}

	float evolve = EVOLVE_SPAN * sin(TAU * TIME / 3600.0);
	vec3 capped = cap_spiral(direction);
	vec3 flow = normalize(capped + waver(capped));
	vec3 broad_flow = turned(flow, vec3(0.0, 1.0, 0.0), BROAD_TURN);
	vec3 detail_flow = turned(flow, DETAIL_AXIS, DETAIL_TURN);
	float broad_noise = offset_fbm(broad_flow * 3.4 + vec3(evolve * 2.0, -evolve, evolve * 0.7), 5, 2.05, 0.48, vec3(17.0, -11.0, 7.0));
	float fine_noise = offset_fbm(detail_flow * 10.0 + vec3(-evolve * 3.0, evolve * 1.7, evolve * 2.2), 5, 2.05, 0.48, vec3(17.0, -11.0, 7.0));
	float ridge_noise = ridged_fbm(detail_flow * 16.0 + vec3(evolve * 4.0, -evolve * 2.0, evolve));
	float crown = crown_shade(direction, broad_noise);
	float broad_clouds = smoothstep(0.22, 0.78, broad_noise * 0.78 + fine_noise * 0.22);
	float cloud_detail = smoothstep(0.38, 0.82, fine_noise * 0.62 + ridge_noise * 0.38);
	float dark_cells = smoothstep(0.5, 0.86, (1.0 - broad_noise) * 0.82 + ridge_noise * 0.18);
	float cloud_highlights = smoothstep(0.68, 0.92, broad_noise * 0.65 + ridge_noise * 0.35);

	vec3 col = mix(deep_color, band_color, broad_clouds * 0.72);
	col = mix(col, storm_color, cloud_detail * 0.36);
	col += highlight_color * cloud_highlights * 0.14;
	col *= 1.0 - dark_cells * 0.32;

	float limb = smoothstep(0.0, 0.68, facing);
	float strike_glow = strike.w * exp(-(1.0 - dot(direction, strike.xyz)) * 34.0);
	col *= mix(0.45, 1.0, limb) * mix(0.45, 7.5, light_wrap);
	col += highlight_color * cloud_detail * 0.35 * light_wrap;
	col *= 1.0 - crown * 0.4;
	col += lightning_color * vec3(0.45, 0.9, 1.0) * strike_glow * (0.1 + 0.5 * broad_clouds);
	return StormDeck(col, highlight_color * cloud_highlights * 0.008, facing, light_wrap);
}

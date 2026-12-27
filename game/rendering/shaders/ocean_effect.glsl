#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D source_color;
layout(rgba16f, set = 0, binding = 1) uniform restrict writeonly image2D destination_color;
layout(set = 0, binding = 2) uniform sampler2D depth_texture;
layout(set = 0, binding = 3) uniform sampler2D wave_normal_a;
layout(set = 0, binding = 4) uniform sampler2D wave_normal_b;
layout(set = 0, binding = 5) uniform sampler2D foam_texture;
layout(set = 0, binding = 7) uniform sampler2D caustic_texture;
layout(set = 0, binding = 8) uniform sampler2D storm_foam_texture;

struct OceanBody {
	vec4 centre_radius;
	vec4 sun_scale;
	vec4 shallow;
	vec4 deep;
	vec4 specular;
	vec4 ambient;
	vec4 foam_colour;
	vec4 wave;
	vec4 foam;
	vec4 underwater;
	vec4 swell;
	vec4 storm_contacts[9];
};

layout(std430, set = 0, binding = 6) restrict readonly buffer OceanBuffer {
	OceanBody data[];
} bodies;

layout(push_constant, std430) uniform Params {
	mat4 inverse_view_projection;
	vec4 camera_position;
	ivec4 screen;
} params;

const float MAX_DISTANCE = 1000000.0;
const float TAU = 6.28318530718;
// Storm waves: trains crossing the planet, each shorter than the one before. PlanetBody.wave_height()
// repeats the first WAVE_SHAPE of them for the physics: change both together.
const int WAVE_SHAPE = 6;
const int WAVE_TOTAL = 10;
const float WAVE_SHRINK = 1.39;
const float WAVE_FADE = 0.75;
const float WAVE_WEIGHT = 3.288;
const float WAVE_MEAN = 0.466;
const float WAVE_GAIN = 1.8;
const float WAVE_DRAG = 0.3;
const vec3 WAVE_DIRECTIONS[10] = vec3[10](
	vec3(0.0030, 0.7368, -0.6761),
	vec3(-0.6324, -0.3229, -0.7042),
	vec3(-0.7154, 0.5648, 0.4115),
	vec3(0.1125, -0.9932, -0.0312),
	vec3(0.0620, -0.0739, -0.9953),
	vec3(-0.8147, -0.2544, -0.5210),
	vec3(-0.5187, 0.6803, -0.5178),
	vec3(-0.6588, 0.6515, 0.3762),
	vec3(0.3871, 0.8346, -0.3920),
	vec3(-0.8890, -0.4338, -0.1469)
);
// Water sucked up into a tornado: height over the contact radius, and where it starts and ends in radii.
const float LIFT_HEIGHT = 0.42;
const float LIFT_FOOT = 0.85;
const float LIFT_FOOT_POLAR = 1.05;
const float LIFT_CURVE = 2.6;
// Steepest rise of the open sea and of the lifted water, ribs included.
const float SEA_STEEPEST = 0.85;
const float LIFT_STEEPEST = 2.6;
const float WHIRL_REACH = 1.9;
const float WHIRL_REACH_POLAR = 1.75;
const float WHIRL_ARMS = 5.0;
const float WHIRL_TWIST = 2.2;
const float WHIRL_TURN = 7.0;
const float FOAM_TILE = 18.0;

float swell_hash(vec3 cell) {
	vec3 scrambled = fract(cell * 0.1031);
	scrambled += dot(scrambled, scrambled.yzx + 33.33);
	return fract((scrambled.x + scrambled.y) * scrambled.z);
}

float swell_noise(vec3 position) {
	vec3 cell = floor(position);
	vec3 local = fract(position);
	local = local * local * (3.0 - 2.0 * local);
	float n000 = swell_hash(cell);
	float n100 = swell_hash(cell + vec3(1.0, 0.0, 0.0));
	float n010 = swell_hash(cell + vec3(0.0, 1.0, 0.0));
	float n110 = swell_hash(cell + vec3(1.0, 1.0, 0.0));
	float n001 = swell_hash(cell + vec3(0.0, 0.0, 1.0));
	float n101 = swell_hash(cell + vec3(1.0, 0.0, 1.0));
	float n011 = swell_hash(cell + vec3(0.0, 1.0, 1.0));
	float n111 = swell_hash(cell + vec3(1.0, 1.0, 1.0));
	return mix(
		mix(mix(n000, n100, local.x), mix(n010, n110, local.x), local.y),
		mix(mix(n001, n101, local.x), mix(n011, n111, local.x), local.y),
		local.z
	);
}

// Height of the storm waves in metres, never beyond +-body.swell.x, and their slope.
// Trains too short for a pixel stop bending the normal.
float storm_waves(OceanBody body, vec3 position, float time, int count, float footprint, out vec3 slope) {
	float wavenumber = TAU / max(body.swell.y, 1.0);
	float weight = 1.0;
	float total = 0.0;
	slope = vec3(0.0);
	for (int train = 0; train < count; train++) {
		vec3 heading = WAVE_DIRECTIONS[train];
		float turn = dot(position, heading) * wavenumber - body.swell.z * sqrt(wavenumber) * time + 1.7 * float(train);
		float crest = exp(sin(turn) - 1.0);
		float lean = crest * cos(turn);
		if (train < WAVE_SHAPE) {
			total += crest * weight;
		}
		slope += heading * (lean * wavenumber * weight * (train < WAVE_SHAPE ? 1.0 : 0.5) * (1.0 - smoothstep(0.6, 2.2, footprint * wavenumber)));
		position -= heading * (lean * WAVE_DRAG / wavenumber);
		wavenumber *= WAVE_SHRINK;
		weight *= WAVE_FADE;
	}
	slope *= body.swell.x * WAVE_GAIN / WAVE_WEIGHT;
	return body.swell.x * WAVE_GAIN * (total / WAVE_WEIGHT - WAVE_MEAN);
}

float whirl_reach(float radius) {
	return mix(WHIRL_REACH, WHIRL_REACH_POLAR, smoothstep(32.0, 45.0, radius));
}

float lift_foot(float radius) {
	return mix(LIFT_FOOT, LIFT_FOOT_POLAR, smoothstep(32.0, 45.0, radius));
}

float lift_height(float radius) {
	return LIFT_HEIGHT * radius * smoothstep(2.0, 10.0, radius);
}

// Whirlpools are vec4(axis from the planet centre, contact radius); q is the range from the axis in radii.
float whirl_q(vec3 position, vec4 whirl, float ocean_radius) {
	if (whirl.w <= 0.0) {
		return MAX_DISTANCE;
	}
	return distance(normalize(position), whirl.xyz) * ocean_radius / whirl.w;
}

// Angle that stays constant along the spiral arms, turning like the swirl force, cross(axis, inward).
float whirl_wound(vec3 up, vec4 whirl, float q, float time) {
	vec3 side = normalize(cross(whirl.xyz, vec3(0.31, 0.90, 0.29)));
	vec3 offset = up - whirl.xyz;
	return atan(dot(offset, cross(whirl.xyz, side)), dot(offset, side)) - WHIRL_TWIST * log(q + 0.3) + TAU * fract(time / WHIRL_TURN);
}

// Share of its full height that the water reaches at q: a cone hollowed like a trumpet.
float whirl_climb(float q, float limit, float radius) {
	return pow(clamp((limit - q) / (limit - lift_foot(radius)), 0.0, 1.0), LIFT_CURVE);
}

// Water drawn up into the funnel, with ribs winding up it.
float whirl_lift(vec3 position, vec4 whirl, float ocean_radius, float time) {
	float q = whirl_q(position, whirl, ocean_radius);
	float limit = whirl_reach(whirl.w);
	if (q >= limit) {
		return 0.0;
	}
	float climb = whirl_climb(q, limit, whirl.w);
	float wound = whirl_wound(normalize(position), whirl, q, time);
	float ribs = sin(wound * WHIRL_ARMS) * 0.17 + sin(wound * 13.0 + q * 3.0) * 0.05;
	return lift_height(whirl.w) * climb * (1.0 + ribs);
}

// Metres left before the lifted water, negative inside it.
float whirl_edge(vec3 position, vec4 whirl, float ocean_radius) {
	return whirl.w > 0.0 ? (whirl_q(position, whirl, ocean_radius) - whirl_reach(whirl.w)) * whirl.w : MAX_DISTANCE;
}

// Share of the steepest rise of the lifted water that a ray may meet a little further in.
float whirl_steepness(vec3 position, vec4 whirl, float ocean_radius) {
	if (whirl.w <= 0.0) {
		return 0.0;
	}
	float limit = whirl_reach(whirl.w);
	return pow(clamp((limit + 0.15 - whirl_q(position, whirl, ocean_radius)) / (limit - lift_foot(whirl.w)), 0.0, 1.0), LIFT_CURVE - 1.0);
}

// The one definition of the sea surface above the mean radius.
float surface_offset(OceanBody body, vec3 position, float time, vec4 first, vec4 second) {
	vec3 slope;
	float radius = body.centre_radius.w;
	// Read on the mean sphere: the physics knows a direction, not the height it is looking for.
	float height = storm_waves(body, normalize(position) * radius, time, WAVE_SHAPE, 0.0, slope);
	float calm = 0.0;
	float lift = 0.0;
	if (first.w > 0.0) {
		calm = whirl_climb(whirl_q(position, first, radius), whirl_reach(first.w), first.w);
		lift = whirl_lift(position, first, radius, time);
	}
	if (second.w > 0.0) {
		calm = max(calm, whirl_climb(whirl_q(position, second, radius), whirl_reach(second.w), second.w));
		lift += whirl_lift(position, second, radius, time);
	}
	return height * (1.0 - 0.6 * calm) + lift;
}

// The first two whirlpools whose lifted water this ray can meet, nearest first.
void whirls_on_ray(OceanBody body, vec3 origin, vec3 direction, out vec4 first, out vec4 second) {
	first = vec4(0.0);
	second = vec4(0.0);
	float first_along = MAX_DISTANCE;
	float second_along = MAX_DISTANCE;
	for (int index = 0; index < 9; index++) {
		vec4 contact = body.storm_contacts[index];
		if (contact.w <= 0.0) {
			continue;
		}
		vec3 offset = contact.xyz - origin;
		float along = max(dot(offset, direction), 0.0);
		if (length(offset - direction * along) > contact.w * whirl_reach(contact.w) * 1.1) {
			continue;
		}
		vec4 whirl = vec4(normalize(contact.xyz - body.centre_radius.xyz), contact.w);
		if (along < first_along) {
			second = first;
			second_along = first_along;
			first = whirl;
			first_along = along;
		} else if (along < second_along) {
			second = whirl;
			second_along = along;
		}
	}
}

vec2 ray_sphere(vec3 centre, float radius, vec3 origin, vec3 direction) {
	vec3 offset = origin - centre;
	float b = dot(offset, direction);
	float c = dot(offset, offset) - radius * radius;
	float discriminant = b * b - c;
	if (discriminant < 0.0) {
		return vec2(MAX_DISTANCE, 0.0);
	}
	float root = sqrt(discriminant);
	float near_distance = max(0.0, -b - root);
	float far_distance = -b + root;
	return vec2(near_distance, max(0.0, far_distance - near_distance));
}

float scene_distance(vec2 screen_uv) {
	float depth = texture(depth_texture, screen_uv).r;
	if (depth <= 0.0) {
		return MAX_DISTANCE;
	}
	vec2 ndc = screen_uv * 2.0 - 1.0;
	vec4 world_position = params.inverse_view_projection * vec4(ndc, depth, 1.0);
	return length(world_position.xyz / world_position.w - params.camera_position.xyz);
}

vec3 unpack_normal(vec3 packed_normal) {
	vec3 normal = packed_normal * 2.0 - 1.0;
	normal.z = sqrt(max(1.0 - dot(normal.xy, normal.xy), 0.0));
	return normal;
}

vec3 blend_rnm(vec3 first, vec3 second) {
	first.z += 1.0;
	second.xy = -second.xy;
	return first * dot(first, second) / max(first.z, 0.0001) - second;
}

vec3 triplanar_normal(vec3 position, vec3 surface_normal, float scale, vec2 offset, float lod, sampler2D normal_map) {
	vec3 weights = pow(abs(surface_normal), vec3(4.0));
	weights /= max(dot(weights, vec3(1.0)), 0.0001);
	vec3 normal_x = unpack_normal(textureLod(normal_map, position.zy * scale + offset, lod).rgb);
	vec3 normal_y = unpack_normal(textureLod(normal_map, position.xz * scale + offset, lod).rgb);
	vec3 normal_z = unpack_normal(textureLod(normal_map, position.xy * scale + offset, lod).rgb);
	normal_x = blend_rnm(vec3(surface_normal.zy, abs(surface_normal.x)), normal_x);
	normal_y = blend_rnm(vec3(surface_normal.xz, abs(surface_normal.y)), normal_y);
	normal_z = blend_rnm(vec3(surface_normal.xy, abs(surface_normal.z)), normal_z);
	normal_x.z *= sign(surface_normal.x);
	normal_y.z *= sign(surface_normal.y);
	normal_z.z *= sign(surface_normal.z);
	return normalize(normal_x.zyx * weights.x + normal_y.xzy * weights.y + normal_z.xyz * weights.z);
}

float triplanar_foam(vec3 position, vec3 normal, float scale, vec2 offset, float lod) {
	vec3 weights = normal * normal;
	weights /= max(dot(weights, vec3(1.0)), 0.0001);
	float x = textureLod(foam_texture, position.zy * scale + offset, lod).r;
	float y = textureLod(foam_texture, position.xz * scale + offset, lod).g;
	float z = textureLod(foam_texture, position.xy * scale + offset, lod).b;
	return dot(vec3(x, y, z), weights);
}

float directional_caustic(vec3 position, vec3 normal, vec3 light_direction, float scale, vec2 offset, float lod) {
	vec3 tangent = light_direction - normal * dot(light_direction, normal);
	if (dot(tangent, tangent) < 0.0001) {
		tangent = cross(normal, vec3(0.0, 1.0, 0.0));
		if (dot(tangent, tangent) < 0.0001) {
			tangent = cross(normal, vec3(1.0, 0.0, 0.0));
		}
	}
	tangent = normalize(tangent);
	vec3 bitangent = normalize(cross(normal, tangent));
	vec2 uv = vec2(dot(position, tangent), dot(position, bitangent)) * scale + offset;
	return textureLod(caustic_texture, uv, lod).r;
}

vec3 ray_direction_at(vec2 screen_uv, vec3 camera_position) {
	vec2 ndc = screen_uv * 2.0 - 1.0;
	vec4 near_point = params.inverse_view_projection * vec4(ndc, 1.0, 1.0);
	return normalize(near_point.xyz / near_point.w - camera_position);
}

float texture_lod(float world_footprint, float coordinate_scale, sampler2D sampled_texture) {
	float texel_footprint = world_footprint * coordinate_scale * float(textureSize(sampled_texture, 0).x) * 2.0;
	float maximum_lod = float(max(textureQueryLevels(sampled_texture) - 1, 0));
	return clamp(log2(max(texel_footprint, 1.0)), 0.0, maximum_lod);
}

vec3 sample_blurred_scene(vec2 uv, vec2 pixel_size, float radius) {
	vec2 horizontal = vec2(pixel_size.x * radius, 0.0);
	vec2 vertical = vec2(0.0, pixel_size.y * radius);
	vec3 colour = texture(source_color, uv).rgb * 0.2;
	colour += texture(source_color, clamp(uv + horizontal, vec2(0.001), vec2(0.999))).rgb * 0.12;
	colour += texture(source_color, clamp(uv - horizontal, vec2(0.001), vec2(0.999))).rgb * 0.12;
	colour += texture(source_color, clamp(uv + vertical, vec2(0.001), vec2(0.999))).rgb * 0.12;
	colour += texture(source_color, clamp(uv - vertical, vec2(0.001), vec2(0.999))).rgb * 0.12;
	colour += texture(source_color, clamp(uv + horizontal + vertical, vec2(0.001), vec2(0.999))).rgb * 0.08;
	colour += texture(source_color, clamp(uv + horizontal - vertical, vec2(0.001), vec2(0.999))).rgb * 0.08;
	colour += texture(source_color, clamp(uv - horizontal + vertical, vec2(0.001), vec2(0.999))).rgb * 0.08;
	colour += texture(source_color, clamp(uv - horizontal - vertical, vec2(0.001), vec2(0.999))).rgb * 0.08;
	return colour;
}

// Drifting plates of dark crust with molten seams between them.
float crust_fbm(vec3 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * swell_noise(p);
		p = p * 2.1 + 3.7;
		a *= 0.5;
	}
	return v;
}

vec2 crust_cells(vec3 p) {
	vec3 cell = floor(p);
	float first = 9.0;
	float second = 9.0;
	for (int x = -1; x <= 1; x++) for (int y = -1; y <= 1; y++) for (int z = -1; z <= 1; z++) {
		vec3 c = cell + vec3(x, y, z);
		vec3 site = c + 0.5 + 0.42 * (vec3(swell_hash(c), swell_hash(c + 17.0), swell_hash(c + 41.0)) * 2.0 - 1.0);
		float d = distance(site, p);
		if (d < first) { second = first; first = d; } else if (d < second) { second = d; }
	}
	return vec2(first, second - first);
}

vec3 lava_colour(vec3 p, float time) {
	vec3 flow = p * 0.16;
	vec3 warp = vec3(crust_fbm(flow * 1.7 + time * 0.012), crust_fbm(flow * 1.7 + 9.0), crust_fbm(flow * 1.7 + 21.0 - time * 0.01));
	vec3 q = flow + warp * 0.9;
	vec2 plates = crust_cells(q);
	vec2 shards = crust_cells(q * 3.1 + 5.0);
	float seam = exp(-plates.y * 13.0) + 0.35 * exp(-shards.y * 20.0);
	float pool = smoothstep(0.50, 0.68, crust_fbm(flow * 0.8 + 40.0 + time * 0.006));
	float heat = clamp(seam + pool * 0.9, 0.0, 1.6);
	float grain = crust_fbm(p * 1.6);
	vec3 crust = mix(vec3(0.012, 0.006, 0.005), vec3(0.075, 0.03, 0.02), grain);
	vec3 glow = mix(vec3(0.55, 0.03, 0.0), vec3(1.9, 0.42, 0.03), smoothstep(0.15, 0.8, heat));
	glow = mix(glow, vec3(2.6, 1.25, 0.25), smoothstep(0.85, 1.5, heat));
	return crust + glow * smoothstep(0.06, 0.5, heat);
}

// Share of the sea under foam where it opens into holes; the pattern is spread evenly over 0..1.
float foam_share(float pattern, float cover, float footprint) {
	return mix(smoothstep(-0.10, 0.12, pattern - (1.0 - cover)), cover, smoothstep(0.35, 1.6, footprint));
}

// White torn off the crests of the storm waves.
float crest_foam(vec3 point, vec3 up, float crest, float footprint) {
	float cover = smoothstep(0.24, 0.85, crest) * 0.62;
	if (cover <= 0.01) {
		return 0.0;
	}
	float lod = max(log2(footprint * 1024.0 / FOAM_TILE), 0.0);
	vec3 weight = pow(abs(up), vec3(4.0));
	weight /= weight.x + weight.y + weight.z;
	float pattern = textureLod(storm_foam_texture, point.zy / FOAM_TILE, lod).g * weight.x
		+ textureLod(storm_foam_texture, point.xz / FOAM_TILE, lod).g * weight.y
		+ textureLod(storm_foam_texture, point.xy / FOAM_TILE, lod).g * weight.z;
	return foam_share(pattern, cover, footprint) * mix(0.55, 1.0, pattern);
}

// Torn streaks drawn up along the ribs of the lifted water, thicker towards the funnel.
float whirl_streaks(vec3 up, vec4 whirl, float q, float climb, float ocean_radius, float footprint, float time, out float strands) {
	float wound = whirl_wound(up, whirl, q, time);
	float across = max(q * whirl.w, 1.0) * TAU / 6.0;
	float lod = max(log2(footprint * 1024.0 / across), 0.0);
	vec2 uv = vec2(wound / TAU * 6.0, q * 0.55 + fract(time * 0.13));
	vec3 coarse = textureLod(storm_foam_texture, uv, lod).rgb;
	float fine = textureLod(storm_foam_texture, vec2(uv.x * 3.0, uv.y * 2.0 + 0.4), lod + 1.6).g;
	float pattern = clamp(0.5 + (coarse.g - 0.5) * 0.75 + (fine - 0.5) * 0.55, 0.0, 1.0);
	float rib = 0.5 + 0.5 * sin(wound * WHIRL_ARMS);
	strands = clamp(0.5 + (textureLod(storm_foam_texture, vec2(uv.x, uv.y * 0.35), lod + 2.5).b - 0.5) * 1.6 + (rib - 0.5) * 0.4, 0.0, 1.0);
	float cover = smoothstep(0.02, 0.9, climb) * mix(0.26, 0.74, rib * rib);
	return foam_share(pattern, cover, footprint);
}

void main() {
	ivec2 coordinate = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = params.screen.xy;
	if (coordinate.x >= size.x || coordinate.y >= size.y) {
		return;
	}
	vec2 screen_uv = (vec2(coordinate) + 0.5) / vec2(size);
	vec3 source = texture(source_color, screen_uv).rgb;

	OceanBody body = bodies.data[params.screen.z];
	vec3 planet_centre = body.centre_radius.xyz;
	float ocean_radius = body.centre_radius.w;
	vec3 sun_direction = body.sun_scale.xyz;
	float planet_scale = body.sun_scale.w;
	vec3 shallow_colour = body.shallow.rgb;
	float depth_multiplier = body.shallow.w;
	vec3 deep_colour = body.deep.rgb;
	float alpha_multiplier = body.deep.w;
	vec3 specular_colour = body.specular.rgb;
	float smoothness = body.specular.w;
	vec3 ambient_colour = body.ambient.rgb;
	float ambient_strength = body.ambient.w;
	vec3 foam_colour = body.foam_colour.rgb;
	float sky_diffusion = body.foam_colour.w;
	float wave_strength = body.wave.x;
	float wave_scale = body.wave.y;
	float wave_speed = body.wave.z;
	float refraction_strength = body.wave.w;
	float foam_scale = body.foam.x;
	float foam_distance = body.foam.y;
	float exterior_murk = body.foam.z;
	bool is_lava = body.foam.w > 0.5;
	vec3 underwater_tint = body.underwater.rgb;
	float underwater_darkness = body.underwater.w;
	float swell_amplitude = body.swell.x;
	float time = params.camera_position.w;

	vec2 ndc = screen_uv * 2.0 - 1.0;
	vec4 near_point = params.inverse_view_projection * vec4(ndc, 1.0, 1.0);
	vec3 camera_position = params.camera_position.xyz;
	vec3 ray_direction = normalize(near_point.xyz / near_point.w - camera_position);

	// Traced from the crest sphere, then marched down onto the displaced
	// radius, so the swell owns the silhouette instead of being painted on a
	// mathematically perfect arc.
	vec3 camera_offset = camera_position - planet_centre;
	float camera_surface_radius = ocean_radius;
	bool has_whirls = exterior_murk > 0.5 && !is_lava;
	vec4 whirl = vec4(0.0);
	vec4 second_whirl = vec4(0.0);
	float trace_radius = ocean_radius + swell_amplitude;
	if (swell_amplitude > 0.0) {
		vec4 camera_whirl = vec4(0.0);
		vec4 camera_second = vec4(0.0);
		if (has_whirls) {
			whirls_on_ray(body, camera_position, vec3(0.0), camera_whirl, camera_second);
			whirls_on_ray(body, camera_position, ray_direction, whirl, second_whirl);
			trace_radius += 1.2 * max(lift_height(whirl.w), lift_height(second_whirl.w));
		}
		camera_surface_radius += surface_offset(body, normalize(camera_offset) * ocean_radius, time, camera_whirl, camera_second);
	}
	vec2 hit = ray_sphere(planet_centre, trace_radius, camera_position, ray_direction);
	float scene_distance_value = scene_distance(screen_uv);
	float ocean_depth = min(hit.y, scene_distance_value - hit.x);
	if (ocean_depth <= 0.0) {
		imageStore(destination_color, coordinate, vec4(source, 1.0));
		return;
	}

	// Reference: SebLague OceanEffect rayOceanIntersectPos — always the near hit.
	// Underwater it collapses to the camera itself, which stays continuous across
	// the surface. Swapping to the far hit jumps the shading point to the other
	// side of the planet, past the terminator, and blacks out the sea bed.
	float surface_distance = hit.x;
	float far_distance = hit.x + hit.y;
	if (swell_amplitude > 0.0 && length(camera_offset) > camera_surface_radius) {
		// Steps that cannot jump over a crest: the gap closes no faster than the ray sinks plus
		// the steepest rise of the sea, so the nearest wave hides the ones behind it.
		int march_steps = whirl.w > 0.0 ? 72 : 56;
		float gap = 0.0;
		float step_length = 0.0;
		float closing = 1.0;
		for (int march = 0; march < march_steps; march++) {
			vec3 probe = camera_position + ray_direction * surface_distance - planet_centre;
			float probe_radius = length(probe);
			float previous_gap = gap;
			gap = probe_radius - ocean_radius - surface_offset(body, probe, time, whirl, second_whirl);
			if (gap < 0.02 + surface_distance * 0.0006 || surface_distance > far_distance) {
				break;
			}
			if (step_length > 0.0) {
				closing = (previous_gap - gap) / step_length;
			}
			float calm_reach = min(whirl_edge(probe, whirl, ocean_radius), whirl_edge(probe, second_whirl, ocean_radius));
			float steepest = SEA_STEEPEST;
			if (calm_reach <= 0.0) {
				steepest = mix(SEA_STEEPEST, LIFT_STEEPEST, max(whirl_steepness(probe, whirl, ocean_radius), whirl_steepness(probe, second_whirl, ocean_radius)));
			}
			step_length = gap / max(steepest - dot(ray_direction, probe) / probe_radius, 0.12);
			if (calm_reach > 0.0) {
				// Land just inside the lifted water, where the steps get shorter.
				step_length = min(step_length, calm_reach + 1.0);
			}
			surface_distance += step_length;
		}
		if (gap > 0.1 + surface_distance * 0.002) {
			// Skimmed over every crest: this ray goes on to the sky.
			imageStore(destination_color, coordinate, vec4(source, 1.0));
			return;
		}
		// The last bit by secant, or the tolerance draws strata on the far waves.
		surface_distance = max(surface_distance + gap / clamp(closing, 0.08, 4.0), hit.x);
		ocean_depth = min(far_distance, scene_distance_value) - surface_distance;
		if (ocean_depth <= 0.0) {
			imageStore(destination_color, coordinate, vec4(source, 1.0));
			return;
		}
	}
	vec3 intersection = camera_position + ray_direction * surface_distance - planet_centre;
	vec2 pixel_size = 1.0 / vec2(size);
	vec3 ray_direction_x = ray_direction_at(screen_uv + vec2(pixel_size.x, 0.0), camera_position);
	vec3 ray_direction_y = ray_direction_at(screen_uv + vec2(0.0, pixel_size.y), camera_position);
	vec2 hit_x = ray_sphere(planet_centre, trace_radius, camera_position, ray_direction_x);
	vec2 hit_y = ray_sphere(planet_centre, trace_radius, camera_position, ray_direction_y);
	vec3 intersection_x = camera_position + ray_direction_x * hit_x.x - planet_centre;
	vec3 intersection_y = camera_position + ray_direction_y * hit_y.x - planet_centre;
	float world_footprint = max(length(intersection_x - intersection), length(intersection_y - intersection));
	if (swell_amplitude > 0.0) {
		// The camera may stand inside the traced shell, where its neighbours' hits say nothing.
		world_footprint = surface_distance * length(ray_direction_y - ray_direction)
			/ max(abs(dot(ray_direction, normalize(intersection))), 0.12);
	}
	// Reference: SebLague dstAboveWater — measured at the near plane, so it is a
	// per-pixel test. A camera-wide bool flips the whole screen at once and makes
	// the image slam when the waterline sits mid-screen.
	float depth_above_water = length(near_point.xyz / near_point.w - planet_centre) - camera_surface_radius;
	float above_water = smoothstep(-0.01, 0.01, depth_above_water);
	vec3 sphere_normal = normalize(intersection);
	vec3 surface_normal = sphere_normal;
	vec3 surface_gradient = vec3(0.0);
	float crest = 0.0;
	float climb = 0.0;
	float whirlpool_foam = 0.0;
	float whirl_strands = 0.5;
	if (swell_amplitude > 0.0) {
		vec3 slope;
		crest = storm_waves(body, sphere_normal * ocean_radius, time, WAVE_TOTAL, world_footprint, slope) / swell_amplitude;
		surface_gradient = slope - sphere_normal * dot(slope, sphere_normal);
	}
	if (second_whirl.w > 0.0 && whirl_q(intersection, second_whirl, ocean_radius) < whirl_reach(second_whirl.w)) {
		whirl = second_whirl;
	}
	float whirl_range = whirl_q(intersection, whirl, ocean_radius);
	float whirl_limit = whirl_reach(whirl.w);
	float whirl_area = 1.0 - smoothstep(0.6 * whirl_limit, whirl_limit, whirl_range);
	if (whirl_range < whirl_limit) {
		climb = whirl_climb(whirl_range, whirl_limit, whirl.w);
		vec3 tangent = normalize(cross(sphere_normal, abs(sphere_normal.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
		vec3 bitangent = cross(sphere_normal, tangent);
		float reach = max(0.35, world_footprint);
		float here = whirl_lift(intersection, whirl, ocean_radius, time);
		vec3 lifted = tangent * (whirl_lift(intersection + tangent * reach, whirl, ocean_radius, time) - here)
			+ bitangent * (whirl_lift(intersection + bitangent * reach, whirl, ocean_radius, time) - here);
		surface_gradient = surface_gradient * (1.0 - 0.6 * climb) + lifted / reach;
		whirlpool_foam = whirl_streaks(sphere_normal, whirl, whirl_range, climb, ocean_radius, world_footprint, time, whirl_strands);
	}
	surface_normal = normalize(sphere_normal - surface_gradient);
	float normal_scale = wave_scale / max(planet_scale, 0.00001);
	float wave_time = time * wave_speed * 0.05;
	vec2 offset_a = vec2(wave_time, wave_time * 0.8);
	vec2 offset_b = vec2(wave_time * -0.8, wave_time * -0.3);
	float normal_lod = texture_lod(world_footprint, normal_scale, wave_normal_a);
	vec3 normal_a = triplanar_normal(intersection, surface_normal, normal_scale, offset_a, normal_lod, wave_normal_a);
	vec3 detail_normal = triplanar_normal(intersection, normal_a, normal_scale, offset_b, normal_lod, wave_normal_b);
	vec3 wave_normal = normalize(mix(surface_normal, detail_normal, clamp(wave_strength, 0.0, 1.0) * (1.0 - 0.85 * whirl_area)));
	vec3 ray_right = normalize(ray_direction_x - ray_direction);
	vec3 ray_up = normalize(ray_direction_y - ray_direction);
	vec3 wave_delta = wave_normal - surface_normal;
	vec2 underwater_offset = vec2(dot(wave_delta, ray_right), dot(wave_delta, ray_up));
	float specular_wave_strength = clamp(wave_strength * exp2(-4.0 * normal_lod), 0.0, 1.0);
	vec3 specular_normal = normalize(mix(surface_normal, detail_normal, specular_wave_strength));
	float depth_blend = 1.0 - exp(-ocean_depth / max(planet_scale, 0.00001) * depth_multiplier);
	float alpha = 1.0 - exp(-ocean_depth / max(planet_scale, 0.00001) * alpha_multiplier);
	vec3 ocean_colour = mix(shallow_colour, deep_colour, depth_blend);
	float diffuse_lighting = max(dot(surface_normal, normalize(sun_direction)), 0.0);
	float wrapped_light = clamp(dot(wave_normal, normalize(sun_direction)) * 0.35 + 0.65, 0.0, 1.0);
	float cloud_diffusion = 0.72 + 0.28 * sin(dot(sphere_normal, vec3(9.1, 13.7, 7.3)) + time * 0.18);
	vec3 scattered_sky = ambient_colour * ambient_strength * mix(wrapped_light, cloud_diffusion, sky_diffusion);
	float specular_angle = acos(clamp(dot(normalize(normalize(sun_direction) - ray_direction), specular_normal), -1.0, 1.0));
	float specular_exponent = specular_angle / max(1.0 - smoothness, 0.0001);
	float specular_highlight = exp(-specular_exponent * specular_exponent) * above_water;
	vec3 lit_ocean = ocean_colour * diffuse_lighting + scattered_sky + specular_colour * specular_highlight;
	float shore = 1.0 - smoothstep(0.0, max(foam_distance, 0.001), ocean_depth);
	float foam_lod = texture_lod(world_footprint, foam_scale / max(planet_scale, 0.00001), foam_texture);
	float foam_noise = triplanar_foam(intersection / max(planet_scale, 0.00001), surface_normal, foam_scale, offset_a * 0.35, foam_lod);
	float leading_edge = smoothstep(0.02, 0.35, ocean_depth / max(foam_distance, 0.001));
	float foam = shore * leading_edge * smoothstep(0.24, 0.78, 1.0 - foam_noise) * above_water * (1.0 - exterior_murk);
	lit_ocean = mix(lit_ocean, foam_colour * (0.65 + 0.35 * diffuse_lighting), foam);
	float wave_light = pow(max(dot(wave_normal, normalize(sun_direction)), 0.0), 6.0);
	float wave_slope = smoothstep(0.04, 0.3, length(wave_delta));
	float surface_relief = mix(0.58, 1.32, wave_light);
	lit_ocean *= mix(1.0, surface_relief, exterior_murk * above_water * 0.72);
	lit_ocean += shallow_colour * wave_slope * wave_light * exterior_murk * above_water * 0.28;
	if (exterior_murk > 0.5 && above_water > 0.0) {
		vec3 storm_light = vec3(0.35 + 0.5 * diffuse_lighting + ambient_strength * 1.3);
		// Light through the thin water of the crests and of the sheets drawn up into the funnels.
		float thin = max(smoothstep(-0.05, 0.75, crest) * (1.0 - climb), sqrt(climb) * 1.5);
		// Strands of water drawn along the ribs.
		lit_ocean *= mix(1.0, mix(0.55, 1.5, whirl_strands), smoothstep(0.0, 0.2, climb));
		lit_ocean += vec3(0.010, 0.074, 0.069) * storm_light * thin * above_water;
		float whitewater = crest_foam(intersection, sphere_normal, crest * (1.0 - climb), world_footprint);
		vec3 whitewater_colour = vec3(0.10, 0.31, 0.295) * storm_light;
		float foam_cover = max(whitewater, whirlpool_foam) * above_water;
		lit_ocean = mix(lit_ocean, whitewater_colour, foam_cover * 0.85);
		whirlpool_foam = foam_cover;
	}
	float refraction_fade = shore * (1.0 - smoothstep(0.0, planet_scale * 4.0, surface_distance)) * above_water;
	vec2 refraction_uv = clamp(screen_uv + wave_normal.xy * refraction_strength * refraction_fade, vec2(0.001), vec2(0.999));
	if (scene_distance(refraction_uv) < surface_distance) {
		refraction_uv = screen_uv;
	}
	if (is_lava) {
		lit_ocean = lava_colour(intersection, time) + vec3(1.3, 0.3, 0.02) * exp(-ocean_depth * 1.2);
		alpha = clamp(ocean_depth * 5.0, 0.0, 1.0);
	}
	vec3 refracted_scene = texture(source_color, refraction_uv).rgb;
	float exterior_depth = 1.0 - exp(-ocean_depth / max(planet_scale * 0.12, 1.0));
	float murk = exterior_murk * exterior_depth * above_water;
	if (murk > 0.001) {
		refraction_uv = clamp(
			refraction_uv + underwater_offset * refraction_strength * 5.0 * murk,
			vec2(0.001), vec2(0.999)
		);
		vec3 blurred_scene = sample_blurred_scene(refraction_uv, pixel_size, 1.5 + 18.5 * murk);
		refracted_scene = mix(refracted_scene, blurred_scene, murk);
		refracted_scene = min(refracted_scene, vec3(mix(1.25, 0.16, murk)));
		float exterior_tint_peak = max(max(underwater_tint.r, underwater_tint.g), underwater_tint.b);
		vec3 exterior_tint = underwater_tint / max(exterior_tint_peak, 0.001);
		refracted_scene *= mix(vec3(1.0), exterior_tint * 0.62, murk * 0.72);
	}
	alpha = max(alpha, max(whirlpool_foam, smoothstep(0.0, 0.12, climb) * above_water));
	vec3 surface_colour = mix(refracted_scene, lit_ocean, alpha);
	float murk_pattern = smoothstep(0.18, 0.82, foam_noise);
	float murk_contrast = mix(0.52, 1.28, murk_pattern);
	float murk_grain = murk * (1.0 - 0.9 * whirl_area * above_water);
	surface_colour *= mix(1.0, murk_contrast, murk_grain * 0.72);
	surface_colour += shallow_colour * smoothstep(0.68, 0.92, foam_noise) * murk_grain * 0.16;

	float underwater_amount = 1.0 - above_water;
	float underwater_refraction = refraction_strength * 0.7 * (1.0 - exp(-ocean_depth / max(planet_scale * 0.08, 0.5)));
	vec2 underwater_uv = clamp(screen_uv + underwater_offset * underwater_refraction, vec2(0.001), vec2(0.999));
	vec3 underwater_scene = min(texture(source_color, underwater_uv).rgb, vec3(1.25));
	float receiver_is_scene = 1.0 - step(hit.y - 0.001, scene_distance_value);
	vec3 receiver_position = camera_position + ray_direction * min(scene_distance_value, hit.y) - planet_centre;
	float receiver_depth = max(ocean_radius - length(receiver_position), 0.0);
	vec3 receiver_normal = normalize(receiver_position);
	float caustic_pattern = 0.0;
	if (receiver_is_scene > 0.5) {
		float caustic_scale = max(foam_scale * 28.0, 24.0);
		float caustic_lod = texture_lod(
			max(scene_distance_value, 0.0) / max(float(size.y), 1.0),
			caustic_scale / max(planet_scale, 0.00001),
			caustic_texture
		);
		float caustic_time = time * max(wave_speed, 0.1) * 0.06;
		vec3 receiver_position_normalized = receiver_position / max(planet_scale, 0.00001);
		float caustic_a = directional_caustic(
			receiver_position_normalized, receiver_normal, normalize(sun_direction),
			caustic_scale, vec2(caustic_time, -caustic_time * 0.73), caustic_lod
		);
		float caustic_b = directional_caustic(
			receiver_position_normalized, receiver_normal, normalize(sun_direction),
			caustic_scale * 1.27,
			vec2(-caustic_time * 0.61, caustic_time * 0.43) + vec2(caustic_a * 0.07),
			caustic_lod
		);
		float caustic_value = max(caustic_a, caustic_b);
		caustic_pattern = smoothstep(0.76, 0.98, caustic_value);
		caustic_pattern *= caustic_pattern;
	}
	float receiver_light = max(dot(receiver_normal, normalize(sun_direction)), 0.0);
	float caustic_fade = exp(-receiver_depth / max(planet_scale * 0.12, 0.5));
	vec3 caustic_colour = mix(vec3(0.72, 0.9, 1.0), normalize(underwater_tint + 0.001), 0.28);
	underwater_scene += caustic_colour * caustic_pattern * receiver_light * caustic_fade * receiver_is_scene * 0.085;

	float optical_distance = ocean_depth / max(planet_scale * 0.1, 1.0);
	float camera_depth = max(camera_surface_radius - length(camera_offset), 0.0);
	vec3 camera_up = normalize(camera_position - planet_centre);
	float daylight = smoothstep(-0.08, 0.35, dot(camera_up, normalize(sun_direction)));
	float forward_scattering = pow(max(dot(ray_direction, normalize(sun_direction)), 0.0), 10.0);
	vec3 absorption;
	float surface_light;
	vec3 scattering_colour;
	if (exterior_murk > 0.5) {
		float tint_peak = max(max(underwater_tint.r, underwater_tint.g), underwater_tint.b);
		vec3 tint_ratio = underwater_tint / max(tint_peak, 0.001);
		absorption = mix(vec3(2.3), vec3(0.28), tint_ratio) * mix(0.75, 1.8, underwater_darkness);
		surface_light = exp(-camera_depth / max(planet_scale * 0.16, 1.0) * mix(1.0, 2.6, underwater_darkness));
		scattering_colour = underwater_tint * (0.12 + 0.88 * daylight * surface_light);
		scattering_colour += caustic_colour * tint_ratio * forward_scattering * daylight * surface_light * 0.04;
	} else {
		absorption = mix(vec3(0.82), vec3(0.34), clamp(underwater_tint, vec3(0.0), vec3(1.0)));
		absorption *= mix(0.42, 0.82, underwater_darkness);
		surface_light = exp(-camera_depth / max(planet_scale * 0.28, 1.0) * mix(0.55, 1.1, underwater_darkness));
		scattering_colour = underwater_tint * (0.28 + 0.72 * daylight * surface_light);
		scattering_colour += caustic_colour * forward_scattering * daylight * surface_light * 0.055;
	}
	vec3 transmission = exp(-absorption * optical_distance);
	vec3 underwater_colour = underwater_scene * transmission + scattering_colour * (vec3(1.0) - transmission);
	imageStore(destination_color, coordinate, vec4(mix(surface_colour, underwater_colour, underwater_amount), 1.0));
}

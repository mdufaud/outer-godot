#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D source_color;
layout(rgba16f, set = 0, binding = 1) uniform restrict writeonly image2D destination_color;
layout(set = 0, binding = 2) uniform sampler2D depth_texture;
layout(set = 0, binding = 3) uniform sampler2D blue_noise;
layout(set = 0, binding = 5) uniform sampler3D noise_lattice;

struct AtmosphereBody {
	vec4 centre_radius;
	vec4 shell;
	vec4 sun_dither;
	vec4 scattering;
	vec4 colour_ocean;
	vec4 clouds;
};

layout(std430, set = 0, binding = 4) restrict readonly buffer AtmosphereBuffer {
	AtmosphereBody data[];
} bodies;

layout(set = 1, binding = 0) uniform sampler2D baked_optical_depth;

layout(push_constant, std430) uniform Params {
	mat4 inverse_view_projection;
	vec4 camera_position;
	ivec4 screen;
} params;

const float MAX_DISTANCE = 3.402823466e+38;

vec3 planet_centre;
float planet_radius;
float atmosphere_radius;
vec3 sun_direction;
vec3 scattering_coefficients;
vec3 atmosphere_colour;
float intensity;
float density_falloff;
int in_scattering_points;

vec2 ray_sphere(vec3 centre, float radius, vec3 origin, vec3 direction) {
	vec3 offset = origin - centre;
	float b = 2.0 * dot(offset, direction);
	float c = dot(offset, offset) - radius * radius;
	float discriminant = b * b - 4.0 * c;
	if (discriminant > 0.0) {
		float root = sqrt(discriminant);
		float near_distance = max(0.0, (-b - root) * 0.5);
		float far_distance = (-b + root) * 0.5;
		if (far_distance >= 0.0) {
			return vec2(near_distance, far_distance - near_distance);
		}
	}
	return vec2(MAX_DISTANCE, 0.0);
}

float density_at(vec3 point) {
	float height = length(point - planet_centre) - planet_radius;
	float height_fraction = height / (atmosphere_radius - planet_radius);
	return exp(-height_fraction * density_falloff) * (1.0 - height_fraction);
}

float optical_depth_baked(vec3 origin, vec3 direction) {
	float height = length(origin - planet_centre) - planet_radius;
	float height_fraction = clamp(height / (atmosphere_radius - planet_radius), 0.0, 1.0);
	float u = 1.0 - (dot(normalize(origin - planet_centre), direction) * 0.5 + 0.5);
	return texture(baked_optical_depth, vec2(u, height_fraction)).r;
}

float optical_depth_between(vec3 origin, vec3 direction, float ray_length) {
	vec3 end_point = origin + direction * ray_length;
	float alignment = dot(direction, normalize(origin - planet_centre));
	float blend_weight = clamp(alignment * 1.5 + 0.5, 0.0, 1.0);
	float forward_depth = optical_depth_baked(origin, direction) - optical_depth_baked(end_point, direction);
	float backward_depth = optical_depth_baked(end_point, -direction) - optical_depth_baked(origin, -direction);
	return mix(backward_depth, forward_depth, blend_weight);
}

vec3 calculate_light(vec3 origin, vec3 direction, float ray_length, vec3 original_colour, int sample_count, float jitter) {
	float step_size = ray_length / float(sample_count - 1);
	vec3 point = origin + direction * step_size * jitter;
	vec3 in_scattered_light = vec3(0.0);
	float view_ray_optical_depth = 0.0;
	for (int index = 0; index < sample_count; index++) {
		float sun_optical_depth = optical_depth_baked(point, sun_direction);
		float local_density = density_at(point);
		view_ray_optical_depth = optical_depth_between(origin, direction, step_size * float(index));
		vec3 transmittance = exp(-(sun_optical_depth + view_ray_optical_depth) * scattering_coefficients);
		in_scattered_light += local_density * transmittance;
		point += direction * step_size;
	}
	in_scattered_light *= scattering_coefficients * intensity * step_size / planet_radius;
	in_scattered_light *= atmosphere_colour;
	const float brightness_adaptation_strength = 0.15;
	const float reflected_light_out_scatter_strength = 3.0;
	float brightness_adaptation = dot(in_scattered_light, vec3(1.0)) * brightness_adaptation_strength;
	float brightness_sum = view_ray_optical_depth * intensity * reflected_light_out_scatter_strength + brightness_adaptation;
	float reflected_light_strength = exp(-brightness_sum);
	float hdr_strength = clamp(dot(original_colour, vec3(1.0)) / 3.0 - 1.0, 0.0, 1.0);
	reflected_light_strength = mix(reflected_light_strength, 1.0, hdr_strength);
	return original_colour * reflected_light_strength + in_scattered_light;
}

// From this many steps on, the march is fine enough to resolve a third octave.
const int FINE_STEPS = 24;

// One filtered fetch in a lattice of random values: a whole octave of value noise.
float cloud_noise(vec3 position) {
	vec3 cell = floor(position);
	vec3 local = position - cell;
	local = local * local * (3.0 - 2.0 * local);
	return textureLod(noise_lattice, (cell + local + 0.5) / 32.0, 0.0).r;
}

float cloud_cover(vec3 up, float coverage, float time) {
	vec3 p = up * 4.4 + vec3(time * 0.006, 0.0, time * 0.004);
	float field = cloud_noise(p) * 0.55 + cloud_noise(p * 2.3 + 5.1) * 0.29 + cloud_noise(p * 5.1 + 9.7) * 0.16;
	float threshold = 0.76 - coverage * 0.5;
	return smoothstep(threshold, threshold + 0.2, field);
}

// Flat base, billowing tops: the cover sets how high a column reaches and the
// detail noise eats into its flanks.
float cloud_density(vec3 offset, vec4 clouds, float time) {
	float height = (length(offset) - clouds.x) / (clouds.y - clouds.x);
	if (height <= 0.0 || height >= 1.0) {
		return 0.0;
	}
	float column = cloud_cover(normalize(offset), clouds.z, time);
	column = column * smoothstep(0.0, 0.1, height) - height * height;
	if (column <= 0.0) {
		return 0.0;
	}
	vec3 p = offset / planet_radius * 22.0 - vec3(time * 0.03, 0.0, 0.0);
	float detail = cloud_noise(p) * 0.65 + cloud_noise(p * 2.7 + 3.3) * 0.35;
	if (params.screen.w >= FINE_STEPS) {
		detail = detail * 0.85 + cloud_noise(p * 6.1 + 7.9) * 0.15;
	}
	return smoothstep(0.0, 0.3, column - detail * 0.5);
}

// Premultiplied colour, opacity in w. `hit_distance` is where the cloud sits along the ray.
vec4 march_clouds(vec3 camera_position, vec3 direction, float limit, vec4 clouds, float time, float jitter, out float hit_distance) {
	hit_distance = limit;
	vec2 outer = ray_sphere(planet_centre, clouds.y, camera_position, direction);
	if (outer.y <= 0.0) {
		return vec4(0.0);
	}
	vec2 inner = ray_sphere(planet_centre, clouds.x, camera_position, direction);
	bool below = distance(camera_position, planet_centre) < clouds.x;
	float start = below ? inner.x + inner.y : outer.x;
	float end = min(min(outer.x + outer.y, limit), start + planet_radius * 0.8);
	if (end <= start) {
		return vec4(0.0);
	}
	int steps = params.screen.w;
	float step_size = (end - start) / float(steps);
	float extinction = 85.0 / planet_radius;
	float towards_sun = max(dot(direction, sun_direction), 0.0);
	float glow = 0.9 + 0.6 * pow(towards_sun, 10.0);
	vec4 result = vec4(0.0);
	float weighted_distance = 0.0;
	for (int index = 0; index < steps && result.w < 0.98; index++) {
		float along = start + step_size * (float(index) + jitter);
		vec3 offset = camera_position + direction * along - planet_centre;
		float density = cloud_density(offset, clouds, time);
		if (density <= 0.0) {
			continue;
		}
		vec3 up = normalize(offset);
		float day = smoothstep(-0.2, 0.3, dot(up, sun_direction));
		float shade = cloud_density(offset + sun_direction * planet_radius * 0.022, clouds, time)
			+ cloud_density(offset + sun_direction * planet_radius * 0.055, clouds, time) * 1.6;
		float height = (length(offset) - clouds.x) / (clouds.y - clouds.x);
		vec3 light = vec3(0.66, 0.59, 0.50) * exp(-shade * 1.5) * glow + vec3(0.15, 0.21, 0.32) * mix(0.55, 1.0, height);
		float alpha = (1.0 - exp(-density * step_size * extinction)) * (1.0 - result.w);
		result += vec4(light * mix(0.02, 1.0, day) * alpha, alpha);
		weighted_distance += along * alpha;
	}
	if (result.w > 0.0) {
		hit_distance = weighted_distance / result.w;
	}
	return result;
}

// The scene is lit before this pass, so the shade under a cloud is laid on afterwards.
float cloud_shadow(vec3 point, vec4 clouds, float time) {
	vec3 offset = point - planet_centre;
	if (length(offset) > clouds.x) {
		return 1.0;
	}
	vec2 exit = ray_sphere(planet_centre, clouds.x, point, sun_direction);
	float cover = cloud_cover(normalize(offset + sun_direction * (exit.x + exit.y)), clouds.z, time);
	return 1.0 - 0.5 * cover * smoothstep(0.0, 0.3, dot(normalize(offset), sun_direction));
}

void main() {
	ivec2 coordinate = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = params.screen.xy;
	if (coordinate.x >= size.x || coordinate.y >= size.y) {
		return;
	}
	vec2 screen_uv = (vec2(coordinate) + 0.5) / vec2(size);
	vec3 original_colour = texture(source_color, screen_uv).rgb;

	AtmosphereBody body = bodies.data[params.screen.z];
	planet_centre = body.centre_radius.xyz;
	planet_radius = body.centre_radius.w;
	atmosphere_radius = body.shell.x;
	density_falloff = body.shell.y;
	intensity = body.shell.z;
	float dither_strength = body.shell.w;
	sun_direction = body.sun_dither.xyz;
	float dither_scale = body.sun_dither.w;
	scattering_coefficients = body.scattering.rgb;
	in_scattering_points = int(body.scattering.w);
	atmosphere_colour = body.colour_ocean.rgb;
	float ocean_radius = body.colour_ocean.w;
	vec3 camera_position = params.camera_position.xyz;
	vec2 ndc = screen_uv * 2.0 - 1.0;
	vec4 near_point = params.inverse_view_projection * vec4(ndc, 1.0, 1.0);
	vec3 ray_direction = normalize(near_point.xyz / near_point.w - camera_position);

	float raw_depth = texture(depth_texture, screen_uv).r;
	float scene_distance = MAX_DISTANCE;
	if (raw_depth > 0.0) {
		vec4 world_position = params.inverse_view_projection * vec4(ndc, raw_depth, 1.0);
		scene_distance = length(world_position.xyz / world_position.w - camera_position);
	}

	if (ocean_radius > 0.0) {
		vec2 ocean_hit = ray_sphere(planet_centre, ocean_radius, camera_position, ray_direction);
		scene_distance = min(scene_distance, ocean_hit.x);
	}

	if (body.clouds.z > 0.0 && params.screen.w > 0) {
		float time = params.camera_position.w;
		if (scene_distance < MAX_DISTANCE) {
			original_colour *= cloud_shadow(camera_position + ray_direction * scene_distance, body.clouds, time);
		}
		float cloud_distance;
		vec4 clouds = march_clouds(camera_position, ray_direction, scene_distance, body.clouds, time, fract(52.9829189 * fract(dot(vec2(coordinate), vec2(0.06711056, 0.00583715)))), cloud_distance);
		original_colour = original_colour * (1.0 - clouds.w) + clouds.rgb;
		vec2 air = ray_sphere(planet_centre, atmosphere_radius, camera_position, ray_direction);
		scene_distance = mix(min(scene_distance, air.x + air.y), cloud_distance, clouds.w);
	}

	vec3 result = original_colour;
	vec2 atmosphere_hit = ray_sphere(planet_centre, atmosphere_radius, camera_position, ray_direction);
	float ray_start = atmosphere_hit.x;
	float ray_length = min(atmosphere_hit.x + atmosphere_hit.y, scene_distance) - ray_start;
	if (ray_length > 0.0) {
		const float epsilon = 0.0001;
		vec3 ray_origin = camera_position + ray_direction * (ray_start + epsilon);
		float jitter = texture(blue_noise, screen_uv * dither_scale).r;
		result = calculate_light(ray_origin, ray_direction, ray_length - epsilon * 2.0, original_colour, in_scattering_points, jitter * dither_strength);
	}
	imageStore(destination_color, coordinate, vec4(result, 1.0));
}

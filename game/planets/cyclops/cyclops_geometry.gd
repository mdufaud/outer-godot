extends RefCounted

# Every Cyclops storm dimension derives from the sea radius, so resizing the planet or moving its
# ocean level rescales the cloud deck, the tornadoes and the streaming radii together.
# Altitude of the deck centre above the sea, and the deck thickness, both over the sea radius.
const DECK_ALTITUDE_RATIO := 0.55
const DECK_THICKNESS_RATIO := 0.04
# Streaming radii, measured outwards from the deck centre, as multiples of the sea radius.
const FULL_VISIBILITY_RATIO := 1.09
const PRELOAD_RATIO := 1.94
const FADE_RATIO := 1.94
const UNLOAD_RATIO := 2.18
# Storm placement margin, as a fraction of the sea radius.
const SEPARATION_MARGIN_RATIO := 0.036
# How far the rim of a tornado ends beyond the shell, over the sea radius: it must stay inside the
# deck's outer face, so the opaque shell hides the edge from inside.
const RIM_PIERCE_RATIO := Vector2(0.012, 0.018)
# Height fraction where a funnel starts flaring into the sky.
const TRUMPET_START := 0.65
# Funnel radii over the sea radius, independent of the deck altitude, one set per silhouette:
# winding rope, cone, hourglass, wedge, polar wall. Each is smallest to largest.
const TRUNK_RADIUS_RANGES: Array[Vector2] = [Vector2(0.023, 0.029), Vector2(0.079, 0.097), Vector2(0.046, 0.062), Vector2(0.135, 0.156), Vector2(0.31, 0.36)]
const BASE_RADIUS_RANGES: Array[Vector2] = [Vector2(0.018, 0.022), Vector2(0.022, 0.028), Vector2(0.090, 0.108), Vector2(0.116, 0.132), Vector2(0.24, 0.25)]
const CROWN_RADIUS_RANGES: Array[Vector2] = [Vector2(0.128, 0.145), Vector2(0.22, 0.255), Vector2(0.245, 0.275), Vector2(0.315, 0.335), Vector2(0.62, 0.69)]
const CONTACT_RADIUS_RANGES: Array[Vector2] = [Vector2(0.062, 0.072), Vector2(0.097, 0.115), Vector2(0.118, 0.14), Vector2(0.165, 0.185), Vector2(0.273, 0.273)]
# Amplitude of the meander and sway, flared foot and water contact sizes, over the sea radius.
const MOTION_LENGTH_RATIO := 0.27
const FOOT_HEIGHT_RATIO := 0.14
# Widest the foot spreads past the funnel.
const FOOT_SPREAD_RATIO := 0.035
# How far the foot carries on under the sea: below the bottom of the whirlpool dish.
const FOOT_DEPTH_RATIO := 0.03
const CONTACT_HEIGHT_RATIO := 0.013
const CONTACT_LIFT_RATIO := 0.0025


# Vertical room between the sea and the cloud deck mesh: the tornado rims end just beyond it.
static func deck_gap(sea_radius: float) -> float:
	return sea_radius * DECK_ALTITUDE_RATIO


static func deck_center(sea_radius: float) -> float:
	return sea_radius + deck_gap(sea_radius)


static func deck_thickness(sea_radius: float) -> float:
	return sea_radius * DECK_THICKNESS_RATIO


static func deck_inner_radius(sea_radius: float) -> float:
	return deck_center(sea_radius) - deck_thickness(sea_radius) * 0.5


static func deck_outer_radius(sea_radius: float) -> float:
	return deck_center(sea_radius) + deck_thickness(sea_radius) * 0.5


# Peaks at 1.0 on the deck mesh itself, so the screen tint is fully opaque exactly where the shell
# flips from exterior cloud ball to interior ceiling, and clears at both deck faces.
static func cloud_transition(sea_radius: float, camera_radius: float) -> float:
	var half_thickness := deck_thickness(sea_radius) * 0.5
	var depth_into_deck := absf(camera_radius - deck_center(sea_radius))
	return 1.0 - clampf(depth_into_deck / maxf(half_thickness, 0.001), 0.0, 1.0)


static func sky_occlusion(sea_radius: float, camera_radius: float) -> float:
	return 1.0 - smoothstep(deck_center(sea_radius), deck_outer_radius(sea_radius), camera_radius)


# Tornadoes reach full opacity where the deck tint has finished clearing.
static func interior_visibility(sea_radius: float, camera_radius: float) -> float:
	return 1.0 - smoothstep(deck_inner_radius(sea_radius), deck_center(sea_radius), camera_radius)


static func streaming_radius(sea_radius: float, ratio: float) -> float:
	return deck_center(sea_radius) + sea_radius * ratio


# Height of the rim above the sea, on the funnel axis.
static func funnel_height(sea_radius: float, pierce_roll: float) -> float:
	return deck_gap(sea_radius) + sea_radius * lerpf(RIM_PIERCE_RATIO.x, RIM_PIERCE_RATIO.y, pierce_roll)


# Altitude of the funnel surface above the sea: linear up the trunk, then it levels off so the
# trumpet crosses the shell from below and ends flat against its outer side.
static func funnel_rise(sea_radius: float, height: float, height_fraction: float) -> float:
	var gap := deck_gap(sea_radius)
	if height_fraction <= TRUMPET_START:
		return height_fraction * gap
	var u := (height_fraction - TRUMPET_START) / (1.0 - TRUMPET_START)
	var start := TRUMPET_START * gap
	var slope := gap * (1.0 - TRUMPET_START)
	var climb := height - start
	return start + u * (slope + u * (3.0 * climb - 2.0 * slope + u * (slope - 2.0 * climb)))

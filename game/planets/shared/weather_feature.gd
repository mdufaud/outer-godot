class_name WeatherFeature
extends Node3D


func setup(_body: PlanetBody) -> void:
	pass


func get_contacts() -> Array[Area3D]:
	return []


func get_visibility() -> float:
	return 0.0


func get_environment_force(_world_position: Vector3) -> Vector3:
	return Vector3.ZERO


# Height of the sea once the weather has pulled on its waves, towards an offset from the planet centre.
func shape_sea(_offset: Vector3, waves: float, _time: float) -> float:
	return waves


func constrain_velocity(_world_position: Vector3, relative_velocity: Vector3) -> Vector3:
	return relative_velocity

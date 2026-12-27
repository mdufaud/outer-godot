class_name CameraShake
extends Node

var _strength := 0.0
var _duration := 0.0
var _elapsed := 0.0
var _phase := 0.0
var _camera: Camera3D


# Sequences call this every frame, so a new shake takes over what is left of the
# running one and never rewinds the phase.
func shake(camera: Camera3D, strength: float, duration: float) -> void:
	if _camera != camera:
		_set_offset(0.0)
		_camera = camera
	_strength = maxf(_strength * _fade(), strength)
	_duration = maxf(_duration - _elapsed, duration)
	_elapsed = 0.0


func _process(delta: float) -> void:
	if _strength <= 0.0:
		return
	_elapsed += delta
	_phase += delta * 47.0
	_strength *= float(_elapsed < _duration)
	_set_offset(_strength * _fade())


func _fade() -> float:
	return 1.0 - clampf(_elapsed / maxf(_duration, 0.001), 0.0, 1.0)


func _set_offset(amplitude: float) -> void:
	if is_instance_valid(_camera):
		_camera.h_offset = sin(_phase * 1.17) * amplitude
		_camera.v_offset = cos(_phase * 0.93) * amplitude

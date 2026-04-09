class_name BuildSite
extends Node3D

## Visual shell for an in-world shelter build site. WorldManager drives opacity and completion.

@onready var _corner_meshes: Array[MeshInstance3D] = []
var _roof: MeshInstance3D
var _complete: bool = false


func _ready() -> void:
	for c in get_children():
		if c is MeshInstance3D and c.name.begins_with("Corner"):
			_corner_meshes.append(c as MeshInstance3D)
		elif c is MeshInstance3D and c.name == "Roof":
			_roof = c as MeshInstance3D
	_apply_alpha_to_corners(0.25)


func set_opacity(f: float) -> void:
	if _complete:
		return
	var a: float = clampf(f, 0.0, 1.0)
	_apply_alpha_to_corners(a)


func mark_complete() -> void:
	_complete = true
	if _roof != null:
		_roof.visible = true
		var rm: StandardMaterial3D = _roof.material_override as StandardMaterial3D
		if rm == null:
			rm = StandardMaterial3D.new()
			_roof.material_override = rm
		rm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		rm.albedo_color = Color(0.3, 0.9, 0.3, 1.0)
	for m in _corner_meshes:
		var mat: StandardMaterial3D = m.material_override as StandardMaterial3D
		if mat == null:
			mat = StandardMaterial3D.new()
			m.material_override = mat
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color = Color(0.25, 0.85, 0.3, 1.0)


func _apply_alpha_to_corners(a: float) -> void:
	for m in _corner_meshes:
		var mat: StandardMaterial3D = m.material_override as StandardMaterial3D
		if mat == null:
			mat = StandardMaterial3D.new()
			m.material_override = mat
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		var base: Color = Color(0.55, 0.55, 0.58, a)
		mat.albedo_color = base

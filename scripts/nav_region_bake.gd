extends NavigationRegion3D

## Builds a walkable navmesh from StaticBody3D / MeshInstance3D children (Godot 4.6 bake pipeline).


func _ready() -> void:
	call_deferred("_deferred_bake")


func _deferred_bake() -> void:
	var nm := NavigationMesh.new()
	nm.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nm.geometry_collision_mask = 0xFFFFFFFF
	nm.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_ROOT_NODE_CHILDREN
	# Quantize agent_* to multiples of cell_size / cell_height (Godot 4.6 nav bake; avoids precision warnings).
	nm.cell_size = 0.25
	nm.cell_height = 0.25
	nm.agent_radius = 0.5
	nm.agent_height = 2.0
	nm.agent_max_climb = 0.25
	nm.agent_max_slope = 45.0
	navigation_mesh = nm
	bake_navigation_mesh(false)

extends Control

## On-screen debug UI. Without this you cannot tell if the sim is working.

@export var world_manager: WorldManager
@export var camera: Camera3D
@export var show_interaction_log: bool = true

var hovered_agent: AgentData = null
var font: Font
## Autoload instance (resolved at runtime; avoids parse errors if global name is not visible).
var _sim_log: Node

## High-contrast HUD (white text was nearly invisible on the light ground plane).
const HUD_TEXT := Color(0.98, 0.88, 0.12, 1.0)
const HUD_OUTLINE := Color(0.02, 0.02, 0.05, 0.92)
const PANEL_TEXT := Color(0.96, 0.96, 0.98, 1.0)
const TERRITORY_SEGMENTS: int = 32
const LOG_PANEL_W: float = 480.0
const LOG_PANEL_H: float = 340.0
const LOG_FONT_SIZE: int = 10
const LOG_LINE_H: int = 12
const LOG_MAX_VISIBLE: int = 26


func _draw_hud_string(pos: Vector2, text: String, font_size: int, fg: Color) -> void:
	for ox in [-1, 0, 1]:
		for oy in [-1, 0, 1]:
			if ox == 0 and oy == 0:
				continue
			draw_string(font, pos + Vector2(ox, oy), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, HUD_OUTLINE)
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, fg)


func _ready() -> void:
	font = ThemeDB.fallback_font
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(true)
	_sim_log = get_tree().root.get_node_or_null("SimDebugLog")


func _input(event: InputEvent) -> void:
	if _sim_log == null:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_F3:
				_sim_log.set("enabled", not bool(_sim_log.get("enabled")))
			KEY_F4:
				_sim_log.set("mirror_to_console", not bool(_sim_log.get("mirror_to_console")))
			KEY_F5:
				if _sim_log.has_method("clear_entries"):
					_sim_log.call("clear_entries")


func _process(_delta: float) -> void:
	# Hover detection via raycast from camera through mouse
	if camera == null or world_manager == null:
		return
	var mouse_pos: Vector2 = get_viewport().get_mouse_position()
	var from: Vector3 = camera.project_ray_origin(mouse_pos)
	var to: Vector3 = from + camera.project_ray_normal(mouse_pos) * 200.0
	var space: PhysicsDirectSpaceState3D = get_viewport().world_3d.direct_space_state
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, to)
	var result: Dictionary = space.intersect_ray(query)
	if result.has("collider"):
		var body = result.collider
		if body is AgentBody:
			var ad: AgentData = body.data
			if ad != null and ad.is_alive:
				hovered_agent = ad
			else:
				hovered_agent = null
		else:
			hovered_agent = null
	else:
		hovered_agent = null
	queue_redraw()


func _draw() -> void:
	if world_manager == null or camera == null:
		return

	# Interaction / color log (autoload node /root/SimDebugLog)
	if show_interaction_log and _sim_log != null:
		var log_x: float = 10.0
		var log_y: float = 10.0
		var panel: Rect2 = Rect2(log_x, log_y, LOG_PANEL_W, minf(LOG_PANEL_H, size.y - 20.0))
		draw_rect(panel, Color(0.02, 0.02, 0.06, 0.88))
		var en: bool = bool(_sim_log.get("enabled"))
		var mir: bool = bool(_sim_log.get("mirror_to_console"))
		var status: String = "LOG %s | mirror %s | F3 toggle F4 console F5 clear" % [
			"on" if en else "OFF",
			"on" if mir else "off"
		]
		_draw_hud_string(Vector2(log_x + 8.0, log_y + 6.0), status, 11, HUD_TEXT)
		var ly: float = log_y + 22.0
		var ents: Array = _sim_log.call("get_entries") as Array
		var start_i: int = maxi(0, ents.size() - LOG_MAX_VISIBLE)
		for i in range(start_i, ents.size()):
			var e: Dictionary = ents[i]
			var t: float = float(e.get("t", 0.0))
			var cat: String = str(e.get("cat", "?"))
			var msg: String = str(e.get("msg", ""))
			var line: String = "%.1fs [%s] %s" % [t, cat, msg]
			var col: Color = _sim_log.call("category_color", cat) as Color
			_draw_hud_string(Vector2(log_x + 6.0, ly), line, LOG_FONT_SIZE, col)
			ly += float(LOG_LINE_H)

	# Territory rings (ground plane, faction color @ 40% alpha)
	var rings: Array = world_manager.get_territory_overlay_rings()
	for entry in rings:
		if entry is Dictionary:
			var cen: Vector3 = entry["centroid"] as Vector3
			var rad: float = float(entry["radius"])
			var col: Color = entry["color"] as Color
			for i in range(TERRITORY_SEGMENTS):
				var a0: float = TAU * float(i) / float(TERRITORY_SEGMENTS)
				var a1: float = TAU * float(i + 1) / float(TERRITORY_SEGMENTS)
				var p0: Vector3 = cen + Vector3(cos(a0) * rad, 0.1, sin(a0) * rad)
				var p1: Vector3 = cen + Vector3(cos(a1) * rad, 0.1, sin(a1) * rad)
				if camera.is_position_behind(p0) and camera.is_position_behind(p1):
					continue
				var s0: Vector2 = camera.unproject_position(p0)
				var s1: Vector2 = camera.unproject_position(p1)
				draw_line(s0, s1, col, 2.0)

	# Instructions
	_draw_hud_string(Vector2(10, size.y - 28), "Hover an agent for details | F3/F4/F5 sim log", 13, HUD_TEXT)

	# Agent name labels above heads
	for a in world_manager.agents.values():
		if not a.is_alive:
			continue
		var screen_pos: Vector2 = camera.unproject_position(a.position + Vector3(0, 2, 0))
		if camera.is_position_behind(a.position):
			continue
		_draw_hud_string(screen_pos - Vector2(20, 0), a.agent_name, 12, HUD_TEXT)

	# Hovered agent panel
	if hovered_agent != null:
		var panel_pos: Vector2 = Vector2(size.x - 360, 10)
		var panel_size: Vector2 = Vector2(350, 320)
		draw_rect(Rect2(panel_pos, panel_size), Color(0, 0, 0, 0.75))

		var y: float = panel_pos.y + 20
		var a: AgentData = hovered_agent
		draw_string(font, Vector2(panel_pos.x + 10, y), a.agent_name + "  (id " + str(a.id) + ")", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, PANEL_TEXT)
		y += 20
		draw_string(font, Vector2(panel_pos.x + 10, y), "Personality: soc %.2f ind %.2f agg %.2f cau %.2f" % [a.sociability, a.industriousness, a.aggression, a.caution], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, PANEL_TEXT)
		y += 16
		draw_string(font, Vector2(panel_pos.x + 10, y), "Health: %.0f  Needs: hunger %.0f  rest %.0f  social %.0f" % [a.health, a.hunger, a.rest, a.social], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, PANEL_TEXT)
		y += 16
		draw_string(font, Vector2(panel_pos.x + 10, y), "Action: " + a.current_action + "  Carrying: " + a.carrying, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, PANEL_TEXT)
		y += 24
		draw_string(font, Vector2(panel_pos.x + 10, y), "Relationships:", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, PANEL_TEXT)
		y += 16
		var sorted_rels: Array = a.relationships.keys()
		sorted_rels.sort_custom(func(x, y2): return abs(a.relationships[x]) > abs(a.relationships[y2]))
		for i in range(min(5, sorted_rels.size())):
			var other_id = sorted_rels[i]
			var other: AgentData = world_manager.get_agent_data(other_id)
			if other:
				draw_string(font, Vector2(panel_pos.x + 20, y), "%s: %.0f" % [other.agent_name, a.relationships[other_id]], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, PANEL_TEXT)
				y += 14
		y += 10
		draw_string(font, Vector2(panel_pos.x + 10, y), "Recent memory:", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, PANEL_TEXT)
		y += 16
		var recent_memories: Array = a.memory.slice(max(0, a.memory.size() - 5))
		recent_memories.reverse()
		for m in recent_memories:
			draw_string(font, Vector2(panel_pos.x + 20, y), m.description, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, PANEL_TEXT)
			y += 14

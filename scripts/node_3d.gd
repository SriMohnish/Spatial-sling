extends Node3D

@onready var camera: Camera3D = $Camera3D

enum GameMode { MENU, PROBE, SLICE }
var current_mode: GameMode = GameMode.MENU

var liver_mesh: MeshInstance3D
var tumor_mesh: MeshInstance3D

# UI elements
var canvas: CanvasLayer
var menu_panel: PanelContainer
var hud_panel: PanelContainer
var label: Label
var menu_btn: Button
var settings_panel: PanelContainer

# Task 1 (Probe) objects
var target_sphere: MeshInstance3D
var marker: MeshInstance3D

# Task 2 (Slice) objects
var slice_plane_mesh: MeshInstance3D
var slice_plane: Plane
var slice_points: Array[Vector3] = []
var slice_dots: Array[MeshInstance3D] = []
var is_slicing: bool = false
var last_slice_pos: Vector3 = Vector3.ZERO

# FPV Robotic Arm nodes
var arm_pivot: Node3D
var needle_holder: Node3D
var needle_tip: Node3D
var laser_beam: MeshInstance3D
var laser_dot: MeshInstance3D
var is_thrusting: bool = false

# Camera orbit & zoom
var yaw: float = 0.0
var pitch: float = -15.0
var distance: float = 0.42
var liver_visible: bool = true

# Game loop state
var current_round: int = 1
var max_rounds: int = 5
var total_score: int = 0
var errors_mm: Array[float] = []
var game_over: bool = false
var last_hit_pos: Vector3 = Vector3.ZERO
var has_aim_hit: bool = false

func _ready() -> void:
	for node in find_children("*", "MeshInstance3D", true, false):
		var n = node.name.to_lower()
		if "tumor" in n:
			tumor_mesh = node
		elif "_liver" in n:
			liver_mesh = node

	# Operating table plane
	var table = MeshInstance3D.new()
	var plane = PlaneMesh.new()
	plane.size = Vector2(0.6, 0.4)
	table.mesh = plane
	table.position = Vector3(0, -0.09, 0)
	add_child(table)

	build_probe_target()
	build_slice_plane()
	build_fpv_robotic_arm()
	build_ui()

	update_camera()
	show_main_menu()

func build_probe_target() -> void:
	target_sphere = MeshInstance3D.new()
	var sphere = SphereMesh.new()
	sphere.radius = 0.009 # 9mm radius so it is unmistakable
	sphere.height = 0.018
	target_sphere.mesh = sphere

	var mat = StandardMaterial3D.new()
	mat.albedo_color = Color(0.10, 1.0, 0.35)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.no_depth_test = true
	mat.render_priority = 10
	target_sphere.material_override = mat

	var target_body = StaticBody3D.new()
	var target_col = CollisionShape3D.new()
	var sphere_shape = SphereShape3D.new()
	sphere_shape.radius = 0.011
	target_col.shape = sphere_shape
	target_body.add_child(target_col)
	target_sphere.add_child(target_body)
	target_sphere.visible = false
	add_child(target_sphere)



func build_slice_plane() -> void:
	slice_plane_mesh = MeshInstance3D.new()
	var quad = QuadMesh.new()
	quad.size = Vector2(0.24, 0.16)
	var mat = StandardMaterial3D.new()
	mat.albedo_color = Color(0.0, 0.85, 1.0, 0.25)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.emission_enabled = true
	mat.emission = Color(0.0, 0.7, 1.0)
	mat.emission_energy_multiplier = 0.6
	quad.material = mat
	slice_plane_mesh.mesh = quad
	slice_plane_mesh.visible = false
	add_child(slice_plane_mesh)

func build_fpv_robotic_arm() -> void:
	arm_pivot = Node3D.new()
	arm_pivot.position = Vector3(0.11, -0.08, -0.14)
	camera.add_child(arm_pivot)

	var body_mat = StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.85, 0.87, 0.9)
	body_mat.metallic = 0.25
	body_mat.roughness = 0.35

	var joint_mat = StandardMaterial3D.new()
	joint_mat.albedo_color = Color(0.15, 0.17, 0.2)
	joint_mat.metallic = 0.6
	joint_mat.roughness = 0.4

	var accent_mat = StandardMaterial3D.new()
	accent_mat.albedo_color = Color(0.0, 0.72, 0.85)
	accent_mat.emission_enabled = true
	accent_mat.emission = Color(0.0, 0.4, 0.5)

	var metal_mat = StandardMaterial3D.new()
	metal_mat.albedo_color = Color(0.92, 0.94, 0.96)
	metal_mat.metallic = 0.95
	metal_mat.roughness = 0.15

	var joint = MeshInstance3D.new()
	var j_sphere = SphereMesh.new()
	j_sphere.radius = 0.02
	j_sphere.height = 0.04
	j_sphere.material = joint_mat
	joint.mesh = j_sphere
	arm_pivot.add_child(joint)

	var forearm = MeshInstance3D.new()
	var f_cyl = CylinderMesh.new()
	f_cyl.top_radius = 0.011
	f_cyl.bottom_radius = 0.016
	f_cyl.height = 0.09
	f_cyl.material = body_mat
	forearm.mesh = f_cyl
	forearm.rotation_degrees.x = 90.0
	forearm.position = Vector3(0, 0, -0.045)
	arm_pivot.add_child(forearm)

	var ring = MeshInstance3D.new()
	var r_cyl = CylinderMesh.new()
	r_cyl.top_radius = 0.0125
	r_cyl.bottom_radius = 0.0125
	r_cyl.height = 0.008
	r_cyl.material = accent_mat
	ring.mesh = r_cyl
	ring.rotation_degrees.x = 90.0
	ring.position = Vector3(0, 0, -0.075)
	arm_pivot.add_child(ring)

	needle_holder = Node3D.new()
	arm_pivot.add_child(needle_holder)

	var needle = MeshInstance3D.new()
	var n_cyl = CylinderMesh.new()
	n_cyl.top_radius = 0.0008
	n_cyl.bottom_radius = 0.0022
	n_cyl.height = 0.065
	n_cyl.material = metal_mat
	needle.mesh = n_cyl
	needle.rotation_degrees.x = 90.0
	needle.position = Vector3(0, 0, -0.115)
	needle_holder.add_child(needle)

	needle_tip = Node3D.new()
	needle_tip.position = Vector3(0, 0, -0.148)
	needle_holder.add_child(needle_tip)

	laser_beam = MeshInstance3D.new()
	var l_cyl = CylinderMesh.new()
	l_cyl.top_radius = 0.0006
	l_cyl.bottom_radius = 0.0006
	l_cyl.height = 1.0
	var laser_mat = StandardMaterial3D.new()
	laser_mat.albedo_color = Color(0.0, 1.0, 0.85, 0.7)
	laser_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	laser_mat.emission_enabled = true
	laser_mat.emission = Color(0.0, 1.0, 0.85)
	l_cyl.material = laser_mat
	laser_beam.mesh = l_cyl
	laser_beam.rotation_degrees.x = 90.0
	needle_holder.add_child(laser_beam)

	laser_dot = MeshInstance3D.new()
	var d_sphere = SphereMesh.new()
	d_sphere.radius = 0.0025
	d_sphere.height = 0.005
	var d_mat = StandardMaterial3D.new()
	d_mat.albedo_color = Color.CYAN
	d_mat.emission_enabled = true
	d_mat.emission = Color.CYAN
	d_sphere.material = d_mat
	laser_dot.mesh = d_sphere
	laser_dot.visible = false
	add_child(laser_dot)

func build_ui() -> void:
	canvas = CanvasLayer.new()
	add_child(canvas)

	# --- Main Menu Panel ---
	menu_panel = PanelContainer.new()
	menu_panel.set_anchors_preset(Control.PRESET_CENTER)
	menu_panel.custom_minimum_size = Vector2(360, 260)
	menu_panel.offset_left = -180
	menu_panel.offset_top = -130
	menu_panel.offset_right = 180
	menu_panel.offset_bottom = 130

	var bg_style = StyleBoxFlat.new()
	bg_style.bg_color = Color(0.08, 0.1, 0.13, 0.92)
	bg_style.border_color = Color(0.0, 0.72, 0.85)
	bg_style.set_border_width_all(2)
	bg_style.set_corner_radius_all(10)
	bg_style.set_content_margin_all(24)
	menu_panel.add_theme_stylebox_override("panel", bg_style)
	canvas.add_child(menu_panel)

	var vbox = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 14)
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	menu_panel.add_child(vbox)

	var title = Label.new()
	title.text = "SPATIAL SLING"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 28)
	vbox.add_child(title)

	var subtitle = Label.new()
	subtitle.text = "Surgical Skills Simulator"
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.add_theme_font_size_override("font_size", 14)
	subtitle.modulate = Color(0.7, 0.85, 0.9)
	vbox.add_child(subtitle)

	var btn_probe = Button.new()
	btn_probe.text = "Task 1: Target Probe (5 Rounds)"
	btn_probe.custom_minimum_size = Vector2(0, 42)
	btn_probe.pressed.connect(start_probe_task)
	vbox.add_child(btn_probe)

	var btn_slice = Button.new()
	btn_slice.text = "Task 2: Slice Resection (3 Rounds)"
	btn_slice.custom_minimum_size = Vector2(0, 42)
	btn_slice.pressed.connect(start_slice_task)
	vbox.add_child(btn_slice)
	
	var btn_settings = Button.new()
	btn_settings.text = "Game Settings"
	btn_settings.custom_minimum_size = Vector2(0, 38)
	btn_settings.pressed.connect(func():
		menu_panel.visible = false
		settings_panel.visible = true
	)
	vbox.add_child(btn_settings)

	var btn_quit = Button.new()
	btn_quit.text = "Quit"
	btn_quit.custom_minimum_size = Vector2(0, 36)
	btn_quit.pressed.connect(func(): get_tree().quit())
	vbox.add_child(btn_quit)

	# --- In-Game HUD ---
	hud_panel = PanelContainer.new()
	hud_panel.position = Vector2(16, 16)
	var hud_style = StyleBoxFlat.new()
	hud_style.bg_color = Color(0.08, 0.1, 0.13, 0.78)
	hud_style.set_corner_radius_all(6)
	hud_style.set_content_margin_all(10)
	hud_panel.add_theme_stylebox_override("panel", hud_style)
	canvas.add_child(hud_panel)

	label = Label.new()
	label.add_theme_font_size_override("font_size", 16)
	hud_panel.add_child(label)

	menu_btn = Button.new()
	menu_btn.text = "Menu [M]"
	menu_btn.position = Vector2(16, 68)
	menu_btn.custom_minimum_size = Vector2(100, 32)
	menu_btn.pressed.connect(show_main_menu)
	canvas.add_child(menu_btn)
	build_settings_panel()

func show_main_menu() -> void:
	current_mode = GameMode.MENU
	game_over = false
	is_slicing = false
	menu_panel.visible = true
	hud_panel.visible = false
	menu_btn.visible = false
	target_sphere.visible = false
	slice_plane_mesh.visible = false
	laser_dot.visible = false
	clear_slice_dots()
	if marker:
		marker.queue_free()
		marker = null
	if liver_mesh:
		set_liver_visibility(true)
	if settings_panel:
		settings_panel.visible = false

func start_probe_task() -> void:
	current_mode = GameMode.PROBE
	current_round = 1
	max_rounds = 5
	total_score = 0
	errors_mm.clear()
	game_over = false
	is_slicing = false

	menu_panel.visible = false
	hud_panel.visible = true
	menu_btn.visible = true
	target_sphere.visible = true
	slice_plane_mesh.visible = false
	clear_slice_dots()

	spawn_new_target()
	update_hud("Aim arm & Left-click target | [T]: Toggle Liver | Right-drag: Orbit")

func start_slice_task() -> void:
	current_mode = GameMode.SLICE
	current_round = 1
	max_rounds = 3
	total_score = 0
	errors_mm.clear()
	game_over = false
	is_slicing = false

	menu_panel.visible = false
	hud_panel.visible = true
	menu_btn.visible = true
	target_sphere.visible = false
	slice_plane_mesh.visible = true
	if marker:
		marker.queue_free()
		marker = null
	set_liver_visibility(true)

	spawn_new_slice_plane()
	update_hud("Hold Left-click & drag along the cyan plane to slice | Right-drag: Orbit")

func spawn_new_target() -> void:
	var base_pos = Vector3.ZERO
	if tumor_mesh:
		base_pos = tumor_mesh.global_transform * tumor_mesh.get_aabb().get_center()
	elif liver_mesh:
		base_pos = liver_mesh.global_transform * liver_mesh.get_aabb().get_center()
	var offset = Vector3(
		randf_range(-0.02, 0.02),
		randf_range(-0.012, 0.012),
		randf_range(-0.02, 0.02)
	)
	target_sphere.visible = true
	target_sphere.global_position = base_pos + offset
	# Keep target safely above the surgical table
	target_sphere.global_position.y = max(target_sphere.global_position.y, -0.06)

func spawn_new_slice_plane() -> void:
	clear_slice_dots()
	slice_points.clear()

	var center = Vector3.ZERO
	if liver_mesh:
		center = liver_mesh.global_transform * liver_mesh.get_aabb().get_center()
	center += Vector3(randf_range(-0.02, 0.02), randf_range(-0.01, 0.01), randf_range(-0.02, 0.02))

	var rot_y = randf_range(-35.0, 35.0)
	var rot_z = randf_range(-20.0, 20.0)
	slice_plane_mesh.global_position = center
	slice_plane_mesh.rotation_degrees = Vector3(0.0, rot_y, rot_z)

	# Plane normal is the local +Z axis of the QuadMesh
	var normal = slice_plane_mesh.global_transform.basis.z.normalized()
	slice_plane = Plane(normal, center)

func _process(_delta: float) -> void:
	update_arm_aim()
	if current_mode == GameMode.SLICE and is_slicing and has_aim_hit and not game_over:
		# Tightened from 0.004 (4mm) to 0.0015 (1.5mm) for accurate slicing
		if slice_points.is_empty() or last_hit_pos.distance_to(last_slice_pos) > 0.0015:
			add_slice_point(last_hit_pos)

func update_arm_aim() -> void:
	var mouse_pos = get_viewport().get_mouse_position()
	var from = camera.project_ray_origin(mouse_pos)
	var to = from + camera.project_ray_normal(mouse_pos) * 5.0
	var query = PhysicsRayQueryParameters3D.create(from, to)
	var result = get_world_3d().direct_space_state.intersect_ray(query)

	var aim_point: Vector3
	var hit_front_face = result and result.normal.dot(camera.global_transform.basis.z) > 0.0
	if hit_front_face and current_mode != GameMode.MENU and result.position.y >= -0.085:
		aim_point = result.position
		last_hit_pos = result.position
		has_aim_hit = true
		laser_dot.visible = true
		laser_dot.global_position = aim_point

		# Live depth-proof color feedback on the cursor dot
		var d_mat = laser_dot.material_override as StandardMaterial3D
		if not d_mat:
			d_mat = StandardMaterial3D.new()
			d_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			d_mat.no_depth_test = true
			d_mat.render_priority = 12
			laser_dot.material_override = d_mat

		if current_mode == GameMode.SLICE:
			var err_mm = abs(slice_plane.distance_to(aim_point)) * 1000.0
			if err_mm < 5.0:
				d_mat.albedo_color = Color(0.15, 1.0, 0.35) # On plane
			elif err_mm < 10.0:
				d_mat.albedo_color = Color(1.0, 0.9, 0.15) # Close
			else:
				d_mat.albedo_color = Color(1.0, 0.25, 0.25) # Too far off
		elif current_mode == GameMode.PROBE:
			var dist_mm = aim_point.distance_to(target_sphere.global_position) * 1000.0
			d_mat.albedo_color = Color(0.15, 1.0, 0.35) if dist_mm < 10.0 else Color.CYAN
	else:
		aim_point = from + camera.project_ray_normal(mouse_pos) * distance
		aim_point.y = max(aim_point.y, -0.085) # Prevent needle dipping below the table
		has_aim_hit = false
		laser_dot.visible = false

	if arm_pivot.global_position.distance_to(aim_point) > 0.02:
		arm_pivot.look_at(aim_point, camera.global_transform.basis.y)

	var beam_len = clamp(needle_tip.global_position.distance_to(aim_point), 0.01, 2.0)
	var cyl = laser_beam.mesh as CylinderMesh
	cyl.height = beam_len
	laser_beam.position = Vector3(0, 0, -0.148 - (beam_len * 0.5))

func trigger_probe_animation() -> void:
	if is_thrusting:
		return
	is_thrusting = true
	var tween = create_tween()
	tween.tween_property(needle_holder, "position", Vector3(0, 0, -0.03), 0.08)
	tween.tween_property(needle_holder, "position", Vector3.ZERO, 0.14)
	tween.tween_callback(func(): is_thrusting = false)

func add_slice_point(pos: Vector3) -> void:
	last_slice_pos = pos
	slice_points.append(pos)

	var err_mm = abs(slice_plane.distance_to(pos)) * 1000.0
	var dot = MeshInstance3D.new()
	var sphere = SphereMesh.new()
	sphere.radius = 0.0028
	sphere.height = 0.0056
	var mat = StandardMaterial3D.new()
	if err_mm < 5.0:
		mat.albedo_color = Color.GREEN
	elif err_mm < 10.0:
		mat.albedo_color = Color.YELLOW
	else:
		mat.albedo_color = Color.RED
	mat.emission_enabled = true
	mat.emission = mat.albedo_color
	sphere.material = mat
	dot.mesh = sphere
	dot.global_position = pos
	add_child(dot)
	slice_dots.append(dot)

func evaluate_slice() -> void:
	if slice_points.size() < 4:
		update_hud("Cut too short — drag further across the liver along the cyan plane.")
		clear_slice_dots()
		slice_points.clear()
		return

	var sum_err = 0.0
	var max_err = 0.0
	for p in slice_points:
		var err = abs(slice_plane.distance_to(p)) * 1000.0
		sum_err += err
		if err > max_err:
			max_err = err
	var mean_err = sum_err / slice_points.size()
	errors_mm.append(mean_err)

	var round_points = 0
	if mean_err < 10.0:
		round_points = int(clamp(100.0 - (mean_err * 6.0), 40, 100))
	total_score += round_points

	if current_round < max_rounds:
		current_round += 1
		spawn_new_slice_plane()
		update_hud("Mean: %.2f mm | Max: %.2f mm (+%d pts) | Next plane ready!" % [mean_err, max_err, round_points])
	else:
		game_over = true
		var avg_err = 0.0
		for e in errors_mm: avg_err += e
		avg_err /= errors_mm.size()
		label.text = "SLICE COMPLETE | Score: %d/%d | Avg Deviation: %.2f mm | [R] Replay | [M] Menu" % [total_score, max_rounds * 100, avg_err]

func clear_slice_dots() -> void:
	for d in slice_dots:
		if is_instance_valid(d):
			d.queue_free()
	slice_dots.clear()

func set_liver_visibility(vis: bool) -> void:
	if not liver_mesh: return
	liver_visible = vis
	liver_mesh.visible = vis
	for col in liver_mesh.find_children("*", "CollisionShape3D", true, false):
		col.disabled = !vis

func _unhandled_input(event: InputEvent) -> void:
	if current_mode == GameMode.MENU:
		return

	# Orbit camera (always available during tasks)
	if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		yaw -= event.relative.x * 0.4
		pitch = clamp(pitch - event.relative.y * 0.4, -80.0, 80.0)
		update_camera()
	# Orbit camera: locked to top (-85°) down to side (-8°), never under the table
	if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		var sens = 0.18 if Input.is_key_pressed(KEY_SHIFT) else 0.4
		yaw -= event.relative.x * sens
		pitch = clamp(pitch - event.relative.y * sens, -85.0, -8.0)
		update_camera()

	if event is InputEventMouseButton:
		var zoom_step = 0.015 if Input.is_key_pressed(KEY_SHIFT) else 0.03
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			distance = clamp(distance - zoom_step, 0.22, 0.85)
			update_camera()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			distance = clamp(distance + zoom_step, 0.22, 0.85)
			update_camera()

	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			distance = clamp(distance - 0.03, 0.12, 1.5)
			update_camera()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			distance = clamp(distance + 0.03, 0.12, 1.5)
			update_camera()

		if event.button_index == MOUSE_BUTTON_LEFT and not game_over:
			if current_mode == GameMode.PROBE and event.pressed:
				trigger_probe_animation()
				if has_aim_hit:
					place_marker(last_hit_pos)
					var error_mm = last_hit_pos.distance_to(target_sphere.global_position) * 1000.0
					errors_mm.append(error_mm)
					var round_points = int(clamp(100.0 - (error_mm * 5.0), 50, 100)) if error_mm < 10.0 else 0
					total_score += round_points

					if current_round < max_rounds:
						current_round += 1
						spawn_new_target()
						update_hud("Error: %.2f mm (+%d pts) | Next target spawned!" % [error_mm, round_points])
					else:
						game_over = true
						var avg_error = 0.0
						for e in errors_mm: avg_error += e
						avg_error /= errors_mm.size()
						label.text = "GAME OVER | Score: %d/%d | Avg Error: %.2f mm | [R] Replay | [M] Menu" % [total_score, max_rounds * 100, avg_error]

			elif current_mode == GameMode.SLICE:
				if event.pressed:
					is_slicing = true
					clear_slice_dots()
					slice_points.clear()
				else:
					is_slicing = false
					evaluate_slice()

	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_T:
			set_liver_visibility(!liver_visible)
		elif event.keycode == KEY_M:
			show_main_menu()
		elif event.keycode == KEY_R and game_over:
			if current_mode == GameMode.PROBE:
				start_probe_task()
			elif current_mode == GameMode.SLICE:
				start_slice_task()

func update_hud(msg: String) -> void:
	label.text = "Round %d/%d | Score: %d | %s" % [current_round, max_rounds, total_score, msg]

func update_camera() -> void:
	var rot = Basis.from_euler(Vector3(deg_to_rad(pitch), deg_to_rad(yaw), 0.0))
	camera.position = rot * Vector3(0, 0, distance)
	camera.position.y = max(camera.position.y, -0.02) # Never drop below tabletop height
	camera.look_at(Vector3.ZERO, Vector3.UP)

func place_marker(pos: Vector3) -> void:
	if marker: marker.queue_free()
	marker = MeshInstance3D.new()
	var sphere = SphereMesh.new()
	sphere.radius = 0.003
	sphere.height = 0.006
	var mat = StandardMaterial3D.new()
	mat.albedo_color = Color.GREEN
	sphere.material = mat
	marker.mesh = sphere
	marker.position = pos
	add_child(marker)
var saved_volume: float = 0.20
var saved_brightness: float = 0.78
var saved_vessel_color: Color = Color(0.10, 0.68, 1.0)
var saved_table_color: Color = Color(0.20, 0.62, 0.78)
var saved_room_color: Color = Color(0.16, 0.17, 0.20)

func find_atmosphere_node() -> Node:
	for c in get_children():
		if c.has_method("set_volume"):
			return c
	for c in find_children("*", "Node", true, false):
		if c.has_method("set_volume"):
			return c
	return null

func apply_settings_to_world() -> void:
	var atmo = find_atmosphere_node()
	if not atmo:
		return
	atmo.set_volume(saved_volume)
	atmo.set_brightness(saved_brightness)
	atmo.set_vessel_color(saved_vessel_color)
	atmo.set_table_color(saved_table_color)
	atmo.set_room_color(saved_room_color)

func save_settings_to_disk() -> void:
	var data = {
		"volume": saved_volume,
		"brightness": saved_brightness,
		"vessel_color": saved_vessel_color.to_html(),
		"table_color": saved_table_color.to_html(),
		"room_color": saved_room_color.to_html()
	}
	var f = FileAccess.open("user://settings.json", FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(data))
		f.close()

func load_settings_from_disk() -> void:
	if not FileAccess.file_exists("user://settings.json"):
		return
	var f = FileAccess.open("user://settings.json", FileAccess.READ)
	if not f:
		return
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed is Dictionary:
		saved_volume = float(parsed.get("volume", saved_volume))
		saved_brightness = float(parsed.get("brightness", saved_brightness))
		saved_vessel_color = Color.html(parsed.get("vessel_color", saved_vessel_color.to_html()))
		saved_table_color = Color.html(parsed.get("table_color", saved_table_color.to_html()))
		saved_room_color = Color.html(parsed.get("room_color", saved_room_color.to_html()))

func build_settings_panel() -> void:
	load_settings_from_disk()
	call_deferred("apply_settings_to_world")

	settings_panel = PanelContainer.new()
	settings_panel.set_anchors_preset(Control.PRESET_CENTER)
	settings_panel.custom_minimum_size = Vector2(390, 410)
	settings_panel.offset_left = -195
	settings_panel.offset_top = -205
	settings_panel.offset_right = 195
	settings_panel.offset_bottom = 205
	settings_panel.visible = false

	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.1, 0.13, 0.94)
	style.border_color = Color(0.20, 0.62, 0.78)
	style.set_border_width_all(2)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(20)
	settings_panel.add_theme_stylebox_override("panel", style)
	canvas.add_child(settings_panel)

	var vbox = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	settings_panel.add_child(vbox)

	var header = Label.new()
	header.text = "GAME SETTINGS"
	header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	header.add_theme_font_size_override("font_size", 22)
	vbox.add_child(header)

	# Music Volume Slider
	var vol_row = HBoxContainer.new()
	var vol_lbl = Label.new()
	vol_lbl.text = "Music Volume"
	vol_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var vol_slider = HSlider.new()
	vol_slider.min_value = 0.0
	vol_slider.max_value = 1.0
	vol_slider.step = 0.02
	vol_slider.value = saved_volume
	vol_slider.custom_minimum_size = Vector2(150, 20)
	vol_slider.value_changed.connect(func(v):
		saved_volume = v
		var atmo = find_atmosphere_node()
		if atmo: atmo.set_volume(v)
	)
	vol_row.add_child(vol_lbl)
	vol_row.add_child(vol_slider)
	vbox.add_child(vol_row)

	# Brightness (Exposure) Slider
	var bri_row = HBoxContainer.new()
	var bri_lbl = Label.new()
	bri_lbl.text = "Brightness"
	bri_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var bri_slider = HSlider.new()
	bri_slider.min_value = 0.35
	bri_slider.max_value = 1.60
	bri_slider.step = 0.02
	bri_slider.value = saved_brightness
	bri_slider.custom_minimum_size = Vector2(150, 20)
	bri_slider.value_changed.connect(func(v):
		saved_brightness = v
		var atmo = find_atmosphere_node()
		if atmo: atmo.set_brightness(v)
	)
	bri_row.add_child(bri_lbl)
	bri_row.add_child(bri_slider)
	vbox.add_child(bri_row)

	# Liver Vessels Color Picker
	var ves_row = HBoxContainer.new()
	var ves_lbl = Label.new()
	ves_lbl.text = "Liver Vessels Color"
	ves_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var ves_picker = ColorPickerButton.new()
	ves_picker.color = saved_vessel_color
	ves_picker.custom_minimum_size = Vector2(80, 28)
	ves_picker.color_changed.connect(func(c):
		saved_vessel_color = c
		var atmo = find_atmosphere_node()
		if atmo: atmo.set_vessel_color(c)
	)
	ves_row.add_child(ves_lbl)
	ves_row.add_child(ves_picker)
	vbox.add_child(ves_row)

	# Table Color Picker
	var tbl_row = HBoxContainer.new()
	var tbl_lbl = Label.new()
	tbl_lbl.text = "Table Color"
	tbl_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var tbl_picker = ColorPickerButton.new()
	tbl_picker.color = saved_table_color
	tbl_picker.custom_minimum_size = Vector2(80, 28)
	tbl_picker.color_changed.connect(func(c):
		saved_table_color = c
		var atmo = find_atmosphere_node()
		if atmo: atmo.set_table_color(c)
	)
	tbl_row.add_child(tbl_lbl)
	tbl_row.add_child(tbl_picker)
	vbox.add_child(tbl_row)

	# Room Color Picker
	var room_row = HBoxContainer.new()
	var room_lbl = Label.new()
	room_lbl.text = "Room Color"
	room_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var room_picker = ColorPickerButton.new()
	room_picker.color = saved_room_color
	room_picker.custom_minimum_size = Vector2(80, 28)
	room_picker.color_changed.connect(func(c):
		saved_room_color = c
		var atmo = find_atmosphere_node()
		if atmo: atmo.set_room_color(c)
	)
	room_row.add_child(room_lbl)
	room_row.add_child(room_picker)
	vbox.add_child(room_row)

	var status_lbl = Label.new()
	status_lbl.text = ""
	status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_lbl.modulate = Color(0.25, 0.95, 0.45)
	vbox.add_child(status_lbl)

	# Save Changes Button
	var btn_save = Button.new()
	btn_save.text = "Save Changes"
	btn_save.custom_minimum_size = Vector2(0, 38)
	btn_save.pressed.connect(func():
		apply_settings_to_world()
		save_settings_to_disk()
		status_lbl.text = "Settings saved & applied!"
	)
	vbox.add_child(btn_save)

	var btn_back = Button.new()
	btn_back.text = "Back to Menu"
	btn_back.custom_minimum_size = Vector2(0, 36)
	btn_back.pressed.connect(func():
		status_lbl.text = ""
		settings_panel.visible = false
		menu_panel.visible = true
	)
	vbox.add_child(btn_back)

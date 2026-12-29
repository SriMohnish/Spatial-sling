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
var slice_cut: Node3D   # Task 2: guide line + scalpel + scoring (scripts/slice_cut.gd)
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
var last_ray_from: Vector3 = Vector3.ZERO # camera ray used for the current aim
var last_ray_dir: Vector3 = Vector3.FORWARD

# --- Precision control (Phase 1) ---
# Hold Ctrl = precision mode: the aim point moves PRECISION_SCALE x as far as your mouse.
# The aim point is also smoothed a little to remove hand tremor.
const PRECISION_SCALE: float = 0.2
const AIM_SMOOTHING: float = 30.0 # higher = snappier, lower = smoother
var aim_cursor: Vector2 = Vector2.ZERO # scaled cursor (screen pixels)
var aim_smooth: Vector2 = Vector2.ZERO # smoothed cursor used for aiming
var last_real_mouse: Vector2 = Vector2.ZERO
var aim_cursor_ready: bool = false
var precision_label: Label
var depth_label: Label # live depth readout (Phase 2)
# Drop-line depth cues: a thin line + ring on the table under the target and under the laser dot.
# If the two rings are far apart or the lines differ in length, you are off in depth (use side view [2]).
const TABLE_TOP_Y: float = -0.086
var target_drop: MeshInstance3D
var target_ring: MeshInstance3D
var aim_drop: MeshInstance3D
var aim_ring: MeshInstance3D

# --- Zoom-scaled arm ---
const ARM_BASE_DISTANCE: float = 0.42 # camera distance where the arm is full size
const ARM_MIN_SCALE: float = 0.2      # smallest the arm gets when fully zoomed in
var arm_scale: float = 1.0

# --- Difficulty: target shrinks with zoom and with the round ---
const TARGET_MIN_ZOOM_SCALE: float = 0.25
const PROBE_PASS_MM: float = 10.0 # pass distance when the target is full size
const PROBE_SIZE_BY_ROUND: Array[float] = [1.0, 0.85, 0.7, 0.55, 0.45]  # Task 1, rounds 1-5
const PROBE_SPREAD_BY_ROUND: Array[float] = [0.012, 0.016, 0.020, 0.024, 0.028] # how far the target can spawn from the tumor (m)
const SLICE_TILT_BY_ROUND: Array[float] = [10.0, 25.0, 35.0] # Task 2, max plane tilt (deg), rounds 1-3
const SLICE_PASS_BY_ROUND: Array[float] = [10.0, 8.0, 6.0]   # Task 2, mean deviation to pass (mm)
var zoom_target_scale: float = 1.0

# --- Needle insertion (hold left-click to push the needle into the liver, release to stop) ---
const INSERT_SPEED: float = 0.030      # m/s  (30 mm/s)
const INSERT_SPEED_FINE: float = 0.008 # m/s  with Ctrl held
const INSERT_MAX: float = 0.11         # m   deepest the needle can go
const NEEDLE_LENGTH: float = 0.11    # m, FIXED shaft length (tip -> hub). The needle moves as a whole, it never grows.
# Scoring mode. false = 2D scoring: only how well the cursor/needle line is on the target counts
# (sideways miss), depth is ignored but still reported. true = real 3D tip-to-target distance.
const SCORE_DEPTH: bool = true
const NEEDLE_AIR_GAP: float = 0.010   # m: the needle hovers this far ABOVE the liver surface until you push
const NEEDLE_PUNCTURE: float = 0.016  # m of tenting before the capsule gives way (used by the soft-tissue effect too)
var insert_tip_mat: StandardMaterial3D
var arm2_pivot: Node3D          # second arm (gripper) controlled by W / S
var gripper_pivot: Node3D
var gripper_open: float = 1.0   # 1 = open, 0 = closed
var arm_body_mat: StandardMaterial3D   # the white arm/handle: GREEN = needle outside the liver, RED = inside
var indicator_mats: Array = []   # hub parts that change colour: GREEN = needle outside the liver, RED = inside
const NEEDLE_TILT_DEG: float = 0.0   # the needle is held tilted from the view ray so you can SEE the shaft; 0 = view-aligned
var stab_log: Array = []             # every stab of the run: entry, tip, direction, target, error, points
var review_root: Node3D              # the 3D review of all stabs after the last round
var needle_hold_until: int = 0       # ms timestamp: keep the needle where it ended for a moment after a stab
const NEEDLE_SHADER := """
shader_type spatial;
render_mode depth_test_disabled, cull_disabled;
uniform float half_len = 0.05;       // half of the shaft length (m)
uniform float radius = 0.0018;       // shaft radius (m)
uniform float inside_mm = 0.0;       // how much of the tip end is inside the liver -> tinted red
varying float ly;                    // position along the shaft, tip at -half_len
varying float lx;
void vertex() {
	ly = VERTEX.y;
	lx = VERTEX.x;
}
void fragment() {
	float d = (ly + half_len) * 1000.0;           // mm measured from the tip
	// slanted (bevelled) cut at the tip, like a real biopsy needle (about 20 degrees)
	float bevel_mm = radius * 1000.0 * 5.5;
	float cut = bevel_mm * (0.5 + 0.5 * clamp(lx / radius, -1.0, 1.0));
	if (d < cut) discard;
	// depth graduations from the tip: thin ring every 10 mm, bold ring every 50 mm
	float m10 = step(fract(d / 10.0), 0.05) * step(12.0, d);
	float m50 = step(fract(d / 50.0), 0.04) * step(12.0, d);
	vec3 steel = vec3(0.78, 0.82, 0.86);
	vec3 col = mix(steel, vec3(0.05, 0.06, 0.08), max(m10 * 0.85, m50));
	col = mix(col, vec3(0.1, 0.9, 1.0), m50 * 0.7);
	float inside = step(d, inside_mm);
	col = mix(col, vec3(1.0, 0.30, 0.22), inside * 0.6);   // the part inside the tissue glows red
	ALBEDO = col;
	METALLIC = 0.7;
	ROUGHNESS = 0.28;
	float f = pow(1.0 - abs(dot(NORMAL, VIEW)), 2.0);
	EMISSION = col * 0.45 + vec3(0.55, 0.75, 1.0) * f * 0.5 + vec3(0.9, 0.12, 0.08) * inside * 0.6;
}
"""
var guided_mode: bool = false # tutorial: tracking aids ON. Main game: aids OFF (you judge depth yourself)
var is_inserting: bool = false
var insert_origin: Vector3 = Vector3.ZERO
var insert_dir: Vector3 = Vector3.FORWARD
var insert_ray_from: Vector3 = Vector3.ZERO
var insert_depth: float = 0.0
var needle_pivot: Node3D
var needle_mesh: MeshInstance3D
var needle_hub: Node3D
var needle_mat: ShaderMaterial
var insert_tip: MeshInstance3D
var round_target_scale: float = 1.0

func _ready() -> void:
	# The scene file has no Atmosphere node, so the hospital room, lights and music never started.
	# Add it from code (no .tscn edit, so no merge conflict); skipped if a scene already has one.
	if find_atmosphere_node() == null:
		var atmo = Node3D.new()
		atmo.name = "Atmosphere"
		atmo.set_script(load("res://scripts/atmosphere.gd"))
		add_child(atmo)
	# Cosmetic "game feel" pass (glow, holographic liver, reticles, dust, vignette, neon HUD).
	if get_node_or_null("VisualFX") == null:
		var fx = Node3D.new()
		fx.name = "VisualFX"
		fx.set_script(load("res://scripts/visual_fx.gd"))
		add_child(fx)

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
	slice_cut = Node3D.new()
	slice_cut.set_script(load("res://scripts/slice_cut.gd"))
	add_child(slice_cut)
	build_fpv_robotic_arm()
	build_ui()
	build_precision_label()
	build_depth_label()
	build_depth_cues()
	build_insert_needle()

	update_camera()
	show_main_menu()

func build_probe_target() -> void:
	target_sphere = MeshInstance3D.new()
	var sphere = SphereMesh.new()
	sphere.radius = 0.009 # 9mm radius so it is unmistakable
	sphere.height = 0.018
	target_sphere.mesh = sphere

	var mat = StandardMaterial3D.new()
	# Neon green: the complementary colour of the red liver, and unlike the cyan / magenta veins
	# and the orange tumor. Saturated + dark halo so it stays readable on any background.
	mat.albedo_color = Color(0.20, 1.0, 0.10)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.no_depth_test = true
	mat.render_priority = 10
	target_sphere.material_override = mat

	var halo = MeshInstance3D.new()
	var halo_mesh = SphereMesh.new()
	halo_mesh.radius = 0.0115
	halo_mesh.height = 0.023
	halo.mesh = halo_mesh
	var halo_mat = StandardMaterial3D.new()
	halo_mat.albedo_color = Color(0.0, 0.0, 0.0, 0.55)
	halo_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	halo_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	halo_mat.no_depth_test = true
	halo_mat.render_priority = 9
	halo.material_override = halo_mat
	target_sphere.add_child(halo)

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

	arm_body_mat = body_mat
	arm_body_mat.emission_enabled = true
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

	# Second arm = the LEFT controller: a gripper. W closes it and pushes the needle in, S opens it and pulls back.
	arm2_pivot = Node3D.new()
	arm2_pivot.position = Vector3(-0.11, -0.08, -0.14)
	camera.add_child(arm2_pivot)
	var grip_mat = StandardMaterial3D.new()
	grip_mat.albedo_color = Color(0.20, 0.24, 0.32)
	grip_mat.metallic = 0.5
	grip_mat.roughness = 0.3
	var jaw_mat = StandardMaterial3D.new()
	jaw_mat.albedo_color = Color(1.0, 0.65, 0.15)
	jaw_mat.emission_enabled = true
	jaw_mat.emission = Color(1.0, 0.5, 0.05)
	jaw_mat.emission_energy_multiplier = 0.5
	var j2 = MeshInstance3D.new()
	var j2s = SphereMesh.new()
	j2s.radius = 0.02
	j2s.height = 0.04
	j2s.material = grip_mat
	j2.mesh = j2s
	arm2_pivot.add_child(j2)
	var fore2 = MeshInstance3D.new()
	var f2 = CylinderMesh.new()
	f2.top_radius = 0.008
	f2.bottom_radius = 0.014
	f2.height = 0.09
	f2.material = grip_mat
	fore2.mesh = f2
	fore2.rotation_degrees.x = 90.0
	fore2.position = Vector3(0, 0, -0.045)
	arm2_pivot.add_child(fore2)
	gripper_pivot = Node3D.new()
	gripper_pivot.position = Vector3(0, 0, -0.095)
	arm2_pivot.add_child(gripper_pivot)
	for side in [-1.0, 1.0]:
		var jaw_hinge = Node3D.new()
		jaw_hinge.name = "JawL" if side < 0.0 else "JawR"
		gripper_pivot.add_child(jaw_hinge)
		var jaw = MeshInstance3D.new()
		var jb = BoxMesh.new()
		jb.size = Vector3(0.004, 0.006, 0.034)
		jb.material = jaw_mat
		jaw.mesh = jb
		jaw.position = Vector3(0, 0, -0.017)
		jaw_hinge.add_child(jaw)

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
	btn_probe.text = "Task 1: Needle Probe (5 Rounds)"
	btn_probe.custom_minimum_size = Vector2(0, 42)
	btn_probe.pressed.connect(start_probe_task)
	vbox.add_child(btn_probe)

	var btn_tutorial = Button.new()
	btn_tutorial.text = "Tutorial: Guided Probe (aids on)"
	btn_tutorial.custom_minimum_size = Vector2(0, 42)
	btn_tutorial.pressed.connect(start_probe_task.bind(true))
	vbox.add_child(btn_tutorial)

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
	clear_review()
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
	if slice_cut:
		slice_cut.clear_all()
	if marker:
		marker.queue_free()
		marker = null
	if liver_mesh:
		set_liver_visibility(true)
	if settings_panel:
		settings_panel.visible = false

func start_probe_task(guided: bool = false) -> void:
	guided_mode = guided
	clear_review()
	stab_log.clear()
	cancel_insertion()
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
	slice_cut.clear_all()

	spawn_new_target()
	if guided_mode:
		update_hud("TUTORIAL (aids on): mouse aims | hold W = deeper, S = back | left-click = stab")
	else:
		update_hud("Mouse aims the needle | hold W = deeper, S = back | left-click = stab | [2] side view")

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
	slice_plane_mesh.visible = false      # the old cyan plane is gone: a guide line on the liver surface replaces it
	clear_review()
	cancel_insertion()
	if marker:
		marker.queue_free()
		marker = null
	set_liver_visibility(true)

	spawn_new_slice_plane()
	update_hud("SCALPEL: left-click + drag along the guide line | W deeper, S shallower | Right-drag: Orbit")

# Each round the target is somewhere ELSE in the liver, smaller and deeper than the round before:
#   round : place in the liver (fractions of the liver's width / length)   depth below the top surface
const TARGET_SPOTS := [Vector2(0.50, 0.50), Vector2(0.28, 0.42), Vector2(0.72, 0.58), Vector2(0.40, 0.22), Vector2(0.62, 0.78)]
const TARGET_DEPTH_BY_ROUND := [0.014, 0.026, 0.038, 0.050, 0.062]   # m below the surface (capped by the local thickness)

func spawn_new_target() -> void:
	var ri = clampi(current_round - 1, 0, PROBE_SIZE_BY_ROUND.size() - 1)
	round_target_scale = PROBE_SIZE_BY_ROUND[ri]
	apply_target_scale()
	var base_pos = Vector3.ZERO
	if liver_mesh:
		base_pos = liver_mesh.global_transform * liver_mesh.get_aabb().get_center()
	var pos = base_pos
	if liver_mesh:
		var box: AABB = liver_mesh.global_transform * liver_mesh.get_aabb()
		var space = get_world_3d().direct_space_state
		var order = [ri, (ri + 1) % TARGET_SPOTS.size(), (ri + 2) % TARGET_SPOTS.size(), (ri + 3) % TARGET_SPOTS.size(), (ri + 4) % TARGET_SPOTS.size()]
		var best_depth = -1.0
		var cam_pos = camera.global_position
		for k in order:       # first spot where the liver is really there
			var f: Vector2 = TARGET_SPOTS[k] + Vector2(randf_range(-0.05, 0.05), randf_range(-0.05, 0.05))
			var spot = Vector3(box.position.x + box.size.x * f.x, box.position.y + box.size.y * 0.5, box.position.z + box.size.z * f.y)
			var dir = (spot - cam_pos).normalized()
			# depth is measured ALONG YOUR VIEW: surface point the camera sees there + depth straight into the liver
			var h = space.intersect_ray(PhysicsRayQueryParameters3D.create(cam_pos, cam_pos + dir * 3.0))
			if not h:
				continue
			var thickness = 0.1
			var e = space.intersect_ray(PhysicsRayQueryParameters3D.create(h.position + dir * 0.004, h.position + dir * 1.0))
			if e:
				thickness = (e.position - h.position).length()
			var depth = min(TARGET_DEPTH_BY_ROUND[ri], thickness * 0.7)
			if depth > best_depth:          # keep the deepest candidate; stop as soon as one reaches the wanted depth
				best_depth = depth
				pos = h.position + dir * depth
			if depth >= TARGET_DEPTH_BY_ROUND[ri] * 0.9:
				break
	target_sphere.visible = true
	target_sphere.global_position = pos

func spawn_new_slice_plane() -> void:
	# Task 2 no longer uses a floating plane: each round draws a cut guide on the liver's outer surface
	if current_mode != GameMode.SLICE:
		return
	clear_slice_dots()
	slice_points.clear()
	slice_cut.new_round(current_round)

func build_depth_label() -> void:
	depth_label = Label.new()
	depth_label.add_theme_font_size_override("font_size", 16)
	depth_label.add_theme_color_override("font_color", Color(0.62, 0.95, 1.0)) # soft cyan, matches the neon HUD
	depth_label.position = Vector2(16, 120)
	depth_label.visible = false
	canvas.add_child(depth_label)

func make_cue_mesh(color: Color, is_ring: bool) -> MeshInstance3D:
	var mi = MeshInstance3D.new()
	var cyl = CylinderMesh.new()
	if is_ring:
		cyl.top_radius = 0.010
		cyl.bottom_radius = 0.010
		cyl.height = 0.0006
	else:
		cyl.top_radius = 0.0007
		cyl.bottom_radius = 0.0007
		cyl.height = 1.0
	mi.mesh = cyl
	var m = StandardMaterial3D.new()
	m.albedo_color = color
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.no_depth_test = true
	m.render_priority = 8
	mi.material_override = m
	mi.visible = false
	add_child(mi)
	return mi

func build_depth_cues() -> void:
	var green = Color(0.20, 1.0, 0.10)
	var yellow = Color(0.55, 0.92, 1.0) # laser-dot drop line: soft cyan (name kept, colour changed)
	target_drop = make_cue_mesh(green, false)
	target_ring = make_cue_mesh(green, true)
	aim_drop = make_cue_mesh(yellow, false)
	aim_ring = make_cue_mesh(yellow, true)

func place_drop_line(line: MeshInstance3D, ring: MeshInstance3D, p: Vector3, show: bool) -> void:
	line.visible = show
	ring.visible = show
	if not show:
		return
	var h = max(p.y - TABLE_TOP_Y, 0.001)
	(line.mesh as CylinderMesh).height = h
	line.global_position = Vector3(p.x, TABLE_TOP_Y + h * 0.5, p.z)
	ring.global_position = Vector3(p.x, TABLE_TOP_Y + 0.0006, p.z)

func update_depth_cues() -> void:
	if target_drop == null:
		return
	var active = current_mode == GameMode.PROBE and not game_over and target_sphere.visible and guided_mode
	place_drop_line(target_drop, target_ring, target_sphere.global_position, active)
	place_drop_line(aim_drop, aim_ring, last_hit_pos, active and has_aim_hit)

# Live depth cue: how far below the liver surface (along the laser) the target lies.
func update_depth_readout() -> void:
	if depth_label == null:
		return
	if current_mode != GameMode.PROBE or game_over or not has_aim_hit or not target_sphere.visible or not guided_mode:
		depth_label.visible = false
		return
	if is_inserting:
		var t = target_sphere.global_position
		var tip = insert_origin + insert_dir * insert_depth
		var along = (t - insert_origin).dot(insert_dir)
		var depth_err = (insert_depth - along) * 1000.0
		var side = (t - insert_origin).cross(insert_dir).length() * 1000.0
		var d_txt = "too deep" if depth_err > 0.0 else "too shallow"
		depth_label.text = "Needle depth %.0f mm\nTip to target %.1f mm (pass %.1f)\nSideways %.1f | %s %.1f mm" % [insert_depth * 1000.0, tip.distance_to(t) * 1000.0, probe_pass_mm(), side, d_txt, abs(depth_err)]
		depth_label.visible = true
		return
	var to_target = target_sphere.global_position - last_ray_from
	var target_along = to_target.dot(last_ray_dir)          # distance to the target along the ray
	var surface_along = (last_hit_pos - last_ray_from).dot(last_ray_dir)  # distance to the surface hit
	var depth_mm = (target_along - surface_along) * 1000.0  # >0: target is below the surface
	var miss_mm = probe_miss_mm()
	var status = ""
	var gauge = ""
	if depth_mm >= 0.0:
		status = "Depth: INSIDE liver, %.0f mm deep" % depth_mm
		# text gauge: surface [....o....] 120 mm; "o" = where the target sits along the depth
		var slots = 20
		var pos_idx = int(clamp(depth_mm / 120.0 * slots, 0, slots - 1))
		for i in slots:
			gauge += "o" if i == pos_idx else "-"
		gauge = "Surface [" + gauge + "] 120"
	else:
		status = "Depth: ABOVE surface by %.0f mm" % -depth_mm
		gauge = "Surface [o-------------------]"
	var on_line = "  >> ON LINE <<" if miss_mm < probe_pass_mm() else ""
	depth_label.text = "Miss %.1f / pass %.1f mm | ball %d%%%s\n%s\n%s\n[1] Top  [2] Side  [3] Angle" % [miss_mm, probe_pass_mm(), int(target_scale_total() * 100.0), on_line, status, gauge]
	depth_label.visible = true

func build_precision_label() -> void:
	precision_label = Label.new()
	precision_label.text = "PRECISION %.1fx" % PRECISION_SCALE
	precision_label.add_theme_color_override("font_color", Color(0.15, 1.0, 0.35))
	precision_label.add_theme_font_size_override("font_size", 18)
	precision_label.position = Vector2(16, 90)
	precision_label.visible = false
	canvas.add_child(precision_label)

# Returns the screen position used for aiming (scaled + smoothed mouse).
var debug_aim_override: Vector2 = Vector2(-1, -1)   # test hook: when >= 0 the aim ignores the real mouse
func get_aim_mouse_pos(delta: float) -> Vector2:
	if debug_aim_override.x >= 0.0:
		return debug_aim_override
	var real = get_viewport().get_mouse_position()
	if not aim_cursor_ready:
		aim_cursor = real
		aim_smooth = real
		last_real_mouse = real
		aim_cursor_ready = true
	var precision = Input.is_key_pressed(KEY_CTRL)
	if precision:
		aim_cursor += (real - last_real_mouse) * PRECISION_SCALE
		aim_cursor = aim_cursor.clamp(Vector2.ZERO, Vector2(get_viewport().get_visible_rect().size))
	else:
		aim_cursor = real # normal mode follows the mouse (smoothing glides back after Ctrl release)
	last_real_mouse = real
	aim_smooth = aim_smooth.lerp(aim_cursor, 1.0 - exp(-AIM_SMOOTHING * delta))
	if precision_label:
		precision_label.visible = precision and current_mode != GameMode.MENU
	return aim_smooth

func _process(delta: float) -> void:
	update_insertion(delta)
	update_arm_aim(delta)

func update_arm_aim(delta: float = 0.016) -> void:
	var mouse_pos = get_aim_mouse_pos(delta)
	var from = camera.project_ray_origin(mouse_pos)
	last_ray_from = from
	last_ray_dir = camera.project_ray_normal(mouse_pos)
	var to = from + last_ray_dir * 5.0
	var query = PhysicsRayQueryParameters3D.create(from, to)
	var result = get_world_3d().direct_space_state.intersect_ray(query)
	if is_inserting:
		# the needle is locked to the entry point and direction chosen when you pressed
		last_ray_from = insert_ray_from
		last_ray_dir = insert_dir
		result = {"position": insert_origin, "normal": camera.global_transform.basis.z}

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
			var err_mm = slice_cut.cursor_error_mm()       # distance from the cursor to the guide line
			if err_mm < slice_pass_mm() * 0.5:
				d_mat.albedo_color = Color(0.15, 1.0, 0.35) # On plane
			elif err_mm < slice_pass_mm():
				d_mat.albedo_color = Color(1.0, 0.62, 0.18) # Close (amber)
			else:
				d_mat.albedo_color = Color(1.0, 0.25, 0.25) # Too far off
		elif current_mode == GameMode.PROBE:
			var dist_mm = probe_miss_mm()
			d_mat.albedo_color = Color(0.15, 1.0, 0.35) if (guided_mode and dist_mm < probe_pass_mm()) else Color.CYAN
	else:
		aim_point = from + camera.project_ray_normal(mouse_pos) * distance
		aim_point.y = max(aim_point.y, -0.085) # Prevent needle dipping below the table
		has_aim_hit = false
		laser_dot.visible = false

	update_depth_readout()
	update_depth_cues()
	update_needle_hover()

	var look_pt = aim_point
	if needle_pivot and needle_pivot.visible:
		look_pt = needle_hub.global_position     # the arm holds the needle by its hub
	if arm_pivot.global_position.distance_to(look_pt) > 0.02:
		arm_pivot.look_at(look_pt, camera.global_transform.basis.y)

	update_gripper_arm(aim_point, delta)
	var beam_len = clamp(needle_tip.global_position.distance_to(look_pt), 0.01, 2.0)
	# The beam is a child of the (scaled) arm, so convert world length to local length.
	var local_len = beam_len / arm_scale
	var cyl = laser_beam.mesh as CylinderMesh
	cyl.height = local_len
	laser_beam.position = Vector3(0, 0, -0.148 - (local_len * 0.5))

# After the last round: draw every needle you placed (coloured by score) with a ghost of that round's target.
func clear_review() -> void:
	if review_root:
		review_root.queue_free()
		review_root = null

func show_review() -> void:
	clear_review()
	review_root = Node3D.new()
	add_child(review_root)
	for e in stab_log:
		var pts: int = e["points"]
		var col = Color(0.15, 1.0, 0.35) if pts >= 75 else (Color(1.0, 0.75, 0.15) if pts > 0 else Color(1.0, 0.25, 0.22))
		var dir: Vector3 = e["dir"]
		var tip: Vector3 = e["tip"]
		# the needle as you left it (fixed length shaft behind the tip)
		var shaft = MeshInstance3D.new()
		var cyl = CylinderMesh.new()
		cyl.top_radius = 0.0015
		cyl.bottom_radius = 0.0015
		cyl.height = NEEDLE_LENGTH
		shaft.mesh = cyl
		var m = StandardMaterial3D.new()
		m.albedo_color = col
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.no_depth_test = true
		m.render_priority = 9
		shaft.material_override = m
		review_root.add_child(shaft)
		var up = Vector3.UP if abs(dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
		shaft.global_transform = Transform3D(Basis.looking_at(dir, up) * Basis(Vector3.RIGHT, deg_to_rad(90.0)), tip - dir * NEEDLE_LENGTH * 0.5)
		# ghost of the target of that round
		var ghost = MeshInstance3D.new()
		var sp = SphereMesh.new()
		sp.radius = 0.009 * float(e["target_scale"])
		sp.height = sp.radius * 2.0
		ghost.mesh = sp
		var gm = StandardMaterial3D.new()
		gm.albedo_color = Color(col.r, col.g, col.b, 0.35)
		gm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		gm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		gm.no_depth_test = true
		gm.render_priority = 8
		ghost.material_override = gm
		review_root.add_child(ghost)
		ghost.global_position = e["target"]
		# tip dot (no text next to the needles: the numbers are only in the top-right report)
		var dot = MeshInstance3D.new()
		var ds = SphereMesh.new()
		ds.radius = 0.0025
		ds.height = 0.005
		dot.mesh = ds
		dot.material_override = m
		review_root.add_child(dot)
		dot.global_position = tip

# The gripper (left arm) points at the needle and closes while W is held (the 'push').
func update_gripper_arm(aim_point: Vector3, delta: float) -> void:
	if arm2_pivot == null:
		return
	arm2_pivot.visible = current_mode == GameMode.PROBE or current_mode == GameMode.SLICE
	arm2_pivot.scale = Vector3.ONE * arm_scale
	var target_point = needle_hub.global_position if (needle_pivot and needle_pivot.visible) else aim_point
	if arm2_pivot.global_position.distance_to(target_point) > 0.02:
		arm2_pivot.look_at(target_point, camera.global_transform.basis.y)
	var closing = Input.is_key_pressed(KEY_W)
	gripper_open = move_toward(gripper_open, 0.0 if closing else 1.0, delta * 6.0)
	var ang = deg_to_rad(4.0 + 22.0 * gripper_open)
	for hinge in gripper_pivot.get_children():
		hinge.rotation.y = ang if hinge.name == "JawR" else -ang

func target_scale_total() -> float:
	return zoom_target_scale * round_target_scale

# Pass distance (mm) shrinks together with the target ball.
func probe_pass_mm() -> float:
	return PROBE_PASS_MM * target_scale_total()

# Cursor dot, hit marker, drop lines and rings all shrink when you zoom in (same as the target).
func apply_zoom_scales() -> void:
	var z = zoom_target_scale
	if laser_dot:
		laser_dot.scale = Vector3.ONE * z
	if marker:
		marker.scale = Vector3.ONE * z
	for ring in [target_ring, aim_ring]:
		if ring:
			ring.scale = Vector3(z, 1.0, z)
	for line in [target_drop, aim_drop]:
		if line:
			line.scale = Vector3(z, 1.0, z)

func apply_target_scale() -> void:
	if target_sphere:
		target_sphere.scale = Vector3.ONE * target_scale_total()

func slice_pass_mm() -> float:
	return SLICE_PASS_BY_ROUND[clampi(current_round - 1, 0, SLICE_PASS_BY_ROUND.size() - 1)]

func build_insert_needle() -> void:
	# Biopsy-needle look: thin steel cannula with a bevelled tip and depth rings,
	# a clear Luer hub, a coloured gauge collar and a grip. Pivot = entry point, needle runs along -Z.
	needle_pivot = Node3D.new()
	needle_pivot.visible = false
	add_child(needle_pivot)
	needle_mesh = MeshInstance3D.new()
	var cyl = CylinderMesh.new()
	cyl.top_radius = 0.0018
	cyl.bottom_radius = 0.0018
	cyl.height = 0.01
	cyl.radial_segments = 20
	needle_mesh.mesh = cyl
	needle_mesh.rotation_degrees.x = 90.0 # cylinder axis now along Z (+Y of the mesh -> +Z, the hub side)
	var sh = Shader.new()
	sh.code = NEEDLE_SHADER
	needle_mat = ShaderMaterial.new()
	needle_mat.shader = sh
	needle_mat.render_priority = 7
	needle_mesh.material_override = needle_mat
	needle_pivot.add_child(needle_mesh)
	# hub parts (all opaque/translucent plastic, parented to a node we move to the back end)
	needle_hub = Node3D.new()
	needle_pivot.add_child(needle_hub)
	var parts = [
		# [radius_top, radius_bottom, height, z_offset, colour, alpha]  (z measured back from the hub root)
		[0.0030, 0.0018, 0.010, 0.005, Color(0.55, 0.85, 1.0), 0.55],   # clear Luer cone
		[0.0045, 0.0045, 0.004, 0.012, Color(0.10, 0.75, 0.35), 1.0],   # coloured gauge collar
		[0.0042, 0.0042, 0.026, 0.027, Color(0.16, 0.18, 0.22), 1.0],   # grip body
		[0.0050, 0.0050, 0.003, 0.0415, Color(0.75, 0.78, 0.82), 1.0],  # end cap
	]
	for pp in parts:
		var m = MeshInstance3D.new()
		var c = CylinderMesh.new()
		c.top_radius = pp[0]
		c.bottom_radius = pp[1]
		c.height = pp[2]
		c.radial_segments = 20
		m.mesh = c
		m.rotation_degrees.x = -90.0 if pp[0] < pp[1] else 90.0
		m.position = Vector3(0, 0, pp[3])
		var mat = StandardMaterial3D.new()
		mat.albedo_color = Color(pp[4].r, pp[4].g, pp[4].b, pp[5])
		if pp[5] < 1.0:
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.roughness = 0.35
		mat.metallic = 0.2
		mat.emission_enabled = true
		mat.emission = pp[4]
		mat.emission_energy_multiplier = 0.25
		m.material_override = mat
		needle_hub.add_child(m)
		if pp[3] != 0.027:   # every hub part except the dark grip body shows the indicator colour
			indicator_mats.append(mat)
	# small marker at the tip (only shown in the tutorial)
	insert_tip = MeshInstance3D.new()
	var ts = SphereMesh.new()
	ts.radius = 0.0016
	ts.height = 0.0032
	var tm = StandardMaterial3D.new()
	tm.albedo_color = Color(1.0, 0.9, 0.2)
	tm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tm.no_depth_test = true
	tm.render_priority = 12
	ts.material = tm
	insert_tip.mesh = ts
	insert_tip.visible = false
	insert_tip_mat = tm
	add_child(insert_tip)

func start_insertion() -> void:
	is_inserting = true
	insert_dir = needle_axis_for(last_ray_dir)
	insert_origin = needle_entry_point(insert_dir) - insert_dir * NEEDLE_AIR_GAP   # starts in the air, above the surface
	insert_ray_from = last_ray_from
	insert_depth = 0.0
	needle_pivot.visible = true
	update_needle_visual()
	trigger_probe_animation()
	var fx = get_node_or_null("VisualFX")
	if fx:
		fx.hit_effect(insert_origin + insert_dir * NEEDLE_AIR_GAP, 1, false) # small spark burst at the entry point

func cancel_insertion() -> void:
	is_inserting = false
	if needle_pivot:
		needle_pivot.visible = false
		insert_tip.visible = false

# The needle is held by the right arm (arm_pivot), so it comes IN FROM THE SIDE: you see it travel forward
# into the liver. Its line goes from the hand through a point on your cursor ray.
# AIM_CONVERGE_ON_TARGET = true: that point is at the target's depth, so "cursor on the target" means the needle
# line passes through the target (2D scoring for now). false = the depth of the liver centre (real parallax).
const AIM_CONVERGE_ON_TARGET: bool = true
func needle_axis_for(ray_dir: Vector3) -> Vector3:
	var hand = arm_pivot.global_position
	var ref_pos = last_hit_pos
	if AIM_CONVERGE_ON_TARGET and target_sphere and target_sphere.visible:
		ref_pos = target_sphere.global_position
	elif liver_mesh:
		ref_pos = liver_mesh.global_position
	var t = max((ref_pos - last_ray_from).dot(ray_dir.normalized()), 0.05)
	var p = last_ray_from + ray_dir.normalized() * t
	return (p - hand).normalized()

# Where that needle line first touches the liver surface.
func needle_entry_point(axis: Vector3) -> Vector3:
	var hand = arm_pivot.global_position
	var r = get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(hand, hand + axis * 3.0))
	if r and r.position.y >= -0.085:
		return r.position
	return last_hit_pos

# Place the whole (fixed length) needle: tip at `tip`, pointing along `dir`.
func place_needle(tip: Vector3, dir: Vector3) -> void:
	needle_pivot.global_position = tip
	var up = Vector3.UP if abs(dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	needle_pivot.look_at(tip + dir, up)
	var z = max(zoom_target_scale, 0.5)
	var r = 0.0013 * z
	var cyl = needle_mesh.mesh as CylinderMesh
	cyl.height = NEEDLE_LENGTH
	cyl.top_radius = r
	cyl.bottom_radius = r
	needle_mesh.position = Vector3(0, 0, NEEDLE_LENGTH * 0.5)   # shaft runs from the tip (z=0) back to the hub
	needle_mat.set_shader_parameter("half_len", NEEDLE_LENGTH * 0.5)
	needle_mat.set_shader_parameter("radius", r)
	needle_hub.position = Vector3(0, 0, NEEDLE_LENGTH)
	needle_hub.scale = Vector3.ONE * z
	insert_tip.visible = guided_mode
	insert_tip.global_position = tip
	insert_tip.scale = Vector3.ONE * z
	# handle colour code: GREEN = the needle is outside the liver, RED = the tip is inside the liver
	var inside_liver = needle_state() == 2
	var ic = Color(1.0, 0.12, 0.10) if inside_liver else Color(0.10, 1.0, 0.25)
	for m in indicator_mats:
		m.albedo_color = Color(ic.r, ic.g, ic.b, m.albedo_color.a)
		m.emission = ic
		m.emission_energy_multiplier = 1.6
	if arm_body_mat:
		arm_body_mat.albedo_color = ic
		arm_body_mat.emission = ic
		arm_body_mat.emission_energy_multiplier = 0.9

# 0 = above the liver (in air), 1 = pressing the surface (tissue tenting), 2 = inside the liver
func needle_state() -> int:
	if not is_inserting:
		return 0
	var inside = insert_depth - NEEDLE_AIR_GAP
	if inside <= 0.0005:
		return 0
	if inside < NEEDLE_PUNCTURE:
		return 1
	return 2

# how far the tip is below the liver surface (m); negative = still in the air
func needle_inside_depth() -> float:
	return insert_depth - NEEDLE_AIR_GAP if is_inserting else -NEEDLE_AIR_GAP

func update_needle_visual() -> void:
	place_needle(insert_origin + insert_dir * insert_depth, insert_dir)

# Not stabbing: the needle follows the cursor (tip on the liver surface under the cursor).
func update_needle_hover() -> void:
	if is_inserting or needle_pivot == null:
		return
	if Time.get_ticks_msec() < needle_hold_until:
		return
	if current_mode == GameMode.SLICE:      # Task 2: the needle is the scalpel, slice_cut.gd places it
		needle_pivot.visible = has_aim_hit and not game_over and slice_cut.guide.size() > 1
		insert_tip.visible = false
		return
	var show = current_mode == GameMode.PROBE and has_aim_hit and not game_over
	needle_pivot.visible = show
	if not show:
		insert_tip.visible = false
		return
	var dir = needle_axis_for(last_ray_dir)
	place_needle(needle_entry_point(dir) - dir * NEEDLE_AIR_GAP, dir)

# Two-hand control (like two VR controllers):
#   right hand = mouse  -> aims the needle (x/y on the liver)
#   left hand  = W / S  -> pushes the needle DEEPER / pulls it back (depth), the second arm (gripper) does it
#   left click          -> stab: score the needle where it is now
func update_insertion(delta: float) -> void:
	if game_over:
		if is_inserting:
			cancel_insertion()
		return
	var w_key = Input.is_key_pressed(KEY_W)
	var s_key = Input.is_key_pressed(KEY_S)
	if not is_inserting:
		if w_key and current_mode == GameMode.PROBE and has_aim_hit and Time.get_ticks_msec() >= needle_hold_until:
			start_insertion()      # first W press locks the aim and starts the push
		else:
			return
	var speed = INSERT_SPEED_FINE if Input.is_key_pressed(KEY_CTRL) else INSERT_SPEED
	var move = (1.0 if w_key else 0.0) - (1.0 if s_key else 0.0)
	insert_depth = clamp(insert_depth + move * speed * delta, 0.0, INSERT_MAX)
	if move < 0.0 and insert_depth <= 0.0005:
		cancel_insertion()         # pulled all the way out: aim is free again
		return
	# (no table any more: the needle can only be stopped by INSERT_MAX)
	update_needle_visual()
	var tail = "W deeper | S back | click = stab | [2] side view"
	update_hud(("TUTORIAL: " if guided_mode else "") + "needle depth %.0f mm  |  %s" % [max(needle_inside_depth(), 0.0) * 1000.0, tail])

# Release: score the real 3D distance from the needle tip to the target centre.
func finish_insertion() -> void:
	is_inserting = false
	if SCORE_DEPTH and insert_depth < 0.003:
		cancel_insertion()
		update_hud("Hold W to push the needle in first, then click")
		return
	var t = target_sphere.global_position
	var tip = insert_origin + insert_dir * insert_depth
	var error_mm = tip.distance_to(t) * 1000.0
	var along = (t - insert_origin).dot(insert_dir)
	var depth_err_mm = (insert_depth - along) * 1000.0
	var side_mm = (t - insert_origin).cross(insert_dir).length() * 1000.0
	if not SCORE_DEPTH:
		error_mm = side_mm                       # 2D scoring: the line through the cursor vs the target
		place_marker(insert_origin + insert_dir * max(along, 0.0))   # marker where the line passes the target's depth
	else:
		place_marker(tip)
	errors_mm.append(error_mm)
	# full marks zone: inside the pass distance (50-100 pts). Near misses still earn partial points
	# (linear down to 0 at 3x the pass distance), so the score always reacts to your stab.
	var pass_mm = probe_pass_mm()
	var round_points = 0
	if error_mm < pass_mm:
		round_points = int(clamp(100.0 - ((error_mm / target_scale_total()) * 5.0), 50, 100))
	elif error_mm < pass_mm * 3.0:
		round_points = int(49.0 * (1.0 - (error_mm - pass_mm) / (pass_mm * 2.0)))
	total_score += round_points
	stab_log.append({
		"round": current_round, "entry": insert_origin + insert_dir * NEEDLE_AIR_GAP, "tip": tip, "dir": insert_dir,
		"target": t, "target_scale": target_scale_total(), "error": error_mm, "points": round_points,
		"side": side_mm, "depth_err": depth_err_mm, "pass_mm": pass_mm, "size": round_target_scale,
	})
	var fx = get_node_or_null("VisualFX")
	if fx:
		fx.hit_effect(tip, round_points)
	var where = "too deep" if depth_err_mm > 0.0 else "too shallow"
	var detail = "sideways %.1f mm, %s by %.1f mm" % [side_mm, where, abs(depth_err_mm)]
	needle_hold_until = Time.get_ticks_msec() + 1400   # the needle stays in place for a moment so you see where it ended
	if current_round < max_rounds:
		current_round += 1
		spawn_new_target()
		update_hud("Error %.1f mm (+%d pts): %s  >  next: %d%% size, pass under %.1f mm" % [error_mm, round_points, detail, int(round_target_scale * 100.0), PROBE_PASS_MM * round_target_scale])
	else:
		game_over = true
		var avg_error = 0.0
		for e in errors_mm: avg_error += e
		avg_error /= errors_mm.size()
		label.text = "GAME OVER | Score: %d/%d | Avg Error: %.2f mm | [R] Replay | [M] Menu" % [total_score, max_rounds * 100, avg_error]
		if current_mode == GameMode.PROBE:
			show_review()

# Sideways miss distance (mm) between the aiming ray and the target centre.
# The target sits inside the liver, so the laser hits the liver surface far in front of it;
# measuring along the ray ignores that depth and scores how well you aimed at the target.
func probe_miss_mm() -> float:
	var to_target = target_sphere.global_position - last_ray_from
	return to_target.cross(last_ray_dir).length() * 1000.0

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
	if err_mm < slice_pass_mm() * 0.5:
		mat.albedo_color = Color.GREEN
	elif err_mm < slice_pass_mm():
		mat.albedo_color = Color(1.0, 0.62, 0.18) # amber
	else:
		mat.albedo_color = Color.RED
	mat.emission_enabled = true
	mat.emission = mat.albedo_color
	sphere.material = mat
	dot.mesh = sphere
	dot.global_position = pos
	add_child(dot)
	slice_dots.append(dot)

# Called by slice_cut.gd when you lift the blade after a long enough cut.
func slice_round_done(mean_lat: float, mean_dep: float, max_lat: float, cov: float, pts: int) -> void:
	errors_mm.append(mean_lat + 0.5 * mean_dep)
	total_score += pts
	var msg = "Sideways %.1f mm (worst %.1f) | depth off %.1f mm | covered %d%% | +%d pts" % [mean_lat, max_lat, mean_dep, int(cov * 100.0), pts]
	if current_round < max_rounds:
		label.text = "ROUND %d/%d done  >  %s | next: longer, more curved, deeper" % [current_round, max_rounds, msg]
		current_round += 1
		get_tree().create_timer(1.8).timeout.connect(spawn_new_slice_plane)
	else:
		game_over = true
		var avg_err = 0.0
		for e in errors_mm: avg_err += e
		avg_err /= errors_mm.size()
		label.text = "SLICE COMPLETE | Score: %d/%d | Avg error: %.2f mm | last: %s | [R] Replay | [M] Menu" % [total_score, max_rounds * 100, avg_err, msg]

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
	if mean_err < slice_pass_mm():
		round_points = int(clamp(100.0 - ((mean_err / (slice_pass_mm() / 10.0)) * 6.0), 40, 100))
	total_score += round_points

	if current_round < max_rounds:
		current_round += 1
		spawn_new_slice_plane()
		update_hud("Mean: %.2f mm | Max: %.2f mm (+%d pts) | Next plane: steeper, pass under %.0f mm" % [mean_err, max_err, round_points, slice_pass_mm()])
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
			if has_aim_hit:
				zoom_focus = last_hit_pos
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
			if current_mode == GameMode.PROBE:
				if event.pressed:
					if is_inserting:
						finish_insertion()            # stab with the depth you pushed to
					elif has_aim_hit:
						start_insertion()             # quick poke without W
						finish_insertion()

			elif current_mode == GameMode.SLICE:
				if event.pressed:
					slice_cut.press()             # start cutting along the guide
				else:
					slice_cut.release()           # lift the blade: score the cut

	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_1:
			set_camera_view(0.0, -85.0)   # top view
		elif event.keycode == KEY_2:
			set_camera_view(0.0, -8.0)    # side view
		elif event.keycode == KEY_3:
			set_camera_view(35.0, -35.0)  # angled view
		elif event.keycode == KEY_V:
			var fx = get_node_or_null("VisualFX")
			if fx:
				fx.side_user_set = true
				fx.side_on = not fx.side_on
		elif event.keycode == KEY_T:
			set_liver_visibility(!liver_visible)
		elif event.keycode == KEY_M:
			show_main_menu()
		elif event.keycode == KEY_R and game_over:
			if current_mode == GameMode.PROBE:
				start_probe_task(guided_mode)
			elif current_mode == GameMode.SLICE:
				start_slice_task()

func update_hud(msg: String) -> void:
	label.text = "ROUND %d/%d  >  %s" % [current_round, max_rounds, msg]

# Camera presets (keys 1/2/3): looking from two directions is how you judge depth.
func set_camera_view(new_yaw: float, new_pitch: float) -> void:
	yaw = new_yaw
	pitch = new_pitch
	update_camera()

var zoom_focus: Vector3 = Vector3.ZERO   # where the camera zooms to (the point under the cursor when you scroll in)
func update_camera() -> void:
	# Shrink the robotic arm as the camera zooms in, so it never blocks the liver.
	arm_scale = clamp(distance / ARM_BASE_DISTANCE, ARM_MIN_SCALE, 1.0)
	zoom_target_scale = clamp(distance / ARM_BASE_DISTANCE, TARGET_MIN_ZOOM_SCALE, 1.0)
	apply_target_scale()
	apply_zoom_scales()
	if arm_pivot:
		arm_pivot.scale = Vector3.ONE * arm_scale
	var rot = Basis.from_euler(Vector3(deg_to_rad(pitch), deg_to_rad(yaw), 0.0))
	# zoom-in moves the view centre toward zoom_focus, so you zoom into the place you are working on
	var zt = clamp(1.0 - (distance - 0.22) / (ARM_BASE_DISTANCE - 0.22), 0.0, 1.0)
	var centre = Vector3.ZERO.lerp(zoom_focus, zt * 0.9)
	camera.position = centre + rot * Vector3(0, 0, distance)
	camera.look_at(centre, Vector3.UP)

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
	marker.scale = Vector3.ONE * zoom_target_scale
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

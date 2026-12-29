extends Node3D
# Visual polish pass ("game feel"). Everything here is cosmetic and added from code,
# so it never touches the .tscn scene or the game logic.
#
# References: holographic scan look (Dead Space / Cyberpunk scanner), Fresnel rim light on
# the organ, sci-fi lock-on reticle (Destiny / Mass Effect targeting), bloom glow,
# floating dust motes, vignette, neon HUD panels.

# Realistic translucent liver tissue: lit, wet-looking, light bleeds through (BACKLIGHT) but the OUTER
# surface does not glow. Only the inner structures (tumour, vessels) keep their own emission.
const HOLO_LIVER_SHADER := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back;
uniform vec4 base_color : source_color = vec4(0.40, 0.18, 0.14, 1.0);
uniform float base_alpha = 0.60;
// soft-tissue indentation (driven from visual_fx.gd): the surface around the contact point is pushed along the needle
uniform vec3 contact_pos = vec3(0.0);
uniform vec3 push_dir = vec3(0.0, -1.0, 0.0);
uniform float dent = 0.0;       // metres, from the spring simulation
uniform float sigma = 0.04;     // width of the dent (m)
// Task 2 cut = a carved groove. slice_cut.gd paints a top-down "cut map" (R = depth, G = surface height) under the
// scalpel; here the vertices are pushed down and the pixels turn wet dark red wherever the map says "cut".
uniform sampler2D cut_map : filter_nearest, repeat_disable;
uniform vec4 cut_rect = vec4(0.0, 0.0, 1.0, 1.0);   // x, z, size x, size z of the map in the world
uniform vec2 cut_yrange = vec2(-0.2, 0.4);          // y of map value 0, and the y span of 0..1
uniform float cut_max = 0.04;                       // metres of depth for R = 1
// the two halves: vertices either side of the cut path are pulled apart (lips of the incision)
uniform vec3 cut_pts[24];
uniform int cut_n = 0;
uniform float cut_gap = 0.0;
uniform float cut_deep = 0.02;
uniform float cut_on = 0.0;
varying vec3 worig;
varying vec3 wpos;
void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 d = w - contact_pos;
	float f = exp(-dot(d, d) / (2.0 * sigma * sigma));
	vec3 lateral = d - push_dir * dot(d, push_dir);
	vec3 w2 = w + push_dir * dent * f - lateral * (dent / sigma) * 0.35 * f;   // tent: pushed in + drawn toward the needle
	worig = w;
	if (cut_on > 0.5) {
		vec2 uv = (w.xz - cut_rect.xy) / cut_rect.zw;
		if (uv.x > 0.0 && uv.x < 1.0 && uv.y > 0.0 && uv.y < 1.0) {
			vec2 c = textureLod(cut_map, uv, 0.0).rg;
			float sy = cut_yrange.x + c.g * cut_yrange.y;
			float m = c.r > 0.0 ? 1.0 - smoothstep(0.003, 0.010, abs(w.y - sy)) : 0.0;   // only the top skin, not the underside
			w2.y -= c.r * cut_max * m * 0.8;
		}
	}
	if (cut_n > 1 && cut_gap > 0.0) {
		float best = 1e9;
		float side_d = 0.0;
		float by = 0.0;
		vec2 bperp = vec2(0.0);
		for (int i = 0; i < 23; i++) {
			if (i >= cut_n - 1) break;
			vec2 a = cut_pts[i].xz;
			vec2 ab = cut_pts[i + 1].xz - a;
			float l2 = max(dot(ab, ab), 1e-9);
			float t = clamp(dot(w.xz - a, ab) / l2, 0.0, 1.0);
			vec2 dv = w.xz - (a + ab * t);
			float dd = length(dv);
			if (dd < best) {
				best = dd;
				bperp = vec2(-ab.y, ab.x) * inversesqrt(l2);
				side_d = dot(dv, bperp);
				by = mix(cut_pts[i].y, cut_pts[i + 1].y, t);
			}
		}
		float sgn = clamp(side_d / 0.0035, -1.0, 1.0);
		float fall = exp(-best * best / (2.0 * 0.014 * 0.014));
		float vmask = smoothstep(by - cut_deep - 0.015, by - cut_deep + 0.004, w.y);
		w2.xz += bperp * sgn * cut_gap * fall * vmask;
	}
	VERTEX = (inverse(MODEL_MATRIX) * vec4(w2, 1.0)).xyz;
	wpos = w2;
}
float n(vec3 p) {
	return sin(p.x * 61.0) * sin(p.y * 53.0 + 1.3) * sin(p.z * 67.0 + 2.1);
}
void fragment() {
	float ndv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	// subtle mottled colour like real parenchyma (small lobular variation)
	float m = n(wpos) * 0.5 + 0.5;
	vec3 tissue = mix(base_color.rgb * 0.85, base_color.rgb * 1.15 + vec3(0.04, 0.01, 0.0), m);
	ALBEDO = tissue;
	ROUGHNESS = 0.32;          // wet, glossy capsule
	SPECULAR = 0.65;
	METALLIC = 0.0;
	BACKLIGHT = vec3(0.30, 0.07, 0.05);   // light scattering through thin tissue
	// a little more opaque at grazing angles (thicker-looking edge), see-through in the middle
	ALPHA = clamp(base_alpha + pow(1.0 - ndv, 2.5) * 0.25, 0.0, 0.9);
	if (cut_on > 0.5) {
		vec2 uv = (worig.xz - cut_rect.xy) / cut_rect.zw;
		if (uv.x > 0.0 && uv.x < 1.0 && uv.y > 0.0 && uv.y < 1.0) {
			vec2 c = texture(cut_map, uv).rg;
			float sy = cut_yrange.x + c.g * cut_yrange.y;
			float m = c.r > 0.0 ? 1.0 - smoothstep(0.003, 0.010, abs(worig.y - sy)) : 0.0;
			if (m > 0.5) {
				ALBEDO = mix(vec3(0.34, 0.01, 0.02), vec3(0.03, 0.0, 0.005), clamp(c.r * 2.5, 0.0, 1.0));   // wet cut face, darker deeper
				ROUGHNESS = 0.12;
				ALPHA = 1.0;
			}
		}
	}
}
"""

const RETICLE_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_test_disabled, cull_disabled;
uniform vec4 color : source_color = vec4(0.2, 1.0, 0.1, 1.0);
uniform float intensity = 1.6;
void vertex() {
	// billboard: always face the camera
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x);
	float pulse = 0.5 + 0.5 * sin(TIME * 3.0);
	float ring = smoothstep(0.035, 0.0, abs(r - (0.58 + 0.05 * pulse)));
	float ang = a + TIME * 0.9;
	float brackets = smoothstep(0.04, 0.0, abs(r - 0.9)) * step(0.72, abs(sin(ang * 2.0)));
	float t = fract(TIME * 0.6);
	float wave = smoothstep(0.04, 0.0, abs(r - t)) * (1.0 - t);
	float alpha = clamp(ring * 0.75 + brackets + wave * 0.8, 0.0, 1.0) * step(r, 1.0);
	ALBEDO = color.rgb * intensity;
	ALPHA = alpha;
}
"""

const TARGET_SHADER := """
shader_type spatial;
render_mode unshaded, depth_test_disabled, cull_back;
uniform vec4 color : source_color = vec4(0.2, 1.0, 0.1, 1.0);
uniform float buried = 0.0; // 0 = in front of the liver, 1 = deep inside it
void fragment() {
	// Fake lit sphere (light from upper left), so the target reads as a 3D ball, not a flat dot.
	vec3 N = normalize(NORMAL);
	vec3 V = normalize(VIEW);
	vec3 L = normalize(vec3(-0.45, 0.65, 0.6));
	float diff = max(dot(N, L), 0.0);
	float fres = pow(1.0 - max(dot(N, V), 0.0), 2.5);
	vec3 H = normalize(L + V);
	float spec = pow(max(dot(N, H), 0.0), 40.0);
	vec3 col = color.rgb * (0.28 + 0.85 * diff) + vec3(1.0) * spec * 0.9 + color.rgb * fres * 0.6;
	col *= mix(1.0, 0.75, buried); // deeper inside the liver = darker
	ALBEDO = col;
	ALPHA = 1.0;
}
"""

const STALK_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_test_disabled, cull_disabled;
uniform vec4 color : source_color = vec4(0.45, 0.95, 1.0, 1.0);
uniform float length_mm = 50.0;
void fragment() {
	// stripes every 10 mm: count them to read the depth
	float stripe = step(0.5, fract(UV.y * length_mm / 10.0));
	ALBEDO = color.rgb * (0.45 + 1.4 * stripe);
	ALPHA = 0.9;
}
"""

const MATRIX_GREEN := Color(0.55, 0.78, 1.0)   # (name kept) HUD border colour = cool ice-blue

# Main-menu page: Matrix code rain (full screen shader, no textures).
const MENU_RAIN_SHADER := """
shader_type canvas_item;
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
void fragment() {
	float asp = SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x;
	vec2 grid = vec2(46.0 * asp, 26.0);
	vec2 cell = floor(UV * grid);
	vec2 f = fract(UV * grid);
	float speed = 0.35 + hash(vec2(cell.x, 1.0)) * 0.9;
	float off = hash(vec2(cell.x, 7.0)) * 40.0;
	float head = fract(TIME * speed * 0.18 + off);
	float y = 1.0 - UV.y;
	float d = fract(head - y);                       // distance behind the head
	float tail = exp(-d * 6.0) * step(d, 0.85);
	float tick = floor(TIME * (2.0 + hash(cell) * 6.0));
	float g = hash(cell + tick);                     // changing glyph
	vec2 q = abs(f - 0.5);
	float glyph = step(0.5, hash(floor(f * 4.0) + cell + tick)) * step(q.x, 0.38) * step(q.y, 0.42);
	float bright = glyph * tail * (0.35 + 0.65 * g);
	float lead = glyph * smoothstep(0.03, 0.0, d);
	vec3 col = vec3(0.0, 0.02, 0.0) + vec3(0.1, 1.0, 0.35) * bright * 0.8 + vec3(0.8, 1.0, 0.9) * lead;
	COLOR = vec4(col, 1.0);
}
"""

# Dark space with stars for in-game (sky shader).
const STAR_SKY_SHADER := """
shader_type sky;
float hash(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.1, 0.2, 0.3));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}
void sky() {
	vec3 d = normalize(EYEDIR);
	float ang = TIME * 0.012;                       // the whole star field drifts slowly
	d.xz = mat2(vec2(cos(ang), sin(ang)), vec2(-sin(ang), cos(ang))) * d.xz;
	vec3 col = mix(vec3(0.004, 0.006, 0.014), vec3(0.012, 0.016, 0.034), clamp(d.y * 0.5 + 0.5, 0.0, 1.0));
	for (int layer = 0; layer < 3; layer++) {
		float scale = 55.0 + float(layer) * 45.0;
		vec3 p = d * scale;
		vec3 cell = floor(p);
		vec3 local = fract(p) - 0.5;
		float h = hash(cell + float(layer) * 19.0);
		float star = step(0.985 - float(layer) * 0.004, h);
		float dist = length(local);
		float tw = 0.65 + 0.35 * sin(TIME * (1.0 + h * 5.0) + h * 40.0);
		col += vec3(0.62, 0.64, 0.68) * star * smoothstep(0.28, 0.0, dist) * tw * (0.9 - float(layer) * 0.2);
	}
	COLOR = col;
}
"""

# Screen blur used for the "needle tip is exactly on the tumour" feedback (about 1 second).
const BLUR_SHADER := """
shader_type canvas_item;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float amount = 0.0;                 // 0..1, a quick whoosh
uniform vec2 centre = vec2(0.5, 0.5);       // screen position of the needle tip (0..1)
void fragment() {
	// radial "zoom" motion blur streaking toward the tip: a short whoosh, not a full-screen blur
	vec3 acc = vec3(0.0);
	for (int i = 0; i < 10; i++) {
		float k = float(i) / 9.0;
		vec2 uv = SCREEN_UV + (centre - SCREEN_UV) * amount * 0.065 * k;
		acc += texture(screen_tex, uv).rgb;
	}
	COLOR = vec4(acc / 10.0, 1.0);
}
"""

const VIGNETTE_SHADER := """
shader_type canvas_item;
void fragment() {
	vec2 uv = UV - 0.5;
	float d = length(uv * vec2(1.0, 0.85));
	float v = smoothstep(0.32, 0.85, d);
	float lines = step(2.0, mod(FRAGCOORD.y, 3.0)) * 0.025;
	COLOR = vec4(0.0, 0.0, 0.02, v * 0.5);
}
"""

const HUD_FONT: int = 10 # HUD text size; raise it if the text feels too small
var game: Node3D
var target_mat: ShaderMaterial
var stalk_pivot: Node3D
var stalk_mesh: MeshInstance3D
var stalk_mat: ShaderMaterial
var target_body_rid: RID
var hud_font: Font
var score_label: Label
var shown_score: float = 0.0
var last_score: int = 0
var target_reticle: MeshInstance3D
var aim_reticle: MeshInstance3D
var aim_reticle_mat: ShaderMaterial

func _ready() -> void:
	game = get_parent()
	call_deferred("_setup") # wait until the game has built the liver, target, arm and UI

func _setup() -> void:
	# vintage calculator / OCR look: OCR A Extended from Windows if present, else Consolas
	var ocr = "C:/Windows/Fonts/OCRAEXT.TTF"
	if FileAccess.file_exists(ocr):
		var ff = FontFile.new()
		ff.load_dynamic_font(ocr)
		hud_font = ff
	else:
		var sf = SystemFont.new()
		sf.font_names = PackedStringArray(["Consolas", "Lucida Console"])
		hud_font = sf
	_boost_environment()
	_matrix_room()
	_space_room()
	_realism()
	_holo_liver()
	_target_ball()
	_depth_stalk()
	_reticles()
	_vignette()
	_style_hud()

func _process(delta: float) -> void:
	_update_score(delta)
	_soft_tissue(delta)
	_tip_on_target(delta)
	_music(delta)
	_brief_update()
	_side_view_update()
	if menu_bg:
		menu_bg.visible = game.current_mode == game.GameMode.MENU
	_update_depth_visuals()
	# keep the Menu button right under the (taller) score box
	if game.hud_panel and game.menu_btn and game.hud_panel.visible:
		game.hud_panel.reset_size()
		game.menu_btn.position = Vector2(10, game.hud_panel.position.y + game.hud_panel.size.y + 6)
	# make the laser-dot reticle follow the dot's colour (green on target, red off)
	if aim_reticle_mat and game.laser_dot:
		var dm = game.laser_dot.material_override as StandardMaterial3D
		if dm:
			aim_reticle_mat.set_shader_parameter("color", dm.albedo_color)
	if target_reticle and game.target_sphere:
		target_reticle.visible = game.target_sphere.visible

func _boost_environment() -> void:
	var atmo = game.find_atmosphere_node()
	if atmo == null or atmo.env == null:
		return
	var e: Environment = atmo.env
	e.glow_enabled = true
	e.glow_intensity = 0.35
	e.glow_bloom = 0.04
	e.glow_hdr_threshold = 1.3
	e.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	e.adjustment_enabled = true
	e.adjustment_contrast = 1.08
	e.adjustment_saturation = 1.08
	e.volumetric_fog_enabled = false
	e.ssao_enabled = true
	e.ssao_intensity = 2.5
	e.tonemap_exposure = 1.0
	e.volumetric_fog_length = 10.0

func _holo_liver() -> void:
	if game.liver_mesh == null:
		return
	var sh = Shader.new()
	sh.code = HOLO_LIVER_SHADER
	var mat = ShaderMaterial.new()
	mat.shader = sh
	mat.render_priority = 0
	game.liver_mesh.material_override = mat
	liver_mat = mat

func _target_ball() -> void:
	if game.target_sphere == null:
		return
	var sh = Shader.new()
	sh.code = TARGET_SHADER
	target_mat = ShaderMaterial.new()
	target_mat.shader = sh
	target_mat.render_priority = 10
	game.target_sphere.material_override = target_mat
	for c in game.target_sphere.get_children():
		if c is StaticBody3D:
			target_body_rid = c.get_rid()

# A striped rod from the laser hit point on the liver surface down to the target.
# Its length is the depth; each stripe is 10 mm.
func _depth_stalk() -> void:
	stalk_pivot = Node3D.new()
	stalk_pivot.visible = false
	add_child(stalk_pivot)
	stalk_mesh = MeshInstance3D.new()
	var cyl = CylinderMesh.new()
	cyl.top_radius = 0.0007
	cyl.bottom_radius = 0.0007
	cyl.height = 0.05
	stalk_mesh.mesh = cyl
	stalk_mesh.rotation_degrees.x = 90.0 # cylinder axis (Y) now points along Z
	var sh = Shader.new()
	sh.code = STALK_SHADER
	stalk_mat = ShaderMaterial.new()
	stalk_mat.shader = sh
	stalk_mat.render_priority = 9
	stalk_mesh.material_override = stalk_mat
	stalk_pivot.add_child(stalk_mesh)

func _update_depth_visuals() -> void:
	var probe_on = game.current_mode == 1 and not game.game_over and game.target_sphere.visible and game.guided_mode # 1 = PROBE; aids only in the tutorial
	# 1) how buried is the target behind the liver, seen from the camera?
	if target_mat and not probe_on:
		target_mat.set_shader_parameter("buried", 0.0)
	if target_mat and probe_on:
		var cam_pos = game.camera.global_position
		var tpos = game.target_sphere.global_position
		var q = PhysicsRayQueryParameters3D.create(cam_pos, tpos)
		if target_body_rid.is_valid():
			q.exclude = [target_body_rid]
		var hit = game.get_world_3d().direct_space_state.intersect_ray(q)
		var buried = 0.0
		if hit:
			buried = clamp(hit.position.distance_to(tpos) / 0.12, 0.0, 1.0)
		target_mat.set_shader_parameter("buried", buried)
	# 2) depth rod from the laser hit point to the target
	if stalk_pivot == null:
		return
	var show_rod = probe_on and game.has_aim_hit
	if show_rod:
		var a: Vector3 = game.last_hit_pos
		var b: Vector3 = game.target_sphere.global_position
		var len = a.distance_to(b)
		var depth = (b - game.last_ray_from).dot(game.last_ray_dir) - (a - game.last_ray_from).dot(game.last_ray_dir)
		show_rod = depth > 0.002 and len > 0.004
		if show_rod:
			stalk_pivot.global_position = a
			var dir = (b - a).normalized()
			var up = Vector3.UP if abs(dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
			stalk_pivot.look_at(b, up)
			var z = game.zoom_target_scale
			var cyl = stalk_mesh.mesh as CylinderMesh
			cyl.height = len
			cyl.top_radius = 0.0016 * max(z, 0.5)
			cyl.bottom_radius = 0.0016 * max(z, 0.5)
			stalk_mesh.position = Vector3(0, 0, -len * 0.5)
			stalk_mat.set_shader_parameter("length_mm", len * 1000.0)
	stalk_pivot.visible = show_rod

func _make_reticle(size: float, col: Color) -> MeshInstance3D:
	var mi = MeshInstance3D.new()
	var quad = QuadMesh.new()
	quad.size = Vector2(size, size)
	mi.mesh = quad
	var sh = Shader.new()
	sh.code = RETICLE_SHADER
	var mat = ShaderMaterial.new()
	mat.shader = sh
	mat.render_priority = 11
	mat.set_shader_parameter("color", col)
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi

func _reticles() -> void:
	if game.target_sphere:
		target_reticle = _make_reticle(0.07, Color(0.25, 1.0, 0.15))
		game.target_sphere.add_child(target_reticle)
	if game.laser_dot:
		aim_reticle = _make_reticle(0.032, Color(0.3, 0.95, 1.0))
		aim_reticle_mat = aim_reticle.material_override
		game.laser_dot.add_child(aim_reticle)

func _dust() -> void:
	var p = CPUParticles3D.new()
	p.amount = 140
	p.lifetime = 12.0
	p.preprocess = 12.0
	p.local_coords = false
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(0.40, 0.22, 0.40)
	p.direction = Vector3.UP
	p.spread = 180.0
	p.gravity = Vector3.ZERO
	p.initial_velocity_min = 0.002
	p.initial_velocity_max = 0.010
	p.position = Vector3(0, 0.06, 0)
	var sphere = SphereMesh.new()
	sphere.radius = 0.0009
	sphere.height = 0.0018
	sphere.radial_segments = 6
	sphere.rings = 3
	var m = StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(0.3, 1.0, 0.5, 0.5)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sphere.material = m
	p.mesh = sphere
	add_child(p)

func _vignette() -> void:
	var layer = CanvasLayer.new()
	layer.layer = 0 # under the HUD
	add_child(layer)
	var rect = ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh = Shader.new()
	sh.code = VIGNETTE_SHADER
	var mat = ShaderMaterial.new()
	mat.shader = sh
	rect.material = mat
	layer.add_child(rect)

func _neon_box(alpha: float, glow: bool) -> StyleBoxFlat:
	var sb = StyleBoxFlat.new()
	sb.bg_color = Color(0.02, 0.04, 0.09, alpha)
	sb.border_color = MATRIX_GREEN
	sb.set_border_width_all(1)
	sb.border_width_left = 4
	sb.set_corner_radius_all(4)
	sb.set_content_margin_all(8)
	if glow:
		sb.shadow_color = Color(0.4, 0.65, 1.0, 0.30)
		sb.shadow_size = 14
	return sb

func _style_hud() -> void:
	var th = Theme.new()
	th.default_font = hud_font
	th.set_color("font_color", "Label", Color(0.80, 0.90, 1.0))
	th.set_color("font_outline_color", "Label", Color(0, 0, 0, 0.9))
	th.set_constant("outline_size", "Label", 4)
	for state in ["normal", "hover", "pressed", "focus"]:
		var sb = StyleBoxFlat.new()
		sb.set_corner_radius_all(4)
		sb.set_border_width_all(1)
		sb.border_color = MATRIX_GREEN
		sb.set_content_margin_all(8)
		match state:
			"normal":
				sb.bg_color = Color(0.04, 0.07, 0.14, 0.92)
			"hover":
				sb.bg_color = Color(0.26, 0.07, 0.24, 0.95)
				sb.border_color = Color(1.0, 0.35, 0.78)
				sb.shadow_color = Color(1.0, 0.35, 0.78, 0.40)
				sb.shadow_size = 8
			"pressed":
				sb.bg_color = Color(0.50, 0.11, 0.42, 1.0)
			"focus":
				sb.bg_color = Color(0.04, 0.07, 0.14, 0.92)
				sb.border_color = Color(1.0, 0.85, 0.3)
		th.set_stylebox(state, "Button", sb)
	# Smaller HUD text (the UI scales up on big windows, so 16 looked huge).
	th.set_font_size("font_size", "Label", HUD_FONT)
	th.set_font_size("font_size", "Button", HUD_FONT)
	th.set_color("font_color", "Button", Color(0.85, 0.93, 1.0))
	th.set_color("font_hover_color", "Button", Color(1, 1, 1))
	if game.menu_panel:
		game.menu_panel.theme = th
		game.menu_panel.add_theme_stylebox_override("panel", _neon_box(0.9, true))
	if game.hud_panel:
		game.hud_panel.theme = th
		game.hud_panel.add_theme_stylebox_override("panel", _neon_box(0.78, false))
	if game.settings_panel:
		game.settings_panel.theme = th
		game.settings_panel.add_theme_stylebox_override("panel", _neon_box(0.92, true))
	_layout_hud(th)
	if game.depth_label:
		game.depth_label.add_theme_color_override("font_color", Color(0.70, 0.88, 1.0))
	for l in [game.depth_label, game.precision_label, game.menu_btn, game.label]:
		if l:
			l.theme = th
			if l is Label:
				l.add_theme_font_size_override("font_size", HUD_FONT)
	if game.menu_btn:
		game.menu_btn.add_theme_font_size_override("font_size", HUD_FONT)

# Left: one small box with round / score / status. Right: one small box with the extra
# readouts (depth, miss, pass limit, views, precision mode).
var info_panel: PanelContainer

func _layout_hud(th: Theme) -> void:
	# Score gets its own big magenta readout above the status text (left box).
	if game.hud_panel and game.label:
		game.hud_panel.remove_child(game.label)
		var vb = VBoxContainer.new()
		vb.add_theme_constant_override("separation", 2)
		game.hud_panel.add_child(vb)
		score_label = Label.new()
		score_label.add_theme_font_override("font", hud_font)
		score_label.add_theme_font_size_override("font_size", 24)
		score_label.add_theme_color_override("font_color", Color(1.0, 0.35, 0.78))
		score_label.add_theme_color_override("font_outline_color", Color(0.3, 0.0, 0.2, 0.95))
		score_label.add_theme_constant_override("outline_size", 6)
		score_label.text = "SCORE 0000"
		vb.add_child(score_label)
		vb.add_child(game.label)
	if game.hud_panel and game.label:
		game.hud_panel.position = Vector2(10, 10)
		game.label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		game.label.custom_minimum_size = Vector2(230, 0)
		game.label.add_theme_font_size_override("font_size", HUD_FONT)
	# right-hand info panel
	info_panel = PanelContainer.new()
	info_panel.theme = th
	info_panel.add_theme_stylebox_override("panel", _neon_box(0.78, false))
	info_panel.anchor_left = 1.0
	info_panel.anchor_right = 1.0
	info_panel.offset_left = -250
	info_panel.offset_right = -10
	info_panel.offset_top = 10
	info_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	info_panel.visible = false
	game.canvas.add_child(info_panel)
	var box = VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	info_panel.add_child(box)
	for l in [game.precision_label, game.depth_label]:
		if l == null:
			continue
		l.get_parent().remove_child(l)
		box.add_child(l)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size = Vector2(225, 0)
		l.add_theme_font_size_override("font_size", HUD_FONT)
		l.visibility_changed.connect(_update_info_panel)
	if game.precision_label:
		game.precision_label.add_theme_font_size_override("font_size", HUD_FONT)
	_update_info_panel()

func _update_info_panel() -> void:
	if info_panel == null:
		return
	var any_visible = false
	for l in [game.precision_label, game.depth_label]:
		if l and l.visible:
			any_visible = true
	info_panel.visible = any_visible

# Score counts up and pops when you gain points.
func _update_score(delta: float) -> void:
	if score_label == null:
		return
	var target = game.total_score
	if target < shown_score:
		shown_score = float(target) # new run: reset instantly
	else:
		shown_score = move_toward(shown_score, float(target), max(60.0, (target - shown_score) * 3.0) * delta)
	score_label.text = "SCORE %04d" % int(round(shown_score))
	if target > last_score:
		score_label.pivot_offset = score_label.size * 0.5
		var tw = create_tween()
		tw.tween_property(score_label, "scale", Vector2(1.25, 1.25), 0.12)
		tw.tween_property(score_label, "scale", Vector2.ONE, 0.25)
	last_score = target

# Spark burst + floating "+points" text where you hit (game-feel feedback).
func hit_effect(pos: Vector3, points: int, show_text: bool = true) -> void:
	var good = points > 0
	var col = Color(0.3, 1.0, 0.4) if good else Color(1.0, 0.35, 0.3)
	var z = game.zoom_target_scale
	var sparks = CPUParticles3D.new()
	sparks.one_shot = true
	sparks.emitting = true
	sparks.amount = 28 if good else 10
	sparks.lifetime = 0.7
	sparks.explosiveness = 1.0
	sparks.direction = Vector3.UP
	sparks.spread = 180.0
	sparks.gravity = Vector3(0, -0.25, 0)
	sparks.initial_velocity_min = 0.05 * z
	sparks.initial_velocity_max = 0.16 * z
	var m = SphereMesh.new()
	m.radius = 0.0015 * z
	m.height = 0.003 * z
	var mat = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = col
	mat.no_depth_test = true
	m.material = mat
	sparks.mesh = m
	sparks.position = pos
	add_child(sparks)
	get_tree().create_timer(1.2).timeout.connect(sparks.queue_free)

	if not show_text:
		return
	var txt = Label3D.new()
	txt.text = ("+%d" % points) if good else "MISS"
	txt.font = hud_font
	txt.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	txt.no_depth_test = true
	txt.pixel_size = 0.0006 * z
	txt.font_size = 64
	txt.outline_size = 12
	txt.modulate = col
	txt.position = pos + Vector3(0, 0.02 * z, 0)
	add_child(txt)
	var tw = create_tween()
	tw.set_parallel(true)
	tw.tween_property(txt, "position:y", txt.position.y + 0.05 * z, 0.9)
	tw.tween_property(txt, "modulate:a", 0.0, 0.9)
	tw.chain().tween_callback(txt.queue_free)

# Menu page = Matrix code rain (full screen). In game = dark space with stars, no room, no table.
# --- soft tissue: damped spring (x'' = -k(x - target) - c x') drives the dent depth ---
const TISSUE_K := 700.0          # stiffness  -> wobble frequency  w = sqrt(k) ~ 26 rad/s
const TISSUE_C := 16.0           # damping    -> zeta = c / (2 sqrt(k)) ~ 0.17 (a few visible wobbles)
var liver_mat: ShaderMaterial
var dent_x: float = 0.0
var dent_v: float = 0.0
var punctured: bool = false
var was_inserting: bool = false
var prev_depth: float = 0.0

func _soft_tissue(delta: float) -> void:
	if liver_mat == null:
		return
	var target := 0.0
	if game.is_inserting:
		if not was_inserting:
			prev_depth = game.insert_depth
			punctured = false
			dent_x = 0.0
			dent_v = 0.0
			liver_mat.set_shader_parameter("contact_pos", game.insert_origin + game.insert_dir * game.NEEDLE_AIR_GAP)
			liver_mat.set_shader_parameter("push_dir", game.insert_dir)
		if not punctured:
			dent_x = clamp(game.needle_inside_depth(), 0.0, game.NEEDLE_PUNCTURE)   # the surface tents with the needle tip
			dent_v = 0.0
			if game.needle_inside_depth() >= game.NEEDLE_PUNCTURE:
				punctured = true                                 # pop: the capsule gives way, the tissue springs back
		else:
			# the needle is INSIDE: every W / S push makes the liver react (drag + a little bounce), not only the first stab
			var motion = (game.insert_depth - prev_depth) / max(delta, 0.001)      # m/s, + deeper / - back
			target = 0.002 + clamp(motion * 0.1, -0.004, 0.004)
			if absf(motion) > 0.002:
				target += 0.0007 * sin(Time.get_ticks_msec() * 0.018)          # small bounce while the needle moves
			liver_mat.set_shader_parameter("sigma", 0.04 + 0.3 * max(game.needle_inside_depth(), 0.0))
		prev_depth = game.insert_depth
	was_inserting = game.is_inserting
	if not (game.is_inserting and not punctured):
		var steps = 4
		var dt = min(delta, 0.033) / steps
		for i in steps:
			dent_v += (-TISSUE_K * (dent_x - target) - TISSUE_C * dent_v) * dt
			dent_x += dent_v * dt
	liver_mat.set_shader_parameter("dent", dent_x)

# Small label next to the needle tip: ABOVE LIVER / TOUCHING TISSUE / INSIDE LIVER n mm
var needle_badge: Label

func _needle_badge() -> void:
	if needle_badge == null:
		needle_badge = Label.new()
		needle_badge.add_theme_font_size_override("font_size", HUD_FONT + 2)
		needle_badge.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
		needle_badge.add_theme_constant_override("outline_size", 5)
		game.canvas.add_child(needle_badge)
	var show = game.needle_pivot != null and game.needle_pivot.visible and game.current_mode != game.GameMode.MENU
	needle_badge.visible = show
	if not show:
		return
	var st = game.needle_state()
	var inside_mm = max(game.needle_inside_depth(), 0.0) * 1000.0
	if st == 0:
		needle_badge.text = "ABOVE LIVER"
		needle_badge.add_theme_color_override("font_color", Color(0.45, 0.95, 1.0))
	elif st == 1:
		needle_badge.text = "TOUCHING TISSUE"
		needle_badge.add_theme_color_override("font_color", Color(1.0, 0.75, 0.15))
	else:
		needle_badge.text = "INSIDE LIVER  %.0f mm" % inside_mm
		needle_badge.add_theme_color_override("font_color", Color(1.0, 0.35, 0.28))
	needle_badge.position = game.camera.unproject_position(game.insert_tip.global_position) + Vector2(22, -30)

# --- side-view inset: a second camera looking at the needle from the side, so you can SEE how deep it is ---
# (a 2D screen shows only one side at a time; the inset is the 'second angle'). V toggles it; on by default in the tutorial.
var side_box: SubViewportContainer
var side_cam: Camera3D
var side_on: bool = false
var side_user_set: bool = false

func _side_view_build() -> void:
	side_box = SubViewportContainer.new()
	side_box.stretch = true
	side_box.custom_minimum_size = Vector2(300, 220)
	side_box.size = Vector2(300, 220)
	side_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var vp = SubViewport.new()
	vp.size = Vector2i(300, 220)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	side_box.add_child(vp)
	side_cam = Camera3D.new()
	side_cam.fov = 40.0
	side_cam.near = 0.02
	vp.add_child(side_cam)
	var frame = Panel.new()
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_theme_stylebox_override("panel", _neon_box(0.0, true))
	side_box.add_child(frame)
	var cap = Label.new()
	cap.text = "SIDE VIEW  [V]"
	cap.position = Vector2(8, 4)
	cap.add_theme_font_size_override("font_size", HUD_FONT)
	side_box.add_child(cap)
	game.canvas.add_child(side_box)

func _side_view_update() -> void:
	if side_box == null:
		_side_view_build()
	if not side_user_set:
		side_on = game.guided_mode          # tutorial: on, main game: off (press V to turn it on)
	var show = side_on and game.current_mode == game.GameMode.PROBE and game.needle_pivot != null and game.needle_pivot.visible
	side_box.visible = show
	if not show:
		return
	var vsize = game.get_viewport().get_visible_rect().size
	side_box.position = Vector2(12, vsize.y - 232)
	# look at the needle from the side: horizontal direction perpendicular to the needle axis
	var axis: Vector3 = game.insert_dir if game.is_inserting else game.needle_axis_for(game.last_ray_dir)
	var side = axis.cross(Vector3.UP)
	if side.length() < 0.05:
		side = Vector3.RIGHT
	side = side.normalized()
	var entry: Vector3 = game.insert_origin + axis * game.NEEDLE_AIR_GAP if game.is_inserting else game.needle_entry_point(axis)
	var centre = entry + axis * 0.04
	side_cam.global_position = centre + side * 0.26 + Vector3(0, 0.02, 0)
	side_cam.look_at(centre, Vector3.UP)

# --- feedback when the NEEDLE TIP (not the mouse cursor) is inside the tumour target: ~1 s blur + shake + gamepad rumble ---
var blur_rect: ColorRect
var blur_mat: ShaderMaterial
var blur_t: float = 0.0
var tip_was_on: bool = false
var tip_cooldown: float = 0.0

func _tip_on_target(delta: float) -> void:
	if blur_rect == null:
		var layer = CanvasLayer.new()
		layer.layer = 0
		add_child(layer)
		blur_rect = ColorRect.new()
		blur_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
		blur_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var sh = Shader.new()
		sh.code = BLUR_SHADER
		blur_mat = ShaderMaterial.new()
		blur_mat.shader = sh
		blur_rect.material = blur_mat
		blur_rect.visible = false
		layer.add_child(blur_rect)
	tip_cooldown = max(tip_cooldown - delta, 0.0)
	var on = false
	if game.is_inserting and game.target_sphere and game.target_sphere.visible:
		var tip = game.insert_origin + game.insert_dir * game.insert_depth
		on = tip.distance_to(game.target_sphere.global_position) < 0.009 * game.target_scale_total()
	if on and not tip_was_on and tip_cooldown <= 0.0:
		tip_cooldown = 1.5
		blur_t = 1.0                      # start the one-second whoosh
		for id in Input.get_connected_joypads():
			Input.start_joy_vibration(id, 0.5, 0.9, 0.35)     # haptics on a gamepad (mouse has none)
	tip_was_on = on
	# ONE quick motion-blur whoosh (~1 s) at the moment the tip touches the target; it does NOT hold
	if blur_t > 0.0:
		blur_t = max(blur_t - delta, 0.0)
		var amt = smoothstep(0.0, 0.08, 1.0 - blur_t) * pow(blur_t, 1.6)      # fast rise, quick fade
		var vp = game.get_viewport().get_visible_rect().size
		var tip = game.insert_origin + game.insert_dir * game.insert_depth
		var sp = game.camera.unproject_position(tip) / vp
		blur_mat.set_shader_parameter("amount", amt)
		blur_mat.set_shader_parameter("centre", sp)
		blur_rect.visible = true
	elif blur_rect.visible:
		blur_rect.visible = false

# --- top-right brief after the last round: points, precision trend, difficulty per round ---
var brief_panel: PanelContainer
var brief_text: RichTextLabel
var brief_key: int = -1

func _brief_update() -> void:
	if brief_panel == null:
		brief_panel = PanelContainer.new()
		brief_panel.add_theme_stylebox_override("panel", _neon_box(0.85, true))
		brief_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		brief_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		brief_panel.offset_right = -12
		brief_panel.offset_top = 12
		brief_panel.custom_minimum_size = Vector2(330, 0)
		brief_text = RichTextLabel.new()
		brief_text.bbcode_enabled = true
		brief_text.fit_content = true
		brief_text.scroll_active = false
		brief_text.add_theme_font_size_override("normal_font_size", HUD_FONT + 1)
		brief_text.add_theme_font_size_override("bold_font_size", HUD_FONT + 3)
		brief_panel.add_child(brief_text)
		game.canvas.add_child(brief_panel)
		brief_panel.visible = false
	var show = game.game_over and game.current_mode == game.GameMode.PROBE and game.stab_log.size() > 0
	brief_panel.visible = show
	if not show:
		brief_key = -1
		return
	var key = game.stab_log.size() * 100000 + game.total_score
	if key == brief_key:
		return
	brief_key = key
	var good = "[color=#40ff70]"
	var bad = "[color=#ff5040]"
	var txt = "[b]ROUND REPORT[/b]\n"
	txt += "round  error     pts   ball  pass  trend\n"
	var prev = -1.0
	var errs = []
	for e in game.stab_log:
		var err: float = e["error"]
		errs.append(err)
		var trend = "  --"
		if prev >= 0.0:
			trend = (good + "better[/color]") if err < prev else (bad + "worse[/color]")
		txt += "R%d   %6.1f mm  %3d   %3d%%  %4.1f  %s\n" % [e["round"], err, e["points"], int(float(e["size"]) * 100.0), e["pass_mm"], trend]
		prev = err
	var half = int(errs.size() / 2)
	var first = 0.0
	var last = 0.0
	for i in half:
		first += errs[i]
		last += errs[errs.size() - 1 - i]
	var verdict = "STEADY"
	if half > 0:
		first /= half
		last /= half
		if last < first * 0.9:
			verdict = good + "PRECISION IMPROVED[/color]"
		elif last > first * 1.1:
			verdict = bad + "PRECISION DECLINED[/color]"
	var sum = 0.0
	for x in errs:
		sum += x
	txt += "\n%s\nTotal %d pts | avg error %.1f mm\nEvery round the ball is smaller and the pass distance tighter." % [verdict, game.total_score, sum / errs.size()]
	brief_text.text = txt
	# keep clear of the info box in the tutorial
	brief_panel.offset_top = 170 if (info_panel and info_panel.visible) else 12

# Realism pass: a soft key light with shadows + a dim rim light, SSAO (set in _boost_environment).
func _realism() -> void:
	var key = DirectionalLight3D.new()
	key.light_color = Color(1.0, 0.95, 0.90)
	key.light_energy = 1.0
	key.rotation_degrees = Vector3(-48.0, -35.0, 0.0)
	key.shadow_enabled = true
	key.shadow_blur = 1.8
	key.directional_shadow_max_distance = 2.0
	game.add_child(key)
	var rim = DirectionalLight3D.new()
	rim.light_color = Color(0.55, 0.65, 0.9)
	rim.light_energy = 0.35
	rim.rotation_degrees = Vector3(-20.0, 150.0, 0.0)
	game.add_child(rim)

# --- music: main menu = the Matrix-style track made for it; in the game = the game's own track (atmosphere's bgm) ---
var menu_music: AudioStreamPlayer
var menu_vol: float = 0.0

func _music(delta: float) -> void:
	if menu_music == null:
		menu_music = AudioStreamPlayer.new()
		var path = "res://audio/matrix_menu_bgm.wav"
		if ResourceLoader.exists(path):
			var st = load(path)
			if st is AudioStreamWAV:
				st.loop_mode = AudioStreamWAV.LOOP_FORWARD
				st.loop_begin = 0
				st.loop_end = int(st.get_length() * st.mix_rate)
			menu_music.stream = st
		menu_music.volume_db = -80.0
		add_child(menu_music)
	if menu_music.stream == null:
		return
	var in_menu = true      # 2026-12-29: the acid-303 menu track now plays in the game too (the game's own bgm stays paused)
	menu_vol = move_toward(menu_vol, 1.0 if in_menu else 0.0, delta / 0.8)     # 0.8 s cross-fade
	menu_music.volume_db = linear_to_db(max(menu_vol * game.saved_volume, 0.0001)) + 6.0     # follows the Music Volume slider (0 = silent)
	if menu_vol > 0.001 and not menu_music.playing:
		menu_music.play()
	elif menu_vol <= 0.001 and menu_music.playing:
		menu_music.stop()
	# the game's own track plays only inside the game
	var atmo = game.find_atmosphere_node()
	if atmo and atmo.audio_player:
		atmo.audio_player.stream_paused = in_menu

var menu_bg: CanvasLayer
var room_hidden: bool = false

func _matrix_room() -> void:
	menu_bg = CanvasLayer.new()
	menu_bg.layer = 0
	add_child(menu_bg)
	var rect = ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh = Shader.new()
	sh.code = MENU_RAIN_SHADER
	var mat = ShaderMaterial.new()
	mat.shader = sh
	rect.material = mat
	menu_bg.add_child(rect)
	# the vignette keeps working above it; make sure the menu page is below the HUD layer (layer 1)

func _space_room() -> void:
	var atmo = game.find_atmosphere_node()
	if atmo == null:
		return
	# no walls / floor / ceiling / table / pedestal: hide every mesh the Atmosphere built
	for c in atmo.get_children():
		if c is MeshInstance3D:
			c.visible = false
	if atmo.table_light:
		atmo.table_light.visible = false
	# starry sky
	var sky_sh = Shader.new()
	sky_sh.code = STAR_SKY_SHADER
	var sky_mat = ShaderMaterial.new()
	sky_mat.shader = sky_sh
	var env = atmo.env
	if env and env.sky:
		env.sky.sky_material = sky_mat
		env.background_mode = Environment.BG_SKY
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = Color(0.45, 0.52, 0.70)
		env.ambient_light_energy = 0.55
		env.volumetric_fog_enabled = false
	room_hidden = true

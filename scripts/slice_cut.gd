extends Node3D
# Task 2 (Slice Resection): follow a CUT GUIDE drawn on the liver's outer surface with a SCALPEL.
#   mouse        = where the blade is (x/y on the liver)
#   LEFT-CLICK   = hold and drag to cut along the guide line
#   W / S        = left hand: cut deeper / shallower (Ctrl = fine). The guide shows how deep it wants you to be.
# Score = how far your cut strays from the guide line (sideways error, mm) + how far your depth is from the guide depth.
# Everything is built from code (no .tscn edits).

const DEPTH_MAX := 0.040           # deepest possible cut (m)
const DEPTH_SPEED := 0.020         # m/s while W is held
const DEPTH_SPEED_FINE := 0.006    # with Ctrl
const SAMPLE_GAP := 0.0015         # a cut sample every 1.5 mm of travel
const HOVER_AIR := 0.008           # blade hovers this far above the surface when not cutting
const MAX_SHADER_PTS := 24
const MIN_COVERAGE := 0.6          # you must cut at least 60 % of the guide, else "too short"

var game: Node3D
var guide: PackedVector3Array = PackedVector3Array()      # points on the liver's outer surface
var guide_depth: PackedFloat32Array = PackedFloat32Array() # wanted cut depth at each guide point (m)
var cut: Array = []                                       # recorded samples: {pos, depth, lat, dep_err, u}
var cutting := false
var cut_depth := 0.0
var lock_until_ms := 0
var last_sample := Vector3.ZERO

var guide_line: Node3D
var guide_curtain: MeshInstance3D
var guide_outline: Node3D
var blade: MeshInstance3D
var cut_groove: Node3D
var cut_face: MeshInstance3D
var drawn_fwd := Vector3.ZERO

func _ready() -> void:
	game = get_parent()
	top_level = true

# ------------------------------------------------------------------ guide ---------------------------------------
# Task 2 starts zoomed in on the liver from a high angle, so the guide and the groove are big and the arms small.
# (you can still orbit / zoom afterwards)
func _frame_camera() -> void:
	var liver: MeshInstance3D = game.liver_mesh
	if liver == null:
		return
	game.zoom_focus = liver.global_transform * liver.get_aabb().get_center()
	game.distance = 0.30
	game.set_camera_view(0.0, -62.0)

func new_round(round_no: int) -> void:
	if round_no == 1:
		_frame_camera()
	clear_cut()
	cut_depth = 0.0
	cutting = false
	lock_until_ms = 0
	_build_guide(round_no)
	_draw_guide()

# Each round: longer / more curved path and a deeper, changing depth profile.
func _build_guide(round_no: int) -> void:
	guide = PackedVector3Array()
	guide_depth = PackedFloat32Array()
	var liver: MeshInstance3D = game.liver_mesh
	if liver == null:
		return
	var box: AABB = liver.global_transform * liver.get_aabb()
	var space = game.get_world_3d().direct_space_state
	var ri = clampi(round_no - 1, 0, 2)
	var amp = [0.0, 0.10, 0.17][ri]            # sideways swing (fraction of the short side)
	var periods = [0.0, 0.5, 1.0][ri]
	var along_x = true      # the line runs left-right on screen (the camera looks along -Z), so it is seen side-on, not end-on
	# the path is drawn in SCREEN space over the liver and then dropped onto the surface with camera rays,
	# so the guide lies exactly where your cursor will hit the liver (no hidden parts behind the front bulge)
	var cam: Camera3D = game.camera
	var lo = Vector2(1e9, 1e9)
	var hi = Vector2(-1e9, -1e9)
	for cx in [box.position.x, box.end.x]:
		for cy in [box.position.y, box.end.y]:
			for cz in [box.position.z, box.end.z]:
				var sp = cam.unproject_position(Vector3(cx, cy, cz))
				lo = lo.min(sp)
				hi = hi.max(sp)
	var best: PackedVector3Array = PackedVector3Array()
	var best_miss = 9999
	for attempt in 9:
		var shift = [0.0, 0.04, -0.04, 0.08, -0.08, 0.12, -0.12, 0.16, -0.16][attempt]
		var pts = PackedVector3Array()
		var miss = 0
		for i in 48:
			var u = i / 47.0
			var f = Vector2(0.5 + (u - 0.5) * 0.50, 0.5 + shift + amp * sin(u * TAU * periods))
			var scr = lo + (hi - lo) * f
			var from = cam.project_ray_origin(scr)
			var r = space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + cam.project_ray_normal(scr) * 3.0))
			if r and r.position.y >= -0.085:
				pts.append(r.position)
			else:
				miss += 1
		if miss < best_miss:
			best_miss = miss
			best = pts
		if miss == 0:
			break
	guide = best
	var n = guide.size()
	for i in n:
		var u = i / float(max(n - 1, 1))
		var d := 0.008
		if ri == 1:
			d = lerpf(0.006, 0.016, u)
		elif ri == 2:
			d = 0.010 + 0.016 * sin(u * PI)
		guide_depth.append(d)

func _draw_guide() -> void:
	drawn_fwd = -game.camera.global_transform.basis.z
	for m in [guide_line, guide_curtain, guide_outline]:
		if m and is_instance_valid(m):
			m.queue_free()
	guide_line = null
	guide_curtain = null
	guide_outline = null
	var n = guide.size()
	if n < 3:
		return
	# the guide is a "road": two bright lime rails (dark outline) 2.4 mm either side of the centre line, so the cut
	# itself, a thin groove right on the centre line, stays visible between them
	var vo = PackedVector3Array()
	var co = PackedColorArray()
	var v = PackedVector3Array()
	var c = PackedColorArray()
	var strips_o: Array = []
	var strips_l: Array = []
	for sg in [-1.0, 1.0]:
		var o1 = PackedVector3Array()
		var c1 = PackedColorArray()
		var l1 = PackedVector3Array()
		var c2 = PackedColorArray()
		for i in n:
			var side = _side_at(guide, i)
			var ctr = guide[i] + side * 0.0024 * sg + Vector3.UP * 0.0008
			o1.append(ctr - side * 0.0016)
			o1.append(ctr + side * 0.0016)
			c1.append(Color(0.0, 0.0, 0.0, 0.85))
			c1.append(Color(0.0, 0.0, 0.0, 0.85))
			l1.append(ctr - side * 0.0009)
			l1.append(ctr + side * 0.0009)
			c2.append(Color(0.62, 1.0, 0.05, 1.0))
			c2.append(Color(0.62, 1.0, 0.05, 1.0))
		strips_o.append([o1, c1])
		strips_l.append([l1, c2])
	guide_outline = Node3D.new()
	guide_line = Node3D.new()
	for st in strips_o:
		var m = _mesh_from_strip(st[0], st[1], true)
		m.material_override.render_priority = 9
		guide_outline.add_child(m)
	for st in strips_l:
		var m = _mesh_from_strip(st[0], st[1], true)
		m.material_override.render_priority = 10
		guide_line.add_child(m)
	add_child(guide_outline)
	add_child(guide_line)
	# curtain hanging under the line down to the wanted depth: the "how deep" indication
	var v2 = PackedVector3Array()
	var c2 = PackedColorArray()
	for i in n:
		v2.append(guide[i])
		v2.append(guide[i] + Vector3.DOWN * guide_depth[i])
		var cc = _depth_colour(guide_depth[i], 0.55)
		c2.append(cc)
		c2.append(Color(cc.r, cc.g, cc.b, 0.12))
	guide_curtain = _mesh_from_strip(v2, c2, false)
	add_child(guide_curtain)

func _depth_colour(d: float, alpha: float) -> Color:
	var t = clamp((d - 0.006) / 0.020, 0.0, 1.0)
	var col = Color(0.15, 0.95, 1.0).lerp(Color(1.0, 0.25, 0.85), t)
	return Color(col.r, col.g, col.b, alpha)

# sideways direction of a ribbon: perpendicular to the path AND to the view, so the band always faces the camera
# (a flat band on a surface seen at a low angle would be squashed to a hair line)
func _side_at(pts: PackedVector3Array, i: int) -> Vector3:
	var a = pts[max(i - 1, 0)]
	var b = pts[min(i + 1, pts.size() - 1)]
	var t = (b - a)
	if t.length() < 0.00001:
		return Vector3.RIGHT
	var fwd = -game.camera.global_transform.basis.z
	var sd = t.normalized().cross(fwd)
	if sd.length() < 0.05:
		sd = t.normalized().cross(Vector3.UP)
	return sd.normalized()

func _mesh_from_strip(verts: PackedVector3Array, cols: PackedColorArray, no_depth: bool) -> MeshInstance3D:
	var arr = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_COLOR] = cols
	var m = ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLE_STRIP, arr)
	var mat = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = no_depth
	mat.render_priority = 6
	var mi = MeshInstance3D.new()
	mi.mesh = m
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi

# nearest point of the guide to p: {d (m), idx (float, along the guide), depth (m), tangent}
func nearest(p: Vector3) -> Dictionary:
	var best = {"d": 9.0, "idx": 0.0, "depth": 0.0, "tangent": Vector3.RIGHT}
	var n = guide.size()
	for i in n - 1:
		var a = guide[i]
		var ab = guide[i + 1] - a
		var l2 = max(ab.length_squared(), 0.0000001)
		var t = clamp((p - a).dot(ab) / l2, 0.0, 1.0)
		var d = p.distance_to(a + ab * t)
		if d < best["d"]:
			best["d"] = d
			best["idx"] = i + t
			best["depth"] = lerpf(guide_depth[i], guide_depth[i + 1], t)
			best["tangent"] = ab.normalized()
	return best

# used by node_3d for the colour of the cursor dot
func cursor_error_mm() -> float:
	if guide.size() < 2 or not game.has_aim_hit:
		return 999.0
	return nearest(game.last_hit_pos)["d"] * 1000.0

# ------------------------------------------------------------------ scalpel -------------------------------------
# Task 2: the NEEDLE becomes the scalpel. Its shank and hub stay, a blade is added at the tip (only while in Task 2),
# and the handle colour shows how well your depth matches the guide.
func _ensure_blade() -> void:
	if blade != null or game.needle_pivot == null:
		return
	var poly = [Vector2(0.0, 0.0), Vector2(0.0036, 0.0070), Vector2(0.0050, 0.0280), Vector2(-0.0050, 0.0280), Vector2(-0.0036, 0.0070)]
	var verts = PackedVector3Array()
	for side in [-0.0005, 0.0005]:
		for k in range(1, poly.size() - 1):
			verts.append(Vector3(side, poly[0].x, poly[0].y))
			verts.append(Vector3(side, poly[k].x, poly[k].y))
			verts.append(Vector3(side, poly[k + 1].x, poly[k + 1].y))
	var arr = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	var bm = ArrayMesh.new()
	bm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var steel = StandardMaterial3D.new()
	steel.albedo_color = Color(0.86, 0.9, 0.97)
	steel.metallic = 0.9
	steel.roughness = 0.2
	steel.cull_mode = BaseMaterial3D.CULL_DISABLED
	steel.render_priority = 8
	blade = MeshInstance3D.new()
	blade.mesh = bm
	blade.material_override = steel
	blade.rotation.z = deg_to_rad(90.0)       # blade wide side across the screen
	blade.visible = false
	game.needle_pivot.add_child(blade)

func _place_scalpel(tip: Vector3, _tangent: Vector3, hc: Color) -> void:
	var hand = game.arm_pivot.global_position
	var dir = (tip - hand).normalized()
	game.place_needle(tip, dir)                 # same placement as the needle: tip, shank, hub
	blade.scale = Vector3.ONE * max(game.zoom_target_scale, 0.5)
	for m in game.indicator_mats:
		m.albedo_color = Color(hc.r, hc.g, hc.b, m.albedo_color.a)
		m.emission = hc
	if game.arm_body_mat:
		game.arm_body_mat.albedo_color = hc
		game.arm_body_mat.emission = hc

# ------------------------------------------------------------------ cutting -------------------------------------
func _locked() -> bool:
	return Time.get_ticks_msec() < lock_until_ms

func press() -> void:
	if game.game_over or _locked() or not game.has_aim_hit or guide.size() < 2:
		return
	clear_cut()
	cutting = true
	last_sample = Vector3(9, 9, 9)

func release() -> void:
	if not cutting:
		return
	cutting = false
	_evaluate()

func clear_cut() -> void:
	cut.clear()
	for m in [cut_groove, cut_face]:
		if m and is_instance_valid(m):
			m.queue_free()
	cut_groove = null
	cut_face = null
	_split_end()
	if cut_img:
		cut_img.fill(Color(0, 0, 0))
		cut_tex.update(cut_img)
		_mat_on(false)
	var lm = _liver_mat()
	if lm:
		lm.set_shader_parameter("cut_n", 0)
		lm.set_shader_parameter("cut_gap", 0.0)

func clear_all() -> void:
	clear_cut()
	for m in [guide_line, guide_curtain, guide_outline]:
		if m and is_instance_valid(m):
			m.queue_free()
	guide_line = null
	guide_curtain = null
	guide_outline = null
	guide = PackedVector3Array()
	cutting = false
	if blade:
		blade.visible = false

func _mat_on(on: bool = true) -> void:
	var mat = _liver_mat()
	if mat:
		mat.set_shader_parameter("cut_on", 1.0 if on else 0.0)

func _liver_mat() -> ShaderMaterial:
	var fx = game.get_node_or_null("VisualFX")
	if fx and fx.get("liver_mat"):
		return fx.liver_mat
	return null

func _process(delta: float) -> void:
	_flush_map()
	if split_on:                       # the halves ease apart (no sudden jump)
		split_gap_now = move_toward(split_gap_now, split_gap_target, delta * 0.025)
		for m in clip_mats:
			m.set_shader_parameter("split_gap", split_gap_now)
	var active = game.current_mode == game.GameMode.SLICE and not game.game_over
	_ensure_blade()
	if guide.size() > 2 and game.current_mode == game.GameMode.SLICE and (-game.camera.global_transform.basis.z).dot(drawn_fwd) < 0.998:
		_draw_guide()         # the camera turned: re-face the band
	if blade:
		blade.visible = game.current_mode == game.GameMode.SLICE
	if not active or guide.size() < 2:
		return
	# left hand: W deeper / S shallower
	var spd = DEPTH_SPEED_FINE if Input.is_key_pressed(KEY_CTRL) else DEPTH_SPEED
	var mv = (1.0 if Input.is_key_pressed(KEY_W) else 0.0) - (1.0 if Input.is_key_pressed(KEY_S) else 0.0)
	cut_depth = clamp(cut_depth + mv * spd * delta, 0.0, DEPTH_MAX)
	if not game.has_aim_hit:
		return
	var hit: Vector3 = game.last_hit_pos
	var nr = nearest(hit)
	var lat_mm: float = nr["d"] * 1000.0
	var want: float = nr["depth"]
	var dep_err_mm = absf(cut_depth - want) * 1000.0
	var tip = hit + Vector3.DOWN * cut_depth if cutting else hit + Vector3.UP * HOVER_AIR
	# handle colour: depth match
	var pass_mm: float = game.slice_pass_mm()
	var hc = Color(0.1, 1.0, 0.3) if dep_err_mm < 2.0 else (Color(1.0, 0.7, 0.15) if dep_err_mm < 5.0 else Color(1.0, 0.15, 0.12))
	_place_scalpel(tip, nr["tangent"], hc)
	if cutting and (cut.is_empty() or hit.distance_to(last_sample) > SAMPLE_GAP):
		last_sample = hit
		var prev = hit
		if not cut.is_empty():
			prev = cut[cut.size() - 1]["pos"]
		cut.append({"pos": hit, "depth": cut_depth, "lat": lat_mm, "dep_err": dep_err_mm, "u": nr["idx"] / float(guide.size() - 1), "pass": pass_mm})
		if cut_img == null:
			_init_map()
		if cut_img:
			_stamp_segment(prev, hit, cut_depth)
		_update_split()
	if not _locked():
		var hint = "depth OK"
		if cut_depth < want - 0.002:
			hint = "hold W = DEEPER"
		elif cut_depth > want + 0.002:
			hint = "hold S = SHALLOWER"
		var tail = "drag along the line (left-click held)" if cutting else "left-click + drag along the line"
		game.update_hud("SCALPEL | sideways %.1f mm (pass %.0f) | depth %.0f mm, guide %.0f mm: %s | %s" % [lat_mm, pass_mm, cut_depth * 1000.0, want * 1000.0, hint, tail])

# ---- the carved groove: a top-down "cut map" image the liver shader reads (see HOLO_LIVER_SHADER in visual_fx.gd) ----
const MAP_N := 1024
const GROOVE_HALF := 0.0010          # groove half width: 0.8 mm, only where the cursor really went
var cut_img: Image
var cut_tex: ImageTexture
var map_min := Vector2.ZERO
var map_size := Vector2.ONE
var y_min := 0.0
var y_size := 1.0
var map_dirty := false

func _init_map() -> void:
	var liver: MeshInstance3D = game.liver_mesh
	if liver == null or _liver_mat() == null:
		return
	var box: AABB = liver.global_transform * liver.get_aabb()
	map_min = Vector2(box.position.x - 0.01, box.position.z - 0.01)
	map_size = Vector2(box.size.x + 0.02, box.size.z + 0.02)
	y_min = box.position.y - 0.01
	y_size = box.size.y + 0.02
	cut_img = Image.create(MAP_N, MAP_N, false, Image.FORMAT_RG8)
	cut_tex = ImageTexture.create_from_image(cut_img)
	var mat = _liver_mat()
	mat.set_shader_parameter("cut_map", cut_tex)
	mat.set_shader_parameter("cut_rect", Vector4(map_min.x, map_min.y, map_size.x, map_size.y))
	mat.set_shader_parameter("cut_yrange", Vector2(y_min, y_size))
	mat.set_shader_parameter("cut_max", DEPTH_MAX)
	mat.set_shader_parameter("cut_on", 0.0)

func _stamp(p: Vector3, depth: float) -> void:
	var cx = (p.x - map_min.x) / map_size.x * MAP_N
	var cz = (p.z - map_min.y) / map_size.y * MAP_N
	var rad = GROOVE_HALF / map_size.x * MAP_N
	var r = clamp(max(depth, 0.0015) / DEPTH_MAX, 0.0, 1.0)
	var g = clamp((p.y - y_min) / y_size, 0.0, 1.0)
	var ri = int(ceil(rad))
	for dx in range(-ri, ri + 1):
		for dz in range(-ri, ri + 1):
			if dx * dx + dz * dz > rad * rad:
				continue
			var x = int(cx) + dx
			var z = int(cz) + dz
			if x < 0 or z < 0 or x >= MAP_N or z >= MAP_N:
				continue
			var old = cut_img.get_pixel(x, z)
			if r >= old.r:
				cut_img.set_pixel(x, z, Color(r, g, 0.0))
	map_dirty = true

# stamp along the straight piece between two samples so the groove has no gaps
func _stamp_segment(a: Vector3, b: Vector3, depth: float) -> void:
	var steps = max(int(a.distance_to(b) / 0.00025), 1)
	for k in range(1, steps + 1):
		_stamp(a.lerp(b, k / float(steps)), depth)

# The thin dark slit you see: near-black core (1.4 mm) with dark-red lips (2.4 mm), exactly along the cursor path.
# (the shader carve alone was too faint, and the vessels seen through the liver hid it)
func _rebuild_groove() -> void:
	if cut_groove and is_instance_valid(cut_groove):
		cut_groove.queue_free()
	cut_groove = null
	var n = cut.size()
	if n < 2:
		return
	var pts = PackedVector3Array()
	for smp in cut:
		pts.append(smp["pos"])
	var vl = PackedVector3Array()
	var cl = PackedColorArray()
	var vc = PackedVector3Array()
	var cc = PackedColorArray()
	for i in n:
		var side = _side_at(pts, i)
		var up = Vector3.UP * 0.0007
		vl.append(pts[i] - side * 0.0012 + up)
		vl.append(pts[i] + side * 0.0012 + up)
		cl.append(Color(0.55, 0.02, 0.03, 1.0))
		cl.append(Color(0.55, 0.02, 0.03, 1.0))
		vc.append(pts[i] - side * 0.0007 + up)
		vc.append(pts[i] + side * 0.0007 + up)
		cc.append(Color(0.02, 0.0, 0.0, 1.0))
		cc.append(Color(0.02, 0.0, 0.0, 1.0))
	cut_groove = Node3D.new() as Node3D
	var lips = _mesh_from_strip(vl, cl, true)
	lips.material_override.render_priority = 7
	var core = _mesh_from_strip(vc, cc, true)
	core.material_override.render_priority = 8
	cut_groove.add_child(lips)
	cut_groove.add_child(core)
	add_child(cut_groove)

# the two halves of the liver move apart along the cut: hand <=24 points of the cut to the shader
func _update_lips() -> void:
	var mat = _liver_mat()
	var n = cut.size()
	if mat == null or n < 2:
		return
	var arr = PackedVector3Array()
	for k in MAX_SHADER_PTS:
		var idx = int(round(k * (n - 1) / float(MAX_SHADER_PTS - 1)))
		arr.append(cut[idx]["pos"])
	var mean_depth = 0.0
	for smp in cut:
		mean_depth += float(smp["depth"])
	mean_depth /= n
	mat.set_shader_parameter("cut_pts", arr)
	mat.set_shader_parameter("cut_n", MAX_SHADER_PTS if n >= MAX_SHADER_PTS else n)
	mat.set_shader_parameter("cut_deep", max(cut_depth, mean_depth))
	mat.set_shader_parameter("cut_gap", 0.0045 * clamp(mean_depth / 0.02, 0.35, 1.0))

# ---- the two halves ------------------------------------------------------------------------------------------
# While you cut, the whole liver (liver + vessels + tumour) is drawn TWICE. Copy A keeps only the left side of the cut
# line, copy B only the right side; each is shifted away from the line, so the liver really opens into two halves.
# The shells are cut open, so the inside (back faces) is painted dark red = the cut face.
const SPLIT_COMMON := """
uniform vec3 split_pts[24];
uniform int split_n = 0;
uniform float split_gap = 0.0;
uniform float half_sign = 0.0;
varying vec3 worig2;
float split_side(vec2 p, out vec2 perp, out float dist) {
	float best = 1e9;
	float sd = 0.0;
	perp = vec2(1.0, 0.0);
	dist = 9.0;
	for (int i = 0; i < 23; i++) {
		if (i >= split_n - 1) break;
		vec2 a = split_pts[i].xz;
		vec2 ab = split_pts[i + 1].xz - a;
		float l2 = max(dot(ab, ab), 1e-9);
		float t = clamp(dot(p - a, ab) / l2, 0.0, 1.0);
		vec2 dv = p - (a + ab * t);
		float dd = dot(dv, dv);
		if (dd < best) {
			best = dd;
			perp = vec2(-ab.y, ab.x) * inversesqrt(l2);
			sd = dot(dv, perp);
		}
	}
	dist = sqrt(best);
	return sd;
}
"""
const SPLIT_VERTEX := """
	worig2 = w;
	if (half_sign != 0.0 && split_n > 1) {
		vec2 pp;
		float dv0;
		float sdv = split_side(w.xz, pp, dv0);
		w2.xz += pp * half_sign * split_gap * 0.5 * exp(-dv0 * dv0 / (2.0 * 0.010 * 0.010));   // opens only around the cut
	}
"""
const SPLIT_FRAGMENT := """
	if (half_sign != 0.0 && split_n > 1) {
		vec2 pp2;
		float dd;
		float sdf = split_side(worig2.xz, pp2, dd);
		if (dd < 0.045 && sdf * half_sign < 0.0) discard;      // only near the cut: the other half shows this part
		if (!FRONT_FACING) {
			if (dd > 0.03 || abs(sdf) > 0.014) discard;          // inside wall only near the slot = the cut face
			ALBEDO = vec3(0.42, 0.02, 0.03);
			ROUGHNESS = 0.15;
			ALPHA = 0.85;
		}
	}
"""
const SOLID_CLIP_SHADER := """
shader_type spatial;
render_mode cull_disabled;
uniform vec4 albedo : source_color = vec4(1.0);
uniform vec4 emis : source_color = vec4(0.0);
uniform float emis_energy = 0.5;
uniform float rough = 0.28;
%s
void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 w2 = w;
%s
	VERTEX = (inverse(MODEL_MATRIX) * vec4(w2, 1.0)).xyz;
}
void fragment() {
	ALBEDO = albedo.rgb;
	EMISSION = emis.rgb * emis_energy;
	ROUGHNESS = rough;
%s
}
"""
var split_on := false
var split_gap_target := 0.0
var split_gap_now := 0.0
var halfB_root: Node3D
var orig_mats := {}
var clip_mats: Array = []
var liver_clip_shader: Shader
var solid_clip_shader: Shader

func _build_clip_shaders() -> void:
	var fx = game.get_node("VisualFX")
	var code: String = fx.HOLO_LIVER_SHADER
	code = code.replace("render_mode blend_mix, depth_draw_never, cull_back;", "render_mode blend_mix, depth_draw_never, cull_disabled;")
	code = code.replace("varying vec3 wpos;", "varying vec3 wpos;\n" + SPLIT_COMMON)
	code = code.replace("	VERTEX = (inverse(MODEL_MATRIX) * vec4(w2, 1.0)).xyz;", SPLIT_VERTEX + "	VERTEX = (inverse(MODEL_MATRIX) * vec4(w2, 1.0)).xyz;")
	var last = code.rfind("}")
	code = code.substr(0, last) + SPLIT_FRAGMENT + "}\n"
	liver_clip_shader = Shader.new()
	liver_clip_shader.code = code
	solid_clip_shader = Shader.new()
	solid_clip_shader.code = SOLID_CLIP_SHADER % [SPLIT_COMMON, SPLIT_VERTEX, SPLIT_FRAGMENT]

func _clip_material_for(mi: MeshInstance3D, sign_v: float) -> ShaderMaterial:
	var m = ShaderMaterial.new()
	var orig = mi.material_override
	if mi == game.liver_mesh or str(mi.name).ends_with("_liver"):
		m.shader = liver_clip_shader
		var src = _liver_mat()
		if src:
			for u in src.shader.get_shader_uniform_list():
				var nm = str(u["name"])
				m.set_shader_parameter(nm, src.get_shader_parameter(nm))
		m.set_shader_parameter("cut_on", 0.0)
		m.set_shader_parameter("cut_n", 0)
		m.set_shader_parameter("cut_gap", 0.0)
	else:
		m.shader = solid_clip_shader
		if orig is StandardMaterial3D:
			m.set_shader_parameter("albedo", orig.albedo_color)
			m.set_shader_parameter("emis", orig.emission)
			m.set_shader_parameter("emis_energy", orig.emission_energy_multiplier)
			m.set_shader_parameter("rough", orig.roughness)
	m.set_shader_parameter("half_sign", sign_v)
	return m

func _split_begin() -> void:
	if split_on:
		return
	if liver_clip_shader == null:
		_build_clip_shaders()
	var segA: Node3D = game.liver_mesh.get_parent()
	if halfB_root == null:
		halfB_root = segA.duplicate()
		for ch in halfB_root.get_children():
			for sub in ch.get_children():
				if sub is StaticBody3D:
					sub.queue_free()        # only copy A is solid for the cursor
		segA.get_parent().add_child(halfB_root)
	halfB_root.visible = true
	orig_mats.clear()
	clip_mats.clear()
	var listA = []
	var listB = []
	for ch in segA.get_children():
		if ch is MeshInstance3D:
			listA.append(ch)
	for ch in halfB_root.get_children():
		if ch is MeshInstance3D:
			listB.append(ch)
	for i in listA.size():
		var a: MeshInstance3D = listA[i]
		orig_mats[a] = a.material_override
		var ma = _clip_material_for(a, -1.0)
		var mb = _clip_material_for(a, 1.0)
		a.material_override = ma
		if i < listB.size():
			listB[i].material_override = mb
		clip_mats.append(ma)
		clip_mats.append(mb)
	split_on = true

func _split_end() -> void:
	if not split_on:
		return
	for a in orig_mats.keys():
		if is_instance_valid(a):
			a.material_override = orig_mats[a]
	orig_mats.clear()
	clip_mats.clear()
	split_gap_now = 0.0
	split_gap_target = 0.0
	if halfB_root:
		halfB_root.visible = false
	split_on = false

func _update_split() -> void:
	var n = cut.size()
	if n < 2:
		return
	_split_begin()
	var arr = PackedVector3Array()
	for k in MAX_SHADER_PTS:
		var idx = int(round(k * (n - 1) / float(MAX_SHADER_PTS - 1)))
		arr.append(cut[idx]["pos"])
	var mean_depth = 0.0
	for smp in cut:
		mean_depth += float(smp["depth"])
	mean_depth /= n
	var path_len = 0.0
	for k in range(1, n):
		path_len += (cut[k]["pos"] as Vector3).distance_to(cut[k - 1]["pos"])
	split_gap_target = 0.010 * clamp(path_len / 0.05, 0.0, 1.0) * clamp(mean_depth / 0.02, 0.4, 1.0)
	for m in clip_mats:
		m.set_shader_parameter("split_pts", arr)
		m.set_shader_parameter("split_n", MAX_SHADER_PTS if n >= MAX_SHADER_PTS else n)

func _flush_map() -> void:
	if map_dirty and cut_tex:
		cut_tex.update(cut_img)
		map_dirty = false

func _evaluate() -> void:
	if cut.size() < 4:
		game.update_hud("Cut too short. Press, then drag along the whole line.")
		clear_cut()
		return
	var u_min = 9.0
	var u_max = -9.0
	var sum_lat = 0.0
	var sum_dep = 0.0
	var max_lat = 0.0
	for s in cut:
		var u: float = s["u"]
		u_min = min(u_min, u)
		u_max = max(u_max, u)
		sum_lat += s["lat"]
		sum_dep += s["dep_err"]
		max_lat = max(max_lat, s["lat"])
	var cov = u_max - u_min
	if cov < MIN_COVERAGE:
		game.update_hud("Cut too short (%d%% of the line). Try again, cover at least 60%%." % int(cov * 100.0))
		clear_cut()
		return
	var mean_lat = sum_lat / cut.size()
	var mean_dep = sum_dep / cut.size()
	var combined = mean_lat + 0.5 * mean_dep
	var pass_mm: float = game.slice_pass_mm()
	var pts = int(clamp(100.0 * (1.0 - combined / (2.0 * pass_mm)), 0.0, 100.0) * clamp(cov / 0.85, 0.0, 1.0))
	lock_until_ms = Time.get_ticks_msec() + 1800
	game.slice_round_done(mean_lat, mean_dep, max_lat, cov, pts)

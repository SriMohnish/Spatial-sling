extends Node3D

@export var float_liver: bool = true
@export var float_height: float = 0.004
@export var enable_music: bool = true
@export_range(0.15, 1.0) var outer_liver_alpha: float = 0.38
@export var liver_brightness: float = 0.90

var liver_node: Node3D
var liver_base_y: float = 0.0
var table_rim_mat: StandardMaterial3D
var table_top_mat: StandardMaterial3D
var table_light: OmniLight3D
var wall_mat: StandardMaterial3D
var floor_mat: StandardMaterial3D
var env: Environment
var hepatic_mats: Array[StandardMaterial3D] = []
var portal_mats: Array[StandardMaterial3D] = []
var time_passed: float = 0.0

# Complementary cool surgical cyan-slate (contrasts cleanly with red-brown liver)
var base_table_color: Color = Color(0.20, 0.62, 0.78)
var base_table_emission: float = 0.35

# Audio
var audio_player: AudioStreamPlayer
var playback: AudioStreamGeneratorPlayback
var sample_rate: float = 22050.0
var phase_1: float = 0.0
var phase_2: float = 0.0
var phase_3: float = 0.0

func _ready() -> void:
	liver_node = get_parent().find_child("liver_segment", true, false) as Node3D
	if liver_node:
		liver_base_y = liver_node.position.y

	call_deferred("_hide_old_plane_table")

	setup_environment_and_lights()
	build_hospital_room()
	build_surgical_table()
	enhance_liver_materials()
	if enable_music:
		setup_background_music()

func _hide_old_plane_table() -> void:
	for child in get_parent().get_children():
		if child is MeshInstance3D and child.mesh is PlaneMesh and child != self:
			child.visible = false

func setup_environment_and_lights() -> void:
	var env_node: WorldEnvironment = null
	for c in get_parent().get_children():
		if c is WorldEnvironment:
			env_node = c
			break
	if not env_node:
		env_node = WorldEnvironment.new()
		add_child(env_node)

	env = Environment.new()
	env.background_mode = Environment.BG_SKY

	var sky = Sky.new()
	var hdr_path = _first_existing(["res://assets/hospital.hdr", "res://hospital.hdr"])
	if hdr_path != "":
		var pano = PanoramaSkyMaterial.new()
		pano.panorama = load(hdr_path)
		sky.sky_material = pano
	else:
		var proc_sky = ProceduralSkyMaterial.new()
		proc_sky.sky_top_color = Color(0.08, 0.09, 0.11)
		proc_sky.sky_horizon_color = Color(0.14, 0.15, 0.18)
		proc_sky.ground_horizon_color = Color(0.10, 0.11, 0.13)
		proc_sky.ground_bottom_color = Color(0.05, 0.06, 0.07)
		sky.sky_material = proc_sky

	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.24
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY

	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.78
	env.glow_enabled = true
	env.glow_intensity = 0.16
	env.glow_bloom = 0.0
	env.glow_hdr_threshold = 1.4
	env.ssao_enabled = true
	env.ssao_intensity = 1.5
	env_node.environment = env

	var found_lights: Array[DirectionalLight3D] = []
	for c in get_parent().get_children():
		if c is DirectionalLight3D:
			found_lights.append(c)

	if found_lights.is_empty():
		var new_light = DirectionalLight3D.new()
		add_child(new_light)
		found_lights.append(new_light)

	for i in range(found_lights.size()):
		var l = found_lights[i]
		if i == 0:
			l.rotation_degrees = Vector3(-48, -32, 0)
			l.light_color = Color(1.0, 0.98, 0.96)
			l.light_energy = 0.65
			l.shadow_enabled = true
			l.shadow_blur = 1.5
			l.shadow_normal_bias = 0.02
		else:
			l.light_color = Color(0.85, 0.9, 1.0)
			l.light_energy = 0.12
			l.shadow_enabled = false

	table_light = OmniLight3D.new()
	table_light.position = Vector3(0, -0.10, 0)
	table_light.light_color = base_table_color
	table_light.light_energy = 0.08
	table_light.omni_range = 0.55
	table_light.shadow_enabled = false
	add_child(table_light)

func create_hospital_tile_texture() -> ImageTexture:
	var size = 256
	var img = Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	var tile_color = Color(0.88, 0.90, 0.92, 1.0)
	var alt_color = Color(0.82, 0.84, 0.87, 1.0)
	var grout_color = Color(0.45, 0.48, 0.52, 1.0)

	for y in range(size):
		for x in range(size):
			var on_grout = (x % 128 < 3) or (y % 128 < 3)
			if on_grout:
				img.set_pixel(x, y, grout_color)
			else:
				var checker = ((x / 128) + (y / 128)) % 2 == 0
				img.set_pixel(x, y, tile_color if checker else alt_color)
	return ImageTexture.create_from_image(img)

func build_hospital_room() -> void:
	var tile_tex = create_hospital_tile_texture()
	var charcoal = Color(0.16, 0.17, 0.20)

	wall_mat = StandardMaterial3D.new()
	wall_mat.albedo_texture = tile_tex
	wall_mat.albedo_color = Color(charcoal.r, charcoal.g, charcoal.b, 0.62)
	wall_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	wall_mat.roughness = 0.45
	wall_mat.metallic = 0.05
	wall_mat.uv1_scale = Vector3(5, 3, 1)
	wall_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	floor_mat = StandardMaterial3D.new()
	floor_mat.albedo_texture = tile_tex
	floor_mat.albedo_color = Color(charcoal.r * 0.85, charcoal.g * 0.85, charcoal.b * 0.85, 0.92)
	floor_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	floor_mat.roughness = 0.35
	floor_mat.uv1_scale = Vector3(6, 6, 1)

	var room_w = 3.2
	var room_h = 2.0
	var room_d = 3.2
	var floor_y = -0.58

	var floor_mesh = MeshInstance3D.new()
	var fp = PlaneMesh.new()
	fp.size = Vector2(room_w, room_d)
	fp.material = floor_mat
	floor_mesh.mesh = fp
	floor_mesh.position = Vector3(0, floor_y, 0)
	add_child(floor_mesh)

	var ceil_mesh = MeshInstance3D.new()
	var cp = PlaneMesh.new()
	cp.size = Vector2(room_w, room_d)
	cp.material = wall_mat
	ceil_mesh.mesh = cp
	ceil_mesh.position = Vector3(0, floor_y + room_h, 0)
	ceil_mesh.rotation_degrees = Vector3(180, 0, 0)
	add_child(ceil_mesh)

	var wall_defs = [
		[Vector3(0, floor_y + room_h * 0.5, -room_d * 0.5), Vector3(0, 0, 0), Vector2(room_w, room_h)],
		[Vector3(0, floor_y + room_h * 0.5, room_d * 0.5), Vector3(0, 180, 0), Vector2(room_w, room_h)],
		[Vector3(-room_w * 0.5, floor_y + room_h * 0.5, 0), Vector3(0, 90, 0), Vector2(room_d, room_h)],
		[Vector3(room_w * 0.5, floor_y + room_h * 0.5, 0), Vector3(0, -90, 0), Vector2(room_d, room_h)],
	]
	for wd in wall_defs:
		var wall = MeshInstance3D.new()
		var q = QuadMesh.new()
		q.size = wd[2]
		q.material = wall_mat
		wall.mesh = q
		wall.position = wd[0]
		wall.rotation_degrees = wd[1]
		add_child(wall)

func build_surgical_table() -> void:
	var table_y = -0.095

	table_top_mat = StandardMaterial3D.new()
	table_top_mat.albedo_color = Color(0.18, 0.21, 0.25, 0.92)
	table_top_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	table_top_mat.roughness = 0.28
	table_top_mat.metallic = 0.28

	table_rim_mat = StandardMaterial3D.new()
	table_rim_mat.albedo_color = base_table_color
	table_rim_mat.emission_enabled = true
	table_rim_mat.emission = base_table_color
	table_rim_mat.emission_energy_multiplier = base_table_emission

	var tabletop = MeshInstance3D.new()
	var box = BoxMesh.new()
	box.size = Vector3(0.56, 0.018, 0.38)
	box.material = table_top_mat
	tabletop.mesh = box
	tabletop.position = Vector3(0, table_y, 0)
	add_child(tabletop)

	var rim = MeshInstance3D.new()
	var rim_box = BoxMesh.new()
	rim_box.size = Vector3(0.568, 0.005, 0.388)
	rim_box.material = table_rim_mat
	rim.mesh = rim_box
	rim.position = Vector3(0, table_y - 0.007, 0)
	add_child(rim)

	var ped_mat = StandardMaterial3D.new()
	ped_mat.albedo_color = Color(0.30, 0.33, 0.37)
	ped_mat.metallic = 0.75
	ped_mat.roughness = 0.35

	var pedestal = MeshInstance3D.new()
	var cyl = CylinderMesh.new()
	cyl.top_radius = 0.035
	cyl.bottom_radius = 0.055
	cyl.height = 0.48
	cyl.material = ped_mat
	pedestal.mesh = cyl
	pedestal.position = Vector3(0, table_y - 0.245, 0)
	add_child(pedestal)

	var base = MeshInstance3D.new()
	var base_cyl = CylinderMesh.new()
	base_cyl.top_radius = 0.16
	base_cyl.bottom_radius = 0.18
	base_cyl.height = 0.015
	base_cyl.material = ped_mat
	base.mesh = base_cyl
	base.position = Vector3(0, -0.572, 0)
	add_child(base)

func enhance_liver_materials() -> void:
	hepatic_mats.clear()
	portal_mats.clear()
	if not liver_node:
		return

	for node in liver_node.find_children("*", "MeshInstance3D", true, false):
		var n = node.name.to_lower()
		var mat = StandardMaterial3D.new()

		if "tumor" in n or "_tu" in n:
			# Distinct orange-red tumor (won't clash with the neon green Task 1 target)
			mat.albedo_color = Color(1.0, 0.36, 0.12)
			mat.roughness = 0.30
			mat.emission_enabled = true
			mat.emission = Color(1.0, 0.28, 0.06)
			mat.emission_energy_multiplier = 0.75
			mat.no_depth_test = true
			mat.render_priority = 2
		elif "hepatic" in n or "_he" in n:
			# Bright cyan-blue hepatic veins clearly visible inside the liver
			mat.albedo_color = Color(0.10, 0.68, 1.0)
			mat.roughness = 0.28
			mat.emission_enabled = true
			mat.emission = Color(0.08, 0.55, 0.95)
			mat.emission_energy_multiplier = 0.50
			mat.no_depth_test = true
			mat.render_priority = 1
			hepatic_mats.append(mat)
		elif "portal" in n or "_po" in n:
			# Vivid magenta-purple portal veins clearly visible inside the liver
			mat.albedo_color = Color(0.92, 0.24, 0.82)
			mat.roughness = 0.28
			mat.emission_enabled = true
			mat.emission = Color(0.80, 0.18, 0.70)
			mat.emission_energy_multiplier = 0.50
			mat.no_depth_test = true
			mat.render_priority = 1
			portal_mats.append(mat)
	# Replace the outer liver branch in enhance_liver_materials()
		elif "liver" in n or "_liv" in n:
			mat.albedo_color = Color(0.56, 0.30, 0.27, 0.44) # less saturated, more natural tissue
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
			mat.roughness = 0.42
			mat.clearcoat_enabled = false # Prevents brightness changes from washing out opacity
			mat.render_priority = 0
		else:
			continue

		node.material_override = mat

	var liver_spot = OmniLight3D.new()
	liver_spot.position = Vector3(0.16, 0.24, 0.26)
	liver_spot.light_color = Color(1.0, 0.96, 0.93)
	liver_spot.light_energy = 0.40
	liver_spot.omni_range = 0.60
	liver_spot.shadow_enabled = false
	add_child(liver_spot)

func _first_existing(paths: Array) -> String:
	for path in paths:
		if ResourceLoader.exists(path):
			return path
	return ""

func setup_background_music() -> void:
	audio_player = AudioStreamPlayer.new()
	audio_player.volume_db = -14.0
	add_child(audio_player)

	# Shared assets live in res://assets/ (see README); the project root is checked too.
	var bgm_path = _first_existing(["res://assets/bgm.ogg", "res://assets/bgm.mp3", "res://bgm.ogg", "res://bgm.mp3"])
	if bgm_path != "":
		var bgm = load(bgm_path)
		if bgm is AudioStreamMP3 or bgm is AudioStreamOggVorbis:
			bgm.loop = true
		audio_player.stream = bgm
		audio_player.play()
		return

	var gen = AudioStreamGenerator.new()
	gen.mix_rate = sample_rate
	gen.buffer_length = 0.25
	audio_player.stream = gen
	audio_player.play()
	playback = audio_player.get_stream_playback() as AudioStreamGeneratorPlayback

# --- Public setters called live & on Save Changes ---
func set_volume(linear_value: float) -> void:
	if not audio_player:
		return
	if linear_value <= 0.001:
		audio_player.volume_db = -80.0
	else:
		audio_player.volume_db = linear_to_db(linear_value)

# Replace set_brightness() so it adjusts background/room lighting instead of washing out the liver
func set_brightness(value: float) -> void:
	if env:
		env.ambient_light_energy = clamp(value * 0.30, 0.08, 0.55)
		env.tonemap_exposure = clamp(0.68 + (value - 0.78) * 0.18, 0.58, 0.88)
	if wall_mat:
		var c = wall_mat.albedo_color
		var shade = clamp(value * 0.22, 0.06, 0.38)
		wall_mat.albedo_color = Color(shade, shade * 1.04, shade * 1.12, c.a)

func set_table_color(c: Color) -> void:
	base_table_color = c
	if table_rim_mat:
		table_rim_mat.albedo_color = c
		table_rim_mat.emission = c
	if table_light:
		table_light.light_color = c

func set_room_color(c: Color) -> void:
	if wall_mat:
		wall_mat.albedo_color = Color(c.r, c.g, c.b, 0.62)
	if floor_mat:
		floor_mat.albedo_color = Color(c.r * 0.85, c.g * 0.85, c.b * 0.85, 0.92)

func set_vessel_color(c: Color) -> void:
	for m in hepatic_mats:
		m.albedo_color = c
		m.emission = c
	var shifted = Color.from_hsv(fmod(c.h + 0.35, 1.0), clamp(c.s, 0.5, 1.0), clamp(c.v, 0.6, 1.0))
	for m in portal_mats:
		m.albedo_color = shifted
		m.emission = shifted

func _process(delta: float) -> void:
	time_passed += delta

	if float_liver and liver_node:
		liver_node.position.y = liver_base_y + sin(time_passed * 1.4) * float_height

	if table_rim_mat:
		table_rim_mat.emission_energy_multiplier = base_table_emission + sin(time_passed * 1.8) * 0.06

	if playback:
		var frames_available = playback.get_frames_available()
		var swell = 0.65 + 0.35 * sin(time_passed * 0.35)
		for i in range(frames_available):
			var s1 = sin(phase_1 * TAU) * 0.30
			var s2 = sin(phase_2 * TAU) * 0.22
			var s3 = sin(phase_3 * TAU) * 0.16
			var sample = (s1 + s2 + s3) * 0.28 * swell
			playback.push_frame(Vector2(sample, sample * 0.96))

			phase_1 = fmod(phase_1 + 110.0 / sample_rate, 1.0)
			phase_2 = fmod(phase_2 + 164.81 / sample_rate, 1.0)
			phase_3 = fmod(phase_3 + 220.0 / sample_rate, 1.0)

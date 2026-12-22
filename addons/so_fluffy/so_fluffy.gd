@tool
extends Node

# Default turbulence/jitter noise, shared by all Fur nodes. Duplicating it per node costs a CPU noise generation
# and a texture's worth of video memory each. Use "Make Unique" in the inspector to customise it for one node.
const DEFAULT_NOISE: Texture2D = preload("res://addons/so_fluffy/turbulence_default.tres")

# Curls are a separate shader, so that straight fur does not pay for them.
const STRAIGHT_SHADER: Shader = preload("res://addons/so_fluffy/so_fluffy.gdshader")
const CURLS_SHADER: Shader = preload("res://addons/so_fluffy/so_fluffy_curls.gdshader")

# key of the material overlay in replaced_materials; surfaces use their index
const OVERLAY_SLOT: int = -1

## Show fur in editor. Fur rendering is relatively expensive, so it is recommened to disable this when not needed.
@export
var preview_in_editor: bool = true:
	set(v):
		var previous_value = preview_in_editor
		preview_in_editor = v		
		if Engine.is_editor_hint():
			clear_materials()
			if preview_in_editor:
				create_materials()
				setup_materials()
				init_physics()

@export_group("Targeting")

## Indices of surfaces to apply fur to. If empty, fur is applied to the entire mesh as a single overlay Material. Otherwise, fur is applied only to the specified surfaces.
@export var target_surfaces : Array[int] = []:
	set(v):
		clear_materials()
		target_surfaces = v		
		create_materials()
		setup_materials()

@export_group("Shells and LOD")

## Number of shells to generate. Higher numbers look better, but incur larger performance penalties.
@export
var number_of_shells: int = 64:
	set(v):
		number_of_shells = v
		clear_materials()
		create_materials()
		setup_materials()

## Enable or disable dynamic LOD. If disabled, fur will always be rendered with the maximum number of shells.
@export var lod_enabled: bool = false:
	set(v):
		lod_enabled = v
		if !lod_enabled:
			lod = 0
			apply_lod()
			setup_materials()
		else:
			apply_lod()
			setup_materials()
		notify_property_list_changed()

# number of discrete LOD steps between lod_min_distance and lod_max_distance
const LOD_STEPS: int = 8
# fraction of a step the distance has to overshoot before the LOD switches
const LOD_HYSTERESIS: float = 0.15
var lod_step: int = 0

var lod: int = 0:
	set(v):
		var old_lod = lod
		lod = v
		if lod != old_lod:
			apply_lod()
			# strand thickness is the only shader parameter that depends on the LOD
			update_lod_thickness()


## Minimum distance from the camera at which lower-detail LODs are used.
@export_range(0, 10, 0.01, "or_greater")
var lod_min_distance = 3.0

## Distance from the camera at which the lowest level LOD is used.
@export_range(0, 50, 0.01, "or_greater")
var lod_max_distance = 25.0

## Number of shells to use for the lowest-quality LOD. Default and lower bound is 8, which should be a good value in most cases.
@export_range(8, 256, 1, "or greater")
var lod_minimum_shells: int = 8


## Parameters that affect the growth of the fur - density, length, turbulence, etc.
@export_group("Shape and Growth")

## Strand length
@export_range(0, 2, 0.01, "or_greater")
var length: float = 0.1:
	set(v):
		length = v
		setup_materials()

## Scaling of the fur density - strands per area. Higher numbers make the fur more dense.
@export_range(0.010, 3, 0.001, "or_greater")
var density: float = 0.5:
	set(v):
		density = v
		setup_materials()

## seed for fur noise random generator
@export
var seed: int = RandomNumberGenerator.new().randi_range(0, 65535):
	set(v):
		seed = v
		setup_materials()

## Variation of the height distribution of strands. Higher values for a more scruffy look.
@export_range(0.0, 4, 0.001, "or_greater")
var scruffiness: float = 0.5:
	set(v):
		scruffiness = v
		setup_materials()

## Fur heightmap texture. Values scale hair length by [1..0[. Black pixels are not rendered.
@export
var heightmap_texture: Texture2D: # = preload("res://addons/so_fluffy/density_default.tres").duplicate():
	set(v):
		heightmap_texture = v
		setup_materials()


@export_subgroup("Strand Thickness")

## Thickness profile of a single strand. The values are inverted (1 it thin, 0 is thick) so that the curve presets can be used.
@export
var thickness_curve: CurveTexture:
	set(v):
		thickness_curve = v
		setup_materials()

## Uniformly scales the thickness of all strands.
@export_range(0.01, 4.0, 0.01, "or_greater")
var thickness_scale: float = 1.5:
	set(v):
		thickness_scale = v
		setup_materials()


@export_subgroup("Curls")

## Turn curls rendering on or off. Curls are quite expensive to render.
@export var curls_enabled: bool = false:
	set(v):
		curls_enabled = v
		setup_materials()
		notify_property_list_changed()

@export_range(0, 128, 0.01, "or_greater")
var curls_twist: float = 48.0:
	set(v):
		curls_twist = v
		setup_materials()

@export_range(0, 2 * PI, 0.01, "or_greater")
var curls_fill: float = PI / 4.0:
	set(v):
		curls_fill = v
		setup_materials()
		


@export_subgroup("Turbulence and Jitter")

## Noise texture to overlay displacement turbulence on the fur. Best provided as a normal map.
@export
var turbulence_texture: Texture2D = DEFAULT_NOISE:
	set(v):
		turbulence_texture = v
		setup_materials()	
		
## Strength of the turbulence effect. Higher numbers apply more turbulence.
@export_range(0, 1, 0.001, "or_greater")
var turbulence_strength: float = 0.3:
	set(v):
		turbulence_strength = v
		setup_materials()

## Noise texture to add high-frequency jitter on the fur.
@export
var jitter_texture: Texture2D = DEFAULT_NOISE:
	set(v):
		jitter_texture = v
		setup_materials()	
		
## Strength of the jitter effect.
@export_range(0, 1, 0.001, "or_greater")
var jitter_strength: float = 0.0:
	set(v):
		jitter_strength = v
		setup_materials()

@export_subgroup("Growth Direction")

## Blends the fur growth direction between the surface normal and the static directions below. A value of 1 means fur grows only in the direction of normals, a value of 0 means it grows only in a static direction.
@export_range(0, 1, 0.005)
var normal_strength: float = 1.0:
	set(v):
		normal_strength = v
		setup_materials()

## Static direction of fur growth in object space. This is useful for fur that grows in a specific direction but moves with the object, such as a mane or a mohawk.
@export
var static_direction_local: Vector3 = Vector3.ZERO:
	set(v):
		static_direction_local = v
		setup_materials()
		
## Static direction of fur growth in world space. This is useful for fur that grows in a specific direction in world coordinates, such as grass, which always grows upwards.
@export
var static_direction_world: Vector3 = Vector3.ZERO:
	set(v):
		static_direction_world = v
		setup_materials()
		


# Material parameters
@export_group("Appearance")

var shell_material: Material = preload("res://addons/so_fluffy/shell_material.tres").duplicate();

## Albedo color is multiplied by this gradient, sampled by relative height. The default gradient simulates ambient occlusion.
@export
var height_gradient: GradientTexture2D:
	set(v):
		height_gradient = v
		setup_materials()

## Should the height gradient be scaled with the length of individual strands? If true, each strand will use the full gradient.
@export
var scale_height_gradient: bool = false:
	set(v):
		scale_height_gradient = v
		setup_materials()

## If enabled, all pixels on shell 0 are rendered. Otherwise, non-strand pixels are transparent. This is useful if you do not want to incur the overhead of a dedicated skin material.
@export
var render_skin: bool = false:
	set(v):
		render_skin = v
		setup_materials()

## Albedo 
@export_subgroup("Albedo")
## Plain hair color
@export_color_no_alpha
var albedo_color: Color = Color.LIGHT_BLUE:
	set(v):
		albedo_color = v
		setup_materials()

## Texture defining hair color. Albedo color is [i]multiplied[\i] by the texture color.
@export
var albedo_texture: Texture2D:
	set(v):
		albedo_texture = v
		setup_materials()

@export_subgroup("Emission")


## Emission
@export
var use_emission: bool = false:
	set(v):
		use_emission = v
		setup_materials()
		notify_property_list_changed() # necessary to trigger _validate_property, apparently

## Uniform emission color
@export_color_no_alpha
var emission_color: Color:
	set(v):
		emission_color = v
		setup_materials()

## Emission energy multiplier. Higher numbers make the emission brighter.
@export_range(0, 16, 0.01)
var emission_energy_multiplier: float = 1.0:
	set(v):
		emission_energy_multiplier = v
		setup_materials()

## Texture defining emission color. Emission color is [i]added[i] to the texture color.
@export
var emission_texture: Texture2D:
	set(v):
		emission_texture = v
		setup_materials()
		

@export_group("Physics")

# physics parameters are set in _process, no need to call setup_materials()
## Disable physics processing altogether. Physics simulation is very cheap, but should be disabled if the fur will not be subject to any movement.
@export var physics_enabled: bool = true:
	set(v):
		physics_enabled = v		
		init_physics()
		notify_property_list_changed()

## Simulate physics in the editor. Physics simulation is very cheap, but can be distracting while editing.
@export var physics_preview: bool = true:
	set(v):
		physics_preview = v
		if(!physics_preview):
			setup_materials()
			init_physics()
## adjust the magnitude of rotational physics effects
@export var rotational_physics_scale: float = 1.0
## gravity constant
@export var gravity: Vector3 = Vector3(0,0,0)
## strand spring spring_constant
@export var spring_constant: float = 80
## strand mass - higher numbers make the hair more resistant to movement
@export var mass: float = 0.15
## spring damping
@export var damping: float = 3
## allow strand to stretch beyond its length for a more elastic appearance. A value of 1 means no stretch is allowed.
@export_range(1, 2, 0.01, "or_greater") var stretch: float = 1.0

## controls how stiff the strands are over their length - higher numbers make the strands more bendy
@export_range(0, 4, 0.01, "or_greater")
var stiffness: float = 1.0:
	set(v):
		stiffness = v
		setup_materials()

# last physics values sent to the shader, used to skip redundant updates when the fur is at rest
var sent_pos_offset: Vector3 = Vector3.ZERO
var sent_rot_offset: Vector3 = Vector3.ZERO



var lod_shell_count: int = 0

# the geometry we're growing fur on
var mesh: GeometryInstance3D

# the generated shell materials
var shells: Array[Material] = []

# shells for current LOD
var lod_shells: Array[Material] = []

# materials that were swapped for a private copy to attach fur to, by surface index or OVERLAY_SLOT
var replaced_materials: Dictionary[int, Material] = {}

# true while the fur is taken off for saving the scene
var hidden_for_save: bool = false

# linear spring physics state
var previous_position: Vector3
var spring_offset: Vector3 = Vector3.ZERO
var spring_velocity: Vector3 = Vector3.ZERO

# rotational spring physics state
var previous_rotation: Quaternion = Quaternion.IDENTITY
var spring_rotation: Vector3 = Vector3.ZERO
var spring_angular_velocity: Vector3 = Vector3.ZERO

func _validate_property(property: Dictionary):
	# hide/show emission section details
	if property.name in ["emission_color", "emission_energy_multiplier", "emission_texture"] and !use_emission:
			property.usage = PROPERTY_USAGE_NO_EDITOR
	# hide/show curls section details
	if property.name in ["curls_twist", "curls_fill"] and !curls_enabled:
		property.usage = PROPERTY_USAGE_NO_EDITOR
	# hide/show physics section details
	if property.name in ["physics_preview", "gravity", "spring_constant", "mass", "damping", "stretch"] and !physics_enabled:
		property.usage = PROPERTY_USAGE_NO_EDITOR
	# hide/show LOD section details
	if property.name in ["lod_min_distance", "lod_max_distance"] and !lod_enabled:
		property.usage = PROPERTY_USAGE_NO_EDITOR

func _ready():
	mesh = get_parent()
	grow()


# Generated materials must not end up in saved files: neither in the scene, nor in a material resource that the
# fur is attached to. The editor sends these around saving a scene.
func _notification(what: int) -> void:
	if what == NOTIFICATION_EDITOR_PRE_SAVE:
		hidden_for_save = mesh != null and !shells.is_empty()
		if hidden_for_save:
			clear_materials()
			mesh.set_instance_shader_parameter("physics_pos_offset", null)
			mesh.set_instance_shader_parameter("physics_rot_offset", null)
	elif what == NOTIFICATION_EDITOR_POST_SAVE and hidden_for_save:
		hidden_for_save = false
		grow()


# (re)build the fur from scratch
func grow() -> void:
	clear_materials()
	create_materials()
	lod_step = 0
	lod = 0
	lod_shell_count = number_of_shells
	apply_lod()
	setup_materials()	
	init_physics()	
	notify_property_list_changed()


func _enter_tree():
	pass

# remove fur material
func clear_materials():
	if(mesh == null):
		return
	if target_surfaces.size() == 0:
		mesh.material_overlay = without_fur(mesh.material_overlay, OVERLAY_SLOT)
	else:
		for i in target_surfaces:
			mesh.set_surface_override_material(i, without_fur(mesh.get_surface_override_material(i), i))
	replaced_materials.clear()

	for shell in shells:
		shell.next_pass = null
	shells = []


# remove fur materials when Fur node is deleted
func _exit_tree() -> void:
	clear_materials()
	# grow the fur again if we come back, e.g. after the parent is moved to another node
	request_ready()


# the material a slot should have once the fur is gone
func without_fur(mat: Material, slot: int) -> Material:
	# only restore the original if nobody else has changed the slot in the meantime
	if replaced_materials.has(slot) and mat != null and mat.has_meta("is_fur_copy"):
		return replaced_materials[slot]
	return mat if remove_fur_material(mat) else null


# The material to put in a slot so that fur is rendered after whatever is already there. In game the existing
# material is copied first: it may be shared with other meshes, which would otherwise all grow this fur.
func with_fur(mat: Material, slot: int, fur: Material) -> Material:
	if mat == null:
		return fur
	if !Engine.is_editor_hint():
		replaced_materials[slot] = mat
		mat = copy_material_chain(mat)
		mat.set_meta("is_fur_copy", true)
	assign_fur_material(mat, fur)
	return mat


func copy_material_chain(mat: Material) -> Material:
	var copy: Material = mat.duplicate()
	if mat.next_pass != null:
		copy.next_pass = copy_material_chain(mat.next_pass)
	return copy


# remove fur material from the material chain. Returns false if the passed material is itself a fur material.
func remove_fur_material(mat: Material) -> bool:
	if mat == null:
		return false
	if mat.has_meta("is_fur"):
		return false

	while mat.next_pass != null:		
		if mat.next_pass.has_meta("is_fur"):
			mat.next_pass = null
			return true
		mat = mat.next_pass

	return true

# assigns a fur material to the last material in the next_pass chain. If the start of the chain is null, return false.
func assign_fur_material(mat: Material, fur: Material) -> bool:
	if mat == null:
		return false

	while mat.next_pass != null:		
		mat = mat.next_pass

	mat.next_pass = fur

	return true


# create cascade of shell materials and assign to subsequent next_pass slots
func create_materials():	
	if(mesh == null):
		return	

	var mat = shell_material.duplicate()
	mat.set_meta("is_fur", true)

	if target_surfaces.size() == 0:
		mesh.material_overlay = with_fur(mesh.material_overlay, OVERLAY_SLOT, mat)
	else:
		for i in target_surfaces:
			mesh.set_surface_override_material(i, with_fur(mesh.get_surface_override_material(i), i, mat))
	
	shells.append(mat)

	for i in range(1, number_of_shells):
		var new_mat = shell_material.duplicate()
		new_mat.set_meta("is_fur", true)
		mat.next_pass = new_mat
		mat = new_mat
		shells.append(mat)
		
	remember_transform()


func apply_lod():	
	if mesh == null or shells.is_empty():
		return

	lod_shells = []
	
	lod_shell_count = lod_minimum_shells + (1 - float(lod) / (number_of_shells-1)) * (number_of_shells - lod_minimum_shells)

	var step = float(number_of_shells-1) / (lod_shell_count-1)

	lod_shells.append(shells[0])

	for i in range(lod_shell_count-1):		
		var base = int(step * i)
		var next = int(step * (i+1))
		shells[base].next_pass = shells[next]
		lod_shells.append(shells[next])

# lower number of shells means visually less dense fur. We adjust the thickness based on an empirical formula
# to compensate for the loss of strand pixels
func lod_thickness_scale() -> float:
	var lod_thickness: float = 4.5987 * pow(lod_shell_count, -0.2807) if lod_enabled else 1.0
	return thickness_scale * lod_thickness


# update the LOD-dependent thickness on the shells that are rendered at the current LOD
func update_lod_thickness() -> void:
	var t: float = lod_thickness_scale()
	for mat: ShaderMaterial in lod_shells:
		mat.set_shader_parameter("thickness_scale", t)


# setup parameters for all shell materials
func setup_materials():
	if mesh == null:
		return
	if shells.size() == 0:
		return # the fur is currently not shown

	for i in number_of_shells:
		configure_material_for_level(shells[i], i)


# set shader parameters for a single shell at the given level
func configure_material_for_level(mat: Material, level: int):
	var h = float(level) / (number_of_shells-1)
	
	# growth
	mat.set_shader_parameter("height", length)
	mat.set_shader_parameter("normal_strength", normal_strength)
	mat.set_shader_parameter("static_direction_local", static_direction_local)
	mat.set_shader_parameter("static_direction_world", static_direction_world)
	mat.set_shader_parameter("h", h)
	# how strongly this shell follows the physics offsets - tips move more than roots
	mat.set_shader_parameter("physics_h", pow(h, stiffness))
	mat.set_shader_parameter("heightmap_texture", heightmap_texture)
	mat.set_shader_parameter("use_heightmap_texture", heightmap_texture != null)
	#curls
	var wanted_shader: Shader = CURLS_SHADER if curls_enabled else STRAIGHT_SHADER
	if mat.shader != wanted_shader:
		mat.shader = wanted_shader
	if curls_enabled:
		mat.set_shader_parameter("curls_twist", curls_twist)
		mat.set_shader_parameter("curls_fill", curls_fill)
	# turbulence & jitter
	mat.set_shader_parameter("turbulence_texture", turbulence_texture)
	mat.set_shader_parameter("turbulence_strength", turbulence_strength)
	mat.set_shader_parameter("turbulence_falloff", pow(1.0 - h * 0.5, turbulence_strength))
	mat.set_shader_parameter("height_shade", pow(h, 0.9))
	mat.set_shader_parameter("jitter_texture", jitter_texture)
	mat.set_shader_parameter("jitter_strength", jitter_strength)
	mat.set_shader_parameter("density", density)
	mat.set_shader_parameter("seed", seed)
	mat.set_shader_parameter("scruffiness", scruffiness)
	mat.set_shader_parameter("thickness_curve", thickness_curve)
	mat.set_shader_parameter("use_thickness_curve", thickness_curve != null)
	mat.set_shader_parameter("thickness_scale", lod_thickness_scale())
	mat.set_shader_parameter("render_skin", render_skin)
	# Albedo
	mat.set_shader_parameter("color", albedo_color)
	mat.set_shader_parameter("height_gradient", height_gradient)
	mat.set_shader_parameter("use_height_gradient", height_gradient != null)
	mat.set_shader_parameter("scale_height_gradient", scale_height_gradient)
	mat.set_shader_parameter("use_albedo_texture", albedo_texture != null)
	mat.set_shader_parameter("albedo_texture", albedo_texture)
	# Emission
	mat.set_shader_parameter("use_emission", use_emission)
	mat.set_shader_parameter("emission_color", emission_color)
	mat.set_shader_parameter("emission_energy_multiplier", emission_energy_multiplier)
	mat.set_shader_parameter("use_emission_texture", emission_texture != null)
	mat.set_shader_parameter("emission_texture", emission_texture)	

# Physics follows the global transform, so that fur also reacts when a parent (e.g. a character body) moves.
func remember_transform() -> void:
	if !mesh.is_inside_tree():
		return
	previous_position = mesh.global_position
	if !has_zero_scale():
		previous_rotation = mesh.global_basis.get_rotation_quaternion()


# a mesh scaled to nothing has no usable rotation or inverse
func has_zero_scale() -> bool:
	# not is_zero_approx(): the determinant is the scale cubed, so it is tiny for e.g. a mesh scaled by 0.01
	return absf(mesh.global_basis.determinant()) < 1e-15


func init_physics():
	spring_offset = Vector3.ZERO
	spring_velocity = Vector3.ZERO
	spring_rotation = Vector3.ZERO
	spring_angular_velocity = Vector3.ZERO	

	if mesh == null:
		return

	remember_transform()

	send_physics(Vector3.ZERO, Vector3.ZERO, true)


# Physics offsets are per-instance shader uniforms: one update covers all shells, and the shader scales
# them per shell by physics_h. Note that this means multiple Fur nodes on one geometry share them.
func send_physics(pos_offset: Vector3, rot_offset: Vector3, force: bool = false) -> void:
	if force or !pos_offset.is_equal_approx(sent_pos_offset):
		sent_pos_offset = pos_offset
		mesh.set_instance_shader_parameter("physics_pos_offset", pos_offset)
	if force or !rot_offset.is_equal_approx(sent_rot_offset):
		sent_rot_offset = rot_offset
		mesh.set_instance_shader_parameter("physics_rot_offset", rot_offset)

func _process(_delta):
	# LOD
	if lod_enabled:
		if mesh == null or shells.is_empty() or has_zero_scale():
			return
		# calculate distance from transform origin to camera		
		var camera: Camera3D = get_viewport().get_camera_3d()
		if camera == null:
			return
		
		# use closest point on AABB for distance calculation.
		var aabb: AABB = mesh.get_aabb()
		var closest = closest_point_on_aabb(aabb, camera.global_position)

		# lod distance in the range [0, 1]	
		var rel_dist: float = clamp((camera.global_position.distance_to(closest) - lod_min_distance) / (lod_max_distance - lod_min_distance), 0, 1)

		# Quantise into discrete steps. Every LOD change rewires the material chain, so only switch once the
		# distance has moved clearly past the midpoint between two steps (hysteresis) to avoid flip-flopping.
		var target: float = rel_dist * LOD_STEPS
		if abs(target - lod_step) > 0.5 + LOD_HYSTERESIS:
			lod_step = roundi(target)
			# linearly scale number of shells
			lod = clamp(floor(float(lod_step) / LOD_STEPS * number_of_shells), 0, number_of_shells-1)


# closest point to p on the mesh's bounding box, in world space. Clamped in mesh space, where the box is axis-aligned.
func closest_point_on_aabb(aabb: AABB, p: Vector3) -> Vector3:
	return mesh.to_global(mesh.to_local(p).clamp(aabb.position, aabb.end))


func _physics_process(delta):
	if mesh == null or shells.is_empty() or has_zero_scale():
		return
	linear_spring_physics(delta)
	rotational_spring_physics(delta)


# calculate spring physics for linear movement
func linear_spring_physics(delta: float):
	if !physics_enabled:
		return
	if Engine.is_editor_hint() and (!physics_preview || !preview_in_editor): return
	# calculate compound linear forces acting on the shells
	var f = gravity
		
	# calculate movement from previous position
	var dx = mesh.global_position - previous_position # movement from previous position
	var v = dx / delta # velocity
	spring_offset += dx # new offset, after base has moved

	var st = 8.0 # "exaggeration" factor for more fun spring movement

	f += -spring_constant * spring_offset - damping * (v+spring_velocity)

	var a = f / mass
	spring_velocity += a * delta
	var s = spring_velocity * delta / 2
	
	spring_offset += s

	# the spring works in world units, but strand length is in mesh units
	var mesh_scale: float = pow(absf(mesh.global_basis.determinant()), 1.0 / 3.0)
	var world_length: float = length * mesh_scale

	spring_velocity = spring_velocity.limit_length( 200.0 * world_length )

	spring_offset = spring_offset.limit_length(world_length / st * stretch)

	# the shader multiplies by the transposed model matrix, which applies the scale instead of removing it
	send_physics(-st * spring_offset / (mesh_scale * mesh_scale), sent_rot_offset)

	previous_position = mesh.global_position


# calculate spring physics for rotational movement
func rotational_spring_physics(delta: float):
	if !physics_enabled:
		return
	if Engine.is_editor_hint() and (!physics_preview || !preview_in_editor):
		return
	# calculate compound rotational forces acting on the shells, as a Vector3 of Euler angles
	var f = Vector3.ZERO
	
	# calculate rotation from previous position
	# around the mesh's own axes, which is the space the shader applies it in
	var rotation: Quaternion = mesh.global_basis.get_rotation_quaternion()
	var turn: Quaternion = previous_rotation.inverse() * rotation
	if turn.w < 0.0:
		turn = -turn # take the short way round
	var dp: Vector3 = turn.get_axis() * turn.get_angle() if turn.w < 1.0 else Vector3.ZERO

	var w: Vector3 = dp / delta # velocity
	spring_rotation += dp # new offset, after base has rotated
	
	f += -spring_rotation * spring_constant - damping * (w+spring_angular_velocity)
	
	var a = f / mass
	spring_angular_velocity += a * delta
	var p = spring_angular_velocity * delta / 2
	
	spring_rotation += p
	
	spring_rotation = spring_rotation.limit_length(PI * length / 2.0)

	send_physics(sent_pos_offset, rotational_physics_scale * spring_rotation)

	previous_rotation = rotation

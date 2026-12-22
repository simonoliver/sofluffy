extends SceneTree
## Headless regression test. Exits with 1 if a check fails.
## godot --headless --path . --script res://tests/test_fur.gd

var fur_script: GDScript
var failures: int = 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, what: String) -> void:
	print("ok    " if ok else "FAIL  ", what)
	if !ok:
		failures += 1


func fur_count(mat: Material) -> int:
	var n: int = 0
	while mat != null:
		if mat.has_meta("is_fur"):
			n += 1
		mat = mat.next_pass
	return n


## Adds a sphere with fur under a new body node and returns the Fur node.
func furry(props: Dictionary = {}, base: Material = null, mesh_scale: float = 1.0) -> Node:
	var body: Node3D = Node3D.new()
	var mesh: MeshInstance3D = MeshInstance3D.new()
	mesh.mesh = SphereMesh.new()
	mesh.scale = Vector3.ONE * mesh_scale
	if base != null:
		mesh.set_surface_override_material(0, base)
	var fur: Node = fur_script.new()
	fur.set("number_of_shells", 16)
	for key: String in props:
		fur.set(key, props[key])
	mesh.add_child(fur)
	body.add_child(mesh)
	root.add_child(body)
	return fur


func mesh_of(fur: Node) -> MeshInstance3D:
	return fur.get_parent() as MeshInstance3D


func run() -> void:
	fur_script = load("res://addons/so_fluffy/so_fluffy.gd")
	await test_physics()
	await test_lod()
	await test_materials()
	test_curls()
	print("PASS" if failures == 0 else "%d FAILED" % failures)
	quit(mini(failures, 1))


func test_physics() -> void:
	for s: float in [1.0, 0.01]:
		var fur: Node = furry({}, null, s)
		var body: Node3D = mesh_of(fur).get_parent()
		var moved: float = 0.0
		var turned: Vector3 = Vector3.ZERO
		for i: int in 20:
			body.position.x += 0.1
			body.rotation.y += 0.1
			await physics_frame
			var offset: Vector3 = mesh_of(fur).get_instance_shader_parameter("physics_pos_offset")
			# what the shader makes of the offset, in mesh units
			moved = maxf(moved, offset.length() * s)
			var rot: Vector3 = mesh_of(fur).get_instance_shader_parameter("physics_rot_offset")
			if rot.length() > turned.length():
				turned = rot
		check(moved > 0.05 and moved < 0.101, "strands lag behind a moving parent, scale %s (%.3f)" % [s, moved])
		check(absf(turned.y) > 0.01 and absf(turned.x) + absf(turned.z) < 0.001, "strands lag behind a turning parent, scale %s (%s)" % [s, turned])
		body.free()


func test_lod() -> void:
	var fur: Node = furry({"lod_enabled": true})
	var rig: Node3D = Node3D.new()
	var camera: Camera3D = Camera3D.new()
	rig.add_child(camera)
	root.add_child(rig)
	camera.make_current()
	rig.position = Vector3(0, 0, 100)
	for i: int in 3:
		await process_frame
	check(fur.get("lod_shell_count") == 8, "LOD uses the global camera position")
	rig.position = Vector3(0, 0, 2)
	for i: int in 3:
		await process_frame
	check(fur.get("lod_shell_count") == 16, "LOD goes back to full detail up close")
	var mesh: MeshInstance3D = mesh_of(fur)
	mesh.position = Vector3(10, 0, 0)
	mesh.rotation.y = PI
	var closest: Vector3 = fur.call("closest_point_on_aabb", mesh.get_aabb(), Vector3.ZERO)
	check(closest.distance_to(Vector3(9.5, 0, 0)) < 0.01, "closest point on a rotated mesh (%s)" % closest)
	mesh.get_parent().free()
	rig.free()


func test_materials() -> void:
	var shared: StandardMaterial3D = StandardMaterial3D.new()
	var targets: Array[int] = [0]
	var a: Node = furry({"target_surfaces": targets}, shared)
	var b: Node = furry({"target_surfaces": targets}, shared)
	check(shared.next_pass == null, "a shared material does not get fur")
	check(fur_count(mesh_of(a).get_surface_override_material(0)) == 16
			and fur_count(mesh_of(b).get_surface_override_material(0)) == 16, "each mesh has its own fur only")

	mesh_of(a).material_overlay = StandardMaterial3D.new()
	mesh_of(a).material_overlay = null
	check(fur_count(mesh_of(a).get_surface_override_material(0)) == 16, "surface fur survives a highlight overlay")

	var body: Node3D = mesh_of(a).get_parent()
	var other: Node3D = Node3D.new()
	root.add_child(other)
	body.reparent(other)
	for i: int in 3:
		await physics_frame
	check(fur_count(mesh_of(a).get_surface_override_material(0)) == 16, "fur is back after reparenting")

	mesh_of(a).propagate_notification(Node.NOTIFICATION_EDITOR_PRE_SAVE)
	check(mesh_of(a).get_surface_override_material(0) == shared, "fur is taken off for saving")
	mesh_of(a).propagate_notification(Node.NOTIFICATION_EDITOR_POST_SAVE)
	check(fur_count(mesh_of(a).get_surface_override_material(0)) == 16, "fur is back after saving")

	a.call("clear_materials")
	check(mesh_of(a).get_surface_override_material(0) == shared, "the original material is restored")
	a.set("length", 0.2)
	a.set("lod_enabled", true)
	check((a.get("shells") as Array).is_empty(), "changing settings while fur is hidden is safe")
	var mesh: MeshInstance3D = mesh_of(b)
	b.free()
	check(mesh.get_surface_override_material(0) == shared, "removing the Fur node restores the material")
	mesh.get_parent().free()
	other.free()


func test_curls() -> void:
	var fur: Node = furry()
	var shell: ShaderMaterial = (fur.get("shells") as Array)[5]
	var straight: Shader = shell.shader
	check(!straight.resource_path.contains("curls"), "straight fur uses the straight shader")
	fur.set("curls_enabled", true)
	check(shell.shader.resource_path.contains("curls"), "curly fur uses the curls shader")
	check(shell.get_shader_parameter("height") == 0.1, "parameters survive the shader switch")
	fur.set("curls_enabled", false)
	check(shell.shader == straight, "turning curls off switches back")
	mesh_of(fur).get_parent().free()

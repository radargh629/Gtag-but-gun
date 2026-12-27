extends Node3D

const ROOM_SIZE := 8.0
const ROOM_HEIGHT := 3.2
const HAND_RADIUS := 0.095
const PUSH_GAIN := 1.45
const MAX_SPEED := 7.5
const GRAVITY := 9.8

var xr_interface: XRInterface
var origin: XROrigin3D
var camera: XRCamera3D
var left_controller: XRController3D
var right_controller: XRController3D
var left_hand_mesh: MeshInstance3D
var right_hand_mesh: MeshInstance3D
var velocity := Vector3.ZERO
var previous_left := Vector3.ZERO
var previous_right := Vector3.ZERO
var left_ready := false
var right_ready := false
var floor_body: StaticBody3D
var world_environment: WorldEnvironment

func _ready() -> void:
    _build_room()
    _build_xr_rig()
    xr_interface = XRServer.find_interface("OpenXR")
    if xr_interface and xr_interface.is_initialized():
        get_viewport().use_xr = true
    else:
        push_warning("OpenXR is not active. The scene can still be inspected in desktop mode.")

func _build_room() -> void:
    var env := Environment.new()
    env.background_mode = Environment.BG_SKY
    env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    env.ambient_light_color = Color(0.55, 0.58, 0.64)
    env.ambient_light_energy = 0.65
    world_environment = WorldEnvironment.new()
    world_environment.environment = env
    add_child(world_environment)

    var room_material := StandardMaterial3D.new()
    room_material.albedo_color = Color(0.24, 0.26, 0.29)
    room_material.roughness = 0.92

    _add_box("Floor", Vector3(0, -0.15, 0), Vector3(ROOM_SIZE, 0.3, ROOM_SIZE), room_material)
    _add_box("Ceiling", Vector3(0, ROOM_HEIGHT + 0.15, 0), Vector3(ROOM_SIZE, 0.3, ROOM_SIZE), room_material)
    _add_box("NorthWall", Vector3(0, ROOM_HEIGHT / 2.0, -ROOM_SIZE / 2.0), Vector3(ROOM_SIZE, ROOM_HEIGHT, 0.25), room_material)
    _add_box("SouthWall", Vector3(0, ROOM_HEIGHT / 2.0, ROOM_SIZE / 2.0), Vector3(ROOM_SIZE, ROOM_HEIGHT, 0.25), room_material)
    _add_box("EastWall", Vector3(ROOM_SIZE / 2.0, ROOM_HEIGHT / 2.0, 0), Vector3(0.25, ROOM_HEIGHT, ROOM_SIZE), room_material)
    _add_box("WestWall", Vector3(-ROOM_SIZE / 2.0, ROOM_HEIGHT / 2.0, 0), Vector3(0.25, ROOM_HEIGHT, ROOM_SIZE), room_material)

    var light := DirectionalLight3D.new()
    light.rotation_degrees = Vector3(-55, -25, 0)
    light.light_energy = 1.1
    add_child(light)

func _add_box(label: String, position: Vector3, size: Vector3, material: Material) -> void:
    var body := StaticBody3D.new()
    body.name = label
    body.position = position
    var mesh_instance := MeshInstance3D.new()
    var box := BoxMesh.new()
    box.size = size
    mesh_instance.mesh = box
    mesh_instance.material_override = material
    body.add_child(mesh_instance)
    var collision := CollisionShape3D.new()
    var shape := BoxShape3D.new()
    shape.size = size
    collision.shape = shape
    body.add_child(collision)
    add_child(body)

func _build_xr_rig() -> void:
    origin = XROrigin3D.new()
    origin.position = Vector3(0, 0.0, 0)
    add_child(origin)

    camera = XRCamera3D.new()
    camera.position = Vector3(0, 1.65, 0)
    origin.add_child(camera)

    left_controller = XRController3D.new()
    left_controller.tracker = &"left_hand"
    left_controller.pose = &"default"
    origin.add_child(left_controller)

    right_controller = XRController3D.new()
    right_controller.tracker = &"right_hand"
    right_controller.pose = &"default"
    origin.add_child(right_controller)

    left_hand_mesh = _make_hand_visual(Color(0.25, 0.65, 1.0))
    right_hand_mesh = _make_hand_visual(Color(1.0, 0.55, 0.22))
    left_controller.add_child(left_hand_mesh)
    right_controller.add_child(right_hand_mesh)

func _make_hand_visual(tint: Color) -> MeshInstance3D:
    var visual := MeshInstance3D.new()
    var mesh := SphereMesh.new()
    mesh.radius = HAND_RADIUS
    mesh.height = HAND_RADIUS * 2.0
    visual.mesh = mesh
    var mat := StandardMaterial3D.new()
    mat.albedo_color = tint
    mat.roughness = 0.55
    visual.material_override = mat
    return visual

func _physics_process(delta: float) -> void:
    if not is_instance_valid(origin):
        return

    var left_now := left_controller.global_position
    var right_now := right_controller.global_position

    if left_ready:
        _try_push(left_now, previous_left, delta)
    if right_ready:
        _try_push(right_now, previous_right, delta)

    previous_left = left_now
    previous_right = right_now
    left_ready = true
    right_ready = true

    velocity.y -= GRAVITY * delta
    velocity = velocity.limit_length(MAX_SPEED)
    origin.position += velocity * delta

    # Softly stop horizontal drift when the player is not pushing.
    velocity.x = move_toward(velocity.x, 0.0, 0.16 * delta)
    velocity.z = move_toward(velocity.z, 0.0, 0.16 * delta)

    # Keep the tracked head above the floor; no visible body is created.
    var head_world_y := camera.global_position.y
    if head_world_y < 1.05:
        origin.position.y += (1.05 - head_world_y)
        velocity.y = maxf(velocity.y, 0.0)

func _try_push(hand_now: Vector3, hand_previous: Vector3, delta: float) -> void:
    var hand_motion := hand_now - hand_previous
    if hand_motion.length_squared() < 0.000001:
        return

    var query := PhysicsShapeQueryParameters3D.new()
    var sphere := SphereShape3D.new()
    sphere.radius = HAND_RADIUS
    query.shape = sphere
    query.transform = Transform3D(Basis.IDENTITY, hand_now)
    query.collision_mask = 1
    query.collide_with_bodies = true
    query.collide_with_areas = false

    var hits := get_world_3d().direct_space_state.intersect_shape(query, 8)
    if not hits.is_empty():
        # Push the player opposite the direction the contacting hand moved.
        var push := -hand_motion * PUSH_GAIN / maxf(delta, 0.001)
        push.y *= 0.85
        velocity += push
        velocity = velocity.limit_length(MAX_SPEED)

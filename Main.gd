extends Node3D

const ROOM_SIZE := 8.0
const ROOM_HEIGHT := 3.2
const HAND_RADIUS := 0.095
const PUSH_GAIN := 1.45
const MAX_SPEED := 7.5
const GRAVITY := 9.8
const WALK_SPEED := 3.0
const TURN_SPEED := 2.2
const TELEPORT_RANGE := 12.0

enum MovementMode { SMOOTH, TELEPORT, GORILLA }
var movement_mode: MovementMode = MovementMode.SMOOTH
var menu_open := false
var menu_was_pressed := false
var menu_axis_latched := false
var prompt_time_left := 5.0
var teleport_was_pressed := false

var xr_interface: XRInterface
var origin: XROrigin3D
var camera: XRCamera3D
var left_controller: XRController3D
var right_controller: XRController3D
var left_hand_mesh: MeshInstance3D
var right_hand_mesh: MeshInstance3D
var mode_label: Label3D
var velocity := Vector3.ZERO
var previous_left := Vector3.ZERO
var previous_right := Vector3.ZERO
var left_ready := false
var right_ready := false
var world_environment: WorldEnvironment

func _ready() -> void:
    _build_room()
    _build_xr_rig()
    _build_mode_display()
    xr_interface = XRServer.find_interface("OpenXR")
    if xr_interface and xr_interface.is_initialized():
        get_viewport().use_xr = true
    else:
        push_warning("OpenXR is not active. The scene can still be inspected in desktop mode.")
    prompt_time_left = 5.0
    _refresh_mode_display()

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
    body.collision_layer = 1
    body.collision_mask = 1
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

func _build_mode_display() -> void:
    mode_label = Label3D.new()
    mode_label.name = "MovementSettings"
    mode_label.position = Vector3(0.0, -0.18, -1.35)
    mode_label.font_size = 48
    mode_label.pixel_size = 0.0015
    mode_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
    mode_label.no_depth_test = true
    mode_label.modulate = Color(0.85, 0.95, 1.0)
    camera.add_child(mode_label)

func _mode_name() -> String:
    match movement_mode:
        MovementMode.SMOOTH:
            return "SMOOTH"
        MovementMode.TELEPORT:
            return "TELEPORT"
        MovementMode.GORILLA:
            return "GORILLA TAG"
    return "SMOOTH"

func _refresh_mode_display() -> void:
    if not is_instance_valid(mode_label):
        return
    if menu_open:
        mode_label.visible = true
        mode_label.text = "MOVEMENT SETTINGS\\n< " + _mode_name() + " >\\nLEFT STICK LEFT / RIGHT TO CHANGE\\nMENU BUTTON OR Y TO CLOSE"
    else:
        mode_label.text = "MOVEMENT: " + _mode_name() + "\\nPRESS LEFT MENU BUTTON FOR SETTINGS"
        mode_label.visible = prompt_time_left > 0.0

func _read_stick(controller: XRController3D) -> Vector2:
    if not is_instance_valid(controller):
        return Vector2.ZERO
    return controller.get_vector2("primary")

func _menu_button_down() -> bool:
    # Godot OpenXR calls the Quest Touch menu input "menu_button".
    # Y is a backup toggle if a runtime does not expose the menu binding.
    return left_controller.is_button_pressed("menu_button") or left_controller.is_button_pressed("by_button")

func _trigger_down(controller: XRController3D) -> bool:
    return controller.get_float("trigger") > 0.75

func _cycle_mode(direction: int) -> void:
    var count := 3
    movement_mode = posmod(int(movement_mode) + direction, count)
    velocity = Vector3.ZERO
    left_ready = false
    right_ready = false
    _refresh_mode_display()

func _physics_process(delta: float) -> void:
    if not is_instance_valid(origin):
        return

    # The startup/help prompt and the mode confirmation disappear after five seconds.
    if not menu_open and prompt_time_left > 0.0:
        prompt_time_left = maxf(0.0, prompt_time_left - delta)
        if prompt_time_left <= 0.0:
            mode_label.visible = false

    var menu_pressed := _menu_button_down()
    if menu_pressed and not menu_was_pressed:
        menu_open = not menu_open
        if menu_open:
            menu_axis_latched = true
        else:
            prompt_time_left = 5.0
        _refresh_mode_display()
    menu_was_pressed = menu_pressed

    var left_stick := _read_stick(left_controller)
    if menu_open:
        # Change only once per deliberate stick flick, not every physics frame.
        if absf(left_stick.x) < 0.25:
            menu_axis_latched = false
        elif not menu_axis_latched and left_stick.x > 0.65:
            _cycle_mode(1)
            menu_axis_latched = true
        elif not menu_axis_latched and left_stick.x < -0.65:
            _cycle_mode(-1)
            menu_axis_latched = true
        return

    if movement_mode == MovementMode.SMOOTH:
        _smooth_move(left_stick, _read_stick(right_controller), delta)
    elif movement_mode == MovementMode.TELEPORT:
        _teleport_update(delta)
    elif movement_mode == MovementMode.GORILLA:
        _gorilla_move(delta)

func _smooth_move(move_input: Vector2, turn_input: Vector2, delta: float) -> void:
    var head_basis := camera.global_transform.basis
    var forward := -head_basis.z
    forward.y = 0.0
    forward = forward.normalized()
    var right := head_basis.x
    right.y = 0.0
    right = right.normalized()
    var direction := (right * move_input.x + forward * move_input.y)
    if direction.length_squared() > 1.0:
        direction = direction.normalized()
    velocity.x = direction.x * WALK_SPEED
    velocity.z = direction.z * WALK_SPEED
    origin.rotate_y(-turn_input.x * TURN_SPEED * delta)
    _apply_gravity_and_floor(delta)

func _teleport_update(_delta: float) -> void:
    var pressed := _trigger_down(left_controller)
    if pressed and not teleport_was_pressed:
        var start := left_controller.global_position
        var forward := -left_controller.global_transform.basis.z
        var end := start + forward * TELEPORT_RANGE
        var query := PhysicsRayQueryParameters3D.create(start, end)
        query.collision_mask = 1
        var hit := get_world_3d().direct_space_state.intersect_ray(query)
        if not hit.is_empty():
            var destination: Vector3 = hit.position
            # Only teleport to floor-like surfaces, not walls.
            if hit.normal.y > 0.65:
                var horizontal_delta := destination - camera.global_position
                horizontal_delta.y = 0.0
                origin.global_position += horizontal_delta
                velocity = Vector3.ZERO
    teleport_was_pressed = pressed

func _gorilla_move(delta: float) -> void:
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
    _apply_gravity_and_floor(delta)

func _apply_gravity_and_floor(delta: float) -> void:
    velocity.y -= GRAVITY * delta
    velocity = velocity.limit_length(MAX_SPEED)
    origin.position += velocity * delta
    var head_world_y := camera.global_position.y
    if head_world_y < 1.05:
        origin.position.y += (1.05 - head_world_y)
        velocity.y = maxf(velocity.y, 0.0)
    # Keep the player within the room footprint.
    var limit := ROOM_SIZE * 0.5 - 0.45
    origin.position.x = clampf(origin.position.x, -limit, limit)
    origin.position.z = clampf(origin.position.z, -limit, limit)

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
        var push := -hand_motion * PUSH_GAIN / maxf(delta, 0.001)
        push.y *= 0.85
        velocity += push
        velocity = velocity.limit_length(MAX_SPEED)

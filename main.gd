extends Node3D
## T04 experiment: start a WebXR "immersive-ar" session and place a model in it.
##
## WebXR is the browser's API for AR and VR. Godot wraps it in WebXRInterface,
## which is only available in web exports. Browsers only allow an AR session to
## start from a user action, so the session is started from a button press.
##
## Hit-testing (pointing at a real surface and getting its position) is not
## exposed by WebXRInterface, so webxr_hit_test.js does it in the browser.
## GDScript talks to that script through JavaScriptBridge, Godot's bridge to the
## browser's JavaScript in web exports. A green ring (the reticle) shows the
## surface the camera points at; tapping the screen places the model there.
##
## The model is a glTF file that is downloaded while the page runs, because the
## v0.2 viewer must open files that are not part of the export. The box is shown
## until the file is loaded, and stays if loading fails.

const SESSION_MODE := "immersive-ar"
const HIT_TEST_SCRIPT := "res://webxr_hit_test.js"
const BOX_HALF_HEIGHT := 0.5
## Relative to the page's address. The file is in web/ in the repository.
const MODEL_FILE := "test_room.gltf"

var _webxr: WebXRInterface
## The JavaScript object window.godohomeHitTest, or null outside the web.
var _hit_test: JavaScriptObject
var _last_hit_status := ""
## The loaded glTF model, or null while only the box is available. Its origin is
## on the floor in the middle of the door, and the room extends towards -z.
var _model: Node3D

@onready var _ui: CanvasLayer = $UI
@onready var _button: Button = $UI/Panel/StartARButton
@onready var _status: Label = $UI/Panel/StatusLabel
@onready var _camera: XRCamera3D = $XROrigin3D/XRCamera3D
@onready var _box: MeshInstance3D = $Box
@onready var _reticle: MeshInstance3D = $Reticle


func _ready() -> void:
	_button.pressed.connect(_on_start_ar_pressed)

	_webxr = XRServer.find_interface("WebXR") as WebXRInterface
	if _webxr == null:
		_status.text = "WebXR is not available (only in a web export)."
		return

	_load_hit_test_script()
	_load_model()

	_webxr.session_supported.connect(_on_session_supported)
	_webxr.session_started.connect(_on_session_started)
	_webxr.session_ended.connect(_on_session_ended)
	_webxr.session_failed.connect(_on_session_failed)
	# "select" is sent when the user taps the screen during the AR session.
	_webxr.select.connect(_on_select)

	# Asynchronous: the answer arrives through the session_supported signal.
	_webxr.is_session_supported(SESSION_MODE)


func _process(_delta: float) -> void:
	if _hit_test == null:
		return
	var status: String = _hit_test.status
	if status != _last_hit_status:
		_last_hit_status = status
		print("Hit-test: ", status)
	var hit: Variant = _parse_hit(_hit_test.hit)
	_reticle.visible = hit != null
	if hit != null:
		_reticle.transform = hit


## Must run before the session starts, so the script can capture the session.
func _load_hit_test_script() -> void:
	var code := FileAccess.get_file_as_string(HIT_TEST_SCRIPT)
	if code.is_empty():
		push_error("Could not read %s" % HIT_TEST_SCRIPT)
		return
	JavaScriptBridge.eval(code, true)
	_hit_test = JavaScriptBridge.get_interface("godohomeHitTest")


## Turns "x,y,z,qx,qy,qz,qw" into a Transform3D, or returns null when empty.
func _parse_hit(text: String) -> Variant:
	if text.is_empty():
		return null
	var v := text.split_floats(",")
	if v.size() != 7:
		return null
	var rotation := Quaternion(v[3], v[4], v[5], v[6])
	return Transform3D(Basis(rotation), Vector3(v[0], v[1], v[2]))


## Downloads the glTF file and replaces the box with it.
func _load_model() -> void:
	var started := Time.get_ticks_msec()
	# HTTPRequest needs a full address, so let the browser resolve it.
	var url: String = JavaScriptBridge.eval(
			"new URL('%s', document.baseURI).href" % MODEL_FILE, true)
	var request := HTTPRequest.new()
	# The browser already unpacks compressed responses. Without this, Godot tries
	# to unpack them again and fails on servers that compress, like GitHub Pages.
	request.accept_gzip = false
	add_child(request)
	var error := request.request(url)
	if error != OK:
		push_error("Could not request the model: %s" % error_string(error))
		request.queue_free()
		return
	# Waits here, without blocking the page, until the download is finished.
	var response: Array = await request.request_completed
	request.queue_free()
	var http_status: int = response[1]
	var bytes: PackedByteArray = response[3]
	if response[0] != HTTPRequest.RESULT_SUCCESS or http_status != 200:
		push_error("Could not download the model: result %d, HTTP status %d" % [
			response[0], http_status])
		return
	var downloaded := Time.get_ticks_msec()

	# GLTFDocument reads the file, GLTFState holds what it contains.
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	error = document.append_from_buffer(bytes, "", state)
	if error != OK:
		push_error("Could not read the model: %s" % error_string(error))
		return
	_model = document.generate_scene(state) as Node3D
	if _model == null:
		push_error("The model has no 3D scene.")
		return

	# Take over the place of the box, also if AR has already started.
	_model.position = _box.position - Vector3.UP * BOX_HALF_HEIGHT
	_model.visible = _box.visible
	_box.visible = false
	add_child(_model)
	print("Model loaded: %d bytes, downloaded in %d ms, built in %d ms, size %s m" % [
		bytes.size(), downloaded - started, Time.get_ticks_msec() - downloaded,
		_get_size(_model)])


## The size of the box around all meshes in the model, to check its units.
func _get_size(model: Node3D) -> Vector3:
	var bounds := AABB()
	var is_first := true
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		var to_model := model.global_transform.affine_inverse() * mesh.global_transform
		var mesh_bounds := to_model * mesh.get_aabb()
		bounds = mesh_bounds if is_first else bounds.merge(mesh_bounds)
		is_first = false
	return bounds.size


## Shows or hides the model, or the box when no model is loaded.
func _set_model_visible(shown: bool) -> void:
	if _model != null:
		_model.visible = shown
	else:
		_box.visible = shown


func _on_session_supported(session_mode: String, supported: bool) -> void:
	if session_mode != SESSION_MODE:
		return
	_button.disabled = not supported
	_status.text = "AR is supported." if supported else "AR is not supported in this browser."


func _on_start_ar_pressed() -> void:
	_webxr.session_mode = SESSION_MODE
	# "local-floor": the origin is on the floor below where the session starts.
	# "local" is the fallback if the device cannot find the floor.
	_webxr.requested_reference_space_types = "local-floor, local"
	_webxr.required_features = "local"
	_webxr.optional_features = "local-floor, hit-test"
	if not _webxr.initialize():
		_status.text = "Could not start the AR session."


func _on_session_started() -> void:
	_ui.visible = false
	# Hidden until the user taps a surface. The height of "local-floor" cannot be
	# trusted: in tests it was up to 0.7 m below the real floor.
	_set_model_visible(false)
	# Let the camera image show through where nothing is drawn.
	get_viewport().transparent_bg = true
	# Render the main viewport through the XR interface.
	get_viewport().use_xr = true
	print("AR started. Reference space: %s. Enabled features: %s" % [
		_webxr.reference_space_type, _webxr.enabled_features])
	if _hit_test != null:
		# Use the same reference space as Godot, so positions match.
		_hit_test.start(_webxr.reference_space_type)


func _on_select(_input_source_id: int) -> void:
	if not _reticle.visible:
		return
	# Keep the model upright and standing on the surface the reticle is on.
	var point := _reticle.global_position
	if _model != null:
		_model.global_position = point
		# Turn the door towards the user, so the room extends away from them.
		var to_user := _camera.global_position - point
		_model.rotation = Vector3(0, atan2(to_user.x, to_user.z), 0)
	else:
		_box.global_position = point + Vector3.UP * BOX_HALF_HEIGHT
	_set_model_visible(true)
	print("Model placed at ", point)


func _on_session_ended() -> void:
	get_viewport().use_xr = false
	get_viewport().transparent_bg = false
	_reticle.visible = false
	_set_model_visible(true)
	_ui.visible = true
	_status.text = "AR session ended."


func _on_session_failed(message: String) -> void:
	_status.text = "AR session failed: %s" % message

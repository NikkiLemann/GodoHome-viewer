extends Node3D
## T04 experiment: start a WebXR "immersive-ar" session and show a 1 m box.
##
## WebXR is the browser's API for AR and VR. Godot wraps it in WebXRInterface,
## which is only available in web exports. Browsers only allow an AR session to
## start from a user action, so the session is started from a button press.
##
## Hit-testing (pointing at a real surface and getting its position) is not
## exposed by WebXRInterface, so webxr_hit_test.js does it in the browser.
## GDScript talks to that script through JavaScriptBridge, Godot's bridge to the
## browser's JavaScript in web exports. A green ring (the reticle) shows the
## surface the camera points at; tapping the screen places the box there.

const SESSION_MODE := "immersive-ar"
const HIT_TEST_SCRIPT := "res://webxr_hit_test.js"
const BOX_HALF_HEIGHT := 0.5

var _webxr: WebXRInterface
## The JavaScript object window.godohomeHitTest, or null outside the web.
var _hit_test: JavaScriptObject
var _last_hit_status := ""

@onready var _ui: CanvasLayer = $UI
@onready var _button: Button = $UI/Panel/StartARButton
@onready var _status: Label = $UI/Panel/StatusLabel
@onready var _box: MeshInstance3D = $Box
@onready var _reticle: MeshInstance3D = $Reticle


func _ready() -> void:
	_button.pressed.connect(_on_start_ar_pressed)

	_webxr = XRServer.find_interface("WebXR") as WebXRInterface
	if _webxr == null:
		_status.text = "WebXR is not available (only in a web export)."
		return

	_load_hit_test_script()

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
	_box.visible = false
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
	# Keep the box upright and standing on the surface the reticle is on.
	var point := _reticle.global_position
	_box.global_position = point + Vector3.UP * BOX_HALF_HEIGHT
	_box.visible = true
	print("Box placed at ", point)


func _on_session_ended() -> void:
	get_viewport().use_xr = false
	get_viewport().transparent_bg = false
	_reticle.visible = false
	_box.visible = true
	_ui.visible = true
	_status.text = "AR session ended."


func _on_session_failed(message: String) -> void:
	_status.text = "AR session failed: %s" % message

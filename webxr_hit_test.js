// T04 experiment: WebXR hit-testing next to Godot.
//
// Godot's WebXRInterface starts the AR session but does not expose hit-testing.
// This script wraps navigator.xr.requestSession so it gets the same session
// that Godot starts, asks the browser for a hit-test source that points
// straight out from the camera, and stores the latest hit every frame.
//
// GDScript reads it through JavaScriptBridge.get_interface("godohomeHitTest"):
// - start(referenceSpaceType): call after Godot's session has started, with
//   the reference space Godot uses, so both use the same coordinates.
// - hit: "" when nothing is hit, otherwise "x,y,z,qx,qy,qz,qw" (position in
//   meters and orientation as a quaternion; the y axis is the surface normal).
// - status: a short text describing what happened, for debugging.
//
// WebXR and Godot both use meters with x right, y up and -z forward, so the
// values can be used in Godot without conversion.
(function () {
  const state = {
    session: null,
    source: null,
    space: null,
    hit: "",
    status: "waiting for an AR session",
    start: start,
  };
  window.godohomeHitTest = state;

  if (!navigator.xr) {
    state.status = "WebXR not available";
    return;
  }

  const originalRequestSession = navigator.xr.requestSession.bind(navigator.xr);
  navigator.xr.requestSession = async function (mode, options) {
    const session = await originalRequestSession(mode, options);
    if (mode === "immersive-ar") {
      state.session = session;
      state.source = null;
      state.space = null;
      state.hit = "";
      state.status = "session captured";
      session.addEventListener("end", function () {
        state.session = null;
        state.source = null;
        state.space = null;
        state.hit = "";
        state.status = "session ended";
      });
    }
    return session;
  };

  async function start(referenceSpaceType) {
    const session = state.session;
    if (!session) {
      state.status = "no captured session";
      return;
    }
    if (typeof session.requestHitTestSource !== "function") {
      state.status = "hit-test not supported by this browser";
      return;
    }
    try {
      const viewerSpace = await session.requestReferenceSpace("viewer");
      state.source = await session.requestHitTestSource({ space: viewerSpace });
      state.space = await session.requestReferenceSpace(referenceSpaceType);
      state.status = "hit-test running in " + referenceSpaceType;
      session.requestAnimationFrame(onFrame);
    } catch (error) {
      state.status = "hit-test failed: " + error;
      console.error("godohomeHitTest:", error);
    }
  }

  function onFrame(time, frame) {
    const session = frame.session;
    if (session !== state.session || !state.source) {
      return;
    }
    const results = frame.getHitTestResults(state.source);
    const pose = results.length > 0 ? results[0].getPose(state.space) : null;
    if (pose) {
      const p = pose.transform.position;
      const o = pose.transform.orientation;
      state.hit = [p.x, p.y, p.z, o.x, o.y, o.z, o.w].join(",");
    } else {
      state.hit = "";
    }
    session.requestAnimationFrame(onFrame);
  }
})();

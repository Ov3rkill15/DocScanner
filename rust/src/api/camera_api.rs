pub use crate::error::DocError;
use crate::camera::session;
use crate::frb_generated::StreamSink;
pub use crate::pipeline::recipe::Point2D;

/// What the back camera offers, known before the preview surface is created.
#[derive(Clone, Debug)]
pub struct CameraInfo {
    pub preview_width: u32,
    pub preview_height: u32,
    /// Clockwise turn that makes sensor frames upright on a portrait phone.
    pub sensor_orientation: i32,
    pub has_torch: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CameraEventKind {
    /// Outline update from one preview frame.
    Frame,
    /// A photo is being taken. Exactly one `PageReady` or `ShotFailed` follows.
    ShotStarted,
    /// The photo is saved at `path` with its outline and thumbnail.
    PageReady,
    /// One photo failed; the camera keeps running.
    ShotFailed,
    /// The camera stopped working and must be opened again.
    Stopped,
}

#[derive(Clone, Debug)]
pub struct CameraEvent {
    pub kind: CameraEventKind,
    /// Corners TL, TR, BR, BL in upright 0.0..=1.0 coordinates; empty without a page.
    pub quad: Vec<Point2D>,
    /// How close the page is to being held still long enough, 0.0..=1.0.
    pub steadiness: f32,
    /// On `Frame`: a table or printed border is in view, but not the edges of the page.
    pub only_print: bool,
    pub frames_per_second: f32,
    pub analysis_ms: f32,
    pub path: Option<String>,
    /// On `PageReady`: the outline is missing or unsure, so the user should check it.
    pub doubtful: bool,
    /// On `PageReady`: the print is clearly out of focus or shaken.
    pub blurry: bool,
    /// On `PageReady`: it shows the same page as the photo before it.
    pub repeated: bool,
    /// On `PageReady`: quarter turns clockwise that make the photo upright.
    pub quarter_turns: i32,
    pub thumbnail: Option<Vec<u8>>,
    pub message: Option<String>,
}

impl CameraEvent {
    #[cfg(target_os = "android")]
    pub(crate) fn new(kind: CameraEventKind) -> Self {
        Self {
            kind,
            quad: Vec::new(),
            steadiness: 0.0,
            only_print: false,
            frames_per_second: 0.0,
            analysis_ms: 0.0,
            path: None,
            doubtful: false,
            blurry: false,
            repeated: false,
            quarter_turns: 0,
            thumbnail: None,
            message: None,
        }
    }
}

/// Reads the back camera's sizes without opening it.
pub fn camera_info() -> Result<CameraInfo, DocError> {
    session::info()
}

/// Opens the camera on the surface attached from Kotlin and streams events until it stops.
/// Photos are written to `output_dir`.
pub fn camera_start(
    output_dir: String,
    auto_capture: bool,
    sink: StreamSink<CameraEvent>,
) -> Result<(), DocError> {
    session::start(output_dir, auto_capture, sink)
}

/// Takes a photo. Returns false when the previous one has not left the camera yet.
pub fn camera_capture() -> Result<bool, DocError> {
    session::capture()
}

pub fn camera_set_torch(enabled: bool) -> Result<(), DocError> {
    session::set_torch(enabled)
}

/// Focuses and meters on an upright 0.0..=1.0 point.
pub fn camera_focus_at(point: Point2D) -> Result<(), DocError> {
    session::focus_at(point)
}

pub fn camera_set_auto_capture(enabled: bool) {
    session::set_auto_capture(enabled)
}

/// Closes the camera. Safe to call when it is not open.
pub fn camera_stop() {
    session::stop()
}

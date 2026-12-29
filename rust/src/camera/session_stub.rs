//! Stands in for the camera on desktop builds, where only the tests run.

use crate::api::camera_api::{CameraEvent, CameraInfo, Point2D};
use crate::error::DocError;
use crate::frb_generated::StreamSink;

fn unsupported<T>() -> Result<T, DocError> {
    Err(DocError::CameraFailed(
        "Kamera hanya tersedia di Android".to_string(),
    ))
}

pub fn info() -> Result<CameraInfo, DocError> {
    unsupported()
}

pub fn start(_: String, _: bool, _: StreamSink<CameraEvent>) -> Result<(), DocError> {
    unsupported()
}

pub fn capture() -> Result<bool, DocError> {
    unsupported()
}

pub fn set_torch(_: bool) -> Result<(), DocError> {
    unsupported()
}

pub fn focus_at(_: Point2D) -> Result<(), DocError> {
    unsupported()
}

pub fn set_auto_capture(_: bool) {}

pub fn stop() {}

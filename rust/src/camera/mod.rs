//! In-app document camera. Everything here is Rust: Kotlin only asks for the camera permission
//! and hands over the Surface that Flutter shows.

pub mod detect;
#[cfg(target_os = "android")]
mod gravity;
#[cfg(target_os = "android")]
mod jni;
mod outline;
pub mod page_change;
#[cfg(target_os = "android")]
mod perf;
#[cfg_attr(not(target_os = "android"), path = "session_stub.rs")]
pub mod session;
pub mod sharpness;
pub mod sizes;
pub mod still;
pub mod tilt;
pub mod tracker;

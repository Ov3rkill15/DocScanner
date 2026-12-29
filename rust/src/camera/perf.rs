//! Speed notes in the phone's system log, readable with `adb logcat -s DocScannerCamera`.
//! One line when the camera opens and one when it closes, so logging costs nothing while
//! scanning. They hold only timings and light settings, never picture content or file names.

use std::ffi::CString;
use std::sync::atomic::{AtomicI64, AtomicU32, Ordering};
use std::time::{Duration, Instant};

use ndk_sys::{__android_log_write, android_LogPriority};

#[link(name = "log")]
extern "C" {}

const WINDOW: Duration = Duration::from_secs(2);

pub fn log(message: &str) {
    let Ok(text) = CString::new(message) else {
        return;
    };
    let info = android_LogPriority::ANDROID_LOG_INFO.0 as i32;
    unsafe { __android_log_write(info, c"DocScannerCamera".as_ptr(), text.as_ptr()) };
}

/// Written by the camera's result callback, read by the analysis thread.
#[derive(Default)]
pub struct CameraStats {
    pub frames: AtomicU32,
    pub exposure_ns: AtomicI64,
}

/// Sums up one camera session. The slowest stretch is kept with its exposure time, which tells
/// a camera slowed by dim light from one slowed by late buffers.
pub struct Report {
    started: Instant,
    window: Instant,
    frames: u32,
    slowest: Option<(f32, f32)>,
    analysed: u32,
    total_ms: f32,
    longest_ms: f32,
}

impl Report {
    pub fn new() -> Self {
        let now = Instant::now();
        Self {
            started: now,
            window: now,
            frames: 0,
            slowest: None,
            analysed: 0,
            total_ms: 0.0,
            longest_ms: 0.0,
        }
    }

    pub fn add(&mut self, analysis_ms: f32, camera: &CameraStats) {
        self.analysed += 1;
        self.total_ms += analysis_ms;
        self.longest_ms = self.longest_ms.max(analysis_ms);
        let elapsed = self.window.elapsed();
        if elapsed < WINDOW {
            return;
        }
        let frames = camera.frames.swap(0, Ordering::Relaxed);
        let fps = frames as f32 / elapsed.as_secs_f32();
        if self.slowest.is_none_or(|(slowest, _)| fps < slowest) {
            let exposure_ms = camera.exposure_ns.load(Ordering::Relaxed) as f32 / 1e6;
            self.slowest = Some((fps, exposure_ms));
        }
        self.frames += frames;
        self.window = Instant::now();
    }

    pub fn finish(&self) {
        let Some((slowest_fps, exposure_ms)) = self.slowest else {
            return;
        };
        log(&format!(
            "closed: camera {:.1} fps, slowest 2 s {slowest_fps:.1} fps at {exposure_ms:.1} ms \
             exposure, detection {:.1} ms average, {:.1} ms longest",
            self.frames as f32 / self.window.duration_since(self.started).as_secs_f32(),
            self.total_ms / self.analysed as f32,
            self.longest_ms,
        ));
    }
}

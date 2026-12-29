//! Camera2 NDK session: preview to Flutter's surface, small YUV frames for outline detection and
//! full-size JPEG photos.
//!
//! Camera callbacks receive a session number, never a pointer. They look the session up in
//! `ACTIVE`, so a callback that arrives after `stop` finds nothing and returns.

use std::ffi::{c_char, c_int, c_void, CStr, CString};
use std::path::PathBuf;
use std::ptr::{null, null_mut};
use std::sync::atomic::{AtomicBool, AtomicI32, AtomicU64, AtomicU8, Ordering};
use std::sync::mpsc::{channel, Sender};
use std::sync::{Arc, Condvar, Mutex, MutexGuard};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use ndk_sys::*;

use super::detect::{detect_page, rotate_point, rotate_quad, Quad};
use super::gravity::Gravity;
use super::jni::{take_window, Window};
use super::page_change::PageLook;
use super::perf::{log, CameraStats, Report};
use super::sizes::{choose_frame_rate, choose_sizes, Size};
use super::still::{process_still, save_photo};
use super::tracker::{AutoShutter, QuadTracker, SAME_PAGE};
use crate::api::camera_api::{CameraEvent, CameraEventKind, CameraInfo};
use crate::error::DocError;
use crate::frb_generated::StreamSink;
use crate::imaging::codec::store_view;
use crate::pipeline::recipe::Point2D;

#[link(name = "camera2ndk")]
extern "C" {}

extern "C" {
    fn dlopen(name: *const c_char, flags: c_int) -> *mut c_void;
    fn dlsym(library: *mut c_void, name: *const c_char) -> *mut c_void;
}
const RTLD_NOW: c_int = 2;

/// How long a tap waits for focus before the photo is taken anyway.
const FOCUS_WAIT: Duration = Duration::from_millis(400);
/// A tap this soon after an automatic photo is meant for the same page.
const TAP_AFTER_AUTO: Duration = Duration::from_millis(900);
const PHOTO_TIMEOUT: Duration = Duration::from_secs(4);
/// How long a tapped focus point is kept before continuous focus takes over again.
const TAP_FOCUS_HOLD: Duration = Duration::from_secs(4);
const JPEG_QUALITY: u8 = 95;

const FORMAT_PRIVATE: i32 = 0x22;
const FORMAT_YUV: i32 = 0x23;
const FORMAT_JPEG: i32 = 0x100;
/// The camera driver's own name for JPEG, which some phones pass through unchanged.
const FORMAT_BLOB: i32 = 0x21;

const AF_OFF: u8 = 0;
const AF_AUTO: u8 = 1;
const AF_CONTINUOUS_PICTURE: u8 = 4;
const AF_STATE_PASSIVE_SCAN: u8 = 1;
const AF_STATE_ACTIVE_SCAN: u8 = 3;

type Tag = acamera_metadata_tag;

static ACTIVE: Mutex<Option<Arc<Shared>>> = Mutex::new(None);
static HARDWARE: Mutex<Option<Hardware>> = Mutex::new(None);
/// Serializes start and stop, which arrive on different bridge threads.
static LIFECYCLE: Mutex<()> = Mutex::new(());
static NEXT_SESSION: AtomicU64 = AtomicU64::new(1);

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|e| e.into_inner())
}

fn failed(message: impl Into<String>) -> DocError {
    DocError::CameraFailed(message.into())
}

fn check(status: camera_status_t, step: &str) -> Result<(), DocError> {
    match status {
        camera_status_t::ACAMERA_OK => Ok(()),
        camera_status_t::ACAMERA_ERROR_PERMISSION_DENIED => {
            Err(failed("Izin kamera belum diberikan"))
        }
        camera_status_t::ACAMERA_ERROR_CAMERA_IN_USE
        | camera_status_t::ACAMERA_ERROR_MAX_CAMERA_IN_USE => {
            Err(failed("Kamera sedang dipakai aplikasi lain"))
        }
        camera_status_t::ACAMERA_ERROR_CAMERA_DISABLED => {
            Err(failed("Kamera dinonaktifkan di perangkat ini"))
        }
        other => Err(failed(format!("{step} gagal (kode {})", other.0))),
    }
}

fn check_media(status: media_status_t, step: &str) -> Result<(), DocError> {
    if status == media_status_t::AMEDIA_OK {
        Ok(())
    } else {
        Err(failed(format!("{step} gagal (kode {})", status.0)))
    }
}

// ---------------------------------------------------------------------------------------------
// Camera choice

struct Chosen {
    id: CString,
    orientation: i32,
    has_torch: bool,
    af_mode: u8,
    can_tap_focus: bool,
    frame_rate: Option<[i32; 2]>,
    /// left, top, width, height
    active_array: [i32; 4],
    preview: Size,
    analysis: Size,
    photo: Size,
}

struct Manager(*mut ACameraManager);

impl Manager {
    fn new() -> Result<Self, DocError> {
        let raw = unsafe { ACameraManager_create() };
        if raw.is_null() {
            return Err(failed("Layanan kamera tidak tersedia"));
        }
        Ok(Self(raw))
    }
}

impl Drop for Manager {
    fn drop(&mut self) {
        unsafe { ACameraManager_delete(self.0) };
    }
}

struct Metadata(*mut ACameraMetadata);

impl Drop for Metadata {
    fn drop(&mut self) {
        unsafe { ACameraMetadata_free(self.0) };
    }
}

unsafe fn entry(metadata: *const ACameraMetadata, tag: Tag) -> Option<ACameraMetadata_const_entry> {
    let mut entry: ACameraMetadata_const_entry = std::mem::zeroed();
    let status = ACameraMetadata_getConstEntry(metadata, tag.0, &mut entry);
    (status == camera_status_t::ACAMERA_OK && entry.count > 0).then_some(entry)
}

unsafe fn read_u8s(metadata: *const ACameraMetadata, tag: Tag) -> Vec<u8> {
    entry(metadata, tag)
        .map(|e| std::slice::from_raw_parts(e.data.u8_, e.count as usize).to_vec())
        .unwrap_or_default()
}

unsafe fn read_i32s(metadata: *const ACameraMetadata, tag: Tag) -> Vec<i32> {
    entry(metadata, tag)
        .map(|e| std::slice::from_raw_parts(e.data.i32_, e.count as usize).to_vec())
        .unwrap_or_default()
}

fn choose_camera(manager: &Manager) -> Result<Chosen, DocError> {
    let ids: Vec<CString> = unsafe {
        let mut list = null_mut();
        check(
            ACameraManager_getCameraIdList(manager.0, &mut list),
            "Membaca daftar kamera",
        )?;
        let ids = (0..(*list).numCameras as usize)
            .map(|i| CStr::from_ptr(*(*list).cameraIds.add(i)).to_owned())
            .collect();
        ACameraManager_deleteCameraIdList(list);
        ids
    };
    // The first back camera is the main one on Android phones.
    for id in ids {
        if let Some(chosen) = describe_back_camera(manager, id)? {
            return Ok(chosen);
        }
    }
    Err(failed("Kamera belakang tidak ditemukan"))
}

fn describe_back_camera(manager: &Manager, id: CString) -> Result<Option<Chosen>, DocError> {
    let metadata = unsafe {
        let mut raw = null_mut();
        check(
            ACameraManager_getCameraCharacteristics(manager.0, id.as_ptr(), &mut raw),
            "Membaca data kamera",
        )?;
        Metadata(raw)
    };
    let u8s = |tag| unsafe { read_u8s(metadata.0, tag) };
    let i32s = |tag| unsafe { read_i32s(metadata.0, tag) };

    let back = acamera_metadata_enum_acamera_lens_facing::ACAMERA_LENS_FACING_BACK.0 as u8;
    if u8s(Tag::ACAMERA_LENS_FACING).first() != Some(&back) {
        return Ok(None);
    }

    let configs = i32s(Tag::ACAMERA_SCALER_AVAILABLE_STREAM_CONFIGURATIONS);
    let sizes = |formats: &[i32]| -> Vec<Size> {
        configs
            .chunks_exact(4)
            .filter(|c| formats.contains(&c[0]) && c[3] == 0)
            .map(|c| Size {
                width: c[1],
                height: c[2],
            })
            .collect()
    };
    let yuv = sizes(&[FORMAT_YUV]);
    let mut on_screen = sizes(&[FORMAT_PRIVATE]);
    if on_screen.is_empty() {
        // Android guarantees that sizes offered for YUV also work on screen.
        on_screen.clone_from(&yuv);
    }
    let Some((preview, analysis, photo)) =
        choose_sizes(&on_screen, &yuv, &sizes(&[FORMAT_JPEG, FORMAT_BLOB]))
    else {
        return Ok(None);
    };

    let af_modes = u8s(Tag::ACAMERA_CONTROL_AF_AVAILABLE_MODES);
    let max_regions = i32s(Tag::ACAMERA_CONTROL_MAX_REGIONS);
    let array = i32s(Tag::ACAMERA_SENSOR_INFO_ACTIVE_ARRAY_SIZE);
    Ok(Some(Chosen {
        id,
        orientation: i32s(Tag::ACAMERA_SENSOR_ORIENTATION)
            .first()
            .copied()
            .unwrap_or(90),
        has_torch: u8s(Tag::ACAMERA_FLASH_INFO_AVAILABLE).first() == Some(&1),
        af_mode: [AF_CONTINUOUS_PICTURE, AF_AUTO]
            .into_iter()
            .find(|mode| af_modes.contains(mode))
            .unwrap_or(AF_OFF),
        can_tap_focus: af_modes.contains(&AF_AUTO)
            && max_regions.get(2).is_some_and(|&n| n > 0)
            && array.len() == 4,
        frame_rate: choose_frame_rate(&i32s(Tag::ACAMERA_CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES)),
        active_array: array.try_into().unwrap_or_default(),
        preview,
        analysis,
        photo,
    }))
}

pub fn info() -> Result<CameraInfo, DocError> {
    let chosen = choose_camera(&Manager::new()?)?;
    Ok(CameraInfo {
        preview_width: chosen.preview.width as u32,
        preview_height: chosen.preview.height as u32,
        sensor_orientation: chosen.orientation,
        has_torch: chosen.has_torch,
    })
}

// ---------------------------------------------------------------------------------------------
// State shared with the camera callbacks

struct Frame {
    luma: Vec<u8>,
    width: usize,
    height: usize,
    stride: usize,
}

#[derive(Default)]
struct FrameSlot {
    latest: Option<Frame>,
    /// Buffer handed back by the analysis thread, so frames do not allocate.
    spare: Vec<u8>,
}

#[derive(Default)]
enum Shot {
    #[default]
    Idle,
    /// Asked for, waiting for focus.
    Waiting(Instant),
    /// Sent to the camera, waiting for the JPEG.
    Sent(Instant),
}

struct Photo {
    bytes: Vec<u8>,
    live_quad: Option<Quad>,
    quarter_turns: i32,
}

struct Shared {
    session: u64,
    orientation: i32,
    sink: StreamSink<CameraEvent>,
    closed: AtomicBool,
    /// Held while a callback reads an image, so readers are never deleted under it.
    reading: Mutex<()>,
    frames: Mutex<FrameSlot>,
    frame_ready: Condvar,
    af_state: AtomicU8,
    auto_capture: AtomicBool,
    shot: Mutex<Shot>,
    live_quad: Mutex<Option<Quad>>,
    look: Mutex<Option<PageLook>>,
    /// Set when a photo was sent, so the analysis thread remembers which page it showed. The
    /// inner value is None when no page was visible.
    shot_look: Mutex<Option<Option<PageLook>>>,
    last_auto_shot: Mutex<Option<Instant>>,
    photos: Mutex<Option<Sender<Photo>>>,
    tap_focus_until: Mutex<Option<Instant>>,
    stats: CameraStats,
    /// Which way the phone is held, as quarter turns clockwise for a photo.
    quarter_turns: AtomicI32,
}

impl Shared {
    fn emit(&self, event: CameraEvent) {
        // An error only means that Flutter closed the screen already.
        let _ = self.sink.add(event);
    }

    fn emit_message(&self, kind: CameraEventKind, message: &str) {
        self.emit(CameraEvent {
            message: Some(message.to_string()),
            ..CameraEvent::new(kind)
        });
    }

    fn focus_settled(&self) -> bool {
        !matches!(
            self.af_state.load(Ordering::Relaxed),
            AF_STATE_PASSIVE_SCAN | AF_STATE_ACTIVE_SCAN
        )
    }

    /// Ends a photo that was sent but will not arrive. Reported once, whoever notices first.
    fn shot_failed(&self, message: &str) {
        let shot = std::mem::take(&mut *lock(&self.shot));
        if matches!(shot, Shot::Sent(_)) {
            self.emit_message(CameraEventKind::ShotFailed, message);
        }
    }
}

fn active() -> Option<Arc<Shared>> {
    lock(&ACTIVE).clone()
}

fn active_for(context: *mut c_void) -> Option<Arc<Shared>> {
    active().filter(|s| s.session == context as usize as u64)
}

// ---------------------------------------------------------------------------------------------
// Camera callbacks. A panic must not cross into the camera service's C++ threads, and none of
// these can panic: they only copy, compare and lock.

unsafe extern "C" fn on_disconnected(context: *mut c_void, _: *mut ACameraDevice) {
    if let Some(shared) = active_for(context) {
        shared.emit_message(CameraEventKind::Stopped, "Kamera dipakai aplikasi lain");
    }
}

unsafe extern "C" fn on_device_error(context: *mut c_void, _: *mut ACameraDevice, code: c_int) {
    if let Some(shared) = active_for(context) {
        shared.emit_message(
            CameraEventKind::Stopped,
            &format!("Kamera berhenti (kode {code})"),
        );
    }
}

unsafe extern "C" fn on_session_state(_: *mut c_void, _: *mut ACameraCaptureSession) {}

unsafe extern "C" fn on_preview_result(
    context: *mut c_void,
    _: *mut ACameraCaptureSession,
    _: *mut ACaptureRequest,
    result: *const ACameraMetadata,
) {
    let Some(shared) = active_for(context) else {
        return;
    };
    if let Some(state) = entry(result, Tag::ACAMERA_CONTROL_AF_STATE) {
        shared.af_state.store(*state.data.u8_, Ordering::Relaxed);
    }
    let stats = &shared.stats;
    stats.frames.fetch_add(1, Ordering::Relaxed);
    if let Some(exposure) = entry(result, Tag::ACAMERA_SENSOR_EXPOSURE_TIME) {
        stats
            .exposure_ns
            .store(*exposure.data.i64_, Ordering::Relaxed);
    }
}

unsafe extern "C" fn on_photo_failed(
    context: *mut c_void,
    _: *mut ACameraCaptureSession,
    _: *mut ACaptureRequest,
    _: *mut ACameraCaptureFailure,
) {
    if let Some(shared) = active_for(context) {
        shared.shot_failed("Foto gagal diambil, coba lagi");
    }
}

struct Image(*mut AImage);

impl Image {
    unsafe fn plane(&self) -> Option<&[u8]> {
        let (mut data, mut len) = (null_mut(), 0);
        let status = AImage_getPlaneData(self.0, 0, &mut data, &mut len);
        (status == media_status_t::AMEDIA_OK && !data.is_null() && len > 0)
            .then(|| std::slice::from_raw_parts(data, len as usize))
    }
}

impl Drop for Image {
    fn drop(&mut self) {
        unsafe { AImage_delete(self.0) };
    }
}

unsafe extern "C" fn on_frame(context: *mut c_void, reader: *mut AImageReader) {
    let Some(shared) = active_for(context) else {
        return;
    };
    let _reading = lock(&shared.reading);
    if shared.closed.load(Ordering::Acquire) {
        return;
    }
    let mut raw = null_mut();
    if AImageReader_acquireLatestImage(reader, &mut raw) != media_status_t::AMEDIA_OK {
        return;
    }
    let image = Image(raw);
    let (mut width, mut height, mut stride) = (0, 0, 0);
    AImage_getWidth(raw, &mut width);
    AImage_getHeight(raw, &mut height);
    AImage_getPlaneRowStride(raw, 0, &mut stride);
    let Some(plane) = image.plane() else { return };
    let (width, height, stride) = (width as usize, height as usize, stride as usize);
    // The last row may come without its padding.
    if height == 0 || stride < width || plane.len() < stride * (height - 1) + width {
        return;
    }

    let mut slot = lock(&shared.frames);
    let mut luma = match slot.latest.take() {
        Some(unread) => unread.luma,
        None => std::mem::take(&mut slot.spare),
    };
    luma.clear();
    luma.extend_from_slice(&plane[..plane.len().min(stride * height)]);
    luma.resize(stride * height, 0);
    slot.latest = Some(Frame {
        luma,
        width,
        height,
        stride,
    });
    drop(slot);
    shared.frame_ready.notify_one();
}

unsafe extern "C" fn on_photo(context: *mut c_void, reader: *mut AImageReader) {
    let Some(shared) = active_for(context) else {
        return;
    };
    let _reading = lock(&shared.reading);
    if shared.closed.load(Ordering::Acquire) {
        return;
    }
    let mut raw = null_mut();
    if AImageReader_acquireNextImage(reader, &mut raw) != media_status_t::AMEDIA_OK {
        shared.shot_failed("Foto tidak dapat dibaca, coba lagi");
        return;
    }
    let image = Image(raw);
    let Some(bytes) = image.plane().map(<[u8]>::to_vec) else {
        shared.shot_failed("Foto tidak dapat dibaca, coba lagi");
        return;
    };
    let live_quad = lock(&shared.live_quad).clone();
    if let Some(photos) = lock(&shared.photos).as_ref() {
        let _ = photos.send(Photo {
            bytes,
            live_quad,
            quarter_turns: shared.quarter_turns.load(Ordering::Relaxed),
        });
    }
    *lock(&shared.shot) = Shot::Idle;
}

// ---------------------------------------------------------------------------------------------
// Worker threads

fn analyze_frames(shared: &Shared) {
    let started = Instant::now();
    let mut tracker = QuadTracker::default();
    let mut shutter = AutoShutter::default();
    let mut last_frame = started;
    let mut fps = 0.0f32;
    let mut report = Report::new();
    let mut gravity = Gravity::new();

    loop {
        let frame = {
            let mut slot = lock(&shared.frames);
            loop {
                if shared.closed.load(Ordering::Acquire) {
                    report.finish();
                    return;
                }
                if let Some(frame) = slot.latest.take() {
                    break frame;
                }
                slot = shared
                    .frame_ready
                    .wait_timeout(slot, Duration::from_millis(200))
                    .unwrap_or_else(|e| e.into_inner())
                    .0;
            }
        };

        let begin = Instant::now();
        if let Some(gravity) = &mut gravity {
            shared
                .quarter_turns
                .store(gravity.quarter_turns(), Ordering::Relaxed);
        }
        let expected = lock(&shared.live_quad)
            .as_ref()
            .map(|quad| rotate_quad(quad, 360 - shared.orientation));
        let detection = detect_page(
            &frame.luma,
            frame.width as u32,
            frame.height as u32,
            frame.stride as u32,
            expected.as_ref(),
        );
        let found = detection
            .page
            .map(|page| rotate_quad(&page.quad, shared.orientation));
        let now_ms = started.elapsed().as_millis() as u64;
        let tracked = tracker.update(found, now_ms);
        let look = tracked.quad.as_ref().map(|quad| {
            let quad = rotate_quad(quad, 360 - shared.orientation);
            PageLook::new(&frame.luma, frame.width, frame.height, frame.stride, &quad)
        });
        lock(&shared.frames).spare = frame.luma;
        lock(&shared.live_quad).clone_from(&tracked.quad);

        if let Some(look) = lock(&shared.shot_look).take() {
            shutter.shot_taken(look, now_ms);
        }
        let fire = shutter.should_fire(look.as_ref(), tracked.steadiness, now_ms);
        *lock(&shared.look) = look;

        let interval = begin.duration_since(last_frame).as_secs_f32();
        last_frame = begin;
        if interval > 0.0 {
            let now = 1.0 / interval;
            fps = if fps == 0.0 {
                now
            } else {
                fps * 0.9 + now * 0.1
            };
        }
        let analysis_ms = begin.elapsed().as_secs_f32() * 1000.0;
        report.add(analysis_ms, &shared.stats);
        shared.emit(CameraEvent {
            quad: tracked.quad.map(Vec::from).unwrap_or_default(),
            steadiness: tracked.steadiness,
            only_print: detection.only_print,
            frames_per_second: fps,
            analysis_ms,
            ..CameraEvent::new(CameraEventKind::Frame)
        });

        if fire && shared.auto_capture.load(Ordering::Relaxed) && shared.focus_settled() {
            if request_shot(shared) {
                *lock(&shared.last_auto_shot) = Some(Instant::now());
            }
        }
        advance_shot(shared);
        end_tap_focus(shared);
    }
}

/// Sends a waiting photo once focus settles and gives up on one that never arrives.
fn advance_shot(shared: &Shared) {
    let mut shot = lock(&shared.shot);
    match *shot {
        Shot::Waiting(since) if shared.focus_settled() || since.elapsed() >= FOCUS_WAIT => {
            *shot = Shot::Sent(Instant::now());
            drop(shot);
            send_photo_request(shared);
        }
        Shot::Sent(since) if since.elapsed() >= PHOTO_TIMEOUT => {
            drop(shot);
            shared.shot_failed("Kamera tidak mengirim foto, coba lagi");
        }
        _ => {}
    }
}

fn end_tap_focus(shared: &Shared) {
    let mut until = lock(&shared.tap_focus_until);
    if until.is_some_and(|t| Instant::now() >= t) {
        *until = None;
        drop(until);
        if let Some(hardware) = lock(&HARDWARE).as_mut() {
            let _ = hardware.resume_continuous_focus(shared.session);
        }
    }
}

fn process_photos(shared: &Shared, photos: std::sync::mpsc::Receiver<Photo>, output_dir: PathBuf) {
    let mut previous: Option<PageLook> = None;
    for photo in photos {
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos();
        let path = output_dir.join(format!("scan_page_{stamp}.jpg"));
        let path_text = path.to_string_lossy().into_owned();
        if let Err(e) = save_photo(&photo.bytes, &path) {
            shared.emit_message(CameraEventKind::ShotFailed, &e.to_string());
            continue;
        }
        drop(photo.bytes);
        // The photo is safe on disk now, so a failure here only loses the automatic crop.
        let mut event = CameraEvent::new(CameraEventKind::PageReady);
        event.doubtful = true;
        event.quarter_turns = photo.quarter_turns;
        let mut view = None;
        if let Ok(still) = process_still(&path_text, photo.live_quad, photo.quarter_turns) {
            event.doubtful = still.doubtful;
            event.blurry = still.blurry;
            event.repeated = match (&previous, &still.look) {
                (Some(before), Some(now)) => before.difference(now) <= SAME_PAGE,
                _ => false,
            };
            previous = still.look;
            view = Some(still.view);
            event.quad = still.quad.map(Vec::from).unwrap_or_default();
            event.thumbnail = Some(still.thumbnail);
        }
        event.path = Some(path_text.clone());
        shared.emit(event);
        // Written after the page is reported, so it never holds up scanning. Without it the
        // editor only opens the page more slowly.
        if let Some(view) = view {
            let _ = store_view(&path_text, &view);
        }
    }
}

// ---------------------------------------------------------------------------------------------
// Camera objects

struct Hardware {
    session_number: u64,
    chosen: Chosen,
    device: *mut ACameraDevice,
    session: *mut ACameraCaptureSession,
    outputs: *mut ACaptureSessionOutputContainer,
    output_list: Vec<*mut ACaptureSessionOutput>,
    targets: Vec<*mut ACameraOutputTarget>,
    preview_request: *mut ACaptureRequest,
    photo_request: *mut ACaptureRequest,
    frame_reader: *mut AImageReader,
    photo_reader: *mut AImageReader,
    // Dropped after `Drop::drop` has closed everything that uses them.
    _window: Window,
    _manager: Manager,
}

// SAFETY: the NDK camera objects may be used from any thread, and HARDWARE's mutex keeps
// every use exclusive.
unsafe impl Send for Hardware {}

impl Drop for Hardware {
    fn drop(&mut self) {
        // Closing the device ends the session and waits for the camera to let go of the windows.
        unsafe {
            if !self.session.is_null() {
                ACameraCaptureSession_close(self.session);
            }
            if !self.device.is_null() {
                ACameraDevice_close(self.device);
            }
            for request in [self.preview_request, self.photo_request] {
                if !request.is_null() {
                    ACaptureRequest_free(request);
                }
            }
            for &target in &self.targets {
                ACameraOutputTarget_free(target);
            }
            if !self.outputs.is_null() {
                ACaptureSessionOutputContainer_free(self.outputs);
            }
            for &output in &self.output_list {
                ACaptureSessionOutput_free(output);
            }
            for reader in [self.frame_reader, self.photo_reader] {
                if !reader.is_null() {
                    AImageReader_setImageListener(reader, null_mut());
                    AImageReader_delete(reader);
                }
            }
        }
    }
}

impl Hardware {
    fn open(
        manager: Manager,
        chosen: Chosen,
        window: Window,
        number: u64,
    ) -> Result<Self, DocError> {
        let mut hw = Self {
            session_number: number,
            chosen,
            device: null_mut(),
            session: null_mut(),
            outputs: null_mut(),
            output_list: Vec::new(),
            targets: Vec::new(),
            preview_request: null_mut(),
            photo_request: null_mut(),
            frame_reader: null_mut(),
            photo_reader: null_mut(),
            _window: window,
            _manager: manager,
        };
        // On an early return, `Drop` releases whatever was created so far.
        unsafe {
            let mut callbacks = ACameraDevice_StateCallbacks {
                context: hw.context(),
                onDisconnected: Some(on_disconnected),
                onError: Some(on_device_error),
            };
            check(
                ACameraManager_openCamera(
                    hw._manager.0,
                    hw.chosen.id.as_ptr(),
                    &mut callbacks,
                    &mut hw.device,
                ),
                "Membuka kamera",
            )?;

            hw.frame_reader = hw.new_reader(hw.chosen.analysis, FORMAT_YUV, 3, on_frame)?;
            hw.photo_reader = hw.new_reader(hw.chosen.photo, FORMAT_JPEG, 2, on_photo)?;

            check(
                ACaptureSessionOutputContainer_create(&mut hw.outputs),
                "Menyiapkan kamera",
            )?;
            let preview = hw.add_output(hw._window.0)?;
            let frames = hw.add_output(reader_window(hw.frame_reader)?)?;
            let photo = hw.add_output(reader_window(hw.photo_reader)?)?;

            hw.preview_request = hw.new_request(
                ACameraDevice_request_template::TEMPLATE_PREVIEW,
                &[preview, frames],
            )?;
            hw.photo_request = hw.new_request(
                ACameraDevice_request_template::TEMPLATE_STILL_CAPTURE,
                &[preview, photo],
            )?;
            for request in [hw.preview_request, hw.photo_request] {
                set_u8(request, Tag::ACAMERA_CONTROL_AF_MODE, hw.chosen.af_mode)?;
            }
            set_u8(hw.photo_request, Tag::ACAMERA_JPEG_QUALITY, JPEG_QUALITY)?;
            check(
                ACaptureRequest_setEntry_i32(
                    hw.photo_request,
                    Tag::ACAMERA_JPEG_ORIENTATION.0,
                    1,
                    &hw.chosen.orientation,
                ),
                "Mengatur arah foto",
            )?;
            if let Some(range) = hw.chosen.frame_rate {
                // The same range in both, because on many phones a change restarts the streams.
                for request in [hw.preview_request, hw.photo_request] {
                    check(
                        ACaptureRequest_setEntry_i32(
                            request,
                            Tag::ACAMERA_CONTROL_AE_TARGET_FPS_RANGE.0,
                            2,
                            range.as_ptr(),
                        ),
                        "Mengatur kamera",
                    )?;
                }
            }

            hw.create_session()?;
        }
        Ok(hw)
    }

    fn context(&self) -> *mut c_void {
        self.session_number as usize as *mut c_void
    }

    /// Tells the camera the preview settings up front where Android allows it (Android 9 and
    /// later), so it need not set up its streams again when the first preview request arrives.
    unsafe fn create_session(&mut self) -> Result<(), DocError> {
        let callbacks = ACameraCaptureSession_stateCallbacks {
            context: self.context(),
            onClosed: Some(on_session_state),
            onReady: Some(on_session_state),
            onActive: Some(on_session_state),
        };
        if let Some(create) = create_with_parameters() {
            let status = create(
                self.device,
                self.outputs,
                self.preview_request,
                &callbacks,
                &mut self.session,
            );
            if status == camera_status_t::ACAMERA_OK {
                return Ok(());
            }
            log(&format!("session parameters refused (code {})", status.0));
            self.session = null_mut();
        }
        check(
            ACameraDevice_createCaptureSession(
                self.device,
                self.outputs,
                &callbacks,
                &mut self.session,
            ),
            "Memulai kamera",
        )
    }

    unsafe fn new_reader(
        &self,
        size: Size,
        format: i32,
        max_images: i32,
        callback: unsafe extern "C" fn(*mut c_void, *mut AImageReader),
    ) -> Result<*mut AImageReader, DocError> {
        let mut reader = null_mut();
        check_media(
            AImageReader_new(size.width, size.height, format, max_images, &mut reader),
            "Menyiapkan penerima gambar",
        )?;
        let mut listener = AImageReader_ImageListener {
            context: self.context(),
            onImageAvailable: Some(callback),
        };
        let status = AImageReader_setImageListener(reader, &mut listener);
        if status != media_status_t::AMEDIA_OK {
            AImageReader_delete(reader);
        }
        check_media(status, "Menyiapkan penerima gambar")?;
        Ok(reader)
    }

    unsafe fn add_output(
        &mut self,
        window: *mut ANativeWindow,
    ) -> Result<*mut ACameraOutputTarget, DocError> {
        let mut output = null_mut();
        check(
            ACaptureSessionOutput_create(window, &mut output),
            "Menyiapkan kamera",
        )?;
        self.output_list.push(output);
        check(
            ACaptureSessionOutputContainer_add(self.outputs, output),
            "Menyiapkan kamera",
        )?;
        let mut target = null_mut();
        check(
            ACameraOutputTarget_create(window, &mut target),
            "Menyiapkan kamera",
        )?;
        self.targets.push(target);
        Ok(target)
    }

    unsafe fn new_request(
        &self,
        template: ACameraDevice_request_template,
        targets: &[*mut ACameraOutputTarget],
    ) -> Result<*mut ACaptureRequest, DocError> {
        let mut request = null_mut();
        check(
            ACameraDevice_createCaptureRequest(self.device, template, &mut request),
            "Menyiapkan kamera",
        )?;
        for &target in targets {
            let status = ACaptureRequest_addTarget(request, target);
            if status != camera_status_t::ACAMERA_OK {
                ACaptureRequest_free(request);
            }
            check(status, "Menyiapkan kamera")?;
        }
        Ok(request)
    }

    fn start_preview(&mut self) -> Result<(), DocError> {
        let mut callbacks = no_callbacks(self.context());
        callbacks.onCaptureCompleted = Some(on_preview_result);
        unsafe {
            check(
                ACameraCaptureSession_setRepeatingRequest(
                    self.session,
                    &mut callbacks,
                    1,
                    &mut self.preview_request,
                    null_mut(),
                ),
                "Menampilkan kamera",
            )
        }
    }

    fn take_photo(&mut self) -> Result<(), DocError> {
        let mut callbacks = no_callbacks(self.context());
        callbacks.onCaptureFailed = Some(on_photo_failed);
        unsafe {
            check(
                ACameraCaptureSession_capture(
                    self.session,
                    &mut callbacks,
                    1,
                    &mut self.photo_request,
                    null_mut(),
                ),
                "Mengambil foto",
            )
        }
    }

    fn set_torch(&mut self, enabled: bool) -> Result<(), DocError> {
        if !self.chosen.has_torch {
            return Err(failed("Lampu kamera tidak tersedia"));
        }
        for request in [self.preview_request, self.photo_request] {
            unsafe {
                set_u8(
                    request,
                    Tag::ACAMERA_FLASH_MODE,
                    if enabled { 2 } else { 0 },
                )?
            };
        }
        self.start_preview()
    }

    fn focus_at(&mut self, upright: Point2D) -> Result<bool, DocError> {
        if !self.chosen.can_tap_focus {
            return Ok(false);
        }
        let p = rotate_point(&upright, 360 - self.chosen.orientation);
        let [left, top, width, height] = self.chosen.active_array;
        let half = width.min(height) / 14;
        let x = left + (p.x.clamp(0.0, 1.0) * width as f32) as i32;
        let y = top + (p.y.clamp(0.0, 1.0) * height as f32) as i32;
        let region = [
            (x - half).max(left),
            (y - half).max(top),
            (x + half).min(left + width - 1),
            (y + half).min(top + height - 1),
            1000,
        ];
        unsafe {
            for request in [self.preview_request, self.photo_request] {
                set_u8(request, Tag::ACAMERA_CONTROL_AF_MODE, AF_AUTO)?;
                for tag in [
                    Tag::ACAMERA_CONTROL_AF_REGIONS,
                    Tag::ACAMERA_CONTROL_AE_REGIONS,
                ] {
                    check(
                        ACaptureRequest_setEntry_i32(request, tag.0, 5, region.as_ptr()),
                        "Mengatur fokus",
                    )?;
                }
            }
            self.start_preview()?;
            set_u8(self.preview_request, Tag::ACAMERA_CONTROL_AF_TRIGGER, 1)?;
            let triggered = ACameraCaptureSession_capture(
                self.session,
                null_mut(),
                1,
                &mut self.preview_request,
                null_mut(),
            );
            set_u8(self.preview_request, Tag::ACAMERA_CONTROL_AF_TRIGGER, 0)?;
            check(triggered, "Mengatur fokus")?;
        }
        Ok(true)
    }

    fn resume_continuous_focus(&mut self, session: u64) -> Result<(), DocError> {
        if self.session_number != session {
            return Ok(());
        }
        for request in [self.preview_request, self.photo_request] {
            unsafe {
                set_u8(request, Tag::ACAMERA_CONTROL_AF_MODE, self.chosen.af_mode)?;
                for tag in [
                    Tag::ACAMERA_CONTROL_AF_REGIONS,
                    Tag::ACAMERA_CONTROL_AE_REGIONS,
                ] {
                    // Zero entries removes the region, which gives metering back to the camera.
                    ACaptureRequest_setEntry_i32(request, tag.0, 0, null());
                }
            }
        }
        self.start_preview()
    }
}

type CreateWithParameters = unsafe extern "C" fn(
    *mut ACameraDevice,
    *const ACaptureSessionOutputContainer,
    *const ACaptureRequest,
    *const ACameraCaptureSession_stateCallbacks,
    *mut *mut ACameraCaptureSession,
) -> camera_status_t;

/// Looked up while running: linking to it would stop the app from loading before Android 9.
unsafe fn create_with_parameters() -> Option<CreateWithParameters> {
    let library = dlopen(c"libcamera2ndk.so".as_ptr(), RTLD_NOW);
    if library.is_null() {
        return None;
    }
    let found = dlsym(
        library,
        c"ACameraDevice_createCaptureSessionWithSessionParameters".as_ptr(),
    );
    (!found.is_null()).then(|| std::mem::transmute::<*mut c_void, CreateWithParameters>(found))
}

unsafe fn reader_window(reader: *mut AImageReader) -> Result<*mut ANativeWindow, DocError> {
    let mut window = null_mut();
    check_media(
        AImageReader_getWindow(reader, &mut window),
        "Menyiapkan penerima gambar",
    )?;
    Ok(window)
}

unsafe fn set_u8(request: *mut ACaptureRequest, tag: Tag, value: u8) -> Result<(), DocError> {
    check(
        ACaptureRequest_setEntry_u8(request, tag.0, 1, &value),
        "Mengatur kamera",
    )
}

fn no_callbacks(context: *mut c_void) -> ACameraCaptureSession_captureCallbacks {
    ACameraCaptureSession_captureCallbacks {
        context,
        onCaptureStarted: None,
        onCaptureProgressed: None,
        onCaptureCompleted: None,
        onCaptureFailed: None,
        onCaptureSequenceCompleted: None,
        onCaptureSequenceAborted: None,
        onCaptureBufferLost: None,
    }
}

// ---------------------------------------------------------------------------------------------
// Entry points used by the bridge

pub fn start(
    output_dir: String,
    auto_capture: bool,
    sink: StreamSink<CameraEvent>,
) -> Result<(), DocError> {
    let _lifecycle = lock(&LIFECYCLE);
    close_current();

    let output_dir = PathBuf::from(output_dir);
    std::fs::create_dir_all(&output_dir).map_err(|e| DocError::IoError(e.to_string()))?;
    let window = take_window().ok_or_else(|| failed("Layar kamera belum siap"))?;
    let manager = Manager::new()?;
    let chosen = choose_camera(&manager)?;
    let number = NEXT_SESSION.fetch_add(1, Ordering::Relaxed);

    let (sender, receiver) = channel();
    let shared = Arc::new(Shared {
        session: number,
        orientation: chosen.orientation,
        sink,
        closed: AtomicBool::new(false),
        reading: Mutex::new(()),
        frames: Mutex::default(),
        frame_ready: Condvar::new(),
        af_state: AtomicU8::new(0),
        auto_capture: AtomicBool::new(auto_capture),
        shot: Mutex::default(),
        live_quad: Mutex::default(),
        look: Mutex::default(),
        shot_look: Mutex::default(),
        last_auto_shot: Mutex::default(),
        photos: Mutex::new(Some(sender)),
        tap_focus_until: Mutex::default(),
        stats: CameraStats::default(),
        quarter_turns: AtomicI32::new(0),
    });
    *lock(&ACTIVE) = Some(shared.clone());

    let begin = Instant::now();
    let frame_rate = chosen.frame_rate;
    let opened = Hardware::open(manager, chosen, window, number).and_then(|mut hardware| {
        let session_ready = begin.elapsed().as_millis();
        hardware.start_preview()?;
        log(&format!(
            "session ready after {session_ready} ms, preview requested after {} ms, frame rate {frame_rate:?}",
            begin.elapsed().as_millis()
        ));
        Ok(hardware)
    });
    match opened {
        Ok(hardware) => *lock(&HARDWARE) = Some(hardware),
        Err(e) => {
            *lock(&ACTIVE) = None;
            return Err(e);
        }
    }

    let analysis = shared.clone();
    std::thread::spawn(move || analyze_frames(&analysis));
    std::thread::spawn(move || process_photos(&shared, receiver, output_dir));
    Ok(())
}

pub fn stop() {
    let _lifecycle = lock(&LIFECYCLE);
    close_current();
}

fn close_current() {
    let shared = lock(&ACTIVE).take();
    if let Some(shared) = shared {
        // Waiting for `reading` lets a callback finish with its image before readers go away.
        let _reading = lock(&shared.reading);
        shared.closed.store(true, Ordering::Release);
        shared.frame_ready.notify_all();
        shared.shot_failed("Foto terakhir belum sempat tersimpan");
        // Ends the photo thread once it has saved the photos it already holds.
        *lock(&shared.photos) = None;
    }
    // Taken out first: closing waits for callbacks, which must not find HARDWARE locked.
    let hardware = lock(&HARDWARE).take();
    drop(hardware);
}

pub fn capture() -> Result<bool, DocError> {
    let shared = active().ok_or_else(|| failed("Kamera belum terbuka"))?;
    // Someone who taps just as the camera takes the page itself wants one photo, not two.
    let just_taken = lock(&shared.last_auto_shot).is_some_and(|at| at.elapsed() < TAP_AFTER_AUTO);
    Ok(!just_taken && request_shot(&shared))
}

/// Returns false when a photo is still on its way.
fn request_shot(shared: &Shared) -> bool {
    {
        let mut shot = lock(&shared.shot);
        if !matches!(*shot, Shot::Idle) {
            return false;
        }
        *shot = Shot::Waiting(Instant::now());
    }
    advance_shot(shared);
    true
}

fn send_photo_request(shared: &Shared) {
    shared.emit(CameraEvent::new(CameraEventKind::ShotStarted));
    *lock(&shared.shot_look) = Some(lock(&shared.look).clone());
    let result = match lock(&HARDWARE).as_mut() {
        Some(hardware) if hardware.session_number == shared.session => hardware.take_photo(),
        _ => Err(failed("Kamera sudah ditutup")),
    };
    if let Err(e) = result {
        shared.shot_failed(&e.to_string());
    }
}

pub fn set_torch(enabled: bool) -> Result<(), DocError> {
    match lock(&HARDWARE).as_mut() {
        Some(hardware) => hardware.set_torch(enabled),
        None => Err(failed("Kamera belum terbuka")),
    }
}

pub fn focus_at(point: Point2D) -> Result<(), DocError> {
    let focused = match lock(&HARDWARE).as_mut() {
        Some(hardware) => hardware.focus_at(point)?,
        None => return Err(failed("Kamera belum terbuka")),
    };
    if focused {
        if let Some(shared) = active() {
            *lock(&shared.tap_focus_until) = Some(Instant::now() + TAP_FOCUS_HOLD);
        }
    }
    Ok(())
}

pub fn set_auto_capture(enabled: bool) {
    if let Some(shared) = active() {
        shared.auto_capture.store(enabled, Ordering::Relaxed);
    }
}

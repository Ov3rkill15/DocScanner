use std::sync::Mutex;

use jni_sys::{jclass, jobject, JNIEnv};
use ndk_sys::{ANativeWindow, ANativeWindow_fromSurface, ANativeWindow_release};

/// Owned reference to the window that Flutter shows.
pub struct Window(pub *mut ANativeWindow);

// SAFETY: ANativeWindow is reference counted and safe to use from any thread.
unsafe impl Send for Window {}

impl Drop for Window {
    fn drop(&mut self) {
        // SAFETY: the pointer came from ANativeWindow_fromSurface, which acquired it for us.
        unsafe { ANativeWindow_release(self.0) };
    }
}

static WINDOW: Mutex<Option<Window>> = Mutex::new(None);

pub fn take_window() -> Option<Window> {
    WINDOW.lock().unwrap_or_else(|e| e.into_inner()).take()
}

/// `CameraSurface.attach(surface)` in Kotlin. A null surface forgets the previous one.
///
/// # Safety
/// Called by the JVM with a valid environment and a live or null `android.view.Surface`.
#[no_mangle]
pub unsafe extern "system" fn Java_com_example_coba_1aplikasi_1flutter_CameraSurface_attach(
    env: *mut JNIEnv,
    _class: jclass,
    surface: jobject,
) {
    let window = if surface.is_null() {
        None
    } else {
        let raw = ANativeWindow_fromSurface(env, surface);
        (!raw.is_null()).then_some(Window(raw))
    };
    *WINDOW.lock().unwrap_or_else(|e| e.into_inner()) = window;
}

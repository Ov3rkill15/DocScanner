package com.example.coba_aplikasi_flutter

import android.view.Surface

/** Hands the preview surface to the Rust camera (`rust/src/camera/jni.rs`). */
object CameraSurface {
    init {
        System.loadLibrary("docscanner_core")
    }

    @JvmStatic
    external fun attach(surface: Surface?)
}

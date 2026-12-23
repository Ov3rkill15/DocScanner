package com.example.coba_aplikasi_flutter

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry

/**
 * The Android side of the in-app camera: asks for permission and creates the surface that
 * Flutter shows. Opening the camera and everything after it happens in Rust.
 */
class CameraPreviewHost(private val activity: FlutterFragmentActivity) {
    private var producer: TextureRegistry.SurfaceProducer? = null
    private var pendingPermission: MethodChannel.Result? = null

    private val permissionLauncher = activity.registerForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { granted ->
        pendingPermission?.success(granted)
        pendingPermission = null
    }

    fun requestPermission(result: MethodChannel.Result) {
        val state = ContextCompat.checkSelfPermission(activity, Manifest.permission.CAMERA)
        if (state == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        pendingPermission?.success(false)
        pendingPermission = result
        permissionLauncher.launch(Manifest.permission.CAMERA)
    }

    fun open(textures: TextureRegistry, width: Int, height: Int, result: MethodChannel.Result) {
        release()
        try {
            val created = textures.createSurfaceProducer()
            producer = created
            created.setSize(width, height)
            CameraSurface.attach(created.surface)
            result.success(
                mapOf(
                    "textureId" to created.id(),
                    "isUpright" to created.handlesCropAndRotation()
                )
            )
        } catch (e: Throwable) {
            // A missing native library is an Error, not an Exception.
            release()
            result.error("CAMERA_SURFACE_ERROR", e.message, null)
        }
    }

    /** Call only after the Rust camera has stopped drawing. */
    fun release() {
        producer?.release()
        producer = null
    }
}

package com.example.coba_aplikasi_flutter

import android.app.Activity
import android.app.KeyguardManager
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.util.Log
import android.widget.Toast
import androidx.annotation.RequiresApi
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.NonNull
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions
import com.google.mlkit.vision.documentscanner.GmsDocumentScanning
import com.google.mlkit.vision.documentscanner.GmsDocumentScanningResult
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterFragmentActivity() {
    private val CHANNEL = "com.example.coba_aplikasi_flutter/image_processing"
    private val TAG = "DocScannerNative"
    private val executor = Executors.newSingleThreadExecutor()

    // Shared files are copied on the executor, and these lists are only touched there. Reading them
    // through the same single thread means a read always waits for copies that started earlier.
    private val sharedImagePaths: MutableList<String> = mutableListOf()
    private val sharedPdfPaths: MutableList<String> = mutableListOf()
    private val recoveredScanPaths: MutableList<String> = mutableListOf()
    private var pendingQuickScan = false

    private var pendingScanResult: MethodChannel.Result? = null
    private var pendingSafResult: MethodChannel.Result? = null
    private var pendingSave: PendingSave? = null
    private var pendingScreenLock: ((Boolean) -> Unit)? = null
    private val cameraPreview = CameraPreviewHost(this)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableHighRefreshRate()
        // Results of the scanner and the "save as" dialog come after this, and before onResume.
        pendingSave = PendingSave.fromStrings(savedInstanceState?.getStringArray(PENDING_SAVE))
        handleIntent(intent, isRestored = savedInstanceState != null)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        pendingSave?.let { outState.putStringArray(PENDING_SAVE, it.toStrings()) }
    }

    override fun onResume() {
        super.onResume()
        enableHighRefreshRate()
    }

    @Suppress("DEPRECATION")
    private fun enableHighRefreshRate() {
        try {
            val currentDisplay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                display
            } else {
                windowManager.defaultDisplay
            } ?: return

            val modes = currentDisplay.supportedModes
            val activeMode = currentDisplay.mode
            val bestMode = modes
                .filter {
                    it.physicalWidth == activeMode.physicalWidth &&
                        it.physicalHeight == activeMode.physicalHeight
                }
                .maxByOrNull { it.refreshRate } ?: return

            if (bestMode.modeId != window.attributes.preferredDisplayModeId) {
                val params = window.attributes
                params.preferredDisplayModeId = bestMode.modeId
                window.attributes = params
            }
        } catch (e: Exception) {
            Log.w(TAG, "High refresh rate hint skipped: ${e.message}")
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIntent(intent)
    }

    @Suppress("DEPRECATION")
    private fun extractParcelableUri(intent: Intent): Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }
    }

    @Suppress("DEPRECATION")
    private fun extractParcelableUriList(intent: Intent): List<Uri> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java) ?: emptyList()
        } else {
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM) ?: emptyList()
        }
    }

    private fun handleIntent(intent: Intent, isRestored: Boolean = false) {
        // An activity that Android closed and made again still has the intent of its first start.
        // Scanning again would hide the pages that were scanned before it was closed.
        if (!isRestored && intent.action == "com.example.coba_aplikasi_flutter.QUICK_SCAN") {
            Log.d(TAG, "Quick Scan shortcut activated")
            pendingQuickScan = true
        }

        if (Intent.ACTION_SEND == intent.action) {
            val uri = extractParcelableUri(intent) ?: return
            routeSharedUri(uri, intent.type)
        } else if (Intent.ACTION_SEND_MULTIPLE == intent.action) {
            val uris = extractParcelableUriList(intent)
            for (uri in uris) {
                routeSharedUri(uri, intent.type)
            }
        }
    }

    private fun routeSharedUri(uri: Uri, declaredMime: String?) {
        val resolvedMime = contentResolver.getType(uri) ?: declaredMime ?: ""
        val uriStr = uri.toString().lowercase()
        val isPdf = resolvedMime.equals("application/pdf", ignoreCase = true) || uriStr.endsWith(".pdf")
        val isImage = resolvedMime.startsWith("image/") || declaredMime?.startsWith("image/") == true
        executor.execute {
            if (isPdf) {
                copyUriToCache(uri, "shared_pdf", ".pdf")?.let { sharedPdfPaths.add(it) }
            } else if (isImage) {
                copyUriToCache(uri, "shared_image", ".jpg")?.let { sharedImagePaths.add(it) }
            }
        }
    }

    private fun takeSharedPaths(source: MutableList<String>, result: MethodChannel.Result) {
        executor.execute {
            val paths = source.toList()
            source.clear()
            runOnUiThread { result.success(paths.ifEmpty { null }) }
        }
    }

    private fun copyUriToCache(uri: Uri, prefix: String, suffix: String): String? {
        return try {
            val file = File(cacheDir, "${prefix}_${System.nanoTime()}${suffix}")
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(file).use { output ->
                    input.copyTo(output)
                }
            } ?: return null
            file.absolutePath
        } catch (e: Exception) {
            Log.e(TAG, "Failed copying shared URI: ${e.message}")
            null
        }
    }

    private val scannerLauncher = registerForActivityResult(
        ActivityResultContracts.StartIntentSenderForResult()
    ) { result ->
        val callback = pendingScanResult
        pendingScanResult = null

        val uris = if (result.resultCode == Activity.RESULT_OK) {
            GmsDocumentScanningResult.fromActivityResultIntent(result.data)
                ?.pages?.mapNotNull { it.imageUri }.orEmpty()
        } else {
            emptyList()
        }
        if (uris.isEmpty()) {
            callback?.success(null)
            return@registerForActivityResult
        }
        if (callback == null) {
            recoverScan(uris)
            return@registerForActivityResult
        }
        executor.execute {
            val pages = uris.mapNotNull { uri -> copyUriToCache(uri, "scan_page", ".jpg") }
            runOnUiThread {
                if (pages.isEmpty()) {
                    callback.error("SCAN_COPY_ERROR", "Hasil pindaian tidak dapat disalin", null)
                } else {
                    callback.success(pages)
                }
            }
        }
    }

    /** Keeps pages for "Lanjutkan scan terakhir?". Dart gets them from "getRecoveredScan". */
    private fun recoverScan(uris: List<Uri>) {
        executor.execute {
            val copies = uris.mapNotNull { copyUriToCache(it, "scan_page", ".jpg") }.map(::File)
            val pages = RecoveredScan.moveToSession(copies, filesDir, System.currentTimeMillis())
            Log.i(TAG, "Recovered ${pages.size} of ${uris.size} scanned pages")
            recoveredScanPaths.addAll(pages)
        }
    }

    private val screenLockLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) { result ->
        val answer = pendingScreenLock
        pendingScreenLock = null
        answer?.invoke(result.resultCode == Activity.RESULT_OK)
    }

    private val safCreateLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) { result ->
        val callback = pendingSafResult
        val save = pendingSave
        pendingSafResult = null
        pendingSave = null

        val destUri = result.data?.data
        if (result.resultCode != Activity.RESULT_OK || destUri == null || save == null) {
            callback?.error("SAF_CANCELLED", "Penyimpanan dibatalkan pengguna", null)
            return@registerForActivityResult
        }
        executor.execute {
            try {
                copyToDocument(save, destUri)
                runOnUiThread {
                    callback?.success(destUri.toString()) ?: showToast("File berhasil disimpan")
                }
            } catch (e: Exception) {
                Log.e(TAG, "Failed saving to the chosen place: ${e.message}")
                runOnUiThread {
                    callback?.error("SAF_SAVE_ERROR", e.message, null)
                        ?: showToast("File gagal disimpan. Coba simpan sekali lagi.")
                }
            }
        }
    }

    private fun copyToDocument(save: PendingSave, destUri: Uri) {
        check(save.isUnchanged()) { "File sumber sudah berubah atau dihapus" }
        FileInputStream(File(save.sourcePath)).use { input ->
            contentResolver.openOutputStream(destUri)?.use { output ->
                input.copyTo(output)
            } ?: throw IllegalStateException("Tidak dapat membuka aliran tujuan SAF")
        }
    }

    /** For a result that nothing in Flutter waits for any more. */
    private fun showToast(message: String) =
        Toast.makeText(applicationContext, message, Toast.LENGTH_LONG).show()

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "scanDocument" -> startDocumentScanner(result)

                "requestCameraPermission" -> cameraPreview.requestPermission(result)

                "openCameraPreview" -> cameraPreview.open(
                    flutterEngine.renderer,
                    call.argument<Int>("width") ?: 1440,
                    call.argument<Int>("height") ?: 1080,
                    result
                )

                "closeCameraPreview" -> {
                    cameraPreview.release()
                    result.success(null)
                }

                "getSharedImages" -> takeSharedPaths(sharedImagePaths, result)

                "getSharedPdfs" -> takeSharedPaths(sharedPdfPaths, result)

                "getRecoveredScan" -> takeSharedPaths(recoveredScanPaths, result)

                "consumeQuickScanFlag" -> {
                    val flag = pendingQuickScan
                    pendingQuickScan = false
                    result.success(flag)
                }

                "saveToDownloads" -> {
                    val sourcePath = call.argument<String>("sourcePath")
                    val fileName = call.argument<String>("fileName")
                    val mimeType = call.argument<String>("mimeType") ?: "application/pdf"
                    if (sourcePath.isNullOrBlank() || fileName.isNullOrBlank()) {
                        result.error("INVALID_ARGUMENTS", "sourcePath dan fileName wajib diisi", null)
                    } else {
                        saveToPublicDownloads(sourcePath, fileName, mimeType, result)
                    }
                }

                "saveFolderToDownloads" -> {
                    val sourceDir = call.argument<String>("sourceDir")
                    val folder = call.argument<String>("folder")
                    if (sourceDir.isNullOrBlank() || folder.isNullOrBlank()) {
                        result.error("INVALID_ARGUMENTS", "sourceDir dan folder wajib diisi", null)
                    } else {
                        saveFolderToPublicDownloads(File(sourceDir), folder, result)
                    }
                }

                "saveToGallery" -> {
                    val sourcePath = call.argument<String>("sourcePath")
                    val fileName = call.argument<String>("fileName")
                    if (sourcePath.isNullOrBlank() || fileName.isNullOrBlank()) {
                        result.error("INVALID_ARGUMENTS", "sourcePath dan fileName wajib diisi", null)
                    } else {
                        saveToPublicGallery(sourcePath, fileName, result)
                    }
                }

                "getPdfPageCount" -> {
                    val pdfPath = call.argument<String>("pdfPath")
                    if (pdfPath.isNullOrBlank()) {
                        result.error("INVALID_ARGUMENTS", "pdfPath wajib diisi", null)
                    } else {
                        executor.execute {
                            try {
                                val count = readPdfPageCount(pdfPath)
                                runOnUiThread { result.success(count) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("PDF_RENDER_ERROR", e.message, null) }
                            }
                        }
                    }
                }

                "renderPdfPageThumb" -> {
                    val pdfPath = call.argument<String>("pdfPath")
                    val pageIndex = call.argument<Int>("pageIndex") ?: 0
                    val maxWidth = call.argument<Int>("maxWidth") ?: 360
                    val outputPath = call.argument<String>("outputPath")
                    if (pdfPath.isNullOrBlank() || outputPath.isNullOrBlank()) {
                        result.error("INVALID_ARGUMENTS", "pdfPath dan outputPath wajib diisi", null)
                    } else {
                        executor.execute {
                            try {
                                val saved = renderPdfPageThumbnail(pdfPath, pageIndex, maxWidth, outputPath)
                                runOnUiThread { result.success(saved) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("PDF_RENDER_ERROR", e.message, null) }
                            }
                        }
                    }
                }

                "authenticateBiometric" -> {
                    val title = call.argument<String>("title") ?: "Verifikasi Identitas"
                    val subtitle = call.argument<String>("subtitle")
                        ?: "Gunakan sidik jari atau kunci layar untuk membuka dokumen"
                    authenticateWithBiometric(title, subtitle, result)
                }

                else -> result.notImplemented()
            }
        }
    }

    /**
     * Asks for a fingerprint, a face, or the PIN, pattern or password of the phone.
     *
     * A phone without any screen lock has nothing to ask for, so it is let through: a document
     * locked before the screen lock was removed could never be opened again otherwise. Every other
     * problem, like a sensor that is busy, falls back to the PIN and never lets anyone through.
     */
    private fun authenticateWithBiometric(
        title: String,
        subtitle: String,
        result: MethodChannel.Result
    ) {
        val responded = AtomicBoolean(false)
        fun replyOnce(value: Boolean) {
            if (responded.compareAndSet(false, true)) {
                runOnUiThread { result.success(value) }
            }
        }

        // The one combination with DEVICE_CREDENTIAL that every Android version supports. It
        // includes the strong sensors.
        val authenticators = BiometricManager.Authenticators.BIOMETRIC_WEAK or
            BiometricManager.Authenticators.DEVICE_CREDENTIAL

        val canAuth = BiometricManager.from(this).canAuthenticate(authenticators)
        if (canAuth != BiometricManager.BIOMETRIC_SUCCESS) {
            Log.w(TAG, "Biometric prompt not available: $canAuth")
            askForScreenLock(title, subtitle, ::replyOnce)
            return
        }

        try {
            val promptInfo = BiometricPrompt.PromptInfo.Builder()
                .setTitle(title)
                .setSubtitle(subtitle)
                .setAllowedAuthenticators(authenticators)
                .build()

            val biometricPrompt = BiometricPrompt(
                this,
                ContextCompat.getMainExecutor(this),
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(
                        authResult: BiometricPrompt.AuthenticationResult
                    ) {
                        super.onAuthenticationSucceeded(authResult)
                        replyOnce(true)
                    }

                    override fun onAuthenticationError(
                        errorCode: Int,
                        errString: CharSequence
                    ) {
                        super.onAuthenticationError(errorCode, errString)
                        when (errorCode) {
                            // The sensor is the problem, not the person.
                            BiometricPrompt.ERROR_HW_UNAVAILABLE,
                            BiometricPrompt.ERROR_HW_NOT_PRESENT,
                            BiometricPrompt.ERROR_NO_BIOMETRICS,
                            BiometricPrompt.ERROR_NO_DEVICE_CREDENTIAL,
                            BiometricPrompt.ERROR_SECURITY_UPDATE_REQUIRED ->
                                askForScreenLock(title, subtitle, ::replyOnce)

                            else -> replyOnce(false)
                        }
                    }
                }
            )
            biometricPrompt.authenticate(promptInfo)
        } catch (e: Exception) {
            Log.w(TAG, "BiometricPrompt error: ${e.message}")
            askForScreenLock(title, subtitle, ::replyOnce)
        }
    }

    /** Asks for the PIN, pattern or password alone. Only true without asking when there is none. */
    @Suppress("DEPRECATION")
    private fun askForScreenLock(title: String, subtitle: String, answer: (Boolean) -> Unit) {
        val keyguard = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        if (keyguard == null) {
            answer(false)
            return
        }
        if (!keyguard.isDeviceSecure) {
            answer(true)
            return
        }
        val intent = keyguard.createConfirmDeviceCredentialIntent(title, subtitle)
        if (intent == null) {
            answer(false)
            return
        }
        pendingScreenLock?.invoke(false)
        pendingScreenLock = answer
        try {
            screenLockLauncher.launch(intent)
        } catch (e: Exception) {
            Log.w(TAG, "Screen lock prompt error: ${e.message}")
            pendingScreenLock = null
            answer(false)
        }
    }

    private val documentScanner by lazy {
        val options = GmsDocumentScannerOptions.Builder()
            .setGalleryImportAllowed(true)
            .setResultFormats(GmsDocumentScannerOptions.RESULT_FORMAT_JPEG)
            .setScannerMode(GmsDocumentScannerOptions.SCANNER_MODE_FULL)
            .build()
        GmsDocumentScanning.getClient(options)
    }

    private fun startDocumentScanner(result: MethodChannel.Result) {
        documentScanner.getStartScanIntent(this)
            .addOnSuccessListener { intentSender ->
                pendingScanResult?.success(null)
                pendingScanResult = result
                scannerLauncher.launch(IntentSenderRequest.Builder(intentSender).build())
            }
            .addOnFailureListener { e ->
                Log.e(TAG, "Failed starting ML Kit scanner: ${e.message}")
                result.error("SCAN_ERROR", "Gagal memulai pemindai: ${e.message}", null)
            }
    }

    private fun saveToPublicDownloads(
        sourcePath: String,
        fileName: String,
        mimeType: String,
        result: MethodChannel.Result
    ) {
        val srcFile = File(sourcePath)
        if (!srcFile.exists()) {
            result.error("FILE_NOT_FOUND", "File sumber tidak ditemukan: $sourcePath", null)
            return
        }

        val isImage = mimeType.startsWith("image/", ignoreCase = true)
        val isText = mimeType.startsWith("text/", ignoreCase = true)
        val subfolder = when {
            isImage -> "Foto"
            isText -> "Teks"
            else -> "PDF"
        }
        val relativeDir = "${Environment.DIRECTORY_DOWNLOADS}/DocScanner/$subfolder"

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            executor.execute {
                try {
                    val resolver = applicationContext.contentResolver
                    val values = ContentValues().apply {
                        put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                        put(MediaStore.Downloads.MIME_TYPE, mimeType)
                        put(MediaStore.Downloads.RELATIVE_PATH, relativeDir)
                        put(MediaStore.Downloads.IS_PENDING, 1)
                    }
                    val itemUri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                        ?: throw IllegalStateException("Gagal membuat entri MediaStore Downloads")

                    FileInputStream(srcFile).use { input ->
                        resolver.openOutputStream(itemUri)?.use { output ->
                            input.copyTo(output)
                        } ?: throw IllegalStateException("Gagal menulis ke MediaStore Downloads")
                    }

                    val publishValues = ContentValues().apply {
                        put(MediaStore.Downloads.IS_PENDING, 0)
                    }
                    resolver.update(itemUri, publishValues, null, null)
                    notifyMediaScanner(itemUri, mimeType)

                    runOnUiThread { result.success("Download/DocScanner/$subfolder/$fileName") }
                } catch (e: Exception) {
                    runOnUiThread { result.error("MEDIASTORE_ERROR", e.message, null) }
                }
            }
        } else {
            launchSafCreateDocument(sourcePath, fileName, mimeType, result)
        }
    }

    /**
     * Copies the PDFs in [sourceDir], folders included, to a new folder in Download. Answers null
     * before Android 10, where an app cannot write there by itself.
     */
    private fun saveFolderToPublicDownloads(
        sourceDir: File,
        folder: String,
        result: MethodChannel.Result
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.success(null)
            return
        }
        executor.execute {
            val resolver = applicationContext.contentResolver
            val saved = mutableListOf<Uri>()
            try {
                val target = unusedDownloadFolder("DocScanner/PDF/$folder")
                val files = sourceDir.walkTopDown().filter { it.isFile }.sortedBy { it.path }
                for (file in files) {
                    val inner = file.parentFile!!.relativeTo(sourceDir).path
                    val values = ContentValues().apply {
                        put(MediaStore.Downloads.DISPLAY_NAME, file.name)
                        put(MediaStore.Downloads.MIME_TYPE, "application/pdf")
                        put(
                            MediaStore.Downloads.RELATIVE_PATH,
                            if (inner.isEmpty()) target else "$target/$inner"
                        )
                        put(MediaStore.Downloads.IS_PENDING, 1)
                    }
                    val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                        ?: throw IllegalStateException("Gagal membuat ${file.name}")
                    saved.add(uri)
                    resolver.openOutputStream(uri)?.use { output ->
                        file.inputStream().use { it.copyTo(output) }
                    } ?: throw IllegalStateException("Gagal menulis ${file.name}")
                }
                val done = ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }
                saved.forEach { resolver.update(it, done, null, null) }
                runOnUiThread { result.success(target) }
            } catch (e: Exception) {
                // Half a class would look complete, so what was copied so far goes away again.
                saved.forEach { uri -> runCatching { resolver.delete(uri, null, null) } }
                runOnUiThread { result.error("MEDIASTORE_ERROR", e.message, null) }
            }
        }
    }

    /** [folder] in Download, with a number behind it when an earlier export is already there. */
    @RequiresApi(Build.VERSION_CODES.Q)
    private fun unusedDownloadFolder(folder: String): String {
        val wanted = "${Environment.DIRECTORY_DOWNLOADS}/$folder"
        for (number in 1..999) {
            val path = if (number == 1) wanted else "$wanted ($number)"
            val isUsed = applicationContext.contentResolver.query(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                arrayOf(MediaStore.Downloads._ID),
                "${MediaStore.Downloads.RELATIVE_PATH} LIKE ?",
                arrayOf("$path/%"),
                null
            )?.use { it.count > 0 } ?: false
            if (!isUsed) return path
        }
        return wanted
    }

    private fun saveToPublicGallery(
        sourcePath: String,
        fileName: String,
        result: MethodChannel.Result
    ) {
        val lower = fileName.lowercase()
        val mime = when {
            lower.endsWith(".png") -> "image/png"
            lower.endsWith(".webp") -> "image/webp"
            else -> "image/jpeg"
        }
        saveToPublicDownloads(sourcePath, fileName, mime, result)
    }

    private fun notifyMediaScanner(itemUri: Uri, mimeType: String) {
        try {
            applicationContext.contentResolver.query(
                itemUri,
                arrayOf(MediaStore.MediaColumns.DATA),
                null,
                null,
                null
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(MediaStore.MediaColumns.DATA)
                    if (idx >= 0) {
                        val realPath = cursor.getString(idx)
                        if (!realPath.isNullOrBlank()) {
                            MediaScannerConnection.scanFile(
                                applicationContext,
                                arrayOf(realPath),
                                arrayOf(mimeType),
                                null
                            )
                        }
                    }
                }
            }
        } catch (_: Exception) {
        }
    }

    private fun launchSafCreateDocument(
        sourcePath: String,
        fileName: String,
        mimeType: String,
        result: MethodChannel.Result
    ) {
        if (pendingSave != null) {
            // With two dialogs open, the file of one could end up under the name of the other.
            result.error("SAF_BUSY", "Dialog simpan sebelumnya masih terbuka", null)
            return
        }
        val createIntent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mimeType
            putExtra(Intent.EXTRA_TITLE, fileName)
        }
        pendingSave = PendingSave.of(sourcePath)
        pendingSafResult = result
        try {
            safCreateLauncher.launch(createIntent)
        } catch (e: ActivityNotFoundException) {
            pendingSave = null
            pendingSafResult = null
            result.error("SAF_SAVE_ERROR", "HP ini tidak punya dialog simpan", null)
        }
    }

    private fun readPdfPageCount(pdfPath: String): Int {
        val file = File(pdfPath)
        if (!file.exists()) {
            throw IllegalArgumentException("File PDF tidak ditemukan: $pdfPath")
        }
        ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { pfd ->
            PdfRenderer(pfd).use { renderer ->
                return renderer.pageCount
            }
        }
    }

    private fun renderPdfPageThumbnail(
        pdfPath: String,
        pageIndex: Int,
        maxWidth: Int,
        outputPath: String
    ): String {
        val file = File(pdfPath)
        if (!file.exists()) {
            throw IllegalArgumentException("File PDF tidak ditemukan: $pdfPath")
        }
        ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { pfd ->
            PdfRenderer(pfd).use { renderer ->
                if (pageIndex < 0 || pageIndex >= renderer.pageCount) {
                    throw IndexOutOfBoundsException("Indeks halaman di luar batas: $pageIndex")
                }
                renderer.openPage(pageIndex).use { page ->
                    val targetW = maxWidth.coerceIn(96, 2400)
                    val aspect = page.height.toFloat() / page.width.coerceAtLeast(1).toFloat()
                    val targetH = (targetW * aspect).toInt().coerceAtLeast(96)

                    val bitmap = Bitmap.createBitmap(targetW, targetH, Bitmap.Config.ARGB_8888)
                    try {
                        bitmap.eraseColor(Color.WHITE)
                        page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)

                        val outFile = File(outputPath)
                        outFile.parentFile?.mkdirs()
                        FileOutputStream(outFile).use { fos ->
                            bitmap.compress(Bitmap.CompressFormat.JPEG, 86, fos)
                            fos.flush()
                        }
                    } finally {
                        bitmap.recycle()
                    }
                }
            }
        }
        return outputPath
    }

    private companion object {
        const val PENDING_SAVE = "pendingSave"
    }
}

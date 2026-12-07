package com.psfsigner.pdf_signer

import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Receives PDFs from other apps ("Open with" and "Share") and opens the
 * system "Default apps" screen so the user can make this the default viewer.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var initialHandled = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pdf_signer/system").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialPdf" -> {
                        if (initialHandled) {
                            result.success(null)
                        } else {
                            initialHandled = true
                            result.success(readPdf(intent))
                        }
                    }
                    "openDefaultAppsSettings" -> {
                        openDefaultApps()
                        result.success(null)
                    }
                    "saveImage" -> {
                        try {
                            saveImage(
                                call.argument<String>("name") ?: "page.jpg",
                                call.argument<String>("mime") ?: "image/jpeg",
                                call.argument<ByteArray>("bytes") ?: ByteArray(0),
                            )
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("save_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val pdf = readPdf(intent) ?: return
        channel?.invokeMethod("onPdf", pdf)
    }

    private fun pdfUri(intent: Intent?): Uri? {
        if (intent == null) return null
        return when (intent.action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND ->
                if (Build.VERSION.SDK_INT >= 33) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri
                }
            else -> null
        }
    }

    private fun readPdf(intent: Intent?): Map<String, Any>? {
        val uri = pdfUri(intent) ?: return null
        return try {
            val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: return null
            mapOf("name" to displayName(uri), "bytes" to bytes)
        } catch (e: Exception) {
            null
        }
    }

    private fun displayName(uri: Uri): String {
        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val name = c.getString(0)
                    if (!name.isNullOrBlank()) return if (name.lowercase().endsWith(".pdf")) name else "$name.pdf"
                }
            }
        } catch (_: Exception) {
        }
        val last = uri.lastPathSegment?.substringAfterLast('/')
        return if (last != null && last.lowercase().endsWith(".pdf")) last else "document.pdf"
    }

    /** Saves a picture to the gallery, in Pictures/PDF Signer (Android 10 and newer). */
    private fun saveImage(name: String, mime: String, bytes: ByteArray) {
        if (Build.VERSION.SDK_INT < 29) {
            throw UnsupportedOperationException("Saving to the gallery needs Android 10 or newer")
        }
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, name)
            put(MediaStore.Images.Media.MIME_TYPE, mime)
            put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/PDF Signer")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("Could not create the picture")
        try {
            contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
                ?: throw IllegalStateException("Could not write the picture")
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            contentResolver.update(uri, values, null, null)
        } catch (e: Exception) {
            contentResolver.delete(uri, null, null)
            throw e
        }
    }

    private fun openDefaultApps() {
        val tries = listOf(
            Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS),
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")),
            Intent(Settings.ACTION_SETTINGS),
        )
        for (i in tries) {
            try {
                startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return
            } catch (_: ActivityNotFoundException) {
            }
        }
    }
}

package com.psfsigner.pdf_signer

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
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

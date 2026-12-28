package com.example.mobile_todo

import android.provider.MediaStore
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mobile_todo/gallery")
            .setMethodCallHandler { call, result ->
                if (call.method != "imageExists") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val base = call.argument<String>("baseName")
                if (base == null) {
                    result.error("args", "baseName missing", null)
                    return@setMethodCallHandler
                }
                try {
                    // Images this app saved are visible without storage permission; trashed ones are excluded.
                    contentResolver.query(
                        MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                        arrayOf(MediaStore.Images.Media._ID),
                        "${MediaStore.Images.Media.DISPLAY_NAME} LIKE ?",
                        arrayOf("$base%"),
                        null,
                    )?.use { result.success(it.count > 0) } ?: result.success(false)
                } catch (e: Exception) {
                    result.success(false)
                }
            }
    }
}

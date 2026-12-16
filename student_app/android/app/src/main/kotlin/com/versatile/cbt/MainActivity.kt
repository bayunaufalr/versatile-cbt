package com.versatile.cbt

import android.os.Build
import android.app.Activity
import android.os.Bundle
import android.view.View
import android.view.MotionEvent
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.view.WindowInsets
import android.view.WindowInsetsController
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    private val securityChannelName = "versatile_cbt/security"
    private var securityChannel: MethodChannel? = null
    private var screenCaptureCallback: Activity.ScreenCaptureCallback? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        securityChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, securityChannelName)
        securityChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "get_device_info" -> result.success(
                    mapOf(
                        "manufacturer" to Build.MANUFACTURER,
                        "model" to Build.MODEL,
                        "device" to Build.DEVICE,
                        "brand" to Build.BRAND,
                        "androidRelease" to Build.VERSION.RELEASE,
                        "sdkInt" to Build.VERSION.SDK_INT
                    )
                )
                else -> result.notImplemented()
            }
        }
    }


    override fun onStart() {
        super.onStart()
        if (Build.VERSION.SDK_INT >= 34 && screenCaptureCallback == null) {
            val callback = Activity.ScreenCaptureCallback {
                securityChannel?.invokeMethod("screen_capture_detected", null)
            }
            try {
                registerScreenCaptureCallback(mainExecutor, callback)
                screenCaptureCallback = callback
            } catch (_: SecurityException) {
                // Deteksi screenshot adalah fitur tambahan. Jika perangkat atau
                // instalasi tidak memberikan izin, aplikasi tetap harus berjalan.
                securityChannel?.invokeMethod("screen_capture_unavailable", null)
            }
        }
    }

    override fun onStop() {
        if (Build.VERSION.SDK_INT >= 34) {
            screenCaptureCallback?.let { callback ->
                try {
                    unregisterScreenCaptureCallback(callback)
                } catch (_: SecurityException) {
                    // Jangan biarkan kegagalan unregister menghentikan aplikasi.
                } finally {
                    screenCaptureCallback = null
                }
            }
        }
        super.onStop()
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        val fullyObscured = (event.flags and MotionEvent.FLAG_WINDOW_IS_OBSCURED) != 0
        val partiallyObscured = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            (event.flags and MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED) != 0
        } else false
        if (fullyObscured || partiallyObscured) {
            securityChannel?.invokeMethod(
                "overlay_touch_detected",
                mapOf("fullyObscured" to fullyObscured, "partiallyObscured" to partiallyObscured)
            )
        }
        return super.dispatchTouchEvent(event)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        hideSystemBars()
    }

    override fun onResume() {
        super.onResume()
        window.decorView.post { hideSystemBars() }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            hideSystemBars()
        }
    }

    private fun hideSystemBars() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val controller = window.insetsController ?: return
            controller.systemBarsBehavior =
                WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            controller.hide(
                WindowInsets.Type.statusBars() or WindowInsets.Type.navigationBars()
            )
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = (
                View.SYSTEM_UI_FLAG_FULLSCREEN or
                    View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
                    View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                )
        }
    }
}

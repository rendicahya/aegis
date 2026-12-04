package com.aegisexam.aegis

import android.app.ActivityManager
import android.content.Context
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Hosts the Flutter UI and exposes the exam lockdown primitives over the
 * `aegis/lockdown` channel:
 *
 *  - startLockdown: keeps the screen on and pins the app (lock task / screen
 *    pinning). Screenshots are blocked app-wide in onCreate.
 *  - stopLockdown:  reverses all of the above.
 *  - isLocked:      whether the app is currently pinned.
 *  - deviceId:      ANDROID_ID, which stays the same for this app on this phone
 *    (also after reinstalling), so an exam can be limited to one student per phone.
 *
 * Native -> Dart: `focusChanged(bool)` whenever the window gains or loses focus
 * (notification shade, system dialogs, split screen, another app on top).
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var lockdownActive = false

    override fun onCreate(savedInstanceState: Bundle?) {
        // Screenshots, screen recording, casting and the Recents thumbnail are
        // blocked for the whole app, not only during an exam.
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "startLockdown" -> {
                        startLockdown()
                        result.success(null)
                    }
                    "stopLockdown" -> {
                        stopLockdown()
                        result.success(null)
                    }
                    "isLocked" -> result.success(isPinned())
                    "deviceId" -> result.success(
                        Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID)
                    )
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun startLockdown() {
        lockdownActive = true
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (!isPinned()) {
            // Without device-owner provisioning Android asks the user to confirm
            // pinning; Dart polls isLocked() to know whether they accepted.
            try {
                startLockTask()
            } catch (_: Exception) {
                // Pinning disabled or not permitted; Dart sees isLocked() == false.
            }
        }
    }

    private fun stopLockdown() {
        lockdownActive = false
        if (isPinned()) {
            try {
                stopLockTask()
            } catch (_: Exception) {
            }
        }
        // FLAG_SECURE stays: it is set for the app's whole lifetime in onCreate.
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    private fun isPinned(): Boolean {
        val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        return am.lockTaskModeState != ActivityManager.LOCK_TASK_MODE_NONE
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (lockdownActive) {
            channel?.invokeMethod("focusChanged", hasFocus)
        }
    }

    companion object {
        private const val CHANNEL = "aegis/lockdown"
    }
}

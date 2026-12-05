package com.aegisexam.aegis

import android.accessibilityservice.AccessibilityServiceInfo
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.database.ContentObserver
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityManager
import android.view.inputmethod.InputMethodManager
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
 *  - environmentProblems: keyboards and accessibility services that are enabled
 *    but didn't come with the phone (see [environmentProblems]).
 *  - openSettings:  the keyboard ("keyboard") or accessibility settings.
 *
 * Native -> Dart: `focusChanged(bool)` whenever the window gains or loses focus
 * (notification shade, system dialogs, split screen, another app on top), and
 * `environmentChanged(problems)` when the enabled keyboards or accessibility
 * services change during an exam.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var lockdownActive = false
    private val handler = Handler(Looper.getMainLooper())
    private var watchingSettings = false

    private val settingsObserver = object : ContentObserver(handler) {
        override fun onChange(selfChange: Boolean) {
            // The system services take a moment to pick up the new setting.
            handler.removeCallbacks(reportEnvironment)
            handler.postDelayed(reportEnvironment, 500)
        }
    }

    private val reportEnvironment = Runnable {
        if (lockdownActive) {
            channel?.invokeMethod("environmentChanged", environmentProblems())
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Screenshots, screen recording, casting and the Recents thumbnail are
        // blocked for the whole app, not only during an exam.
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        // Other apps' floating windows (chat bubbles, overlays) are hidden
        // while Aegis is on screen.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                window.setHideOverlayWindows(true)
            } catch (_: SecurityException) {
            }
        }
        super.onCreate(savedInstanceState)
        // Only accessibility tools (screen readers and the like) may read
        // what is on screen, so other apps can't read the exam out of it.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            window.decorView.setAccessibilityDataSensitive(View.ACCESSIBILITY_DATA_SENSITIVE_YES)
        }
    }

    override fun onDestroy() {
        unwatchSettings()
        super.onDestroy()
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
                    "environmentProblems" -> result.success(environmentProblems())
                    "openSettings" -> {
                        val action = if (call.arguments == "keyboard") {
                            Settings.ACTION_INPUT_METHOD_SETTINGS
                        } else {
                            Settings.ACTION_ACCESSIBILITY_SETTINGS
                        }
                        try {
                            startActivity(Intent(action))
                        } catch (_: Exception) {
                            startActivity(Intent(Settings.ACTION_SETTINGS))
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    /**
     * Keyboards and accessibility services that are enabled but were not
     * installed with the phone, as `{kind, label}` maps (kind `keyboard` or
     * `accessibility`). A keyboard can have its own internet search,
     * translation or AI assistant, and an accessibility service can read the
     * screen and act on it. Preinstalled ones (including their updates) are
     * allowed: a phone needs a keyboard, and blind students need their screen
     * reader. Apps can claim to be an accessibility tool, so that claim is
     * not trusted.
     */
    private fun environmentProblems(): List<Map<String, String>> {
        val problems = mutableListOf<Map<String, String>>()
        val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
        for (ime in imm.enabledInputMethodList) {
            if (!isPreinstalled(ime.serviceInfo.applicationInfo)) {
                problems += mapOf(
                    "kind" to "keyboard",
                    "label" to ime.loadLabel(packageManager).toString(),
                )
            }
        }
        val am = getSystemService(Context.ACCESSIBILITY_SERVICE) as AccessibilityManager
        val services = am.getEnabledAccessibilityServiceList(AccessibilityServiceInfo.FEEDBACK_ALL_MASK)
        for (service in services) {
            val info = service.resolveInfo ?: continue
            if (!isPreinstalled(info.serviceInfo.applicationInfo)) {
                problems += mapOf(
                    "kind" to "accessibility",
                    "label" to info.loadLabel(packageManager).toString(),
                )
            }
        }
        return problems
    }

    private fun isPreinstalled(app: ApplicationInfo): Boolean =
        (app.flags and (ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP)) != 0

    private fun watchSettings() {
        if (watchingSettings) return
        watchingSettings = true
        for (name in listOf(
            Settings.Secure.DEFAULT_INPUT_METHOD,
            Settings.Secure.ENABLED_INPUT_METHODS,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        )) {
            contentResolver.registerContentObserver(Settings.Secure.getUriFor(name), false, settingsObserver)
        }
    }

    private fun unwatchSettings() {
        if (!watchingSettings) return
        watchingSettings = false
        contentResolver.unregisterContentObserver(settingsObserver)
        handler.removeCallbacks(reportEnvironment)
    }

    private fun startLockdown() {
        lockdownActive = true
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        // A keyboard or accessibility service turned on during the exam (from
        // a computer over USB, say) is reported to Dart as a violation.
        watchSettings()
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
        unwatchSettings()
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

package com.dingvero.rsterminal

import android.Manifest
import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.PowerManager
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        const val CHANNEL = "com.dingvero.rsterminal/platform"
        private const val REQ_RUNTIME_PERMISSIONS = 4201
        private const val REQ_SETTINGS = 4202

        @Volatile
        var channel: MethodChannel? = null

        init {
            System.loadLibrary("rust_lib_rsterm")
        }
    }

    private external fun initBtleplug(): Boolean

    private var bleInitialized = false
    private var myChannel: MethodChannel? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingSettingsResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ensureBlePlugin()
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        myChannel = ch
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "getPermissionStatuses" -> result.success(permissionStatuses())
                "requestPermission" -> {
                    val type = call.argument<String>("type") ?: ""
                    requestAppPermission(type, result)
                }
                "openExternalUrl" -> {
                    openExternalUrl(call.argument<String>("url") ?: "", result)
                }
                "shareDiagnosticsFile" -> {
                    shareDiagnosticsFile(call.argument<String>("path") ?: "", result)
                }
                "syncBackground" -> {
                    val background = call.argument<Boolean>("background") ?: false
                    val count = call.argument<Int>("sessionCount") ?: 0
                    val title = call.argument<String>("title") ?: "RsTerminal"
                    val body = call.argument<String>("body") ?: ""
                    val exitLabel = call.argument<String>("exitLabel") ?: "Exit"
                    val intent = Intent(this, RsTermBackgroundService::class.java).apply {
                        action = if (background && count > 0) {
                            RsTermBackgroundService.ACTION_SYNC
                        } else {
                            RsTermBackgroundService.ACTION_STOP
                        }
                        putExtra(RsTermBackgroundService.EXTRA_SESSION_COUNT, count)
                        putExtra(RsTermBackgroundService.EXTRA_TITLE, title)
                        putExtra(RsTermBackgroundService.EXTRA_BODY, body)
                        putExtra(RsTermBackgroundService.EXTRA_EXIT_LABEL, exitLabel)
                    }
                    try {
                        if (background && count > 0) {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startForegroundService(intent)
                            } else {
                                startService(intent)
                            }
                        } else {
                            stopService(intent)
                        }
                    } catch (e: Exception) {
                        android.util.Log.w("rsTerm", "background service update failed", e)
                    }
                    result.success(null)
                }
                "showCommandNotification" -> {
                    val title = call.argument<String>("title") ?: "RsTerminal"
                    val body = call.argument<String>("body") ?: ""
                    RsTermBackgroundService.showCommandNotification(this, title, body)
                    result.success(null)
                }
                "exitApp" -> {
                    stopService(Intent(this, RsTermBackgroundService::class.java))
                    finishAndRemoveTask()
                    android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                        Runtime.getRuntime().exit(0)
                        android.os.Process.killProcess(android.os.Process.myPid())
                    }, 250)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun ensureBlePlugin() {
        if (bleInitialized) return
        try {
            bleInitialized = initBtleplug()
            if (!bleInitialized) {
                android.util.Log.w("rsTerm", "BLE native initialization returned false")
            }
        } catch (e: Throwable) {
            android.util.Log.e("rsTerm", "BLE plugin initialization failed", e)
        }
    }

    override fun onDestroy() {
        if (channel === myChannel) channel = null
        myChannel = null
        pendingPermissionResult = null
        pendingSettingsResult = null
        super.onDestroy()
    }

    private fun permissionStatuses(): Map<String, Boolean> {
        val notificationManager =
            getSystemService(NotificationManager::class.java)
        val runtimeNotification = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        val notification = runtimeNotification && notificationManager.areNotificationsEnabled()

        val powerManager = getSystemService(PowerManager::class.java)
        val background = powerManager.isIgnoringBatteryOptimizations(packageName)

        val storage = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED
        }

        val bluetooth = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            checkSelfPermission(Manifest.permission.BLUETOOTH_SCAN) == PackageManager.PERMISSION_GRANTED &&
                checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
        } else {
            checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        }
        return mapOf(
            "notification" to notification,
            "background" to background,
            "storage" to storage,
            "bluetooth" to bluetooth,
        )
    }

    private fun requestAppPermission(type: String, result: MethodChannel.Result) {
        when (type) {
            "notification" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                    checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                ) {
                    startRuntimeRequest(arrayOf(Manifest.permission.POST_NOTIFICATIONS), result)
                } else {
                    val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    } else {
                        Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.parse("package:$packageName"),
                        )
                    }
                    startSettingsIntent(intent, result)
                }
            }
            "background" -> {
                val powerManager = getSystemService(PowerManager::class.java)
                if (powerManager.isIgnoringBatteryOptimizations(packageName)) {
                    result.success(permissionStatuses())
                } else {
                    val intent = Intent(
                        Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                        Uri.parse("package:$packageName"),
                    )
                    startSettingsIntent(
                        intent,
                        result,
                        listOf(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)),
                    )
                }
            }
            "storage" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    if (Environment.isExternalStorageManager()) {
                        result.success(permissionStatuses())
                    } else {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                            Uri.parse("package:$packageName"),
                        )
                        startSettingsIntent(
                            intent,
                            result,
                            listOf(
                                Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION),
                            ),
                        )
                    }
                } else {
                    if (checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
                        PackageManager.PERMISSION_GRANTED
                    ) {
                        result.success(permissionStatuses())
                    } else {
                        startRuntimeRequest(
                            arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                            result,
                        )
                    }
                }
            }
            "bluetooth" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    val missing = mutableListOf<String>()
                    if (checkSelfPermission(Manifest.permission.BLUETOOTH_SCAN) !=
                        PackageManager.PERMISSION_GRANTED
                    ) {
                        missing.add(Manifest.permission.BLUETOOTH_SCAN)
                    }
                    if (checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) !=
                        PackageManager.PERMISSION_GRANTED
                    ) {
                        missing.add(Manifest.permission.BLUETOOTH_CONNECT)
                    }
                    if (missing.isEmpty()) {
                        result.success(permissionStatuses())
                    } else {
                        startRuntimeRequest(missing.toTypedArray(), result)
                    }
                } else {
                    if (checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) ==
                        PackageManager.PERMISSION_GRANTED
                    ) {
                        result.success(permissionStatuses())
                    } else {
                        startRuntimeRequest(
                            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION),
                            result,
                        )
                    }
                }
            }
            else -> result.success(permissionStatuses())
        }
    }

    private fun startRuntimeRequest(permissions: Array<String>, result: MethodChannel.Result) {
        pendingPermissionResult = result
        requestPermissions(permissions, REQ_RUNTIME_PERMISSIONS)
    }

    private fun startSettingsIntent(
        intent: Intent,
        result: MethodChannel.Result,
        fallbacks: List<Intent> = emptyList(),
    ) {
        for (candidate in listOf(intent) + fallbacks) {
            pendingSettingsResult = result
            try {
                startActivityForResult(candidate, REQ_SETTINGS)
                return
            } catch (e: Exception) {
                pendingSettingsResult = null
                android.util.Log.w("rsTerm", "settings intent failed", e)
            }
        }
        result.error(
            "SETTINGS_UNAVAILABLE",
            "No activity can open the requested system settings page",
            null,
        )
    }

    private fun openExternalUrl(rawUrl: String, result: MethodChannel.Result) {
        val url = rawUrl.trim()
        if (rawUrl.isEmpty() || rawUrl.length > 4096 ||
            rawUrl.any { it.isISOControl() }
        ) {
            result.error("INVALID_URL", "Invalid URL", null)
            return
        }
        val colon = url.indexOf(':')
        if (colon <= 0) {
            result.error("INVALID_URL", "URL is missing a scheme", null)
            return
        }
        val scheme = url.substring(0, colon).lowercase()
        if (scheme != "http" && scheme != "https" && scheme != "mailto") {
            result.error("INVALID_URL", "Unsupported URL scheme: $scheme", null)
            return
        }
        val rest = url.substring(colon + 1)
        if (rest.trim().isEmpty()) {
            result.error("INVALID_URL", "URL is empty", null)
            return
        }
        if (scheme == "http" || scheme == "https") {
            if (!rest.startsWith("//")) {
                result.error("INVALID_URL", "URL is missing a host", null)
                return
            }
            val authority = rest.substring(2).split('/', '?', '#')[0]
            if (authority.trim().isEmpty()) {
                result.error("INVALID_URL", "URL is missing a host", null)
                return
            }
        }
        try {
            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
            result.success(null)
        } catch (_: ActivityNotFoundException) {
            result.error("NO_HANDLER", "No app can open this link", null)
        } catch (e: Exception) {
            result.error("OPEN_URL_FAILED", e.message ?: "Could not open link", null)
        }
    }

    private fun shareDiagnosticsFile(path: String, result: MethodChannel.Result) {
        val file = File(path)
        if (!file.isFile) {
            result.error("FILE_NOT_FOUND", "Diagnostics file does not exist", null)
            return
        }
        try {
            val uri = FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                file,
            )
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_STREAM, uri)
                putExtra(Intent.EXTRA_SUBJECT, file.name)
                clipData = ClipData.newRawUri(file.name, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(send, null))
            result.success(null)
        } catch (e: Exception) {
            result.error("SHARE_FAILED", e.message ?: "Could not share file", null)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_RUNTIME_PERMISSIONS) {
            val result = pendingPermissionResult
            pendingPermissionResult = null
            result?.success(permissionStatuses())
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_SETTINGS) {
            val result = pendingSettingsResult
            pendingSettingsResult = null
            result?.success(permissionStatuses())
        }
    }
}

package ua.knu.knu_schedule

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.content.pm.PackageInfo
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.IOException

open class MainActivity : FlutterActivity() {

    companion object {
        private const val CHANNEL = "ua.knu.knu_schedule/save_pdf"
        private const val WIDGET_CHANNEL = "ua.knu.knu_schedule/widget"
        const val ACTION_WIDGET_OPEN = "ua.knu.knu_schedule.ACTION_WIDGET_OPEN"
        const val ACTION_WIDGET_SETUP = "ua.knu.knu_schedule.ACTION_WIDGET_SETUP"
        private const val REQUEST_CODE_SAVE_PDF = 1001
        private const val REQUEST_CODE_INSTALL_ACCESS = 1002
    }

    private var pendingResult: MethodChannel.Result? = null
    private var pendingBytes: ByteArray? = null
    private var installAccessResult: MethodChannel.Result? = null
    private var widgetChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        widgetChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            WIDGET_CHANNEL
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumeWidgetRequest" -> result.success(consumeWidgetRequest())
                    "completeWidgetConfiguration" -> {
                        result.success(null)
                        if (this@MainActivity is WidgetConfigurationActivity) {
                            val id = validWidgetId(intent)
                            val saved = call.argument<Boolean>("saved") == true
                            if (id != null && saved) {
                                KnuScheduleWidgetRenderer.redrawAll(this@MainActivity)
                                setResult(Activity.RESULT_OK,
                                    Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
                            }
                            finish()
                        }
                    }
                    "canScheduleExactly" ->
                        result.success(KnuScheduleWidgetRenderer.canScheduleExactly(this@MainActivity))
                    "openExactAlarmSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            runCatching {
                                startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                                    Uri.fromParts("package", packageName, null)))
                            }
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "ua.knu.knu_schedule/updates",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "supportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                "checkApk" -> result.success(checkApk(call.arguments as? String))
                "allowInstall" -> requestInstallAccess(result)
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL
        ).setMethodCallHandler { call, result ->

            if (call.method != "savePdf") {
                result.notImplemented()
                return@setMethodCallHandler
            }

            if (pendingResult != null) {
                result.error("BUSY", "Збереження вже виконується", null)
                return@setMethodCallHandler
            }

            val fileName = call.argument<String>("fileName")
            val bytes = call.argument<ByteArray>("bytes")

            if (fileName.isNullOrBlank() || bytes == null) {
                result.error("INVALID_ARGUMENTS", "Не передано ім'я або дані PDF", null)
                return@setMethodCallHandler
            }

            pendingResult = result
            pendingBytes = bytes

            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "application/pdf"
                putExtra(Intent.EXTRA_TITLE, fileName)
            }

            try {
                startActivityForResult(intent, REQUEST_CODE_SAVE_PDF)
            } catch (e: Exception) {
                pendingResult = null
                pendingBytes = null
                result.error("SAVE_DIALOG_ERROR", e.message, null)
            }
        }
    }

    private fun consumeWidgetRequest(): Map<String, Any>? {
        val request = intent ?: return null
        val mode = when (request.action) {
            AppWidgetManager.ACTION_APPWIDGET_CONFIGURE -> "create"
            ACTION_WIDGET_SETUP -> "configure"
            ACTION_WIDGET_OPEN -> "open"
            else -> return null
        }
        val id = validWidgetId(request) ?: return null
        if (mode != "create") setIntent(Intent(this, MainActivity::class.java).setAction(Intent.ACTION_MAIN))
        return mapOf("id" to id, "mode" to mode)
    }

    protected fun validWidgetId(request: Intent?): Int? {
        val id = request?.getIntExtra(
            AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID,
        ) ?: return null
        if (KnuScheduleWidgetRenderer.layout(AppWidgetManager.getInstance(this), id) == null) return null
        return id
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.action == ACTION_WIDGET_SETUP || intent.action == ACTION_WIDGET_OPEN) {
            widgetChannel?.invokeMethod("widgetRequest", null)
        }
    }

    @Suppress("DEPRECATION")
    private fun checkApk(path: String?): String? {
        val archive = path?.let { packageManager.getPackageArchiveInfo(it, 0) }
            ?: return "Android не зміг прочитати APK"
        if (archive.packageName != packageName) return "APK належить іншому застосунку"
        val installed = packageManager.getPackageInfo(packageName, 0)
        if (archive.installVersionCode() < installed.installVersionCode()) {
            return "APK містить старішу версію застосунку"
        }
        return null
    }

    @Suppress("DEPRECATION")
    private fun PackageInfo.installVersionCode(): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) longVersionCode else versionCode.toLong()

    @Suppress("DEPRECATION")
    private fun requestInstallAccess(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()) {
            result.success(true)
            return
        }
        if (installAccessResult != null) {
            result.success(false)
            return
        }
        installAccessResult = result
        try {
            startActivityForResult(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.fromParts("package", packageName, null)),
                REQUEST_CODE_INSTALL_ACCESS,
            )
        } catch (_: Exception) {
            installAccessResult = null
            result.success(false)
        }
    }

    @Deprecated("Using Activity Result API would require additional migration")
    override fun onActivityResult(
        requestCode: Int,
        resultCode: Int,
        data: Intent?
    ) {
        super.onActivityResult(requestCode, resultCode, data)

        if (requestCode == REQUEST_CODE_INSTALL_ACCESS) {
            val granted = Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                packageManager.canRequestPackageInstalls()
            installAccessResult?.success(granted)
            installAccessResult = null
            return
        }
        if (requestCode != REQUEST_CODE_SAVE_PDF) return

        val result = pendingResult
        val bytes = pendingBytes

        pendingResult = null
        pendingBytes = null

        if (result == null) return

        if (resultCode != Activity.RESULT_OK) {
            result.success(null)
            return
        }

        val uri: Uri? = data?.data

        if (uri == null || bytes == null) {
            result.error("SAVE_FAILED", "Android не повернув файл для збереження", null)
            return
        }

        try {
            val output = contentResolver.openOutputStream(uri, "w")
                ?: throw IOException("Не вдалося відкрити вибраний файл")

            output.use {
                it.write(bytes)
            }

            result.success(uri.toString())
        } catch (e: Exception) {
            result.error("SAVE_FAILED", e.message, null)
        }
    }
}

class WidgetConfigurationActivity : MainActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        setResult(Activity.RESULT_CANCELED)
        super.onCreate(savedInstanceState)
        if (intent.action != AppWidgetManager.ACTION_APPWIDGET_CONFIGURE ||
            validWidgetId(intent) == null) finish()
    }
}

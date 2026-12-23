package com.verygoodapp.tronclass

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * 用系统的文件选择器读写文件。
 *
 * 现成的插件（file_picker / file_selector）都要求 AGP 把 Kotlin 内建打开，
 * 而这个工程里一堆插件还在自己 apply KGP，开了会连锁炸；所以这点活自己干：
 * 交给系统的 SAF，选哪个文件、存到哪个目录都由用户决定，App 本身不需要
 * 任何存储权限。
 */
class MainActivity : FlutterActivity() {

    private var pendingResult: MethodChannel.Result? = null
    private var pendingBytes: ByteArray? = null
    private val ioExecutor = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        reminderChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "campus/reminders")
        reminderChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "post" -> postReminder(call, result)
                "initial" -> {
                    val currentIntent = intent
                    if (currentIntent?.action == "campus.open") {
                        val rollcallId = currentIntent.getIntExtra("rollcall_id", 0)
                        currentIntent.action = null
                        currentIntent.removeExtra("rollcall_id")
                        if (rollcallId > 0) {
                            getSystemService(NotificationManager::class.java)?.cancel("campus", rollcallId)
                        }
                        result.success(if (rollcallId > 0) rollcallId else true)
                    } else {
                        result.success(false)
                    }
                }
                "cancelAll" -> {
                    cancelCampusNotifications()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result -> handle(call, result) }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, HANDOFF_CHANNEL)
            .setMethodCallHandler { call, result -> handleCampusHandoff(call, result) }
    }

    private fun cancelCampusNotifications() {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        if (Build.VERSION.SDK_INT >= 23) {
            for (active in manager.activeNotifications.orEmpty()) {
                if (active.tag == "campus") {
                    manager.cancel(active.tag, active.id)
                }
            }
        } else {
            manager.cancelAll()
        }
    }

    private fun postReminder(call: MethodCall, result: MethodChannel.Result) {
        val manager = getSystemService(NotificationManager::class.java)
        if (manager == null) {
            result.success(false)
            return
        }
        if (Build.VERSION.SDK_INT >= 24 && !manager.areNotificationsEnabled()) {
            result.success(false)
            return
        }
        val id = call.argument<Number>("id")?.toInt()
            ?: return result.error("id", "无任务编号", null)
        val title = call.argument<String>("title")?.takeIf { it.isNotBlank() }
            ?: "tronclass · 签到提醒"
        val body = call.argument<String>("body") ?: ""
        val card = call.argument<String>("card")?.takeIf { it.isNotBlank() } ?: body
        val actionLabel = call.argument<String>("action")?.takeIf { it.isNotBlank() }
            ?: "查看签到"
        val open = Intent(this, MainActivity::class.java)
            .setAction("campus.open")
            .putExtra("rollcall_id", id)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val pending = PendingIntent.getActivity(
            this,
            id,
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            val channel = NotificationChannel(
                "rollcalls",
                "签到提醒",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "有新的签到任务时提醒"
                enableLights(true)
                enableVibration(true)
                lightColor = Color.rgb(29, 182, 194)
            }
            manager.createNotificationChannel(channel)
            if (manager.getNotificationChannel("rollcalls")?.importance == NotificationManager.IMPORTANCE_NONE) {
                result.success(false)
                return
            }
            Notification.Builder(this, "rollcalls")
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val action = Notification.Action.Builder(
            Icon.createWithResource(this, R.drawable.ic_campus_call),
            actionLabel,
            pending
        ).build()
        val notification = builder
            .setSmallIcon(R.drawable.ic_campus_call)
            .setContentTitle(title)
            .setContentText(body)
            .setSubText("签到提醒")
            .setStyle(Notification.BigTextStyle().bigText(card))
            .setTicker(title)
            .setCategory(Notification.CATEGORY_REMINDER)
            .setPriority(Notification.PRIORITY_HIGH)
            .setDefaults(Notification.DEFAULT_ALL)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setColor(Color.rgb(29, 182, 194))
            .setContentIntent(pending)
            .addAction(action)
            .setAutoCancel(true)
            .setWhen(System.currentTimeMillis())
            .setShowWhen(true)
            .build()
        try {
            manager.notify("campus", id, notification)
            result.success(true)
        } catch (_: SecurityException) {
            result.success(false)
        }
    }

    private var reminderChannel: MethodChannel? = null
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.action == "campus.open") {
            val channel = reminderChannel ?: return
            val rollcallId = intent.getIntExtra("rollcall_id", 0)
            intent.action = null
            intent.removeExtra("rollcall_id")
            if (rollcallId > 0) {
                getSystemService(NotificationManager::class.java)?.cancel("campus", rollcallId)
            }
            channel.invokeMethod("open", if (rollcallId > 0) rollcallId else true)
        }
    }

    override fun onDestroy() {
        ioExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (pendingResult != null) {
            result.error("busy", "上一个文件操作还没结束", null)
            return
        }
        when (call.method) {
            "openDocument" -> {
                pendingResult = result
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("*/*")
                try {
                    startActivityForResult(intent, REQUEST_OPEN)
                } catch (_: ActivityNotFoundException) {
                    pendingResult = null
                    result.error("noPicker", "系统未安装可用的文件选择器", null)
                }
            }

            "createDocument" -> {
                val name = call.argument<String>("name") ?: "backup.bin"
                val bytes = call.argument<ByteArray>("bytes")
                if (bytes == null) {
                    result.error("badArgs", "没有要写入的内容", null)
                    return
                }
                pendingResult = result
                pendingBytes = bytes
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("application/octet-stream")
                    .putExtra(Intent.EXTRA_TITLE, name)
                try {
                    startActivityForResult(intent, REQUEST_CREATE)
                } catch (_: ActivityNotFoundException) {
                    pendingResult = null
                    pendingBytes = null
                    result.error("noPicker", "系统未安装可用的文件选择器", null)
                }
            }

            else -> result.notImplemented()
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != REQUEST_OPEN && requestCode != REQUEST_CREATE) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }

        val result = pendingResult
        val bytes = pendingBytes
        pendingResult = null
        pendingBytes = null
        if (result == null) return

        // 用户按了返回：不算失败，回 null 让 Dart 那边安静收场
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }

        ioExecutor.execute {
            try {
                if (requestCode == REQUEST_OPEN) {
                    val content = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                    if (content == null) {
                        runOnUiThread { result.error("readFailed", "打不开这个文件", null) }
                        return@execute
                    }
                    val name = displayName(uri)
                    runOnUiThread { result.success(mapOf("name" to name, "bytes" to content)) }
                } else {
                    val written = contentResolver.openOutputStream(uri)?.use {
                        it.write(bytes ?: ByteArray(0))
                        true
                    } ?: false
                    if (!written) {
                        runOnUiThread { result.error("writeFailed", "写不进这个位置", null) }
                        return@execute
                    }
                    val name = displayName(uri)
                    runOnUiThread { result.success(mapOf("name" to name)) }
                }
            } catch (e: Exception) {
                runOnUiThread { result.error("ioFailed", e.message, null) }
            }
        }
    }

    /** 拿文件在选择器里显示的那个名字，取不到就退回 uri 末段。 */
    private fun displayName(uri: Uri): String {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { cursor ->
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0 && cursor.moveToFirst()) return cursor.getString(index)
            }
        return uri.lastPathSegment ?: "未命名"
    }

    private fun handleCampusHandoff(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "sendToChaoxing" -> {
                val json = call.argument<String>("json")
                if (json.isNullOrBlank()) {
                    result.success(mapOf("ok" to false, "reason" to "empty"))
                    return
                }
                if (json.toByteArray(Charsets.UTF_8).size > MAX_HANDOFF_BYTES) {
                    result.success(mapOf("ok" to false, "reason" to "too_large"))
                    return
                }
                val intent = Intent(CHAOXING_IMPORT_ACTION)
                    .setPackage(CHAOXING_PACKAGE)
                    .putExtra("campus_bundle_json", json)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                try {
                    startActivity(intent)
                    result.success(mapOf("ok" to true))
                } catch (_: ActivityNotFoundException) {
                    result.success(mapOf("ok" to false, "reason" to "not_installed"))
                } catch (_: Exception) {
                    result.success(mapOf("ok" to false, "reason" to "error"))
                }
            }

            else -> result.notImplemented()
        }
    }

    private companion object {
        const val CHANNEL = "tronclass/storage_access"
        const val HANDOFF_CHANNEL = "tronclass/campus_handoff"
        const val CHAOXING_PACKAGE = "org.aquamarine5.brainspark.chaoxingsignfaker"
        const val CHAOXING_IMPORT_ACTION =
            "org.aquamarine5.brainspark.chaoxingsignfaker.action.IMPORT_CAMPUS_BUNDLE"
        const val MAX_HANDOFF_BYTES = 180_000
        const val REQUEST_OPEN = 0x5AF0
        const val REQUEST_CREATE = 0x5AF1
    }
}

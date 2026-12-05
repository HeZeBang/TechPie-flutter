package club.geekpie.techpie.notification

import android.Manifest
import android.app.Activity
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import club.geekpie.techpie.MainActivity
import club.geekpie.techpie.R
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject

internal class LocalReminderScheduler private constructor(
    private val prefsName: String,
    private val channelId: String,
    private val tag: String,
    private val requestBase: Int,
    private val action: String,
    private val titleRes: Int,
    private val descriptionRes: Int,
    private val destination: String?,
) {
    companion object {
        private const val KEY_ITEMS = "items"
        private const val KEY_GENERATION = "generation"
        private const val MAX_ITEMS = 48
        private const val EXTRA_ID = "id"
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_BODY = "body"
        private const val EXTRA_GENERATION = "generation"
        private const val EXTRA_EXPIRES_AT = "expiresAt"

        val classes = LocalReminderScheduler(
            "techpie_class_reminders_v1", "class_reminders", "techpie.class_reminder", 61_000,
            "club.geekpie.techpie.CLASS_REMINDER_FIRE", R.string.class_reminder_channel_name,
            R.string.class_reminder_channel_desc, "techpie://schedule",
        )
        val library = LocalReminderScheduler(
            "techpie_library_reminders_v1", "library_reminders", "techpie.library_reminder", 62_000,
            "club.geekpie.techpie.LIBRARY_REMINDER_FIRE", R.string.library_reminder_channel_name,
            R.string.library_reminder_channel_desc, null,
        )

        fun forAction(action: String?): LocalReminderScheduler? =
            when (action) {
                classes.action -> classes
                library.action -> library
                else -> null
            }

        fun canSchedulePrecisely(context: Context): Boolean {
            return Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
                context.getSystemService(AlarmManager::class.java)?.canScheduleExactAlarms() == true
        }
    }

    data class Item(
        val id: String,
        val fireAtMillis: Long,
        val title: String,
        val body: String,
        val expiresAtMillis: Long = Long.MAX_VALUE,
    )

    @Synchronized
    fun schedule(context: Context, items: List<Item>): Boolean {
        cancelAlarmsOnly(context)
        val prefs = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
        val generation = prefs.getLong(KEY_GENERATION, 0L) + 1L
        val now = System.currentTimeMillis()
        val capped = items
            .filter { it.fireAtMillis > now }
            .sortedBy { it.fireAtMillis }
            .take(MAX_ITEMS)
        val json = JSONArray()
        for (item in capped) {
            json.put(
                JSONObject()
                    .put("id", item.id)
                    .put("fireAt", item.fireAtMillis)
                    .put("title", item.title)
                    .put("body", item.body)
                    .put("expiresAt", item.expiresAtMillis),
            )
        }
        prefs.edit()
            .putLong(KEY_GENERATION, generation)
            .putString(KEY_ITEMS, json.toString())
            .apply()
        registerAlarms(context, capped, generation)
        return true
    }

    @Synchronized
    fun cancelAll(context: Context): Boolean {
        cancelAlarmsOnly(context)
        val prefs = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
        val generation = prefs.getLong(KEY_GENERATION, 0L) + 1L
        prefs.edit()
            .putLong(KEY_GENERATION, generation)
            .remove(KEY_ITEMS)
            .apply()
        val manager = context.getSystemService(NotificationManager::class.java)
        manager?.activeNotifications
            ?.filter { it.tag == tag }
            ?.forEach { manager.cancel(tag, it.id) }
        return true
    }

    @Synchronized
    fun restoreAfterSystemChange(context: Context) {
        val prefs = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
        val generation = prefs.getLong(KEY_GENERATION, 0L)
        val items = readItems(context)
        cancelAlarmsOnly(context)
        registerAlarms(context, items.take(MAX_ITEMS), generation)
    }

    @Synchronized
    fun cancel(context: Context, id: String): Boolean {
        fun matches(candidate: String): Boolean = candidate == id || candidate.startsWith("$id:")
        schedule(context, readItems(context).filterNot { matches(it.id) })
        val manager = context.getSystemService(NotificationManager::class.java)
        manager?.activeNotifications
            ?.filter {
                it.tag == tag && (it.id == "$tag:$id".hashCode() ||
                    matches(it.notification.extras.getString(EXTRA_ID).orEmpty()))
            }
            ?.forEach { manager.cancel(tag, it.id) }
        return true
    }

    private fun readItems(context: Context): List<Item> {
        val prefs = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_ITEMS, null) ?: return emptyList()
        val now = System.currentTimeMillis()
        val items = mutableListOf<Item>()
        runCatching {
            val arr = JSONArray(raw)
            for (i in 0 until arr.length()) {
                val obj = arr.getJSONObject(i)
                val fireAt = obj.optLong("fireAt", 0L)
                if (fireAt > now) {
                    items.add(
                        Item(
                            id = obj.optString("id"),
                            fireAtMillis = fireAt,
                            title = obj.optString("title"),
                            body = obj.optString("body"),
                            expiresAtMillis = obj.optLong("expiresAt", Long.MAX_VALUE),
                        ),
                    )
                }
            }
        }
        return items
    }

    @Synchronized
    fun fire(context: Context, intent: Intent) {
        val prefs = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
        val expectedGen = prefs.getLong(KEY_GENERATION, 0L)
        val gen = intent.getLongExtra(EXTRA_GENERATION, -1L)
        if (gen != expectedGen) return
        if (intent.getLongExtra(EXTRA_EXPIRES_AT, Long.MAX_VALUE) <= System.currentTimeMillis()) return
        val id = intent.getStringExtra(EXTRA_ID)?.takeIf { it.isNotEmpty() } ?: return
        val title = intent.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotEmpty() } ?: return
        val body = intent.getStringExtra(EXTRA_BODY).orEmpty()
        post(context, id, title, body)
    }

    fun post(context: Context, id: String, title: String, body: String): Boolean {
        if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return false
        ensureChannel(context)
        val manager = context.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            manager?.getNotificationChannel(channelId)?.importance == NotificationManager.IMPORTANCE_NONE
        ) return false
        val notifId = "$tag:$id".hashCode()
        val openIntent = if (destination != null) {
            Intent(context, MainActivity::class.java).apply {
                action = Intent.ACTION_VIEW
                data = Uri.parse(destination)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
        } else {
            context.packageManager.getLaunchIntentForPackage(context.packageName)
                ?: Intent(context, MainActivity::class.java).apply {
                    action = Intent.ACTION_MAIN
                    addCategory(Intent.CATEGORY_LAUNCHER)
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP
                }
        }
        val contentIntent = PendingIntent.getActivity(
            context,
            notifId,
            openIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val notification = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(R.drawable.ic_island_notification)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setContentIntent(contentIntent)
            .setAutoCancel(true)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setGroup(tag)
            .addExtras(Bundle().apply { putString(EXTRA_ID, id) })
            .build()
        try {
            NotificationManagerCompat.from(context).notify(tag, notifId, notification)
            return true
        } catch (_: SecurityException) {
            return false
        }
    }

    private fun cancelAlarmsOnly(context: Context) {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        for (index in 0 until MAX_ITEMS) {
            val pi = PendingIntent.getBroadcast(
                context,
                requestBase + index,
                Intent(context, ClassReminderReceiver::class.java).setAction(action),
                PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
            ) ?: continue
            alarmManager.cancel(pi)
            pi.cancel()
        }
    }

    private fun registerAlarms(context: Context, items: List<Item>, generation: Long) {
        if (items.isEmpty()) return
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        items.forEachIndexed { index, item ->
            val intent = Intent(context, ClassReminderReceiver::class.java).apply {
                action = this@LocalReminderScheduler.action
                putExtra(EXTRA_ID, item.id)
                putExtra(EXTRA_TITLE, item.title)
                putExtra(EXTRA_BODY, item.body)
                putExtra(EXTRA_GENERATION, generation)
                putExtra(EXTRA_EXPIRES_AT, item.expiresAtMillis)
            }
            val pi = PendingIntent.getBroadcast(
                context,
                requestBase + index,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            if (this === library) {
                if (canSchedulePrecisely(context)) {
                    try {
                        alarmManager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, item.fireAtMillis, pi)
                        return@forEachIndexed
                    } catch (_: SecurityException) {
                        // The system may revoke the permission while scheduling.
                    }
                }
                alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, item.fireAtMillis, pi)
            } else {
                alarmManager.setWindow(AlarmManager.RTC_WAKEUP, item.fireAtMillis, 60_000L, pi)
            }
        }
    }

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        manager.createNotificationChannel(
            NotificationChannel(
                channelId,
                context.getString(titleRes),
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = context.getString(descriptionRes)
                lockscreenVisibility = NotificationCompat.VISIBILITY_PRIVATE
            },
        )
    }
}

class ClassReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent == null) return
        LocalReminderScheduler.forAction(intent.action)?.fire(context.applicationContext, intent)
    }
}

class ClassReminderRestoreReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        LocalReminderScheduler.classes.restoreAfterSystemChange(context.applicationContext)
        LocalReminderScheduler.library.restoreAfterSystemChange(context.applicationContext)
    }
}

class ClassReminderBridge(
    context: Context,
    messenger: BinaryMessenger,
    private val activity: Activity? = null,
) {
    private val appContext = context.applicationContext
    private val classChannel = MethodChannel(messenger, "techpie/class_reminders")
    private val libraryChannel = MethodChannel(messenger, "techpie/library_reminders")
    private val pendingPermissionResults = mutableListOf<MethodChannel.Result>()

    init {
        configure(classChannel, LocalReminderScheduler.classes, "CLASS_REMINDER_FAILED")
        configure(libraryChannel, LocalReminderScheduler.library, "LIBRARY_REMINDER_FAILED")
    }

    private fun configure(
        channel: MethodChannel,
        scheduler: LocalReminderScheduler,
        errorCode: String,
    ) {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "requestPermission" -> requestPermission(result)
                    "permissionGranted" -> result.success(permissionGranted())
                    "canSchedulePrecisely" -> result.success(LocalReminderScheduler.canSchedulePrecisely(appContext))
                    "openAlarmSettings" -> result.success(openAlarmSettings())
                    "openNotificationSettings" -> result.success(openNotificationSettings())
                    "schedule" -> result.success(handleSchedule(call, scheduler))
                    "cancelAll" -> result.success(scheduler.cancelAll(appContext))
                    "cancel" -> result.success(
                        call.argument<String>("id")?.takeIf { it.isNotEmpty() }?.let {
                            scheduler.cancel(appContext, it)
                        } ?: false,
                    )
                    "preview" -> result.success(scheduler.post(
                        appContext, "test", call.argument<String>("title").orEmpty(),
                        call.argument<String>("body").orEmpty(),
                    ))
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error(errorCode, "提醒调度暂不可用", null)
            }
        }
    }

    private fun handleSchedule(call: MethodCall, scheduler: LocalReminderScheduler): Boolean {
        val raw = call.argument<List<Map<String, Any?>>>("items") ?: emptyList()
        val items = raw.take(48).mapNotNull { map ->
            val id = (map["id"] as? String)?.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            val fireAt = (map["fireAt"] as? Number)?.toLong() ?: return@mapNotNull null
            val title = (map["title"] as? String).orEmpty().take(120)
            val body = (map["body"] as? String).orEmpty().take(300)
            if (title.isEmpty()) return@mapNotNull null
            val expiresAt = (map["expiresAt"] as? Number)?.toLong() ?: Long.MAX_VALUE
            LocalReminderScheduler.Item(id, fireAt, title, body, expiresAt)
        }
        return scheduler.schedule(appContext, items)
    }

    private fun permissionGranted(): Boolean =
        NotificationManagerCompat.from(appContext).areNotificationsEnabled()

    private fun requestPermission(result: MethodChannel.Result) {
        if (permissionGranted() ||
            Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            activity == null ||
            ContextCompat.checkSelfPermission(appContext, Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        ) {
            result.success(permissionGranted())
            return
        }
        pendingPermissionResults.add(result)
        if (pendingPermissionResults.size > 1) return
        try {
            ActivityCompat.requestPermissions(
                activity,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQUEST_CLASS_REMINDER_PERMISSION,
            )
        } catch (error: Exception) {
            pendingPermissionResults.remove(result)
            throw error
        }
    }

    private fun openNotificationSettings(): Boolean {
        val currentActivity = activity ?: return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                currentActivity.startActivity(
                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, appContext.packageName),
                )
                return true
            } catch (_: ActivityNotFoundException) {
            }
        }
        return try {
            val uri = Uri.parse("package:${appContext.packageName}")
            currentActivity.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, uri))
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }

    private fun openAlarmSettings(): Boolean {
        val currentActivity = activity ?: return false
        val packageUri = Uri.parse("package:${appContext.packageName}")
        val candidates = buildList {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                add(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, packageUri))
                add(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM))
            }
            add(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri))
        }
        for (intent in candidates) {
            try {
                currentActivity.startActivity(intent)
                return true
            } catch (_: ActivityNotFoundException) {
            }
        }
        return false
    }

    fun onRequestPermissionsResult(requestCode: Int) {
        if (requestCode != REQUEST_CLASS_REMINDER_PERMISSION) return
        completePermissionRequests(permissionGranted())
    }

    private fun completePermissionRequests(granted: Boolean) {
        val results = pendingPermissionResults.toList()
        pendingPermissionResults.clear()
        results.forEach { it.success(granted) }
    }

    fun dispose() {
        completePermissionRequests(false)
        classChannel.setMethodCallHandler(null)
        libraryChannel.setMethodCallHandler(null)
    }

    private companion object {
        const val REQUEST_CLASS_REMINDER_PERMISSION = 48294
    }
}

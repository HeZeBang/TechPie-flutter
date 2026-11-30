package club.geekpie.techpie.notification

import android.Manifest
import android.app.Activity
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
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

internal object ClassReminderScheduler {
    private const val PREFS = "techpie_class_reminders_v1"
    private const val KEY_ITEMS = "items"
    private const val KEY_GENERATION = "generation"
    private const val CHANNEL = "class_reminders"
    private const val TAG = "techpie.class_reminder"
    private const val MAX_ITEMS = 48
    private const val REQUEST_BASE = 61_000
    const val ACTION_FIRE = "club.geekpie.techpie.CLASS_REMINDER_FIRE"
    const val EXTRA_ID = "id"
    const val EXTRA_TITLE = "title"
    const val EXTRA_BODY = "body"
    const val EXTRA_GENERATION = "generation"

    data class Item(
        val id: String,
        val fireAtMillis: Long,
        val title: String,
        val body: String,
    )

    @Synchronized
    fun schedule(context: Context, items: List<Item>): Boolean {
        cancelAlarmsOnly(context)
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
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
                    .put("body", item.body),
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
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val generation = prefs.getLong(KEY_GENERATION, 0L) + 1L
        prefs.edit()
            .putLong(KEY_GENERATION, generation)
            .remove(KEY_ITEMS)
            .apply()
        val manager = context.getSystemService(NotificationManager::class.java)
        manager?.activeNotifications
            ?.filter { it.tag == TAG }
            ?.forEach { manager.cancel(TAG, it.id) }
        return true
    }

    @Synchronized
    fun restoreAfterSystemChange(context: Context) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_ITEMS, null) ?: return
        val generation = prefs.getLong(KEY_GENERATION, 0L)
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
                        ),
                    )
                }
            }
        }
        cancelAlarmsOnly(context)
        registerAlarms(context, items.take(MAX_ITEMS), generation)
    }

    @Synchronized
    fun fire(context: Context, intent: Intent) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val expectedGen = prefs.getLong(KEY_GENERATION, 0L)
        val gen = intent.getLongExtra(EXTRA_GENERATION, -1L)
        if (gen != expectedGen) return
        if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return
        val id = intent.getStringExtra(EXTRA_ID)?.takeIf { it.isNotEmpty() } ?: return
        val title = intent.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotEmpty() } ?: return
        val body = intent.getStringExtra(EXTRA_BODY).orEmpty()
        ensureChannel(context)
        val notifId = id.hashCode()
        val openIntent = Intent(Intent.ACTION_VIEW, Uri.parse("techpie://schedule"), context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = PendingIntent.getActivity(
            context,
            notifId,
            openIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val notification = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_island_notification)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setContentIntent(contentIntent)
            .setAutoCancel(true)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setGroup(TAG)
            .build()
        try {
            NotificationManagerCompat.from(context).notify(TAG, notifId, notification)
        } catch (_: SecurityException) {
            // Permission may be revoked after scheduling.
        }
    }

    private fun cancelAlarmsOnly(context: Context) {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        for (index in 0 until MAX_ITEMS) {
            val pi = PendingIntent.getBroadcast(
                context,
                REQUEST_BASE + index,
                Intent(context, ClassReminderReceiver::class.java).setAction(ACTION_FIRE),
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
                action = ACTION_FIRE
                putExtra(EXTRA_ID, item.id)
                putExtra(EXTRA_TITLE, item.title)
                putExtra(EXTRA_BODY, item.body)
                putExtra(EXTRA_GENERATION, generation)
            }
            val pi = PendingIntent.getBroadcast(
                context,
                REQUEST_BASE + index,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            alarmManager.setWindow(AlarmManager.RTC_WAKEUP, item.fireAtMillis, 60_000L, pi)
        }
    }

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL,
                context.getString(R.string.class_reminder_channel_name),
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = context.getString(R.string.class_reminder_channel_desc)
                lockscreenVisibility = NotificationCompat.VISIBILITY_PRIVATE
            },
        )
    }
}

class ClassReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action == ClassReminderScheduler.ACTION_FIRE) {
            ClassReminderScheduler.fire(context.applicationContext, intent)
        }
    }
}

class ClassReminderRestoreReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        ClassReminderScheduler.restoreAfterSystemChange(context.applicationContext)
    }
}

class ClassReminderBridge(
    context: Context,
    messenger: BinaryMessenger,
    private val activity: Activity? = null,
) {
    private val appContext = context.applicationContext
    private val channel = MethodChannel(messenger, "techpie/class_reminders")
    private var pendingPermission: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "requestPermission" -> requestPermission(result)
                    "permissionGranted" -> result.success(permissionGranted())
                    "schedule" -> result.success(handleSchedule(call))
                    "cancelAll" -> result.success(ClassReminderScheduler.cancelAll(appContext))
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("CLASS_REMINDER_FAILED", "提醒调度暂不可用", null)
            }
        }
    }

    private fun handleSchedule(call: MethodCall): Boolean {
        val raw = call.argument<List<Map<String, Any?>>>("items") ?: emptyList()
        val items = raw.take(48).mapNotNull { map ->
            val id = (map["id"] as? String)?.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            val fireAt = (map["fireAt"] as? Number)?.toLong() ?: return@mapNotNull null
            val title = (map["title"] as? String).orEmpty().take(120)
            val body = (map["body"] as? String).orEmpty().take(300)
            if (title.isEmpty()) return@mapNotNull null
            ClassReminderScheduler.Item(id = id, fireAtMillis = fireAt, title = title, body = body)
        }
        return ClassReminderScheduler.schedule(appContext, items)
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
        pendingPermission = result
        ActivityCompat.requestPermissions(
            activity,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            REQUEST_CLASS_REMINDER_PERMISSION,
        )
    }

    fun onRequestPermissionsResult(requestCode: Int) {
        if (requestCode != REQUEST_CLASS_REMINDER_PERMISSION) return
        val result = pendingPermission
        pendingPermission = null
        result?.success(permissionGranted())
    }

    fun dispose() {
        pendingPermission?.success(false)
        pendingPermission = null
        channel.setMethodCallHandler(null)
    }

    private companion object {
        const val REQUEST_CLASS_REMINDER_PERMISSION = 48294
    }
}

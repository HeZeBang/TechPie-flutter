package club.geekpie.techpie.island

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import club.geekpie.techpie.MainActivity
import club.geekpie.techpie.R
import club.geekpie.techpie.integrations.xiaomi.XiaomiHyperOsNotification

/**
 * Builds the island notification for a frame, per active backend.
 *
 * - PLAIN: silent ongoing notification with title/text/status line
 * - LIVE_UPDATE: same plus promoted-ongoing request and a short capsule text
 * - HYPER_ISLAND: V3 focus-notification template on a HIGH-importance silent
 *   channel (the system will not float low-importance notifications to the island)
 */
class IslandNotificationFactory(
    context: Context,
    sequenceStore: FocusSequenceStore,
) {
    private val appContext = context.applicationContext
    private val manager = appContext.getSystemService(NotificationManager::class.java)
    private val xiaomiFocus by lazy {
        XiaomiHyperOsNotification(appContext) { id -> sequenceStore.next(id) }
    }

    @Volatile
    private var channelsReady = false

    fun ensureChannels() {
        if (channelsReady || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                appContext.getString(R.string.island_channel_name),
                // HIGH so the island can float; sound and vibration are off on the
                // channel itself because setSilent() on the notification would suppress floating.
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = appContext.getString(R.string.island_channel_desc)
                setShowBadge(false)
                setSound(null, null)
                enableVibration(false)
            },
        )
        channelsReady = true
    }

    /**
     * Publish [frame] as [backend]. A user who turned notifications off has no
     * channel to post on, so the frame is dropped rather than thrown back at
     * the caller — the island has nothing to show in that state anyway.
     */
    fun updateFrame(frame: IslandFrame, backend: IslandBackend, notifyId: Int) {
        if (!NotificationManagerCompat.from(appContext).areNotificationsEnabled()) return
        runCatching { manager.notify(notifyId, build(frame, backend, notifyId)) }
            .onFailure { Log.w(TAG, "Failed to post island notification", it) }
    }

    fun cancel(notifyId: Int) {
        manager.cancel(notifyId)
    }

    /**
     * @param firstFloat let the island float up once on the first frame after activation;
     *   later refreshes must not re-interrupt.
     */
    fun build(
        frame: IslandFrame,
        backend: IslandBackend,
        notifyId: Int,
        firstFloat: Boolean = backend == IslandBackend.HYPER_ISLAND &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1 &&
            xiaomiFocus.shouldFloatFirst(notifyId),
    ): Notification {
        ensureChannels()
        val builder = NotificationCompat.Builder(appContext, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_island_notification)
            .setContentTitle(frame.title)
            .setContentText(frame.text?.takeIf { it.isNotBlank() })
            .setContentIntent(contentIntent(notifyId))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(
                NotificationCompat.Builder(appContext, CHANNEL_ID)
                    .setSmallIcon(R.drawable.ic_island_notification)
                    .setContentTitle(
                        appContext.applicationInfo.loadLabel(appContext.packageManager),
                    )
                    .setContentText("有一条待查看的提醒")
                    .setCategory(NotificationCompat.CATEGORY_REMINDER)
                    .build(),
            )

        // Let the notification retire itself at the moment its content stops
        // being true. The dismissal alarm is the primary path; this is what
        // covers a system that dropped or delayed it.
        frame.expiresAt?.let { at ->
            val left = at - System.currentTimeMillis()
            if (left > 0L) builder.setTimeoutAfter(left)
        }

        if (backend == IslandBackend.HYPER_ISLAND && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            runCatching {
                xiaomiFocus.notificationExtras(
                    frameTitle = frame.title,
                    text = frame.text,
                    subTitle = frame.subTitle,
                    statusLine = frame.statusLine,
                    detail = frame.detail,
                    notificationId = notifyId,
                    firstFloat = firstFloat,
                )
            }
                .onSuccess(builder::addExtras)
                .onFailure { Log.w(TAG, "Failed to build HyperOS island payload", it) }
        } else {
            builder.setSilent(true)
            if (backend == IslandBackend.LIVE_UPDATE) {
                // Below Android 16 the request is ignored; only the query needs a guard.
                val canPromote = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) {
                    runCatching { manager.canPostPromotedNotifications() }.getOrDefault(true)
                } else {
                    true
                }
                builder.setRequestPromotedOngoing(canPromote)
                frame.statusLine.takeIf { it.isNotBlank() }?.let(builder::setShortCriticalText)
            }
        }
        return builder.build()
    }

    private fun contentIntent(notifyId: Int): PendingIntent {
        val intent = Intent(appContext, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            appContext,
            notifyId,
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    companion object {
        private const val TAG = "IslandNotificationFactory"
        const val CHANNEL_ID = "schedule_island"
        const val NOTIFICATION_ID = 0x15DA // island
    }
}

package club.geekpie.techpie.integrations.xiaomi

import android.app.NotificationManager
import android.content.Context
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Bundle
import com.xzakota.hyper.notification.focus.FocusNotification
import com.xzakota.hyper.notification.island.model.TextInfo

/** HyperOS template adapter. Notification and scheduling policy stay with the host. */
internal class XiaomiHyperOsNotification(
    context: Context,
    private val nextSequence: (Int) -> Long,
) {
    private val appContext = context.applicationContext
    private val manager = appContext.getSystemService(NotificationManager::class.java)
    private val appIcon: Icon by lazy {
        val drawable = appContext.applicationInfo.loadIcon(appContext.packageManager)
        if (drawable is BitmapDrawable) {
            Icon.createWithBitmap(drawable.bitmap)
        } else {
            Icon.createWithResource(appContext, appContext.applicationInfo.icon)
        }
    }

    fun shouldFloatFirst(notificationId: Int): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1 &&
            runCatching { manager.activeNotifications.none { it.id == notificationId } }
                .getOrDefault(false)

    /** Builds only the vendor extras; the host owns notification channels and fallback tiers. */
    fun notificationExtras(
        frameTitle: String,
        text: String?,
        subTitle: String?,
        statusLine: String,
        detail: String?,
        notificationId: Int,
        firstFloat: Boolean,
    ): Bundle {
        val headline = frameTitle.take(40)
        val body = text.orEmpty().take(80)
        val status = statusLine.ifBlank { frameTitle }
        return FocusNotification.buildV3 {
            business = BUSINESS_PROGRESS
            notifyId = notificationId.toString()
            updatable = true
            isShowNotification = true
            reopen = "reopen"
            timeout = ONGOING_TIMEOUT_MIN
            sequence = nextSequence(notificationId)
            aodTitle = status.take(20)
            ticker = "$headline $status".trim().take(40)
            val appPic = createPicture(PIC_APP, appIcon)
            tickerPic = appPic
            filterWhenNoPermission = false
            showSmallIcon = false
            enableFloat = false
            islandFirstFloat = firstFloat
            hideDeco = false
            if (firstFloat) outEffectSrc = "glow"

            chatInfo {
                title = headline
                content = body
            }
            island {
                islandProperty = 1
                islandTimeout = ONGOING_TIMEOUT_MIN * 60
                dismissIsland = false
                islandOrder = false
                bigIslandArea {
                    imageTextInfoLeft {
                        type = 1
                        picInfo {
                            type = 1
                            pic = appPic
                        }
                        textInfo {
                            title = frameTitle.take(16)
                            content = (subTitle ?: "").take(12)
                            showHighlightColor = true
                        }
                    }
                    textInfo = TextInfo().apply {
                        title = status.take(18)
                        content = (detail ?: body).take(32)
                        showHighlightColor = true
                        narrowFont = true
                    }
                }
                smallIslandArea {
                    picInfo {
                        type = 1
                        pic = appPic
                    }
                }
            }
        }
    }

    private companion object {
        const val ONGOING_TIMEOUT_MIN = 24 * 60
        const val PIC_APP = "miui.focus.pic_progress_app"
        const val BUSINESS_PROGRESS = "download_progress"
    }
}

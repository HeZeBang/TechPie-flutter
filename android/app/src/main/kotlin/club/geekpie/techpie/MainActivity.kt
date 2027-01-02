package club.geekpie.techpie

import android.Manifest
import android.content.ClipData
import android.content.ContentProviderOperation
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.AudioManager
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.CalendarContract
import android.provider.CalendarContract.Calendars
import android.provider.CalendarContract.Events
import android.view.OrientationEventListener
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import club.geekpie.techpie.ecardbind.EcardBindVpnService
import club.geekpie.techpie.wear.WearEngineBridge
import club.geekpie.techpie.island.FocusSequenceStore
import club.geekpie.techpie.island.IslandBridge
import club.geekpie.techpie.island.IslandCapabilityProbe
import club.geekpie.techpie.island.IslandNotificationFactory
import club.geekpie.techpie.notification.ClassReminderBridge
import club.geekpie.techpie.notification.SpendingNotificationBridge
import club.geekpie.techpie.widgets.DeadlineWidgetsBridge
import club.geekpie.techpie.widgets.HomeWidgetsBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    private val apkUpdate by lazy { ApkUpdateBridge(this) }
    private var elrcPlayerActive = false
    private var elrcForcedOrientation: Int? = null
    private var elrcForcedSensorZone: Int? = null
    private var elrcOrientationListener: OrientationEventListener? = null
    private var elrcPip: ElrcPictureInPicture? = null
    private var previousSystemBarsBehavior: Int? = null

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putString("pendingUpdateHash", apkUpdate.pendingHash)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        apkUpdate.pendingHash = savedInstanceState?.getString("pendingUpdateHash")
        applyResponsiveOrientation(resources.configuration)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        super.onCreate(savedInstanceState)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        applyResponsiveOrientation(newConfig)
    }

    override fun onPictureInPictureModeChanged(inPip: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(inPip, newConfig)
        elrcPip?.modeChanged(inPip)
    }

    override fun onStop() {
        if (!isChangingConfigurations) elrcPip?.onStop()
        super.onStop()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && previousSystemBarsBehavior != null) setElrcFullscreen(true)
    }

    private fun setElrcFullscreen(enabled: Boolean) {
        // Keep edge-to-edge layout on API 36 and control bar visibility separately.
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        if (enabled) {
            if (previousSystemBarsBehavior == null) {
                previousSystemBarsBehavior = controller.systemBarsBehavior
            }
            controller.systemBarsBehavior =
                WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            controller.hide(WindowInsetsCompat.Type.systemBars())
        } else {
            val previous = previousSystemBarsBehavior ?: return
            previousSystemBarsBehavior = null
            controller.systemBarsBehavior = previous
            controller.show(WindowInsetsCompat.Type.systemBars())
        }
    }

    private fun applyResponsiveOrientation(config: Configuration) {
        // Keep the player's rotation policy when the rotation itself triggers
        // onConfigurationChanged. Other phone pages stay portrait-only.
        val target = when {
            config.smallestScreenWidthDp >= 600 -> ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            elrcPlayerActive -> elrcForcedOrientation ?: ActivityInfo.SCREEN_ORIENTATION_USER
            else -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        }
        if (requestedOrientation != target) {
            requestedOrientation = target
        }
    }

    // Reading the active route's actual media stream also accounts for hardware
    // keys, headphones and Bluetooth devices with different step counts.
    private fun mediaVolume(target: Double? = null): Double {
        val audio = getSystemService(AUDIO_SERVICE) as AudioManager
        val stream = AudioManager.STREAM_MUSIC
        val min = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) audio.getStreamMinVolume(stream) else 0
        val max = audio.getStreamMaxVolume(stream)
        check(max > min)
        if (target != null) {
            check(!audio.isVolumeFixed && target.isFinite())
            val index = min + (target.coerceIn(0.0, 1.0) * (max - min)).roundToInt()
            if (index != audio.getStreamVolume(stream)) audio.setStreamVolume(stream, index, 0)
        }
        return ((audio.getStreamVolume(stream) - min).toDouble() / (max - min)).coerceIn(0.0, 1.0)
    }

    private fun sensorZone(degrees: Int): Int? = when {
        degrees == OrientationEventListener.ORIENTATION_UNKNOWN -> null
        degrees <= 25 || degrees >= 335 -> 0
        degrees in 65..115 -> 90
        degrees in 155..205 -> 180
        degrees in 245..295 -> 270
        else -> null
    }

    private fun clearElrcForcedOrientation() {
        elrcForcedOrientation = null
        elrcForcedSensorZone = null
        elrcOrientationListener?.disable()
    }

    private fun setElrcOrientation(target: String, follow: Boolean = true) {
        if (!elrcPlayerActive || resources.configuration.smallestScreenWidthDp >= 600) return
        val desired = when (target) {
            "landscape" -> ActivityInfo.SCREEN_ORIENTATION_USER_LANDSCAPE
            "portrait" -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            else -> return
        }
        clearElrcForcedOrientation()
        elrcForcedOrientation = desired
        if (requestedOrientation != desired) {
            requestedOrientation = desired
        }
        if (!follow) return
        val listener = elrcOrientationListener ?: object : OrientationEventListener(this) {
            override fun onOrientationChanged(degrees: Int) {
                val forced = elrcForcedOrientation ?: return
                val zone = sensorZone(degrees) ?: return
                val matchesForced = (forced == ActivityInfo.SCREEN_ORIENTATION_PORTRAIT && zone == 0) ||
                    (forced == ActivityInfo.SCREEN_ORIENTATION_USER_LANDSCAPE && (zone == 90 || zone == 270))
                val initial = elrcForcedSensorZone
                if (initial == null) {
                    if (matchesForced) {
                        clearElrcForcedOrientation()
                        applyResponsiveOrientation(resources.configuration)
                    } else {
                        elrcForcedSensorZone = zone
                    }
                } else if (matchesForced || zone != initial) {
                    clearElrcForcedOrientation()
                    applyResponsiveOrientation(resources.configuration)
                }
            }
        }.also { elrcOrientationListener = it }
        if (listener.canDetectOrientation()) {
            listener.enable()
        }
    }

    private var pendingCalendarImport: PendingCalendarImport? = null
    private val calendarImportExecutor = Executors.newSingleThreadExecutor()

    override fun onDestroy() {
        clearElrcForcedOrientation()
        elrcOrientationListener = null
        calendarImportExecutor.shutdown()
        super.onDestroy()
    }

    private var pendingVpnConsent: PendingVpnConsent? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var ecardWidgets: EcardWidgetBridge? = null
    private var deadlineWidgets: DeadlineWidgetsBridge? = null
    private var homeWidgets: HomeWidgetsBridge? = null
    private var ecardFeedback: EcardFeedback? = null
    private var wearEngine: WearEngineBridge? = null
    private var islandBridge: IslandBridge? = null
    private var spendingAlerts: SpendingNotificationBridge? = null
    private var classReminders: ClassReminderBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        elrcPip = ElrcPictureInPicture(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "techpie/android_update")
            .setMethodCallHandler(apkUpdate::handle)
        ecardWidgets = EcardWidgetBridge(this, flutterEngine.dartExecutor.binaryMessenger).also {
            it.capture(intent, notifyFlutter = false)
        }
        deadlineWidgets = DeadlineWidgetsBridge(this, flutterEngine.dartExecutor.binaryMessenger).also {
            it.capture(intent, notifyFlutter = false)
        }
        homeWidgets = HomeWidgetsBridge(this, flutterEngine.dartExecutor.binaryMessenger).also {
            it.capture(intent, notifyFlutter = false)
        }
        ecardFeedback = EcardFeedback(this, flutterEngine.dartExecutor.binaryMessenger)
        wearEngine = WearEngineBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        islandBridge = IslandBridge(
            this, flutterEngine.dartExecutor.binaryMessenger,
            IslandCapabilityProbe(this), IslandNotificationFactory(this, FocusSequenceStore(this)),
        ) { requestNotificationPermission() }
        spendingAlerts = SpendingNotificationBridge(this, flutterEngine.dartExecutor.binaryMessenger, this)
        classReminders = ClassReminderBridge(this, flutterEngine.dartExecutor.binaryMessenger, this)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PLATFORM_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "shareFile" -> handleShareCampusFile(call, result)
                "setElrcPlayerActive" -> {
                    elrcPlayerActive = call.arguments == true
                    if (!elrcPlayerActive) clearElrcForcedOrientation()
                    applyResponsiveOrientation(resources.configuration)
                    result.success(null)
                }
                "setElrcFullscreen" -> {
                    setElrcFullscreen(call.arguments == true)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PLAYER_FULLSCREEN_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "mediaVolume", "setMediaVolume" -> {
                    try {
                        val target = if (call.method == "setMediaVolume") {
                            (call.arguments as Number).toDouble()
                        } else null
                        result.success(mediaVolume(target))
                    } catch (error: RuntimeException) {
                        result.error("media_volume", "Media volume is unavailable on this route.", null)
                    }
                }
                "setOrientationLock" -> {
                    val target = call.arguments as? String
                    if (target == null) {
                        clearElrcForcedOrientation()
                        applyResponsiveOrientation(resources.configuration)
                    } else {
                        setElrcOrientation(target, follow = false)
                    }
                    result.success(null)
                }
                "setOrientation" -> {
                    val target = call.arguments as? String
                    if (target == "landscape" || target == "portrait") {
                        setElrcOrientation(target)
                        result.success(null)
                    } else {
                        result.error("bad_args", "Expected landscape or portrait.", null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CALENDAR_IMPORTER_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "importCalendarEvents" -> handleImportCalendarEvents(call, result)
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            ECARD_BIND_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> handleStartEcardBindHijack(call, result)
                "stop" -> {
                    // The service cannot rely on onDestroy here: the VPN
                    // framework holds a binding for as long as the interface
                    // exists, so stopService() alone would leave the tunnel up.
                    EcardBindVpnService.stopTunnel()
                    stopService(Intent(this, EcardBindVpnService::class.java))
                    result.success(
                        if (EcardBindVpnService.active) "active" else "inactive",
                    )
                }
                "status" -> result.success(
                    if (EcardBindVpnService.active) "active" else "inactive",
                )
                else -> result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        ecardWidgets?.capture(intent, notifyFlutter = true)
        deadlineWidgets?.capture(intent, notifyFlutter = true)
        homeWidgets?.capture(intent, notifyFlutter = true)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        elrcPip?.dispose()
        elrcPip = null
        apkUpdate.detachEngine()
        pendingVpnConsent?.let {
            pendingVpnConsent = null
            it.result.error("engine_detached", "The VPN consent request was dropped.", null)
        }
        ecardWidgets?.dispose()
        ecardWidgets = null
        deadlineWidgets?.dispose()
        deadlineWidgets = null
        homeWidgets?.dispose()
        homeWidgets = null
        ecardFeedback?.dispose()
        ecardFeedback = null
        wearEngine?.dispose()
        wearEngine = null
        islandBridge?.dispose()
        islandBridge = null
        spendingAlerts?.dispose()
        spendingAlerts = null
        classReminders?.dispose()
        classReminders = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun requestNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        val granted = ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        if (!granted) ActivityCompat.requestPermissions(this,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_ISLAND_NOTIFICATION)
        return granted
    }

    private fun handleStartEcardBindHijack(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val host = call.argument<String>("host")?.trim()
        val ip = call.argument<String>("ip")?.trim()
        if (host.isNullOrEmpty() || ip.isNullOrEmpty()) {
            result.error("bad_args", "Missing host or ip for the DNS hijack.", null)
            return
        }
        if (pendingVpnConsent != null) {
            result.error("vpn_request_in_progress", "A VPN consent request is already pending.", null)
            return
        }

        val request = PendingVpnConsent(
            host = host,
            ip = ip,
            result = result,
        )
        val consent = VpnService.prepare(this)
        if (consent == null) {
            // Already prepared (or consented before): straight to the service.
            startEcardBindHijack(request)
            return
        }
        pendingVpnConsent = request
        @Suppress("DEPRECATION")
        startActivityForResult(consent, REQUEST_VPN_CONSENT)
    }

    @Deprecated("VpnService.prepare hands back an Intent, so consent arrives here.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)

        if (requestCode == ApkUpdateBridge.REQUEST_INSTALL_ACCESS) {
            apkUpdate.afterPermission()
            return
        }
        if (requestCode != REQUEST_VPN_CONSENT) return
        val request = pendingVpnConsent ?: return
        pendingVpnConsent = null

        if (resultCode == RESULT_OK) {
            startEcardBindHijack(request)
        } else {
            request.result.success("denied")
        }
    }

    private fun startEcardBindHijack(request: PendingVpnConsent) {
        val intent = Intent(this, EcardBindVpnService::class.java)
            .putExtra(EcardBindVpnService.REQUEST_HOST_ARG, request.host)
            .putExtra(EcardBindVpnService.REQUEST_IP_ARG, request.ip)
        startService(intent)
        // The interface exists a moment after the service starts, so answer with
        // what is actually true instead of a hopeful "active".
        reportEcardBindState(request.result)
    }

    private fun reportEcardBindState(result: MethodChannel.Result, attempt: Int = 0) {
        if (EcardBindVpnService.active || attempt >= VPN_STATE_ATTEMPTS) {
            result.success(if (EcardBindVpnService.active) "active" else "inactive")
            return
        }
        mainHandler.postDelayed(
            { reportEcardBindState(result, attempt + 1) },
            VPN_STATE_INTERVAL_MS,
        )
    }

    private fun handleImportCalendarEvents(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val rawEvents = call.argument<List<Map<String, Any?>>>("events")
        val calendarName = call.argument<String>("calendarName")?.trim()

        if (rawEvents == null || calendarName.isNullOrEmpty()) {
            result.error(
                "bad_args",
                "Missing events or calendarName for calendar import.",
                null,
            )
            return
        }

        val request = PendingCalendarImport(rawEvents, calendarName, result)
        if (hasCalendarPermissions()) {
            importCalendarEvents(request)
            return
        }

        if (pendingCalendarImport != null) {
            result.error("import_in_progress", "Calendar import is already running.", null)
            return
        }

        pendingCalendarImport = request
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR),
            REQUEST_CALENDAR_PERMISSIONS,
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        classReminders?.onRequestPermissionsResult(requestCode)
        if (requestCode == 48293) spendingAlerts?.refreshSchedule()
        if (requestCode == REQUEST_ISLAND_NOTIFICATION) {
            if (grantResults.isNotEmpty() &&
                grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            ) {
                islandBridge?.onPermissionGranted()
            }
            return
        }

        if (requestCode != REQUEST_CALENDAR_PERMISSIONS) return

        val request = pendingCalendarImport ?: return
        pendingCalendarImport = null

        if (grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }) {
            importCalendarEvents(request)
        } else {
            request.result.error("calendar_access_denied", "未获得日历访问权限。", null)
        }
    }

    private fun hasCalendarPermissions(): Boolean {
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.READ_CALENDAR,
        ) == PackageManager.PERMISSION_GRANTED &&
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.WRITE_CALENDAR,
            ) == PackageManager.PERMISSION_GRANTED
    }

    private fun importCalendarEvents(request: PendingCalendarImport) {
        calendarImportExecutor.execute {
            try {
                val calendarId = resolveCalendar(request.calendarName)
                val importedCount = importEvents(request.events, calendarId)
                mainHandler.post { request.result.success(importedCount) }
            } catch (error: Exception) {
                mainHandler.post { request.result.error("import_failed", error.localizedMessage, null) }
            }
        }
    }

    private fun resolveCalendar(calendarName: String): Long {
        findWritableCalendar(calendarName)?.let { return it }

        val values = ContentValues().apply {
            put(Calendars.ACCOUNT_NAME, LOCAL_ACCOUNT_NAME)
            put(Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL)
            put(Calendars.NAME, calendarName)
            put(Calendars.CALENDAR_DISPLAY_NAME, calendarName)
            put(Calendars.CALENDAR_COLOR, CALENDAR_COLOR)
            put(Calendars.CALENDAR_ACCESS_LEVEL, Calendars.CAL_ACCESS_OWNER)
            put(Calendars.OWNER_ACCOUNT, LOCAL_ACCOUNT_NAME)
            put(Calendars.VISIBLE, 1)
            put(Calendars.SYNC_EVENTS, 1)
            put(Calendars.CALENDAR_TIME_ZONE, TIME_ZONE)
        }

        val uri = Calendars.CONTENT_URI.buildUpon()
            .appendQueryParameter(CalendarContract.CALLER_IS_SYNCADAPTER, "true")
            .appendQueryParameter(Calendars.ACCOUNT_NAME, LOCAL_ACCOUNT_NAME)
            .appendQueryParameter(Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL)
            .build()

        val createdUri = contentResolver.insert(uri, values)
            ?: throw IllegalStateException("无法创建目标日历。")
        return ContentUris.parseId(createdUri)
    }

    private fun findWritableCalendar(calendarName: String): Long? {
        val projection = arrayOf(
            Calendars._ID,
            Calendars.NAME,
            Calendars.CALENDAR_DISPLAY_NAME,
            Calendars.CALENDAR_ACCESS_LEVEL,
        )
        val selection =
            "(${Calendars.NAME}=? OR ${Calendars.CALENDAR_DISPLAY_NAME}=?) AND ${Calendars.CALENDAR_ACCESS_LEVEL}>=?"
        val selectionArgs = arrayOf(
            calendarName,
            calendarName,
            Calendars.CAL_ACCESS_CONTRIBUTOR.toString(),
        )

        contentResolver.query(
            Calendars.CONTENT_URI,
            projection,
            selection,
            selectionArgs,
            null,
        )?.use { cursor ->
            val idIndex = cursor.getColumnIndexOrThrow(Calendars._ID)
            if (cursor.moveToFirst()) {
                return cursor.getLong(idIndex)
            }
        }

        return null
    }

    private data class CalendarEventDetails(
        val title: String,
        val start: Long,
        val end: Long,
        val location: String,
        val notes: String,
    )

    private data class SavedCalendarEvent(
        val id: Long,
        val details: CalendarEventDetails,
        val timedSingleEvent: Boolean,
    )

    private fun importEvents(
        events: List<Map<String, Any?>>,
        calendarId: Long,
    ): Int {
        val incoming = linkedMapOf<String, CalendarEventDetails>()
        for (event in events) {
            val uid = event["id"] as? String ?: continue
            val title = event["title"] as? String ?: continue
            val start = (event["startMillis"] as? Number)?.toLong() ?: continue
            val end = (event["endMillis"] as? Number)?.toLong() ?: continue
            if (!uid.endsWith("@techpie") || title.isBlank() || end <= start) continue
            incoming[uid] = CalendarEventDetails(
                title, start, end,
                (event["location"] as? String).orEmpty(),
                (event["notes"] as? String).orEmpty(),
            )
        }
        if (incoming.isEmpty()) return 0

        val saved = mutableMapOf<String, SavedCalendarEvent>()
        val legacy = mutableMapOf<CalendarEventDetails, Int>()
        val projection = arrayOf(
            Events._ID, Events.UID_2445, Events.TITLE, Events.DTSTART, Events.DTEND,
            Events.EVENT_LOCATION, Events.DESCRIPTION, Events.ALL_DAY, Events.RRULE, Events.RDATE,
            Events.DURATION, Events.EXRULE, Events.EXDATE,
        )
        val selection = "${Events.CALENDAR_ID}=? AND ${Events.DELETED}=0 AND " +
            "${Events.ORIGINAL_ID} IS NULL AND ${Events.ORIGINAL_SYNC_ID} IS NULL AND " +
            "(${Events.UID_2445} LIKE ? OR ${Events.DTSTART} BETWEEN ? AND ?)"
        val selectionArgs = arrayOf(
            calendarId.toString(),
            "%@techpie",
            incoming.values.minOf { it.start }.toString(),
            incoming.values.maxOf { it.start }.toString(),
        )
        val cursor = contentResolver.query(Events.CONTENT_URI, projection, selection, selectionArgs, null)
            ?: throw IllegalStateException("无法读取目标日历。")
        cursor.use {
            while (it.moveToNext()) {
                val uid = it.getString(1)
                val fields = CalendarEventDetails(
                    it.getString(2).orEmpty(), it.getLong(3), it.getLong(4),
                    it.getString(5).orEmpty(), it.getString(6).orEmpty(),
                )
                val timedSingleEvent = it.getInt(7) == 0 && (8..12).all { column ->
                    it.getString(column).isNullOrEmpty()
                }
                if (uid != null && incoming.containsKey(uid)) {
                    saved[uid] = SavedCalendarEvent(it.getLong(0), fields, timedSingleEvent)
                } else if (timedSingleEvent) {
                    legacy[fields] = (legacy[fields] ?: 0) + 1
                }
            }
        }

        val operations = arrayListOf<ContentProviderOperation>()
        for ((uid, fields) in incoming) {
            val existing = saved[uid]
            val legacyCount = legacy[fields] ?: 0
            if (existing == null && legacyCount > 0) {
                // Older imports have no stable ID. Count exact matches without editing them.
                legacy[fields] = legacyCount - 1
                continue
            }
            if (existing?.timedSingleEvent == true && existing.details == fields) continue
            val values = ContentValues().apply {
                put(Events.UID_2445, uid)
                put(Events.TITLE, fields.title)
                put(Events.DTSTART, fields.start)
                put(Events.DTEND, fields.end)
                put(Events.EVENT_TIMEZONE, TIME_ZONE)
                put(Events.ALL_DAY, 0)
                putNull(Events.DURATION)
                putNull(Events.RRULE)
                putNull(Events.RDATE)
                putNull(Events.EXRULE)
                putNull(Events.EXDATE)
                put(Events.EVENT_LOCATION, fields.location)
                put(Events.DESCRIPTION, fields.notes)
            }
            val operation = if (existing == null) {
                values.put(Events.CALENDAR_ID, calendarId)
                ContentProviderOperation.newInsert(Events.CONTENT_URI)
            } else {
                val uri = ContentUris.withAppendedId(Events.CONTENT_URI, existing.id)
                ContentProviderOperation.newUpdate(uri).withExpectedCount(1)
            }
            operations.add(operation.withValues(values).build())
        }
        if (operations.isNotEmpty()) {
            contentResolver.applyBatch(CalendarContract.AUTHORITY, operations)
        }
        return incoming.size
    }

    private data class PendingCalendarImport(
        val events: List<Map<String, Any?>>,
        val calendarName: String,
        val result: MethodChannel.Result,
    )

    private data class PendingVpnConsent(
        val host: String,
        val ip: String,
        val result: MethodChannel.Result,
    )

    private fun handleShareCampusFile(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val scope = (call.argument<String>("scope") ?: "").trim()
        val filename = (call.argument<String>("filename") ?: "").trim()
        val mimeType = call.argument<String>("mimeType")?.trim()
        if (!SCOPE_REGEX.matches(scope) ||
            filename.isEmpty() ||
            filename == "." ||
            filename == ".." ||
            filename.contains('/') ||
            filename.contains('\\') ||
            filename.contains("..")
        ) {
            result.error("invalid_file", "Invalid campus file arguments.", null)
            return
        }
        try {
            val root = java.io.File(cacheDir, "campus_files/$scope").canonicalFile
            val file = java.io.File(root, filename).canonicalFile
            if (!file.path.startsWith(root.path + java.io.File.separator) || !file.isFile) {
                result.error("missing_file", "Campus file is unavailable.", null)
                return
            }
            val uri = androidx.core.content.FileProvider.getUriForFile(
                this,
                "$packageName.fileProvider.com.crazecoder.openfile",
                file,
            )
            val resolvedType = mimeType?.takeIf { it.isNotEmpty() }
                ?: contentResolver.getType(uri)
                ?: "application/octet-stream"
            val send = Intent(Intent.ACTION_SEND).apply {
                type = resolvedType
                putExtra(Intent.EXTRA_STREAM, uri)
                clipData = ClipData.newRawUri(filename, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(send, null))
            result.success(null)
        } catch (_: Exception) {
            result.error("share_failed", "Cannot share file.", null)
        }
    }

    private companion object {
        const val PLATFORM_CHANNEL = "techpie/platform"
        const val PLAYER_FULLSCREEN_CHANNEL = "techpie/player_fullscreen"
        val SCOPE_REGEX = Regex("^[a-z0-9_-]{1,32}$")
        const val CALENDAR_IMPORTER_CHANNEL = "techpie/calendar_importer"
        const val ECARD_BIND_CHANNEL = "techpie/ecard_bind"
        const val REQUEST_ISLAND_NOTIFICATION = 48292
        const val REQUEST_CALENDAR_PERMISSIONS = 48291
        const val REQUEST_VPN_CONSENT = 0x0ECB
        const val VPN_STATE_ATTEMPTS = 15
        const val VPN_STATE_INTERVAL_MS = 100L
        const val LOCAL_ACCOUNT_NAME = "TechPie"
        const val TIME_ZONE = "Asia/Shanghai"
        const val CALENDAR_COLOR = -13660983
    }
}

package app.ridegether.ridegether_v2.alerts

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import app.ridegether.ridegether_v2.MainActivity
import app.ridegether.ridegether_v2.R
import org.json.JSONArray
import org.json.JSONObject

/**
 * Single native audio/notification owner for ride alerts. Foreground while a ride is active;
 * plays one one-shot message chime and one looping SOS alarm that continues while any SOS in
 * [activeSosIds] is locally unacknowledged.
 */
class RideAlertService : Service() {
    private lateinit var store: RideAlertStore
    private lateinit var notificationManager: NotificationManager
    private lateinit var audioManager: AudioManager
    private var activeSosIds: Set<String> = emptySet()
    private var sosPlayer: MediaPlayer? = null
    private var messagePlayer: MediaPlayer? = null
    private var audioFocusRequest: AudioFocusRequest? = null
    private val presentations = mutableMapOf<String, SosPresentationWire>()

    override fun onCreate() {
        super.onCreate()
        isRunning = true
        store = RideAlertStore(this)
        notificationManager = getSystemService(NotificationManager::class.java)
        audioManager = getSystemService(AudioManager::class.java)
        createChannels()
        restorePresentations()
        val pending = store.pendingAcknowledgements.mapTo(mutableSetOf()) { it.eventId }
        activeSosIds = RideAlertRecovery.active(store.activeSosIds, pending)
        if (activeSosIds != store.activeSosIds) store.activeSosIds = activeSosIds
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        promoteForeground(includeMediaPlayback = sosPlayer != null)
        when (intent?.action) {
            ACTION_PLAY_MESSAGE -> handlePlayMessage(intent)
            ACTION_ACTIVATE -> handleSos(intent, activate = true)
            ACTION_UPDATE -> handleSos(intent, activate = false)
            ACTION_ACKNOWLEDGE -> handleAcknowledge(intent)
            ACTION_RESOLVE -> handleResolve(intent)
            null, ACTION_START -> {
                reconcileAlarm()
                updateSosNotification()
            }
            ACTION_STOP -> {
                stopAlarm()
                stopMessage()
                notificationManager.cancel(SOS_NOTIFICATION_ID)
                notificationManager.cancel(MESSAGE_NOTIFICATION_ID)
                stopForegroundCompat()
                stopSelf()
            }
            ACTION_END -> {
                stopAlarm()
                stopMessage()
                notificationManager.cancel(SOS_NOTIFICATION_ID)
                notificationManager.cancel(MESSAGE_NOTIFICATION_ID)
                presentations.clear()
                stopForegroundCompat()
                stopSelf()
            }
            else -> Unit
        }
        return START_STICKY
    }

    override fun onDestroy() {
        isRunning = false
        stopAlarm(updateForeground = false)
        stopMessage()
        super.onDestroy()
    }

    private fun handlePlayMessage(intent: Intent) {
        val eventId = intent.getStringExtra(EXTRA_EVENT_ID).orEmpty()
        val handled = store.handledMessageIds
        if (eventId.isBlank() || eventId in handled) return
        store.handledMessageIds = handled + eventId
        if (!RideMessagePolicy.consume(eventId, handled, activeSosIds)) return
        val text = intent.getStringExtra(EXTRA_TEXT).orEmpty()
        val sender = intent.getStringExtra(EXTRA_SENDER).orEmpty()
        val notification =
            NotificationCompat.Builder(this, CHANNEL_MESSAGES)
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle(sender)
                .setContentText(text)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setCategory(NotificationCompat.CATEGORY_MESSAGE)
                .setAutoCancel(true)
                .setTimeoutAfter(MESSAGE_NOTIFICATION_TIMEOUT_MS)
                .build()
        notificationManager.notify(MESSAGE_NOTIFICATION_ID, notification)
        playMessageChime()
    }

    private fun handleSos(intent: Intent, activate: Boolean) {
        val eventId = intent.getStringExtra(EXTRA_EVENT_ID) ?: return
        val locallyAcknowledged =
            store.pendingAcknowledgements.any { pending -> pending.eventId == eventId }
        val acknowledged =
            intent.getBooleanExtra(EXTRA_ACKNOWLEDGED, false) || locallyAcknowledged
        presentations[eventId] =
            SosPresentationWire(
                eventId = eventId,
                senderName = intent.getStringExtra(EXTRA_SENDER_NAME).orEmpty(),
                isOwn = intent.getBooleanExtra(EXTRA_IS_OWN, false),
                acknowledged = acknowledged,
                pendingSync = intent.getBooleanExtra(EXTRA_PENDING_SYNC, false),
                locationLabel = intent.getStringExtra(EXTRA_LOCATION_LABEL).orEmpty(),
                routeLabel = intent.getStringExtra(EXTRA_ROUTE_LABEL).orEmpty(),
                syncError = intent.getStringExtra(EXTRA_SYNC_ERROR),
            )
        activeSosIds =
            RideAlertReducer.present(
                activeSosIds,
                eventId,
                activate,
                acknowledged,
                locallyAcknowledged,
            )
        persistPresentations()
        store.activeSosIds = activeSosIds
        reconcileAlarm()
        updateSosNotification()
    }

    private fun handleAcknowledge(intent: Intent) {
        val eventId = intent.getStringExtra(EXTRA_EVENT_ID) ?: return
        presentations[eventId] =
            presentations[eventId]?.copy(acknowledged = true, pendingSync = true)
                ?: SosPresentationWire(
                    eventId = eventId,
                    senderName = "",
                    isOwn = false,
                    acknowledged = true,
                    pendingSync = true,
                    locationLabel = "",
                    routeLabel = "",
                    syncError = null,
                )
        persistPresentations()
        activeSosIds = RideAlertReducer.reduce(activeSosIds, RideAlertCommand.Acknowledge(eventId))
        store.activeSosIds = activeSosIds
        reconcileAlarm()
        updateSosNotification()
    }

    private fun handleResolve(intent: Intent) {
        val eventId = intent.getStringExtra(EXTRA_EVENT_ID) ?: return
        presentations.remove(eventId)
        persistPresentations()
        activeSosIds = RideAlertReducer.reduce(activeSosIds, RideAlertCommand.Resolve(eventId))
        store.activeSosIds = activeSosIds
        reconcileAlarm()
        updateSosNotification()
    }

    private fun reconcileAlarm() {
        if (activeSosIds.isEmpty()) {
            stopAlarm()
        } else {
            startAlarmIfNeeded()
        }
    }

    private fun startAlarmIfNeeded() {
        if (sosPlayer != null) return
        stopMessage()
        if (!requestAudioFocus(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT, AudioAttributes.USAGE_ALARM)) return
        promoteForeground(includeMediaPlayback = true)
        try {
            sosPlayer = MediaPlayer().apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build(),
                )
                val descriptor = resources.openRawResourceFd(R.raw.ride_sos_alarm)
                descriptor.use { setDataSource(it.fileDescriptor, it.startOffset, it.length) }
                isLooping = true
                setOnErrorListener { _, _, _ ->
                    stopAlarm()
                    true
                }
                prepare()
                start()
            }
        } catch (_: Throwable) {
            sosPlayer?.release()
            sosPlayer = null
            abandonAudioFocus()
            promoteForeground(includeMediaPlayback = false)
        }
    }

    private fun stopAlarm(updateForeground: Boolean = true) {
        sosPlayer?.apply {
            runCatching { stop() }
            release()
        }
        sosPlayer = null
        abandonAudioFocus()
        if (updateForeground) promoteForeground(includeMediaPlayback = false)
    }

    private fun playMessageChime() {
        stopMessage()
        if (!requestAudioFocus(
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK,
                AudioAttributes.USAGE_NOTIFICATION_EVENT,
            )
        ) return
        try {
            messagePlayer = MediaPlayer().apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_NOTIFICATION_EVENT)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build(),
                )
                val descriptor = resources.openRawResourceFd(R.raw.ride_message_chime)
                descriptor.use { setDataSource(it.fileDescriptor, it.startOffset, it.length) }
                setOnCompletionListener { stopMessage() }
                setOnErrorListener { _, _, _ ->
                    stopMessage()
                    true
                }
                prepare()
                start()
            }
        } catch (_: Throwable) {
            stopMessage()
        }
    }

    private fun stopMessage() {
        messagePlayer?.apply {
            runCatching { stop() }
            release()
        }
        messagePlayer = null
        if (sosPlayer == null) abandonAudioFocus()
    }

    @Suppress("DEPRECATION")
    private fun requestAudioFocus(gain: Int, usage: Int): Boolean {
        abandonAudioFocus()
        val result =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val request = AudioFocusRequest.Builder(gain)
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(usage)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build(),
                    )
                    .setOnAudioFocusChangeListener { }
                    .build()
                audioFocusRequest = request
                audioManager.requestAudioFocus(request)
            } else {
                audioManager.requestAudioFocus(null, AudioManager.STREAM_ALARM, gain)
            }
        return result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }

    @Suppress("DEPRECATION")
    private fun abandonAudioFocus() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            audioFocusRequest?.let(audioManager::abandonAudioFocusRequest)
        } else {
            audioManager.abandonAudioFocus(null)
        }
        audioFocusRequest = null
    }

    private fun updateSosNotification() {
        if (presentations.isEmpty()) {
            notificationManager.cancel(SOS_NOTIFICATION_ID)
            return
        }
        // Incoming unacknowledged SOS takes priority over the sender's own SOS.
        val current = presentations.values.firstOrNull { !it.isOwn && !it.acknowledged }
            ?: presentations.values.first()
        notificationManager.notify(SOS_NOTIFICATION_ID, buildSosNotification(current))
    }

    private fun buildSosNotification(presentation: SosPresentationWire): Notification {
        val acknowledgeIntent =
            PendingIntent.getBroadcast(
                this,
                presentation.eventId.hashCode(),
                Intent(this, RideAlertActionReceiver::class.java).apply {
                    action = RideAlertActionReceiver.ACTION_ACKNOWLEDGE
                    putExtra(RideAlertActionReceiver.EXTRA_EVENT_ID, presentation.eventId)
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        val showRiderIntent =
            PendingIntent.getActivity(
                this,
                (presentation.eventId + "_show").hashCode(),
                Intent(this, MainActivity::class.java).apply {
                    action = ACTION_SHOW_RIDER
                    putExtra(EXTRA_EVENT_ID, presentation.eventId)
                    putExtra(EXTRA_RIDE_ID, store.rideId)
                    addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        val openRideIntent =
            PendingIntent.getActivity(
                this,
                (presentation.eventId + "_open").hashCode(),
                Intent(this, MainActivity::class.java).apply {
                    putExtra(EXTRA_RIDE_ID, store.rideId)
                    addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        val builder =
            NotificationCompat.Builder(this, CHANNEL_SOS)
                .setSmallIcon(android.R.drawable.ic_dialog_alert)
                .setContentTitle(
                    if (presentation.isOwn) "SOS sent to your ride" else "SOS — ${presentation.senderName}",
                )
                .setContentText(
                    presentation.syncError
                        ?: if (presentation.pendingSync) "Acknowledged — waiting to sync" else presentation.routeLabel,
                )
                .setSubText(presentation.locationLabel)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_ALARM)
                .setContentIntent(openRideIntent)
        if (presentation.isOwn) {
            builder.addAction(0, "Open ride", openRideIntent)
        } else {
            builder.addAction(0, "Show rider", showRiderIntent)
        }
        if (!presentation.isOwn && !presentation.acknowledged) {
            builder.addAction(0, "Acknowledge", acknowledgeIntent)
        }
        return builder.build()
    }

    private fun persistPresentations() {
        val array = JSONArray()
        presentations.values.forEach { presentation ->
            array.put(
                JSONObject()
                    .put("eventId", presentation.eventId)
                    .put("senderName", presentation.senderName)
                    .put("isOwn", presentation.isOwn)
                    .put("acknowledged", presentation.acknowledged)
                    .put("pendingSync", presentation.pendingSync)
                    .put("locationLabel", presentation.locationLabel)
                    .put("routeLabel", presentation.routeLabel)
                    .put("syncError", presentation.syncError),
            )
        }
        store.presentationsJson = array.toString()
    }

    private fun restorePresentations() {
        val raw = store.presentationsJson ?: return
        runCatching {
            val array = JSONArray(raw)
            for (index in 0 until array.length()) {
                val item = array.getJSONObject(index)
                val presentation =
                    SosPresentationWire(
                        eventId = item.getString("eventId"),
                        senderName = item.optString("senderName"),
                        isOwn = item.optBoolean("isOwn"),
                        acknowledged = item.optBoolean("acknowledged"),
                        pendingSync = item.optBoolean("pendingSync"),
                        locationLabel = item.optString("locationLabel"),
                        routeLabel = item.optString("routeLabel"),
                        syncError = item.optString("syncError").ifBlank { null },
                    )
                presentations[presentation.eventId] = presentation
            }
        }
    }

    private fun buildForegroundNotification(): Notification =
        NotificationCompat.Builder(this, CHANNEL_SOS)
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setContentTitle("RideGether ride alerts active")
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setOngoing(true)
            .build()

    /** Promotes/updates the foreground type. `mediaPlayback` is added only while the SOS alarm plays. */
    private fun promoteForeground(includeMediaPlayback: Boolean) {
        val notification = buildForegroundNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val type =
                ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION or
                    if (includeMediaPlayback) ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK else 0
            startForeground(FOREGROUND_NOTIFICATION_ID, notification, type)
        } else {
            startForeground(FOREGROUND_NOTIFICATION_ID, notification)
        }
    }

    private fun stopForegroundCompat() {
        @Suppress("DEPRECATION")
        stopForeground(STOP_FOREGROUND_REMOVE)
    }

    private fun createChannels() {
        // NotificationChannel requires API 26; minSdk is 24, so pre-O devices skip channel
        // creation entirely (their notifications use the legacy Notification.Builder priority).
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val messages =
            NotificationChannel(CHANNEL_MESSAGES, "Ride messages", NotificationManager.IMPORTANCE_LOW).apply {
                description = "One-shot chime for ordinary ride messages."
            }
        val sos =
            NotificationChannel(CHANNEL_SOS, "Ride SOS", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "Ongoing SOS alerts. Audio is played by the app, not this channel."
                setSound(null, null)
                enableVibration(true)
            }
        notificationManager.createNotificationChannel(messages)
        notificationManager.createNotificationChannel(sos)
    }

    private data class SosPresentationWire(
        val eventId: String,
        val senderName: String,
        val isOwn: Boolean,
        val acknowledged: Boolean,
        val pendingSync: Boolean,
        val locationLabel: String,
        val routeLabel: String,
        val syncError: String? = null,
    )

    companion object {
        @Volatile var isRunning: Boolean = false
            private set
        const val ACTION_START = "app.ridegether.ridegether_v2.alerts.action.START"
        const val ACTION_STOP = "app.ridegether.ridegether_v2.alerts.action.STOP"
        const val ACTION_END = "app.ridegether.ridegether_v2.alerts.action.END"
        const val ACTION_PLAY_MESSAGE = "app.ridegether.ridegether_v2.alerts.action.PLAY_MESSAGE"
        const val ACTION_ACTIVATE = "app.ridegether.ridegether_v2.alerts.action.ACTIVATE"
        const val ACTION_UPDATE = "app.ridegether.ridegether_v2.alerts.action.UPDATE"
        const val ACTION_ACKNOWLEDGE = "app.ridegether.ridegether_v2.alerts.action.ACKNOWLEDGE"
        const val ACTION_RESOLVE = "app.ridegether.ridegether_v2.alerts.action.RESOLVE"
        const val ACTION_SHOW_RIDER = "app.ridegether.ridegether_v2.alerts.action.SHOW_RIDER"

        const val EXTRA_RIDE_ID = "ride_id"
        private const val EXTRA_MEMBER_ID = "member_id"
        const val EXTRA_EVENT_ID = "event_id"
        private const val EXTRA_SENDER = "sender"
        private const val EXTRA_TEXT = "text"
        private const val EXTRA_SENDER_NAME = "sender_name"
        private const val EXTRA_IS_OWN = "is_own"
        private const val EXTRA_ACKNOWLEDGED = "acknowledged"
        private const val EXTRA_PENDING_SYNC = "pending_sync"
        private const val EXTRA_LOCATION_LABEL = "location_label"
        private const val EXTRA_ROUTE_LABEL = "route_label"
        private const val EXTRA_SYNC_ERROR = "sync_error"

        private const val CHANNEL_MESSAGES = "ride_messages"
        private const val CHANNEL_SOS = "ride_sos"
        private const val FOREGROUND_NOTIFICATION_ID = 1001
        private const val SOS_NOTIFICATION_ID = 1002
        private const val MESSAGE_NOTIFICATION_ID = 1003
        private const val MESSAGE_NOTIFICATION_TIMEOUT_MS = 10_000L

        fun intentForStart(context: Context, rideId: String, memberId: String) =
            Intent(context, RideAlertService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_RIDE_ID, rideId)
                putExtra(EXTRA_MEMBER_ID, memberId)
            }

        fun intentForStop(context: Context) =
            Intent(context, RideAlertService::class.java).apply { action = ACTION_STOP }

        fun intentForEnd(context: Context) =
            Intent(context, RideAlertService::class.java).apply { action = ACTION_END }

        fun intentForPlayMessage(context: Context, eventId: String, sender: String, text: String) =
            Intent(context, RideAlertService::class.java).apply {
                action = ACTION_PLAY_MESSAGE
                putExtra(EXTRA_EVENT_ID, eventId)
                putExtra(EXTRA_SENDER, sender)
                putExtra(EXTRA_TEXT, text)
            }

        fun intentForSos(context: Context, action: String, arguments: Map<*, *>?) =
            Intent(context, RideAlertService::class.java).apply {
                this.action = action
                putExtra(EXTRA_EVENT_ID, arguments?.get("eventId") as? String)
                putExtra(EXTRA_SENDER_NAME, arguments?.get("senderName") as? String)
                putExtra(EXTRA_IS_OWN, arguments?.get("isOwn") as? Boolean ?: false)
                putExtra(EXTRA_ACKNOWLEDGED, arguments?.get("acknowledged") as? Boolean ?: false)
                putExtra(EXTRA_PENDING_SYNC, arguments?.get("pendingSync") as? Boolean ?: false)
                putExtra(EXTRA_LOCATION_LABEL, arguments?.get("locationLabel") as? String)
                putExtra(EXTRA_ROUTE_LABEL, arguments?.get("routeLabel") as? String)
                putExtra(EXTRA_SYNC_ERROR, arguments?.get("syncError") as? String)
            }

        fun intentForAcknowledge(context: Context, eventId: String) =
            Intent(context, RideAlertService::class.java).apply {
                action = ACTION_ACKNOWLEDGE
                putExtra(EXTRA_EVENT_ID, eventId)
            }

        fun intentForResolve(context: Context, eventId: String) =
            Intent(context, RideAlertService::class.java).apply {
                action = ACTION_RESOLVE
                putExtra(EXTRA_EVENT_ID, eventId)
            }
    }
}

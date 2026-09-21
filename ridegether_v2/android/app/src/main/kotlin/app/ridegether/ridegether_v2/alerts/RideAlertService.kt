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
import android.media.MediaPlayer
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import app.ridegether.ridegether_v2.R

/**
 * Single native audio/notification owner for ride alerts. Foreground while a ride is active;
 * plays one one-shot message chime and one looping SOS alarm that continues while any SOS in
 * [activeSosIds] is locally unacknowledged.
 */
class RideAlertService : Service() {
    private lateinit var store: RideAlertStore
    private lateinit var notificationManager: NotificationManager
    private var activeSosIds: Set<String> = emptySet()
    private var sosPlayer: MediaPlayer? = null
    private val presentations = mutableMapOf<String, SosPresentationWire>()

    override fun onCreate() {
        super.onCreate()
        store = RideAlertStore(this)
        notificationManager = getSystemService(NotificationManager::class.java)
        createChannels()
        activeSosIds = store.activeSosIds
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
            ACTION_STOP -> {
                stopAlarm()
                stopForegroundCompat()
                stopSelf()
            }
            ACTION_END -> {
                stopAlarm()
                notificationManager.cancel(SOS_NOTIFICATION_ID)
                presentations.clear()
                stopForegroundCompat()
                stopSelf()
            }
            else -> Unit // ACTION_START: foreground promotion above is the only required effect.
        }
        return START_STICKY
    }

    override fun onDestroy() {
        sosPlayer?.release()
        sosPlayer = null
        super.onDestroy()
    }

    private fun handlePlayMessage(intent: Intent) {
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
    }

    private fun handleSos(intent: Intent, activate: Boolean) {
        val eventId = intent.getStringExtra(EXTRA_EVENT_ID) ?: return
        val acknowledged = intent.getBooleanExtra(EXTRA_ACKNOWLEDGED, false)
        presentations[eventId] =
            SosPresentationWire(
                eventId = eventId,
                senderName = intent.getStringExtra(EXTRA_SENDER_NAME).orEmpty(),
                acknowledged = acknowledged,
                pendingSync = intent.getBooleanExtra(EXTRA_PENDING_SYNC, false),
                locationLabel = intent.getStringExtra(EXTRA_LOCATION_LABEL).orEmpty(),
                routeLabel = intent.getStringExtra(EXTRA_ROUTE_LABEL).orEmpty(),
            )
        activeSosIds =
            if (activate && !acknowledged) {
                RideAlertReducer.reduce(activeSosIds, RideAlertCommand.Activate(eventId))
            } else {
                RideAlertReducer.reduce(activeSosIds, RideAlertCommand.Acknowledge(eventId))
            }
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
                    acknowledged = true,
                    pendingSync = true,
                    locationLabel = "",
                    routeLabel = "",
                )
        activeSosIds = RideAlertReducer.reduce(activeSosIds, RideAlertCommand.Acknowledge(eventId))
        store.activeSosIds = activeSosIds
        reconcileAlarm()
        updateSosNotification()
    }

    private fun handleResolve(intent: Intent) {
        val eventId = intent.getStringExtra(EXTRA_EVENT_ID) ?: return
        presentations.remove(eventId)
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
        promoteForeground(includeMediaPlayback = true)
        sosPlayer =
            MediaPlayer().apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build(),
                )
                val descriptor = resources.openRawResourceFd(R.raw.ride_sos_alarm)
                descriptor.use { setDataSource(it.fileDescriptor, it.startOffset, it.length) }
                isLooping = true
                prepare()
                start()
            }
    }

    private fun stopAlarm() {
        sosPlayer?.apply {
            stop()
            release()
        }
        sosPlayer = null
        promoteForeground(includeMediaPlayback = false)
    }

    private fun updateSosNotification() {
        if (presentations.isEmpty()) {
            notificationManager.cancel(SOS_NOTIFICATION_ID)
            return
        }
        // The most urgent unacknowledged SOS drives the ongoing notification content.
        val current = presentations.values.firstOrNull { !it.acknowledged } ?: presentations.values.first()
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
            PendingIntent.getBroadcast(
                this,
                (presentation.eventId + "_show").hashCode(),
                Intent(this, RideAlertActionReceiver::class.java).apply {
                    action = RideAlertActionReceiver.ACTION_SHOW_RIDER
                    putExtra(RideAlertActionReceiver.EXTRA_EVENT_ID, presentation.eventId)
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        val builder =
            NotificationCompat.Builder(this, CHANNEL_SOS)
                .setSmallIcon(android.R.drawable.ic_dialog_alert)
                .setContentTitle("SOS — ${presentation.senderName}")
                .setContentText(
                    if (presentation.pendingSync) "Acknowledged — waiting to sync" else presentation.routeLabel,
                )
                .setSubText(presentation.locationLabel)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_ALARM)
                .addAction(0, "Show rider", showRiderIntent)
        if (!presentation.acknowledged) {
            builder.addAction(0, "Acknowledge", acknowledgeIntent)
        }
        return builder.build()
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
        val acknowledged: Boolean,
        val pendingSync: Boolean,
        val locationLabel: String,
        val routeLabel: String,
    )

    companion object {
        const val ACTION_START = "app.ridegether.ridegether_v2.alerts.action.START"
        const val ACTION_STOP = "app.ridegether.ridegether_v2.alerts.action.STOP"
        const val ACTION_END = "app.ridegether.ridegether_v2.alerts.action.END"
        const val ACTION_PLAY_MESSAGE = "app.ridegether.ridegether_v2.alerts.action.PLAY_MESSAGE"
        const val ACTION_ACTIVATE = "app.ridegether.ridegether_v2.alerts.action.ACTIVATE"
        const val ACTION_UPDATE = "app.ridegether.ridegether_v2.alerts.action.UPDATE"
        const val ACTION_ACKNOWLEDGE = "app.ridegether.ridegether_v2.alerts.action.ACKNOWLEDGE"
        const val ACTION_RESOLVE = "app.ridegether.ridegether_v2.alerts.action.RESOLVE"

        private const val EXTRA_RIDE_ID = "ride_id"
        private const val EXTRA_MEMBER_ID = "member_id"
        private const val EXTRA_EVENT_ID = "event_id"
        private const val EXTRA_SENDER = "sender"
        private const val EXTRA_TEXT = "text"
        private const val EXTRA_SENDER_NAME = "sender_name"
        private const val EXTRA_ACKNOWLEDGED = "acknowledged"
        private const val EXTRA_PENDING_SYNC = "pending_sync"
        private const val EXTRA_LOCATION_LABEL = "location_label"
        private const val EXTRA_ROUTE_LABEL = "route_label"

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
                putExtra(EXTRA_ACKNOWLEDGED, arguments?.get("acknowledged") as? Boolean ?: false)
                putExtra(EXTRA_PENDING_SYNC, arguments?.get("pendingSync") as? Boolean ?: false)
                putExtra(EXTRA_LOCATION_LABEL, arguments?.get("locationLabel") as? String)
                putExtra(EXTRA_ROUTE_LABEL, arguments?.get("routeLabel") as? String)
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

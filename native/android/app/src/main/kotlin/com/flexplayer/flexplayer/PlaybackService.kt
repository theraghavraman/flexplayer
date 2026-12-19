package com.flexplayer.flexplayer

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.IBinder

/**
 * Runs while FlexPlayer has a video open: the media notification, lock-screen
 * and headset controls (MediaSession), audio focus (pauses for calls and other
 * apps, resumes after a short interruption) and pausing when headphones are
 * unplugged. Being a foreground service also keeps sound playing when
 * "Play in background" is on. Dart sends its state with [ACTION_UPDATE];
 * commands go back through [commands].
 */
class PlaybackService : Service() {
    companion object {
        const val ACTION_UPDATE = "com.flexplayer.flexplayer.UPDATE"
        const val ACTION_STOP = "com.flexplayer.flexplayer.STOP"
        const val ACTION_COMMAND = "com.flexplayer.flexplayer.COMMAND"
        const val EXTRA_COMMAND = "command"
        private const val CHANNEL_ID = "playback"
        private const val NOTIFICATION_ID = 41

        /** Set by MainActivity: "play", "pause", "toggle", "next", "previous" or "seek:<ms>". */
        @Volatile
        var commands: ((String) -> Unit)? = null

        @Volatile
        var running = false

        /** The intent that runs [command] in the service (notification and PiP buttons). */
        fun commandIntent(context: Context, command: String): PendingIntent {
            val intent = Intent(context, PlaybackService::class.java)
                .setAction(ACTION_COMMAND)
                .putExtra(EXTRA_COMMAND, command)
            return PendingIntent.getService(
                context, command.hashCode(), intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
    }

    private lateinit var session: MediaSession
    private lateinit var audio: AudioManager
    private var focusRequest: AudioFocusRequest? = null
    private var hasFocus = false
    private var pausedByFocus = false
    private var noisyRegistered = false
    private var released = false

    private var title = "FlexPlayer"
    private var playing = false
    private var position = 0L
    private var duration = 0L
    private var rate = 1f
    private var hasNext = false
    private var hasPrevious = false

    private val noisy = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY && playing) send("pause")
        }
    }

    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS -> {
                hasFocus = false
                pausedByFocus = false
                if (playing) send("pause")
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                // Focus is gone until it comes back: a play pressed meanwhile
                // must ask for it again rather than play over the other app.
                hasFocus = false
                if (playing) {
                    pausedByFocus = true
                    send("pause")
                }
            }
            AudioManager.AUDIOFOCUS_GAIN -> {
                hasFocus = true
                if (pausedByFocus) {
                    pausedByFocus = false
                    send("play")
                }
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        openSession()
        if (Build.VERSION.SDK_INT >= 26) {
            val manager = getSystemService(NotificationManager::class.java)
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                manager.createNotificationChannel(
                    NotificationChannel(CHANNEL_ID, "Playback", NotificationManager.IMPORTANCE_LOW).apply {
                        description = "Controls for the video that is playing"
                        setShowBadge(false)
                    },
                )
            }
        }
    }

    /** (Re)creates the media session; also used when a new video opens right after a stop. */
    private fun openSession() {
        running = true
        released = false
        session = MediaSession(this, "FlexPlayer").apply {
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() = send("play")
                override fun onPause() = send("pause")
                override fun onStop() = send("pause")
                override fun onSkipToNext() = send("next")
                override fun onSkipToPrevious() = send("previous")
                override fun onSeekTo(pos: Long) = send("seek:$pos")
            })
            setSessionActivity(openApp())
            isActive = true
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_UPDATE -> {
                title = intent.getStringExtra("title") ?: title
                val wasPlaying = playing
                playing = intent.getBooleanExtra("playing", false)
                // Played again by the user after a focus pause: from now on a
                // pause is theirs, and regaining focus must not undo it.
                if (playing && !wasPlaying) pausedByFocus = false
                position = intent.getLongExtra("position", 0L)
                duration = intent.getLongExtra("duration", 0L)
                rate = intent.getFloatExtra("rate", 1f)
                hasNext = intent.getBooleanExtra("hasNext", false)
                hasPrevious = intent.getBooleanExtra("hasPrevious", false)
                publish()
            }
            ACTION_COMMAND -> intent.getStringExtra(EXTRA_COMMAND)?.let { send(it) }
            ACTION_STOP -> shutDown()
            else -> publish()
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Swiped away from recents: stop, like the app itself.
        send("pause")
        shutDown()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        release()
        super.onDestroy()
    }

    private fun send(command: String) {
        commands?.invoke(command)
    }

    private fun publish() {
        if (released) openSession()
        var actions = PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE or
            PlaybackState.ACTION_SEEK_TO or PlaybackState.ACTION_STOP
        if (hasNext) actions = actions or PlaybackState.ACTION_SKIP_TO_NEXT
        if (hasPrevious) actions = actions or PlaybackState.ACTION_SKIP_TO_PREVIOUS
        session.setPlaybackState(
            PlaybackState.Builder()
                .setActions(actions)
                .setState(if (playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED, position, if (playing) rate else 0f)
                .build(),
        )
        session.setMetadata(
            MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, title)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, "FlexPlayer")
                .putLong(MediaMetadata.METADATA_KEY_DURATION, duration)
                .build(),
        )
        if (playing) {
            requestFocus()
            // Focus refused (for example during a phone call): do not play over it.
            if (!hasFocus) send("pause")
            if (!noisyRegistered) {
                registerReceiver(noisy, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY))
                noisyRegistered = true
            }
        } else if (noisyRegistered) {
            unregisterReceiver(noisy)
            noisyRegistered = false
        }
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun buildNotification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL_ID) else Notification.Builder(this)
        val buttons = mutableListOf<Notification.Action>()
        if (hasPrevious) buttons += button(android.R.drawable.ic_media_previous, "Previous", "previous")
        buttons += if (playing) {
            button(android.R.drawable.ic_media_pause, "Pause", "pause")
        } else {
            button(android.R.drawable.ic_media_play, "Play", "play")
        }
        if (hasNext) buttons += button(android.R.drawable.ic_media_next, "Next", "next")
        buttons.forEach { builder.addAction(it) }
        return builder
            .setSmallIcon(R.mipmap.ic_launcher_monochrome)
            .setContentTitle(title)
            .setContentText(if (playing) "Playing" else "Paused")
            .setContentIntent(openApp())
            .setOngoing(true)
            .setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setStyle(
                Notification.MediaStyle()
                    .setMediaSession(session.sessionToken)
                    .setShowActionsInCompactView(*IntArray(buttons.size) { it }),
            )
            .build()
    }

    private fun button(icon: Int, label: String, command: String): Notification.Action =
        Notification.Action.Builder(Icon.createWithResource(this, icon), label, commandIntent(this, command)).build()

    private fun openApp(): PendingIntent = PendingIntent.getActivity(
        this, 0,
        Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun requestFocus() {
        if (hasFocus) return
        hasFocus = if (Build.VERSION.SDK_INT >= 26) {
            val request = focusRequest ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                        .build(),
                )
                .setOnAudioFocusChangeListener(focusListener)
                .build()
                .also { focusRequest = it }
            audio.requestAudioFocus(request) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        } else {
            @Suppress("DEPRECATION")
            audio.requestAudioFocus(focusListener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN) ==
                AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        }
    }

    private fun abandonFocus() {
        if (Build.VERSION.SDK_INT >= 26) {
            focusRequest?.let { audio.abandonAudioFocusRequest(it) }
        } else {
            @Suppress("DEPRECATION")
            audio.abandonAudioFocus(focusListener)
        }
        hasFocus = false
    }

    private fun shutDown() {
        release()
        if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_REMOVE) else @Suppress("DEPRECATION") stopForeground(true)
        stopSelf()
    }

    private fun release() {
        if (released) return
        released = true
        running = false
        if (noisyRegistered) {
            unregisterReceiver(noisy)
            noisyRegistered = false
        }
        abandonFocus()
        session.isActive = false
        session.release()
    }
}

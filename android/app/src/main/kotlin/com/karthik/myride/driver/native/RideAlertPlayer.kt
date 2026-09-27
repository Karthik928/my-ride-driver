package com.karthik.myride.driver.native

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build
import android.util.Log
import com.karthik.myride.driver.R

/**
 * The ride-request alert.
 *
 * A ride offer behaves like an incoming call, so it sounds like one: the tone
 * loops from the moment an offer arrives until the driver accepts or declines
 * it, the backend hands it to someone else, or it times out. That is why the
 * sound lives here and not on the notification channel — a channel sound plays
 * once per post, and the offer notification is deliberately
 * `setOnlyAlertOnce(true)` so its once-a-second countdown re-posts do not
 * machine-gun the driver with sixty alerts.
 *
 * Owning the playback also covers the case a notification cannot reach: when
 * the app is in the foreground the service posts no notification at all and
 * lets the in-app dialog take over, which used to mean a driver looking at
 * their phone was the only one who got no audible warning.
 */
class RideAlertPlayer(private val context: Context) {

    companion object {
        private const val TAG = "RideAlertPlayer"
    }

    private val audioManager: AudioManager? by lazy {
        try {
            context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        } catch (e: Exception) {
            Log.w(TAG, "No AudioManager: " + e.message)
            null
        }
    }

    /**
     * USAGE_NOTIFICATION_RINGTONE puts this on the ring stream, so it follows
     * the volume the driver expects a ring to follow and is routed like one to
     * a car's bluetooth.
     */
    private val attributes: AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        .build()

    private var player: MediaPlayer? = null
    private var fallbackRingtone: Ringtone? = null
    private var focusRequest: AudioFocusRequest? = null
    private var holdsFocus = false

    /** True while an offer is audibly ringing. */
    @Synchronized
    fun isPlaying(): Boolean = player != null || fallbackRingtone != null

    /**
     * Starts the loop. Safe to call again for an offer already ringing — the
     * countdown re-post path would otherwise restart the tone from the top
     * every second.
     */
    @Synchronized
    fun start() {
        if (isPlaying()) return

        if (!ringerAllowsSound()) {
            // The ring stream is muted, so the tone would be inaudible anyway.
            // Returning early matters: taking audio focus for a silent loop
            // would pause the driver's music or navigation voice for nothing.
            Log.d(TAG, "Ringer silenced — alert suppressed, vibration still fires")
            return
        }

        requestFocus()

        try {
            val descriptor = context.resources.openRawResourceFd(R.raw.ride_request_alert)
                ?: throw IllegalStateException("ride_request_alert missing from res/raw")

            val mediaPlayer = MediaPlayer()
            descriptor.use {
                mediaPlayer.setDataSource(it.fileDescriptor, it.startOffset, it.length)
            }
            mediaPlayer.setAudioAttributes(attributes)
            mediaPlayer.isLooping = true
            mediaPlayer.setOnErrorListener { _, what, extra ->
                Log.w(TAG, "MediaPlayer error what=" + what + " extra=" + extra)
                // Handled here; returning true keeps onCompletion from firing.
                true
            }
            mediaPlayer.prepare()
            mediaPlayer.start()

            player = mediaPlayer
            Log.d(TAG, "Ride alert started")
        } catch (e: Exception) {
            Log.w(TAG, "Could not play the ride alert: " + e.message)
            // A driver missing a ride because one audio file failed to open is
            // the worse outcome, so fall back to the device ringtone.
            startFallback()
        }
    }

    /** Stops the loop. Safe to call when nothing is playing. */
    @Synchronized
    fun stop() {
        player?.let { mediaPlayer ->
            try {
                if (mediaPlayer.isPlaying) mediaPlayer.stop()
            } catch (e: Exception) {
                Log.w(TAG, "stop failed: " + e.message)
            }
            try {
                mediaPlayer.release()
            } catch (e: Exception) {
                Log.w(TAG, "release failed: " + e.message)
            }
        }
        player = null

        fallbackRingtone?.let {
            try {
                if (it.isPlaying) it.stop()
            } catch (e: Exception) {
                Log.w(TAG, "fallback stop failed: " + e.message)
            }
        }
        fallbackRingtone = null

        abandonFocus()
    }

    // -------------------------------------------------------------------------

    /**
     * Follows the ringer switch, the same way an incoming call does. A driver
     * who silenced their phone did so on purpose; the offer still reaches them
     * through the notification's vibration and heads-up card.
     */
    private fun ringerAllowsSound(): Boolean {
        val manager = audioManager ?: return true
        return try {
            manager.ringerMode == AudioManager.RINGER_MODE_NORMAL
        } catch (e: Exception) {
            Log.w(TAG, "Could not read ringer mode: " + e.message)
            true
        }
    }

    private fun startFallback() {
        try {
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE) ?: return
            val ringtone = RingtoneManager.getRingtone(context, uri) ?: return
            ringtone.setAudioAttributes(attributes)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                ringtone.isLooping = true
            }
            ringtone.play()
            fallbackRingtone = ringtone
            Log.d(TAG, "Fell back to the device ringtone")
        } catch (e: Exception) {
            Log.w(TAG, "Ringtone fallback failed too: " + e.message)
        }
    }

    /**
     * GAIN_TRANSIENT, so music or a navigation app pauses for the offer and
     * picks up again once it is answered, rather than competing with it.
     */
    private fun requestFocus() {
        val manager = audioManager ?: return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val request = AudioFocusRequest
                    .Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                    .setAudioAttributes(attributes)
                    .build()
                focusRequest = request
                manager.requestAudioFocus(request)
            } else {
                @Suppress("DEPRECATION")
                manager.requestAudioFocus(
                    null,
                    AudioManager.STREAM_RING,
                    AudioManager.AUDIOFOCUS_GAIN_TRANSIENT
                )
            }
            holdsFocus = true
        } catch (e: Exception) {
            // Not fatal: without focus the tone still plays, it just shares the
            // output with whatever else is making noise.
            Log.w(TAG, "Audio focus request failed: " + e.message)
        }
    }

    private fun abandonFocus() {
        if (!holdsFocus) return
        val manager = audioManager ?: return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                focusRequest?.let { manager.abandonAudioFocusRequest(it) }
            } else {
                @Suppress("DEPRECATION")
                manager.abandonAudioFocus(null)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Abandoning audio focus failed: " + e.message)
        }
        focusRequest = null
        holdsFocus = false
    }
}

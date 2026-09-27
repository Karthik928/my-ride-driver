package com.karthik.myride.driver.native

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.util.Log
import android.view.View
import android.widget.RemoteViews
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.karthik.myride.driver.R
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Owns every notification the driver session posts.
 *
 * Two channels, because the two notifications have opposite jobs:
 *
 *  - [CHANNEL_ID] is the silent, ongoing foreground-service notification. It is
 *    the "you are online" badge, and it must never make a sound.
 *  - [OFFER_CHANNEL_ID] is the ride offer. It has to break through like an
 *    incoming call: heads-up, vibration, action buttons. That is only possible
 *    on a separate IMPORTANCE_HIGH channel — importance is fixed when the
 *    channel is created, so it cannot be raised per-notification later. The
 *    audible half of that alert is [RideAlertPlayer]'s, not this channel's.
 */
class DriverNotificationHelper(private val context: Context) {

    companion object {
        private const val TAG = "DriverNotificationHelper"

        const val CHANNEL_ID = "driver_location_channel"

        /**
         * Bumped to _v2 when the offer sound moved to [RideAlertPlayer]. A
         * channel's sound is fixed when it is created and cannot be changed
         * afterwards, so a driver who had already run the old build would keep
         * hearing their device ringtone forever unless the channel is replaced.
         */
        const val OFFER_CHANNEL_ID = "driver_ride_offer_channel_v2"

        /** Replaced by [OFFER_CHANNEL_ID]; deleted on first run of this build. */
        private const val LEGACY_OFFER_CHANNEL_ID = "driver_ride_offer_channel"

        const val NOTIFICATION_ID = 3001
        const val OFFER_NOTIFICATION_ID = 3002

        /**
         * "Tracking stopped" — posted when the watchdog finds the session dead
         * and the OS will not let it restart the service from the background.
         * Its own id so it can sit alongside, and be cancelled independently
         * of, the ongoing and offer notifications.
         */
        const val TRACKING_STOPPED_NOTIFICATION_ID = 3003

        /** Extras carried by the offer notification's PendingIntents. */
        const val EXTRA_RIDE_ACTION = "myride_ride_action"
        const val EXTRA_RIDE_ID = "myride_ride_id"

        const val RIDE_ACTION_ACCEPT = "accept"
        const val RIDE_ACTION_REJECT = "reject"
        const val RIDE_ACTION_OPEN = "open"

        // Distinct request codes: two PendingIntents that differ only in their
        // extras are considered equal, so reusing one code would collapse
        // Accept and Decline into the same intent.
        private const val RC_CONTENT = 2100
        private const val RC_ACCEPT = 2101
        private const val RC_REJECT = 2102
        private const val RC_ONGOING = 2103
        private const val RC_TRACKING_STOPPED = 2104

        /** Tints the small icon and the countdown bar on the offer card. */
        private const val OFFER_ACCENT = 0xFFEF4444.toInt()
    }

    /** What the ongoing notification should currently say. */
    enum class SessionState { STARTING, SEARCHING, WAITING_GPS, OFFER_PENDING, ON_TRIP }

    private val timeFormat = SimpleDateFormat("h:mm a", Locale.getDefault())

    init {
        createChannels()
    }

    // -------------------------------------------------------------------------
    // Channels
    // -------------------------------------------------------------------------

    private fun createChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        val ongoing = NotificationChannel(
            CHANNEL_ID,
            "Online status",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Shows while you are online and available for trips."
            setShowBadge(false)
            enableVibration(false)
            setSound(null, null)
        }

        val offer = NotificationChannel(
            OFFER_CHANNEL_ID,
            "Ride requests",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Alerts you when a new trip is offered to you."
            setShowBadge(true)
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 400, 250, 400, 250, 400)
            enableLights(true)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setBypassDnd(true)
            // Silent by design. [RideAlertPlayer] rings for as long as the offer
            // stands; a channel sound would only fire once, on the first post,
            // and would double up with the loop.
            setSound(null, null)
        }

        nm.createNotificationChannel(ongoing)
        nm.createNotificationChannel(offer)

        try {
            nm.deleteNotificationChannel(LEGACY_OFFER_CHANNEL_ID)
        } catch (e: Exception) {
            Log.w(TAG, "Could not delete the legacy offer channel: " + e.message)
        }
    }

    // -------------------------------------------------------------------------
    // PendingIntents
    // -------------------------------------------------------------------------

    private fun pendingIntentFlags(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M)
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        else PendingIntent.FLAG_UPDATE_CURRENT

    /** Brings the driver app to the front, optionally carrying a ride action. */
    private fun launchIntent(
        requestCode: Int,
        rideAction: String? = null,
        rideId: String? = null,
    ): PendingIntent {
        val intent = context.packageManager
            .getLaunchIntentForPackage(context.packageName)
            ?.apply {
                // SINGLE_TOP so a running app is reused and the extras arrive
                // through onNewIntent instead of starting a second task.
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK
            }
            ?: Intent()

        if (rideAction != null) intent.putExtra(EXTRA_RIDE_ACTION, rideAction)
        if (rideId != null) {
            intent.putExtra(EXTRA_RIDE_ID, rideId)
            // Extras are NOT part of a PendingIntent's identity, but the data URI
            // is. Without a per-ride URI, FLAG_UPDATE_CURRENT would hand the next
            // offer the previous ride's extras.
            intent.data = Uri.parse("myride://ride/" + rideId + "/" + rideAction)
        }

        return PendingIntent.getActivity(context, requestCode, intent, pendingIntentFlags())
    }

    /**
     * Decline runs headlessly through a broadcast — there is no reason to drag
     * the driver into the app to turn a trip down. Accept cannot use this route:
     * apps targeting Android 12+ may not start an activity from a receiver a
     * notification triggered, and accepting has to land the driver on the trip.
     */
    private fun rejectIntent(rideId: String): PendingIntent {
        val intent = Intent(context, RideActionReceiver::class.java).apply {
            action = RideActionReceiver.ACTION_REJECT
            putExtra(EXTRA_RIDE_ID, rideId)
            data = Uri.parse("myride://ride/" + rideId + "/reject")
        }
        return PendingIntent.getBroadcast(context, RC_REJECT, intent, pendingIntentFlags())
    }

    // -------------------------------------------------------------------------
    // Ongoing "you are online" notification
    // -------------------------------------------------------------------------

    fun buildNotification(
        state: SessionState = SessionState.STARTING,
        detail: String? = null,
        lastUpdateMs: Long? = null,
    ): Notification {
        val title: String
        val text: String
        when (state) {
            SessionState.STARTING -> {
                title = "You're going online"
                text = detail ?: "Getting your location…"
            }
            SessionState.SEARCHING -> {
                title = "You're online"
                text = detail ?: "Looking for ride requests nearby"
            }
            SessionState.WAITING_GPS -> {
                title = "You're online"
                text = detail ?: "Waiting for a GPS signal…"
            }
            SessionState.OFFER_PENDING -> {
                title = "New ride request"
                text = detail ?: "Tap to review the trip"
            }
            SessionState.ON_TRIP -> {
                title = "Trip in progress"
                text = detail ?: "Tap to open your current trip"
            }
        }

        val icon = if (state == SessionState.ON_TRIP || state == SessionState.OFFER_PENDING)
            R.drawable.ic_stat_ride else R.drawable.ic_stat_online

        val builder = NotificationCompat.Builder(context, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(icon)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setShowWhen(false)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setContentIntent(launchIntent(RC_ONGOING))

        // A timestamp that visibly moves is the difference between "the service
        // is alive" and a frozen line of text the driver stops trusting.
        if (lastUpdateMs != null && lastUpdateMs > 0L) {
            builder.setSubText("Updated " + timeFormat.format(Date(lastUpdateMs)))
        }

        return builder.build()
    }

    fun updateNotification(
        state: SessionState = SessionState.SEARCHING,
        detail: String? = null,
        lastUpdateMs: Long? = null,
    ) {
        notify(NOTIFICATION_ID, buildNotification(state, detail, lastUpdateMs))
    }

    // -------------------------------------------------------------------------
    // Ride offer notification
    // -------------------------------------------------------------------------

    fun showRideOffer(offer: RideOffer, secondsRemaining: Int, ttlSeconds: Int) {
        val title = offer.notificationTitle()
        val card = buildOfferCard(offer, secondsRemaining, ttlSeconds)

        val notification = NotificationCompat.Builder(context, OFFER_CHANNEL_ID)
            // Kept even though a custom view is set: these are what Wear, Auto,
            // and any surface that refuses custom RemoteViews will fall back to,
            // and what the shade shows before the card is expanded.
            .setContentTitle(title)
            .setContentText(offer.collapsedLine())
            // Both the pop-up and the expanded card get the roomy layout. Only
            // setting the big view would leave the heads-up — the surface the
            // driver actually reacts to — as a cramped two-line strip.
            .setCustomBigContentView(card)
            .setCustomHeadsUpContentView(card)
            .setStyle(NotificationCompat.DecoratedCustomViewStyle())
            .setSmallIcon(R.drawable.ic_stat_ride)
            .setColor(OFFER_ACCENT)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            // Not auto-cancel and not dismissable by swipe: the offer is resolved
            // by Accept, Decline, or expiry, never by being brushed off the shade
            // into a state where the driver thinks they declined but never did.
            .setAutoCancel(false)
            .setOngoing(true)
            // True, despite this being re-posted once a second to drive the
            // countdown. False would let some OEMs re-play the ringtone on every
            // one of those updates — sixty alerts for one trip. The first post
            // still alerts, which is the one that matters.
            .setOnlyAlertOnce(true)
            // No sound here either, on any API level: the looping alert is
            // owned by [RideAlertPlayer]. Pre-O devices ignore channels, so the
            // vibration still has to be spelled out on the notification itself.
            .setSound(null)
            .setVibrate(longArrayOf(0, 400, 250, 400, 250, 400))
            .setTimeoutAfter(secondsRemaining.coerceAtLeast(1) * 1000L)
            .setShowWhen(false)
            .setContentIntent(launchIntent(RC_CONTENT, RIDE_ACTION_OPEN, offer.id))
            .addAction(
                R.drawable.ic_stat_ride,
                "Accept",
                launchIntent(RC_ACCEPT, RIDE_ACTION_ACCEPT, offer.id)
            )
            .addAction(0, "Decline", rejectIntent(offer.id))
            .build()

        notify(OFFER_NOTIFICATION_ID, notification)
    }

    /** Fills the custom offer layout. */
    private fun buildOfferCard(
        offer: RideOffer,
        secondsRemaining: Int,
        ttlSeconds: Int,
    ): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.notification_ride_offer)

        views.setTextViewText(R.id.offer_type, offer.typeLine())
        views.setTextViewText(R.id.offer_fare, offer.fareText() ?: offer.category.label)
        views.setTextViewText(R.id.offer_countdown, secondsRemaining.toString() + "s")
        views.setProgressBar(
            R.id.offer_progress,
            ttlSeconds.coerceAtLeast(1),
            secondsRemaining.coerceIn(0, ttlSeconds),
            false
        )

        val meta = offer.metaLine()
        if (meta == null) {
            views.setViewVisibility(R.id.offer_meta, View.GONE)
        } else {
            views.setViewVisibility(R.id.offer_meta, View.VISIBLE)
            views.setTextViewText(R.id.offer_meta, meta)
        }

        // A row with no address is an empty indented gap, which reads as a
        // rendering fault rather than as missing data.
        val pickup = offer.pickup
        if (pickup == null) {
            views.setViewVisibility(R.id.offer_pickup_row, View.GONE)
        } else {
            views.setViewVisibility(R.id.offer_pickup_row, View.VISIBLE)
            views.setTextViewText(R.id.offer_pickup_label, offer.pickupLabel())
            views.setTextViewText(R.id.offer_pickup_address, pickup)
        }

        val drop = offer.drop
        if (drop == null) {
            views.setViewVisibility(R.id.offer_drop_row, View.GONE)
        } else {
            views.setViewVisibility(R.id.offer_drop_row, View.VISIBLE)
            views.setTextViewText(R.id.offer_drop_label, offer.dropLabel())
            views.setTextViewText(R.id.offer_drop_address, drop)
        }

        // A second pickup gets its own row between pickup and drop. SystemUI
        // caps a custom view's height, so every address drops to one line to
        // make room — a shortened address beats a drop row clipped off the
        // bottom. The customer app allows two pickups, so one row is enough.
        val secondPickup = offer.extraPickups.firstOrNull()
        if (secondPickup == null) {
            views.setViewVisibility(R.id.offer_pickup2_row, View.GONE)
        } else {
            views.setViewVisibility(R.id.offer_pickup2_row, View.VISIBLE)
            views.setTextViewText(R.id.offer_pickup2_label, offer.extraPickupLabel(0))
            views.setTextViewText(R.id.offer_pickup2_address, secondPickup)
            views.setInt(R.id.offer_pickup_address, "setMaxLines", 1)
            views.setInt(R.id.offer_drop_address, "setMaxLines", 1)
        }

        return views
    }

    // -------------------------------------------------------------------------
    // Tracking stopped
    // -------------------------------------------------------------------------

    /**
     * Tells the driver their session died and only they can restart it.
     *
     * Posted by [DriverWatchdogWorker] when it finds the heartbeat expired but
     * cannot restart the service itself: from Android 12 a background worker
     * may not start a foreground service, and no amount of retrying changes
     * that. Reopening the app does work, because the restart then happens with
     * the app in the foreground — so the whole notification exists to get the
     * driver to tap it.
     *
     * Posted on [OFFER_CHANNEL_ID] rather than the ongoing [CHANNEL_ID]: this
     * has to break through like a ride offer does, and the ongoing channel is
     * IMPORTANCE_LOW by design. That channel is labelled "Ride requests" in
     * system settings, which is a slight misnomer here — see the note in the
     * audit report.
     */
    fun showTrackingStopped() {
        val notification = NotificationCompat.Builder(context, OFFER_CHANNEL_ID)
            .setContentTitle("Tracking stopped")
            .setContentText("Tap to reopen MyRide Driver and go back online.")
            .setStyle(
                NotificationCompat.BigTextStyle().bigText(
                    "Your location is no longer being sent, so you will not "
                        + "receive ride requests. Tap here to reopen the app "
                        + "and restart tracking."
                )
            )
            .setSmallIcon(R.drawable.ic_stat_online)
            .setColor(OFFER_ACCENT)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_ERROR)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            // Dismissable, unlike the offer: there is no deadline attached and
            // a driver who has decided to stop for the day should be able to
            // swipe it away.
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(launchIntent(RC_TRACKING_STOPPED))
            .build()

        notify(TRACKING_STOPPED_NOTIFICATION_ID, notification)
    }

    /** Clears it once a session is running again. */
    fun cancelTrackingStopped() {
        try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.cancel(TRACKING_STOPPED_NOTIFICATION_ID)
        } catch (e: Exception) {
            Log.w(TAG, "cancelTrackingStopped failed: " + e.message)
        }
    }

    fun cancelRideOffer() {
        try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.cancel(OFFER_NOTIFICATION_ID)
        } catch (e: Exception) {
            Log.w(TAG, "cancelRideOffer failed: " + e.message)
        }
    }

    // -------------------------------------------------------------------------

    /**
     * On API 33+ POST_NOTIFICATIONS is a runtime permission. notify() throws
     * nothing when it is missing — it simply does nothing — so check first and
     * log, otherwise a driver who denied the permission gets silence with no
     * trace of why anywhere.
     */
    private fun notify(id: Int, notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            Log.w(TAG, "POST_NOTIFICATIONS not granted — notification " + id + " suppressed")
            return
        }
        try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.notify(id, notification)
        } catch (e: Exception) {
            Log.w(TAG, "notify(" + id + ") failed: " + e.message)
        }
    }
}

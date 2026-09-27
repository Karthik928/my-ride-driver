package com.karthik.myride.driver.native

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

/**
 * Handles the notification actions that must not open the app.
 *
 * Only Decline arrives here. Accept goes straight to the activity instead,
 * because apps targeting Android 12+ may not launch an activity from a receiver
 * a notification triggered, and an accepted trip has to put the driver on the
 * trip screen.
 */
class RideActionReceiver : BroadcastReceiver() {

    companion object {
        private const val TAG = "RideActionReceiver"
        const val ACTION_REJECT = "com.karthik.myride.driver.RIDE_REJECT"
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_REJECT) return

        val rideId = intent.getStringExtra(DriverNotificationHelper.EXTRA_RIDE_ID)
        if (rideId.isNullOrBlank()) {
            Log.w(TAG, "Decline received with no ride id")
            return
        }

        // Clear the notification first. The network call below can take seconds,
        // and a Decline button that stays lit while nothing visibly happens
        // reads as a broken tap and gets pressed again.
        DriverNotificationHelper(context).cancelRideOffer()

        val prefs = context.getSharedPreferences(
            DriverLocationService.PREFS_NAME,
            Context.MODE_PRIVATE
        )
        if (!prefs.getBoolean(DriverLocationService.PREF_IS_ONLINE, false)) {
            // No live session, so there is no service to hand this to — and
            // starting a background service from a receiver would throw on
            // API 26+. The notification is already gone; the backend will time
            // the request out on its own.
            Log.w(TAG, "Decline for " + rideId + " ignored — no active session")
            return
        }

        Log.d(TAG, "Declining ride " + rideId)
        DriverLocationService.submitRideAction(context, DriverLocationService.RIDE_ACTION_REJECT, rideId)
    }
}

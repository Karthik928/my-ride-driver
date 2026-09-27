package com.karthik.myride.driver.native

import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import androidx.work.*
import java.util.concurrent.TimeUnit

class DriverWatchdogWorker(
    context: Context,
    params: WorkerParameters
) : CoroutineWorker(context, params) {

    companion object {
        private const val TAG = "DriverWatchdogWorker"
        private const val WORK_NAME = "driver_location_watchdog"
        private const val INTERVAL_MINUTES = 15L
        private const val HEARTBEAT_EXPIRY_MS = 3 * 60_000L  // 3 min = 2 missed beats + buffer

        fun schedule(context: Context) {
            try {
                val request = PeriodicWorkRequestBuilder<DriverWatchdogWorker>(
                    INTERVAL_MINUTES, TimeUnit.MINUTES
                ).setBackoffCriteria(
                    BackoffPolicy.EXPONENTIAL,
                    WorkRequest.MIN_BACKOFF_MILLIS,
                    TimeUnit.MILLISECONDS
                ).addTag(WORK_NAME).build()

                WorkManager.getInstance(context).enqueueUniquePeriodicWork(
                    WORK_NAME,
                    ExistingPeriodicWorkPolicy.KEEP,
                    request
                )
                Log.d(TAG, "Watchdog scheduled — every $INTERVAL_MINUTES min")
            } catch (e: Exception) {
                Log.e(TAG, "Failed to schedule watchdog", e)
            }
        }

        /**
         * Cancel the periodic watchdog. Must be called on any full session
         * teardown: otherwise the job survives logout and keeps waking the
         * process every 15 minutes for a session that no longer exists — and,
         * worse, is still in a position to restart the service.
         */
        fun cancel(context: Context) {
            try {
                WorkManager.getInstance(context).cancelUniqueWork(WORK_NAME)
                Log.d(TAG, "Watchdog cancelled")
            } catch (e: Exception) {
                Log.e(TAG, "Failed to cancel watchdog", e)
            }
        }

        fun markAlive(context: Context, alive: Boolean) {
            try {
                context.getSharedPreferences(DriverLocationService.PREFS_NAME, Context.MODE_PRIVATE)
                    .edit().putBoolean("serviceAlive", alive).apply()
            } catch (e: Exception) {
                Log.e(TAG, "markAlive failed", e)
            }
        }
    }

    override suspend fun doWork(): Result {
        Log.d(TAG, "doWork: running watchdog check")

        return try {
            val prefs = applicationContext.getSharedPreferences(
                DriverLocationService.PREFS_NAME, Context.MODE_PRIVATE
            )

            // If driver is not supposed to be online, do nothing
            if (!prefs.getBoolean("isOnline", false)) {
                Log.d(TAG, "doWork: driver offline — watchdog idle")
                return Result.success()
            }

            val lastHeartbeat = prefs.getLong(DriverLocationService.PREF_LAST_HEARTBEAT, 0L)
            val now = System.currentTimeMillis()
            val age = now - lastHeartbeat
            val expired = lastHeartbeat == 0L || age > HEARTBEAT_EXPIRY_MS

            Log.d(TAG, "doWork: heartbeat age=${age}ms expired=$expired")

            if (expired) {
                Log.w(TAG, "doWork: heartbeat expired — restarting service")

                val token = prefs.getString("authToken", null)
                val baseUrl = prefs.getString("baseUrl", null)

                val intent = Intent(applicationContext, DriverLocationService::class.java).apply {
                    action = "RESTORE_WATCHDOG"
                    token?.let { putExtra("authToken", it) }
                    baseUrl?.let { putExtra("baseUrl", it) }
                }

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    try {
                        applicationContext.startForegroundService(intent)
                    } catch (e: Exception) {
                        if (isForegroundStartBlocked(e)) {
                            // Android 12+ forbids a background worker from
                            // starting a foreground service, and this worker is
                            // by definition in the background. Retrying cannot
                            // succeed — the previous behaviour retried forever
                            // with exponential backoff and told nobody, so on
                            // every Android 12+ device recovery silently never
                            // happened. Hand it to the only actor who can fix
                            // it: reopening the app restarts tracking from the
                            // foreground, where the start is allowed.
                            Log.w(TAG, "doWork: FGS start blocked by OS — notifying driver", e)
                            notifyDriverTrackingStopped()
                            return Result.success()
                        }
                        throw e
                    }
                } else {
                    applicationContext.startService(intent)
                }
            } else {
                Log.d(TAG, "doWork: heartbeat fresh — service healthy")
            }

            Result.success()
        } catch (e: Exception) {
            Log.e(TAG, "doWork: error", e)
            Result.retry()
        }
    }

    /**
     * Whether [error] is the OS refusing a background foreground-service start.
     *
     * `ForegroundServiceStartNotAllowedException` only exists from API 31, so
     * the version is checked before the type to keep the class off the
     * resolution path on older devices. It extends IllegalStateException, which
     * is why the generic catch above swallowed it.
     */
    private fun isForegroundStartBlocked(error: Throwable): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            error is android.app.ForegroundServiceStartNotAllowedException

    private fun notifyDriverTrackingStopped() {
        try {
            DriverNotificationHelper(applicationContext).showTrackingStopped()
        } catch (e: Exception) {
            // The notification is the whole recovery path here, so a failure to
            // post it is worth its own line rather than being folded into the
            // caller's generic handler.
            Log.e(TAG, "Could not post the tracking-stopped notification", e)
        }
    }
}
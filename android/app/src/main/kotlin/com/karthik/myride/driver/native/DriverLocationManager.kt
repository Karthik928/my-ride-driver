package com.karthik.myride.driver.native

import android.content.Context
import android.location.Location
import android.os.Looper
import android.util.Log
import com.google.android.gms.location.*
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.tasks.await
import java.util.concurrent.atomic.AtomicBoolean

class DriverLocationManager(private val context: Context) {

    private val fusedClient: FusedLocationProviderClient =
        LocationServices.getFusedLocationProviderClient(context)

    private var activeCallback: LocationCallback? = null
    private var locationRequest: LocationRequest? = null
    private val collectorActive = AtomicBoolean(false)
    private val restartInProgress = AtomicBoolean(false)

    companion object {
        private const val TAG = "DriverLocationManager"
        private const val UPDATE_INTERVAL_MS = 5_000L
        private const val MIN_UPDATE_INTERVAL_MS = 5_000L
        private const val MAX_UPDATE_DELAY_MS = 15_000L
    }

    private fun buildLocationRequest(): LocationRequest =
        LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, UPDATE_INTERVAL_MS)
            .apply {
                setMinUpdateIntervalMillis(MIN_UPDATE_INTERVAL_MS)
                setMaxUpdateDelayMillis(MAX_UPDATE_DELAY_MS)
                try { setMinUpdateDistanceMeters(5f) } catch (_: Exception) {}
                setWaitForAccurateLocation(false)
                try {
                    @Suppress("NewApi")
                    setGranularity(Granularity.GRANULARITY_PERMISSION_LEVEL)
                } catch (_: Exception) {}
            }.build()

    fun getLocationUpdates(): Flow<List<Location>> = callbackFlow {
        if (!collectorActive.compareAndSet(false, true)) {
            // close() with no cause completes the flow *normally*, so the
            // consumer's catch blocks never fire and the service is left
            // believing it is collecting when nothing is. Fail with a cause so
            // the rejection is visible instead of silent.
            Log.w(TAG, "Stream already active — rejecting duplicate collector")
            close(IllegalStateException("Duplicate location collector rejected"))
            return@callbackFlow
        }

        val request = buildLocationRequest().also { locationRequest = it }

        val callback = object : LocationCallback() {
            override fun onLocationResult(result: LocationResult) {
                val locs = result.locations
                if (locs.isNotEmpty()) {
                    Log.d(TAG, "Batch received: ${locs.size} locations")
                    trySend(locs)
                }
            }

            override fun onLocationAvailability(availability: LocationAvailability) {
                Log.d(TAG, "Location available: ${availability.isLocationAvailable}")
            }
        }.also { activeCallback = it }

        try {
            fusedClient.requestLocationUpdates(request, callback, Looper.getMainLooper())
            Log.d(TAG, "FusedLocationProvider started")

            awaitClose {
                Log.d(TAG, "Stream closing — removing updates")
                activeCallback = null
                collectorActive.set(false)
                try { fusedClient.removeLocationUpdates(callback) } catch (_: Exception) {}
            }
        } catch (e: SecurityException) {
            activeCallback = null
            collectorActive.set(false)
            close(e)
        } catch (e: Exception) {
            activeCallback = null
            collectorActive.set(false)
            close(e)
        }
    }

    suspend fun restartLocationUpdates() {
        if (!restartInProgress.compareAndSet(false, true)) {
            Log.d(TAG, "Restart already in progress — skipping")
            return
        }
        try {
            val req = locationRequest ?: return
            val cb = activeCallback ?: return
            Log.w(TAG, "Restarting stalled location stream")
            fusedClient.removeLocationUpdates(cb)
            delay(500)
            fusedClient.requestLocationUpdates(req, cb, Looper.getMainLooper())
            Log.d(TAG, "Location stream restarted")
            // Try to obtain an immediate single location fix to warm up the
            // stream on devices where the fused provider delays the first
            // callback. If we get a location, dispatch it to the active
            // callback so the existing flow receives it immediately.
            try {
                val current = fusedClient.getCurrentLocation(Priority.PRIORITY_HIGH_ACCURACY, null).await()
                if (current != null) {
                    Log.d(TAG, "Obtained current location during restart: lat=${current.latitude} lng=${current.longitude}")
                    try {
                        cb.onLocationResult(LocationResult.create(listOf(current)))
                    } catch (e: Exception) {
                        Log.w(TAG, "Failed to deliver current location to callback: ${e.message}")
                    }
                } else {
                    Log.d(TAG, "getCurrentLocation returned null during restart")
                }
            } catch (e: Exception) {
                Log.w(TAG, "getCurrentLocation failed during restart: ${e.message}")
            }
        } catch (e: SecurityException) {
            // Permission revoked mid-session. Distinct from a transient provider
            // error and not recoverable by retrying, so it is rethrown for the
            // caller to tear the session down rather than swallowed into the
            // watchdog's 30-second retry loop. Logged with the exception, not
            // just its message, so the type and stack survive.
            Log.e(TAG, "Restart failed: location permission revoked", e)
            throw e
        } catch (e: Exception) {
            Log.e(TAG, "Restart error", e)
        } finally {
            restartInProgress.set(false)
        }
    }

    suspend fun getLastKnownLocation(): Location? = try {
        fusedClient.lastLocation.await()
    } catch (_: Exception) { null }
}
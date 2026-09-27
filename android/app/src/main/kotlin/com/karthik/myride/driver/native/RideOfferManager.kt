package com.karthik.myride.driver.native

import android.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

/** Everything the offer poller needs to talk to the backend. */
data class RideOfferConfig(
    val baseUrl: String,
    val token: String,
    val offerEndpoint: String,
    val acceptEndpoint: String,
    val rejectEndpoint: String,
)

/**
 * Polls `available-ride` from inside the foreground service and owns the
 * lifecycle of the single offer the driver is currently being shown.
 *
 * This exists because the Dart-side poll only runs while the dashboard widget
 * is mounted. A driver who is online with the app swiped away — the normal
 * state for a working driver — was reachable by nothing at all. This runs in
 * the same process as the location service, so it survives exactly as long as
 * the driver's online session does.
 *
 * One offer at a time, deliberately: a notification shade with four competing
 * ride requests and no countdown visible is worse than none.
 */
class RideOfferManager(
    private val http: OkHttpClient,
    private val configProvider: () -> RideOfferConfig?,
    private val listener: Listener,
) {

    interface Listener {
        fun onOfferReceived(offer: RideOffer)
        /** [reason] is one of: expired, taken, accepted, declined, stopped. */
        fun onOfferCleared(rideId: String, reason: String)
        fun onActionResult(action: String, rideId: String, success: Boolean, code: Int, message: String?)
        fun onAuthRevoked()
    }

    companion object {
        private const val TAG = "RideOfferManager"

        /** How often the backend is asked for work. Matches the old Dart timer. */
        const val POLL_INTERVAL_MS = 8_000L

        /** How long a driver gets to answer. Matches the in-app countdown. */
        const val OFFER_TTL_MS = 60_000L

        // Re-offering a trip the driver just turned down, seconds later, is the
        // fastest way to make them turn the app off. Both windows are local
        // only — the backend remains free to route the ride elsewhere.
        private const val SUPPRESS_AFTER_DECLINE_MS = 5 * 60_000L
        private const val SUPPRESS_AFTER_EXPIRY_MS = 2 * 60_000L

        private val JSON = "application/json".toMediaType()
    }

    private val enabled = AtomicBoolean(false)
    private val paused = AtomicBoolean(false)
    private var pollJob: Job? = null

    /** rideId -> wall clock after which the ride may be offered again. */
    private val suppressed = ConcurrentHashMap<String, Long>()

    @Volatile
    private var currentOffer: RideOffer? = null

    fun current(): RideOffer? = currentOffer

    fun isRunning(): Boolean = enabled.get()

    // -------------------------------------------------------------------------
    // Lifecycle
    // -------------------------------------------------------------------------

    fun start(scope: CoroutineScope) {
        if (enabled.getAndSet(true)) {
            Log.d(TAG, "start: already polling")
            return
        }
        Log.d(TAG, "start: polling for ride offers every " + POLL_INTERVAL_MS + "ms")

        pollJob?.cancel()
        pollJob = scope.launch(Dispatchers.IO) {
            // Ask immediately — a driver who has just gone online should not
            // wait a full interval to find the trip that is already waiting.
            while (enabled.get()) {
                try {
                    tick()
                } catch (e: Exception) {
                    Log.w(TAG, "Poll tick failed: " + e.message)
                }
                delay(POLL_INTERVAL_MS)
            }
        }
    }

    fun stop() {
        if (!enabled.getAndSet(false)) return
        Log.d(TAG, "stop")
        pollJob?.cancel()
        pollJob = null
        clearOffer("stopped")
        suppressed.clear()
        paused.set(false)
    }

    /**
     * Pauses offering while the driver already has a trip. The poll loop keeps
     * running so that finishing a trip resumes offers without a restart.
     */
    fun setPaused(value: Boolean) {
        if (paused.getAndSet(value) == value) return
        Log.d(TAG, "setPaused: " + value)
        if (value) clearOffer("paused")
    }

    // -------------------------------------------------------------------------
    // Poll
    // -------------------------------------------------------------------------

    private suspend fun tick() {
        if (!enabled.get() || paused.get()) return

        val existing = currentOffer
        if (existing != null && existing.isExpired(OFFER_TTL_MS)) {
            // Timed out with no answer. Treated as a soft decline: the offer goes
            // away and the ride is held back briefly so the next tick does not
            // immediately re-raise the same one.
            suppress(existing.id, SUPPRESS_AFTER_EXPIRY_MS)
            clearOffer("expired")
        }

        val available = fetchAvailable() ?: return
        pruneSuppressions()

        val held = currentOffer
        if (held != null) {
            // Still ours? If the backend has handed it to another driver it
            // drops out of the list, and leaving a dead request ringing on the
            // driver's phone is worse than saying nothing.
            if (available.none { it.id == held.id }) {
                clearOffer("taken")
            }
            return
        }

        val next = available.firstOrNull { !isSuppressed(it.id) } ?: return
        currentOffer = next
        Log.d(TAG, "New ride offer: " + next.id)
        listener.onOfferReceived(next)
    }

    private fun fetchAvailable(): List<RideOffer>? {
        val config = configProvider() ?: return null
        val url = config.baseUrl.trimEnd('/') + config.offerEndpoint

        return try {
            val request = Request.Builder()
                .url(url)
                .get()
                .addHeader("Authorization", "Bearer " + config.token)
                .addHeader("Accept", "application/json")
                .build()

            http.newCall(request).execute().use { response ->
                if (response.code == 401) {
                    Log.w(TAG, "Offer poll rejected (401)")
                    listener.onAuthRevoked()
                    return null
                }
                if (!response.isSuccessful) {
                    Log.w(TAG, "Offer poll failed: code=" + response.code)
                    return null
                }
                parseOffers(response.body?.string())
            }
        } catch (e: Exception) {
            Log.w(TAG, "Offer poll error: " + e.message)
            null
        }
    }

    private fun parseOffers(body: String?): List<RideOffer> {
        if (body.isNullOrBlank()) return emptyList()
        return try {
            val data = JSONObject(body).opt("data")
            val array = when (data) {
                is JSONArray -> data
                // A single object is accepted too: the endpoint currently returns
                // a list, but the Dart client already tolerates both shapes and
                // divergence here would be a silent no-offers bug.
                is JSONObject -> JSONArray().put(data)
                else -> return emptyList()
            }
            (0 until array.length())
                .mapNotNull { array.optJSONObject(it) }
                .mapNotNull { RideOffer.fromJson(it) }
        } catch (e: Exception) {
            Log.w(TAG, "Offer parse error: " + e.message)
            emptyList()
        }
    }

    // -------------------------------------------------------------------------
    // Actions
    // -------------------------------------------------------------------------

    /**
     * Accepts on the driver's behalf, straight from the service.
     *
     * Run natively rather than handed to Flutter because the accept must fire
     * the moment the driver taps, not after a cold Flutter engine has booted —
     * several seconds during which the trip goes to somebody else.
     */
    suspend fun accept(rideId: String): Boolean = submit("accept", rideId)

    suspend fun reject(rideId: String): Boolean {
        // Held back locally whether or not the call succeeds: the driver has
        // said no, and a failed API call is no reason to ask them again in eight
        // seconds.
        suppress(rideId, SUPPRESS_AFTER_DECLINE_MS)
        return submit("reject", rideId)
    }

    private suspend fun submit(action: String, rideId: String): Boolean =
        withContext(Dispatchers.IO) {
            val config = configProvider()
            if (config == null) {
                Log.w(TAG, action + " skipped: no session config")
                listener.onActionResult(action, rideId, false, 0, "Session not ready")
                return@withContext false
            }

            val path = if (action == "accept") config.acceptEndpoint else config.rejectEndpoint
            val url = config.baseUrl.trimEnd('/') + path
            val payload = JSONObject().put("rideId", rideId).toString()

            try {
                val request = Request.Builder()
                    .url(url)
                    .post(payload.toRequestBody(JSON))
                    .addHeader("Authorization", "Bearer " + config.token)
                    .addHeader("Content-Type", "application/json")
                    .addHeader("Accept", "application/json")
                    .build()

                http.newCall(request).execute().use { response ->
                    val code = response.code
                    val success = response.isSuccessful
                    val message = if (success) null else readMessage(response.body?.string())

                    Log.d(TAG, action + " " + rideId + ": code=" + code)

                    if (currentOffer?.id == rideId) {
                        clearOffer(if (action == "accept") "accepted" else "declined")
                    }
                    if (success && action == "accept") setPaused(true)
                    if (code == 401) listener.onAuthRevoked()

                    listener.onActionResult(action, rideId, success, code, message)
                    success
                }
            } catch (e: Exception) {
                Log.e(TAG, action + " failed", e)
                if (currentOffer?.id == rideId && action == "reject") clearOffer("declined")
                listener.onActionResult(action, rideId, false, 0, e.message)
                false
            }
        }

    private fun readMessage(body: String?): String? = try {
        if (body.isNullOrBlank()) null
        else JSONObject(body).optString("message").takeIf { it.isNotBlank() }
    } catch (_: Exception) {
        null
    }

    // -------------------------------------------------------------------------
    // Offer state
    // -------------------------------------------------------------------------

    /**
     * Drops an offer the app has already resolved through its own API call —
     * the in-app dialog's Accept and Decline.
     *
     * No request is made here on purpose: the offer state has to follow what
     * the driver did, but issuing a second accept or decline for the same ride
     * would be the backend's problem to untangle.
     */
    fun dismiss(rideId: String, suppressMs: Long = SUPPRESS_AFTER_DECLINE_MS) {
        if (rideId.isBlank()) return
        suppress(rideId, suppressMs)
        if (currentOffer?.id == rideId) clearOffer("dismissed")
    }

    /** Drops the held offer, if any, and tells the listener why. */
    fun clearOffer(reason: String) {
        val cleared = currentOffer ?: return
        currentOffer = null
        Log.d(TAG, "Offer " + cleared.id + " cleared: " + reason)
        listener.onOfferCleared(cleared.id, reason)
    }

    private fun suppress(rideId: String, durationMs: Long) {
        suppressed[rideId] = System.currentTimeMillis() + durationMs
    }

    private fun isSuppressed(rideId: String): Boolean {
        val until = suppressed[rideId] ?: return false
        if (System.currentTimeMillis() >= until) {
            suppressed.remove(rideId)
            return false
        }
        return true
    }

    private fun pruneSuppressions() {
        val now = System.currentTimeMillis()
        suppressed.entries.removeAll { it.value <= now }
    }
}

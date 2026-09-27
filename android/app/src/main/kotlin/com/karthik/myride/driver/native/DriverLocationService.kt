package com.karthik.myride.driver.native

import android.content.Context
import android.content.Intent
import android.location.Location
import android.os.Binder
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import androidx.lifecycle.LifecycleService
import kotlinx.coroutines.*
import okhttp3.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * DriverLocationService — foreground service for ride-hailing driver location tracking.
 *
 * Responsibilities:
 * 1. Stream GPS via DriverLocationManager (FusedLocationProvider, restart watchdog).
 * 2. Push location to backend via POST /api/driver/location on a configurable interval.
 * 3. Write a heartbeat timestamp every 60s for the watchdog worker to verify.
 * 4. Survive process death: auth token + base URL persisted in SharedPreferences.
 * 5. Emit status events to Flutter via EventChannel callback.
 * 6. Expose MethodChannel surface: startTracking / stopTracking / setToken / setBaseUrl.
 *
 * Flutter side sets _nativeLocationServiceActive = true before calling startTracking,
 * which disables the Dart-side 12s polling timer.
 */
class DriverLocationService : LifecycleService() {

    inner class LocalBinder : Binder() {
        fun getService(): DriverLocationService = this@DriverLocationService
    }

    private val binder = LocalBinder()

    // ── Coroutines ────────────────────────────────────────────────────────────
    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var locationJob: Job? = null
    private var heartbeatJob: Job? = null
    private var watchdogJob: Job? = null
    private var pushTickerJob: Job? = null

    // ── Components ────────────────────────────────────────────────────────────
    private lateinit var locationManager: DriverLocationManager
    private lateinit var notificationHelper: DriverNotificationHelper
    private lateinit var alertPlayer: RideAlertPlayer

    // ── State ─────────────────────────────────────────────────────────────────
    private val isOnline = AtomicBoolean(false)
    private val foregroundStarted = AtomicBoolean(false)
    private val stopping = AtomicBoolean(false)

    private var lastLat: Double? = null
    private var lastLng: Double? = null

    // Two clocks, deliberately separate. Conflating them meant subtracting a
    // processing-time value from a fix timestamp: different quantities, and the
    // result goes negative whenever a fix is older than the last moment we
    // processed one — which clamped elapsed time to 1ms and made the implied
    // speed enormous, silently rejecting nearly everything.

    /** Wall clock of the last accepted update. Only the stall watchdog reads this. */
    private var lastUpdateReceivedMs: Long = 0L

    /** [Location.time] of the last accepted fix. Only the speed filter reads this. */
    private var lastFixTimeMs: Long = 0L

    // ── Config (persisted) ────────────────────────────────────────────────────
    // @Volatile: these are written on the main thread (setAuthToken / setBaseUrl /
    // onStartCommand) and read from Dispatchers.IO (pushLocation). Without a
    // happens-before edge the push coroutine can keep using a stale credential
    // indefinitely after the app has updated it.
    @Volatile private var authToken: String? = null
    @Volatile private var baseUrl: String? = null
    @Volatile private var locationEndpoint: String = DEFAULT_LOCATION_ENDPOINT
    @Volatile private var offerEndpoint: String = DEFAULT_OFFER_ENDPOINT
    @Volatile private var acceptEndpoint: String = DEFAULT_ACCEPT_ENDPOINT
    @Volatile private var rejectEndpoint: String = DEFAULT_REJECT_ENDPOINT

    // ── Ride offers ───────────────────────────────────────────────────────────
    private lateinit var offerManager: RideOfferManager

    /**
     * Whether the Flutter UI is currently on screen.
     *
     * Drives the one behavioural difference between the two cases the driver
     * actually experiences: app open, and app not open. In the foreground the
     * offer is handed to Flutter and the existing in-app dialog answers it; in
     * the background it becomes a heads-up notification. Posting both would ring
     * twice for one trip.
     */
    private val appInForeground = AtomicBoolean(false)

    /** True while the driver has a trip, which suspends new offers. */
    private val onTrip = AtomicBoolean(false)

    /**
     * The notification action a driver tapped before Flutter was alive to hear
     * about it — the cold-start case, which is the normal one for Accept.
     * Drained by the app through `consumePendingRideAction`.
     */
    @Volatile private var pendingRideAction: MutableMap<String, Any?>? = null

    private var offerCountdownJob: Job? = null
    @Volatile private var lastPushedAtMs: Long = 0L


    // ── Event channel ─────────────────────────────────────────────────────────
    private var eventCallback: ((Map<String, Any?>) -> Unit)? = null
    private var lastEvent: Map<String, Any?>? = null

    private val mainHandler = Handler(Looper.getMainLooper())

    // ── HTTP ──────────────────────────────────────────────────────────────────
    private val httpClient = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(10, TimeUnit.SECONDS)
        .writeTimeout(10, TimeUnit.SECONDS)
        .build()

    // ── Prefs ─────────────────────────────────────────────────────────────────
    private lateinit var prefs: android.content.SharedPreferences

    companion object {
        private const val TAG = "DriverLocationService"

        // SharedPreferences keys
        const val PREFS_NAME = "driver_location_prefs"
        private const val PREF_AUTH_TOKEN = "authToken"
        private const val PREF_BASE_URL = "baseUrl"
        // Public: RideActionReceiver reads this to decide whether there is a
        // live session to hand a decline to.
        const val PREF_IS_ONLINE = "isOnline"
        const val PREF_LAST_HEARTBEAT = "lastHeartbeat"
        private const val PREF_LOCATION_ENDPOINT = "locationEndpoint"
        private const val PREF_OFFER_ENDPOINT = "offerEndpoint"
        private const val PREF_ACCEPT_ENDPOINT = "acceptEndpoint"
        private const val PREF_REJECT_ENDPOINT = "rejectEndpoint"
        private const val PREF_ON_TRIP = "onTrip"

        /** Location samples that failed to send, as a JSON array. */
        private const val PREF_PENDING_PUSHES = "pendingPushes"

        /**
         * How many failed samples are kept.
         *
         * At one push per 30s this is ~25 minutes of backlog — long enough to
         * ride out a tunnel or a dead-zone, short enough that the prefs entry
         * stays small and a returning driver does not dump an hour of stale
         * positions at the server. Oldest are dropped first: recent positions
         * matter more than complete ones.
         */
        private const val MAX_PENDING_PUSHES = 50

        private const val DEFAULT_LOCATION_ENDPOINT = "/api/drivers/update-location"
        private const val DEFAULT_OFFER_ENDPOINT = "/api/drivers/available-ride"
        private const val DEFAULT_ACCEPT_ENDPOINT = "/api/rides/accept"
        private const val DEFAULT_REJECT_ENDPOINT = "/api/rides/reject"

        const val RIDE_ACTION_ACCEPT = "accept"
        const val RIDE_ACTION_REJECT = "reject"
        private const val EXTRA_RIDE_ACTION = "rideAction"
        private const val EXTRA_RIDE_ID = "rideId"

        // EventChannel: session could not run, and the driver must act.
        private const val ABORT_EVENT = "session_aborted"
        const val ABORT_INVALID_CONFIG = "invalid_config"
        const val ABORT_FOREGROUND_DENIED = "foreground_denied"
        const val ABORT_LOCATION_PERMISSION = "location_permission"

        // Intent actions
        private const val ACTION_START = "START_TRACKING"
        private const val ACTION_STOP = "STOP_TRACKING"
        private const val ACTION_CLEAR_SESSION = "CLEAR_SESSION"
        private const val ACTION_RESTORE_BOOT = "RESTORE_AFTER_BOOT"
        private const val ACTION_RESTORE_WATCHDOG = "RESTORE_WATCHDOG"
        private const val ACTION_RIDE_ACTION = "RIDE_ACTION"

        // Intervals
        private const val LOCATION_PUSH_INTERVAL_MS = 30_000L   // matches old Dart timer
        private const val HEARTBEAT_INTERVAL_MS = 60_000L
        private const val WATCHDOG_CHECK_INTERVAL_MS = 30_000L
        private const val LOCATION_STALL_THRESHOLD_MS = 30_000L

        // Notification
        private const val NOTIFICATION_ID = 3001

        // Location quality filters
        private const val MAX_ACCURACY_M = 40.0
        private const val MAX_SPEED_MPS = 60.0   // ~216 km/h

        fun startService(
            context: Context,
            token: String,
            baseUrl: String,
            endpoint: String = DEFAULT_LOCATION_ENDPOINT,
            offerEndpoint: String = DEFAULT_OFFER_ENDPOINT,
            acceptEndpoint: String = DEFAULT_ACCEPT_ENDPOINT,
            rejectEndpoint: String = DEFAULT_REJECT_ENDPOINT
        ) {
            val intent = Intent(context, DriverLocationService::class.java).apply {
                putExtra(PREF_AUTH_TOKEN, token)
                putExtra(PREF_BASE_URL, baseUrl)
                putExtra(PREF_LOCATION_ENDPOINT, endpoint)
                putExtra(PREF_OFFER_ENDPOINT, offerEndpoint)
                putExtra(PREF_ACCEPT_ENDPOINT, acceptEndpoint)
                putExtra(PREF_REJECT_ENDPOINT, rejectEndpoint)
                action = ACTION_START
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        /**
         * Route a notification-button action into the running session.
         *
         * Goes through the service rather than being performed by the caller so
         * that the credential, the endpoints and the offer state all stay in one
         * place — the receiver and the activity only know a ride id.
         */
        fun submitRideAction(context: Context, action: String, rideId: String) {
            val intent = Intent(context, DriverLocationService::class.java).apply {
                this.action = ACTION_RIDE_ACTION
                putExtra(EXTRA_RIDE_ACTION, action)
                putExtra(EXTRA_RIDE_ID, rideId)
            }
            try {
                // A live session is always in the foreground state, so this is
                // never a background-start violation. startForegroundService is
                // used anyway: if the process was killed and is being recreated,
                // it gives the service its window to call startForeground().
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (e: Exception) {
                Log.e(TAG, "submitRideAction($action) failed", e)
            }
        }

        fun stopService(context: Context) {
            val intent = Intent(context, DriverLocationService::class.java).apply {
                action = ACTION_STOP
            }
            try {
                context.startService(intent)
            } catch (e: Exception) {
                Log.e(TAG, "stopService failed", e)
            }
        }

        /**
         * Full session teardown, safe to call whether or not the service is
         * currently running and whether or not a client is bound to it.
         *
         * This is the logout path. The service keeps its own copy of the auth
         * token in [PREFS_NAME], entirely separate from the Flutter-side
         * SharedPreferences, so clearing the app's storage alone leaves a live
         * credential behind that keeps pushing location — and, because
         * [PREF_IS_ONLINE] also survives, one that the boot receiver will happily
         * resurrect after a reboot for a driver who is signed out.
         *
         * Order matters: signal a running service first so it can remove its
         * foreground notification and cancel its jobs, then cancel the watchdog
         * so nothing can restart it, then wipe the credential store.
         */
        fun clearSession(context: Context) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

            // Only poke the service if one plausibly exists. Sending an intent
            // unconditionally would *start* the service just to stop it, which
            // flashes a foreground notification for no reason.
            if (prefs.getBoolean(PREF_IS_ONLINE, false)) {
                val intent = Intent(context, DriverLocationService::class.java).apply {
                    action = ACTION_CLEAR_SESSION
                }
                try {
                    context.startService(intent)
                } catch (e: Exception) {
                    Log.e(TAG, "clearSession: could not signal running service", e)
                }
            }

            DriverWatchdogWorker.cancel(context)
            prefs.edit().clear().apply()
            Log.d(TAG, "clearSession: native session state cleared")
        }

        // ── Unbound backstops ────────────────────────────────────────────────
        //
        // The MethodChannel handlers used to be written as `driverService?.x()`
        // followed by an unconditional success, so whenever nothing was bound —
        // the normal state at cold start — the call did nothing and Dart was
        // told it had worked. These are the same kind of backstop
        // [clearSession] already had: they write the persisted copy the service
        // restores from in onCreate, so the value survives even when no
        // instance is reachable right now.

        private fun prefsOf(context: Context) =
            context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

        fun persistAuthToken(context: Context, token: String?) {
            prefsOf(context).edit().putString(PREF_AUTH_TOKEN, token).apply()
        }

        fun persistBaseUrl(context: Context, url: String?) {
            prefsOf(context).edit().putString(PREF_BASE_URL, url?.trimEnd('/')).apply()
        }

        fun persistOnTrip(context: Context, onTrip: Boolean) {
            prefsOf(context).edit().putBoolean(PREF_ON_TRIP, onTrip).apply()
        }

        /**
         * Whether a session is meant to be running, read from the persisted
         * flag rather than a live instance.
         *
         * This is the same source [DriverBootReceiver] and [RideActionReceiver]
         * already trust. It is the honest answer to "is this driver tracking?"
         * when nothing is bound — the old handler returned a flat `false`,
         * which reads as "definitely not tracking" for a service that may well
         * be running.
         */
        fun isOnlinePersisted(context: Context): Boolean =
            prefsOf(context).getBoolean(PREF_IS_ONLINE, false)

        fun isOnTripPersisted(context: Context): Boolean =
            prefsOf(context).getBoolean(PREF_ON_TRIP, false)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Lifecycle
    // ─────────────────────────────────────────────────────────────────────────

    override fun onCreate() {
        super.onCreate()
        Log.d(TAG, "onCreate")
        locationManager = DriverLocationManager(this)
        notificationHelper = DriverNotificationHelper(this)
        alertPlayer = RideAlertPlayer(this)
        prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

        // Restore persisted config (survives process death)
        authToken = prefs.getString(PREF_AUTH_TOKEN, null)
        baseUrl = prefs.getString(PREF_BASE_URL, null)?.trimEnd('/')
        locationEndpoint =
            prefs.getString(PREF_LOCATION_ENDPOINT, DEFAULT_LOCATION_ENDPOINT)
                ?: DEFAULT_LOCATION_ENDPOINT
        offerEndpoint =
            prefs.getString(PREF_OFFER_ENDPOINT, DEFAULT_OFFER_ENDPOINT)
                ?: DEFAULT_OFFER_ENDPOINT
        acceptEndpoint =
            prefs.getString(PREF_ACCEPT_ENDPOINT, DEFAULT_ACCEPT_ENDPOINT)
                ?: DEFAULT_ACCEPT_ENDPOINT
        rejectEndpoint =
            prefs.getString(PREF_REJECT_ENDPOINT, DEFAULT_REJECT_ENDPOINT)
                ?: DEFAULT_REJECT_ENDPOINT
        onTrip.set(prefs.getBoolean(PREF_ON_TRIP, false))

        offerManager = RideOfferManager(httpClient, ::currentOfferConfig, offerListener)
        offerManager.setPaused(onTrip.get())

        // NOTE: the watchdog is scheduled in startTracking(), not here.
        // Scheduling on every onCreate would silently re-register the job that
        // logout just cancelled, any time something merely creates the service.
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        super.onStartCommand(intent, flags, startId)
        Log.d(TAG, "onStartCommand action=${intent?.action}")

        // NOTE: ensureForeground() is deliberately NOT called here any more.
        // Promoting before dispatching meant STOP_TRACKING, CLEAR_SESSION, and
        // every restore that was about to fail all posted a "You are Online"
        // notification first. Each branch below promotes only if it is actually
        // going to run a session.
        when (intent?.action) {
            ACTION_STOP -> {
                stopTracking()
                return START_NOT_STICKY
            }
            ACTION_CLEAR_SESSION -> {
                tearDownSession("clear-session command")
                return START_NOT_STICKY
            }
            ACTION_START -> {
                // An explicit start always carries the freshest config the app has.
                applyConfigFromIntent(intent, allowOverwrite = true)
                if (!beginSession("start command")) return START_NOT_STICKY
            }
            ACTION_RIDE_ACTION -> {
                // This arrives through startForegroundService, so either we
                // enter the foreground state or we stop — leaving the obligation
                // unmet is what the system answers with
                // ForegroundServiceDidNotStartInTimeException. Settle that
                // first: the accept below is a network call that can easily
                // outlast the window the system allows.
                if (prefs.getBoolean(PREF_IS_ONLINE, false) && hasValidConfig()) {
                    // force: the service is normally already foreground here, and
                    // a refresh does not discharge a *new* start's obligation.
                    ensureForeground(force = true)
                    handleRideActionIntent(intent)
                } else {
                    tearDownSession("ride action for a driver who is not online")
                }
                // Never START_STICKY: this intent is a one-shot command, and
                // having the system redeliver it after a kill would accept or
                // decline a trip the driver has long since moved past.
                return START_NOT_STICKY
            }
            ACTION_RESTORE_BOOT, ACTION_RESTORE_WATCHDOG -> {
                Log.d(TAG, "Restore intent received — validating before resuming")
                // A restore intent carries a snapshot of the config read when the
                // trigger fired, which may be seconds or minutes old by the time
                // it is delivered. If a session is already live it necessarily has
                // config at least as fresh, so the snapshot must not clobber it.
                applyConfigFromIntent(intent, allowOverwrite = !isOnline.get())
                if (!prefs.getBoolean(PREF_IS_ONLINE, false)) {
                    // The trigger fired against state that has since changed. A
                    // bare stopSelf() here used to leave the foreground
                    // notification up for a session that never began — and did
                    // nothing at all while a client was bound.
                    tearDownSession("restore for a driver who is not online")
                    return START_NOT_STICKY
                }
                if (!beginSession("restore")) return START_NOT_STICKY
            }
            else -> {
                // START_STICKY null-intent redelivery after a process kill. There
                // are no extras to consume; config was restored from prefs in
                // onCreate.
                if (!prefs.getBoolean(PREF_IS_ONLINE, false)) {
                    tearDownSession("redelivery for a driver who is not online")
                    return START_NOT_STICKY
                }
                if (!beginSession("sticky redelivery")) return START_NOT_STICKY
            }
        }

        return START_STICKY
    }

    /**
     * Bring the service up for a session.
     *
     * Order is deliberate: confirm we can actually do the job, then enter the
     * foreground state, only then start the jobs.
     *
     * Returns false if the service cannot legally or usefully run, in which case
     * it has already torn itself down and the caller must return a non-sticky
     * result. Never leaves the service running-but-useless.
     */
    private fun beginSession(reason: String): Boolean {
        if (!hasValidConfig()) {
            Log.e(
                TAG,
                "$reason: refusing to start — incomplete session config " +
                    "(token=${describePresence(authToken)}, " +
                    "baseUrl=${describePresence(baseUrl)})"
            )
            tearDownSession("$reason: incomplete session config", ABORT_INVALID_CONFIG)
            return false
        }

        if (!ensureForeground()) {
            // We cannot hold foreground status — e.g. location permission was
            // revoked, which makes a "location"-type foreground service illegal
            // on API 34+. Running the jobs anyway would burn GPS for a service
            // the system is about to kill, and would leave the
            // startForegroundService obligation unmet, which crashes the app.
            tearDownSession(
                "$reason: could not enter foreground state",
                ABORT_FOREGROUND_DENIED
            )
            return false
        }

        startTracking()
        return true
    }

    /** Describes presence without ever logging the credential itself. */
    private fun describePresence(value: String?) =
        if (value.isNullOrBlank()) "missing" else "present"

    /**
     * Whether we hold everything needed to actually push a location.
     *
     * Validates the in-memory fields, because those are what [pushLocation]
     * reads — checking prefs instead would validate something the push path
     * never consults. Prefs are compared only to surface a divergence, which
     * would mean a bug in one of the write paths.
     */
    private fun hasValidConfig(): Boolean {
        val token = authToken
        val url = baseUrl

        if (token != prefs.getString(PREF_AUTH_TOKEN, null) ||
            url != prefs.getString(PREF_BASE_URL, null)
        ) {
            Log.w(TAG, "Config divergence between in-memory and persisted values")
        }

        return !token.isNullOrBlank() && !url.isNullOrBlank()
    }

    /**
     * Consume token / base URL / endpoint from a start intent.
     *
     * [allowOverwrite] is false for restore intents arriving at an already-live
     * session: a delayed restart command must never downgrade a running session
     * to the older credential it was built with.
     */
    private fun applyConfigFromIntent(intent: Intent?, allowOverwrite: Boolean) {
        if (intent == null) return
        if (!allowOverwrite) {
            Log.d(TAG, "Ignoring config from restore intent — session already live")
            return
        }

        val editor = prefs.edit()
        var changed = false

        intent.getStringExtra(PREF_AUTH_TOKEN)?.takeIf { it.isNotBlank() }?.let {
            authToken = it
            editor.putString(PREF_AUTH_TOKEN, it)
            changed = true
        }
        intent.getStringExtra(PREF_BASE_URL)?.takeIf { it.isNotBlank() }?.let {
            baseUrl = it.trimEnd('/')
            editor.putString(PREF_BASE_URL, baseUrl)
            changed = true
        }
        intent.getStringExtra(PREF_LOCATION_ENDPOINT)?.takeIf { it.isNotBlank() }?.let {
            locationEndpoint = it
            editor.putString(PREF_LOCATION_ENDPOINT, it)
            changed = true
        }
        intent.getStringExtra(PREF_OFFER_ENDPOINT)?.takeIf { it.isNotBlank() }?.let {
            offerEndpoint = it
            editor.putString(PREF_OFFER_ENDPOINT, it)
            changed = true
        }
        intent.getStringExtra(PREF_ACCEPT_ENDPOINT)?.takeIf { it.isNotBlank() }?.let {
            acceptEndpoint = it
            editor.putString(PREF_ACCEPT_ENDPOINT, it)
            changed = true
        }
        intent.getStringExtra(PREF_REJECT_ENDPOINT)?.takeIf { it.isNotBlank() }?.let {
            rejectEndpoint = it
            editor.putString(PREF_REJECT_ENDPOINT, it)
            changed = true
        }

        if (changed) editor.apply()
    }

    override fun onBind(intent: Intent): IBinder {
        super.onBind(intent)
        return binder
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        Log.d(TAG, "onTaskRemoved — isOnline=${isOnline.get()}")
        if (isOnline.get()) {
            // Driver is online — keep the service alive, DO NOT stop
            Log.d(TAG, "Driver online — keeping service alive through task removal")
            return
        }
        // Driver is offline — clean up the idle service
        Log.d(TAG, "Driver offline — stopping idle service")
        try { stopForeground(STOP_FOREGROUND_REMOVE) } catch (_: Exception) {}
        stopSelf()
    }

    override fun onDestroy() {
        super.onDestroy()
        Log.d(TAG, "onDestroy")
        // The MediaPlayer belongs to this service instance; nothing else would
        // ever release it if the service goes away mid-offer.
        try { alertPlayer.stop() } catch (_: Exception) {}
        cancelAllJobs()
        serviceScope.cancel()
        try { DriverWatchdogWorker.markAlive(this, false) } catch (_: Exception) {}
        try { foregroundStarted.set(false) } catch (_: Exception) {}
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Public surface (called from MethodChannel handler in MainActivity)
    // ─────────────────────────────────────────────────────────────────────────

    fun setAuthToken(token: String?) {
        authToken = token
        prefs.edit().putString(PREF_AUTH_TOKEN, token).apply()
        Log.d(TAG, "Auth token ${if (token.isNullOrBlank()) "cleared" else "updated"}")
    }

    fun setBaseUrl(url: String?) {
        baseUrl = url?.trimEnd('/')
        prefs.edit().putString(PREF_BASE_URL, baseUrl).apply()
        Log.d(TAG, "Base URL set: $baseUrl")
    }

    /**
     * Register EventChannel callback.
     * Replays last event immediately for late-joining Flutter listeners (cold-start restore).
     */
    fun setEventCallback(callback: (Map<String, Any?>) -> Unit) {
        eventCallback = callback
        lastEvent?.let { mainHandler.post { callback(it) } }
    }

    fun startTracking() {
        if (isOnline.getAndSet(true)) {
            Log.d(TAG, "startTracking: already tracking")
            return
        }
        Log.d(TAG, "startTracking: beginning location tracking")
        prefs.edit().putBoolean(PREF_IS_ONLINE, true).apply()
        // Registered here rather than in onCreate so the watchdog exists exactly
        // while a session does. ExistingPeriodicWorkPolicy.KEEP makes repeat
        // calls a no-op.
        DriverWatchdogWorker.schedule(this)
        DriverWatchdogWorker.markAlive(this, true)

        // A session is running again, so any "tracking stopped" notice the
        // watchdog left behind is now stale — including the one whose tap
        // brought the driver back here.
        notificationHelper.cancelTrackingStopped()

        startLocationStream()
        startHeartbeat()
        startLocationWatchdog()
        startPushTicker()
        offerManager.start(serviceScope)
        startOfferCountdown()

        emit(mapOf("type" to "status", "online" to true, "offerPolling" to true))
    }

    fun stopTracking() {
        if (!stopping.compareAndSet(false, true)) {
            Log.w(TAG, "stopTracking: already stopping")
            return
        }
        Log.d(TAG, "stopTracking: stopping location tracking")

        isOnline.set(false)
        prefs.edit()
            .putBoolean(PREF_IS_ONLINE, false)
            .remove(PREF_AUTH_TOKEN)
            .remove(PREF_BASE_URL)
            .remove(PREF_LOCATION_ENDPOINT)
            .remove(PREF_OFFER_ENDPOINT)
            .remove(PREF_ACCEPT_ENDPOINT)
            .remove(PREF_REJECT_ENDPOINT)
            .remove(PREF_ON_TRIP)
            .apply()

        // Going offline must take the ride offer with it. A live-looking request
        // left ringing after the driver has clocked off is the one failure that
        // costs them money if they answer it.
        offerManager.stop()
        offerCountdownJob?.cancel()
        offerCountdownJob = null
        onTrip.set(false)
        alertPlayer.stop()
        notificationHelper.cancelRideOffer()

        // Clearing prefs alone is not enough. A bound client keeps this service
        // instance alive past stopSelf(), so the in-memory credential would
        // otherwise survive and be reused by any path that resumes tracking
        // without supplying a fresh one.
        authToken = null
        baseUrl = null
        locationEndpoint = DEFAULT_LOCATION_ENDPOINT

        cancelAllJobs()
        DriverWatchdogWorker.markAlive(this, false)

        emit(mapOf("type" to "status", "online" to false))

        try { stopForeground(STOP_FOREGROUND_REMOVE) } catch (_: Exception) {}
        foregroundStarted.set(false)
        stopping.set(false)
        stopSelf()
    }

    /**
     * Complete session teardown: stop tracking, cancel the watchdog so nothing
     * can restart us, and wipe the native credential store.
     *
     * Used on logout and whenever the backend rejects our credential. Distinct
     * from [stopTracking], which is the ordinary go-offline path and leaves the
     * watchdog registration in place.
     *
     * [abortCode] marks the teardown as a *failure* rather than a deliberate
     * stop. Without it the app cannot tell "the driver went offline" from "the
     * session could not run", because both otherwise emit the same
     * status/online:false. Pass null for intentional stops (logout, clear
     * session); pass a code for anything the driver needs to act on.
     */
    fun tearDownSession(reason: String, abortCode: String? = null) {
        Log.w(TAG, "tearDownSession: $reason")
        stopTracking()
        DriverWatchdogWorker.cancel(applicationContext)
        prefs.edit().clear().apply()

        if (abortCode != null) {
            // Emitted last so it becomes lastEvent and is replayed to a Flutter
            // listener that attaches after the fact — the cold-start case, where
            // nothing was bound at the moment the session failed.
            emit(mapOf("type" to ABORT_EVENT, "reason" to abortCode, "detail" to reason))
        }
    }

    fun isTracking(): Boolean = isOnline.get()

    fun getLastLocation(): Pair<Double, Double>? {
        val lat = lastLat ?: return null
        val lng = lastLng ?: return null
        return Pair(lat, lng)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Ride offers
    // ─────────────────────────────────────────────────────────────────────────

    private fun currentOfferConfig(): RideOfferConfig? {
        val token = authToken?.takeIf { it.isNotBlank() } ?: return null
        val base = baseUrl?.takeIf { it.isNotBlank() } ?: return null
        return RideOfferConfig(
            baseUrl = base,
            token = token,
            offerEndpoint = offerEndpoint,
            acceptEndpoint = acceptEndpoint,
            rejectEndpoint = rejectEndpoint,
        )
    }

    private val offerListener = object : RideOfferManager.Listener {

        override fun onOfferReceived(offer: RideOffer) {
            // Flutter always hears about the offer. Whether the *notification*
            // fires depends on where the driver is looking: in-app, the existing
            // dialog owns the interaction; anywhere else, this notification is
            // the only thing that can reach them.
            emit(mapOf<String, Any?>("type" to "ride_offer") + offer.toEventMap())

            // Rings either way. In the foreground there is no notification to
            // carry a sound, which used to leave the driver looking at their
            // phone as the only one with no audible warning.
            alertPlayer.start()

            if (appInForeground.get()) {
                Log.d(TAG, "Offer ${offer.id} handed to the foreground UI")
            } else {
                postOfferNotification(offer)
            }
            refreshOngoingNotification()
        }

        override fun onOfferCleared(rideId: String, reason: String) {
            // The single funnel for every ending an offer can have — expired,
            // taken, accepted, declined, dismissed, paused, stopped — so it is
            // the one place the ringing has to be guaranteed to end.
            alertPlayer.stop()
            notificationHelper.cancelRideOffer()
            emit(mapOf("type" to "ride_offer_cleared", "rideId" to rideId, "reason" to reason))
            refreshOngoingNotification()
        }

        override fun onActionResult(
            action: String,
            rideId: String,
            success: Boolean,
            code: Int,
            message: String?,
        ) {
            val event = mapOf(
                "type" to "ride_action_result",
                "action" to action,
                "rideId" to rideId,
                "success" to success,
                "code" to code,
                "message" to message,
            )

            // Held for the app to collect as well as emitted. On the Accept path
            // the activity is usually still starting when this lands, so there
            // is nothing listening on the EventChannel yet — without the cached
            // copy the driver would arrive in an app that has no idea they just
            // took a trip.
            pendingRideAction = event.toMutableMap()
            emit(event)

            if (success && action == RIDE_ACTION_ACCEPT) setOnTrip(true)
            refreshOngoingNotification()
        }

        override fun onAuthRevoked() {
            emit(mapOf("type" to "auth_revoked", "code" to 401))
            mainHandler.post { tearDownSession("server rejected credential (401) on ride poll") }
        }
    }

    /**
     * Re-posts the offer notification once a second so its countdown is visible.
     *
     * Android has no way to say "show a deadline" on a notification other than
     * re-posting it, and a ride request with no visible clock is one a driver
     * cannot judge. setOnlyAlertOnce is false on the offer, but re-posting the
     * same id does not re-alert once it has been shown.
     */
    private fun startOfferCountdown() {
        offerCountdownJob?.cancel()
        offerCountdownJob = serviceScope.launch {
            while (isOnline.get()) {
                delay(1_000L)
                if (appInForeground.get()) continue
                val offer = offerManager.current() ?: continue
                if (offer.secondsRemaining(RideOfferManager.OFFER_TTL_MS) <= 0) continue
                postOfferNotification(offer)
            }
        }
    }

    /** Called from the activity as the Flutter UI comes and goes. */
    fun setAppForeground(value: Boolean) {
        if (appInForeground.getAndSet(value) == value) return
        Log.d(TAG, "App foreground: $value")

        val offer = offerManager.current() ?: return
        if (value) {
            // The driver is looking at the app now; the dialog takes over.
            notificationHelper.cancelRideOffer()
        } else {
            // They left mid-offer. Re-raise it so the request does not vanish
            // with the app it was displayed in.
            if (offer.secondsRemaining(RideOfferManager.OFFER_TTL_MS) > 0) {
                postOfferNotification(offer)
            }
        }
    }

    /**
     * Single place that renders an offer to the shade, so the countdown and the
     * TTL it is drawn against can never drift apart between call sites.
     */
    private fun postOfferNotification(offer: RideOffer) {
        notificationHelper.showRideOffer(
            offer,
            offer.secondsRemaining(RideOfferManager.OFFER_TTL_MS),
            (RideOfferManager.OFFER_TTL_MS / 1000L).toInt()
        )
    }

    /** Suspends offers while a trip is under way, and survives process death. */
    fun setOnTrip(value: Boolean) {
        if (onTrip.getAndSet(value) == value) return
        Log.d(TAG, "On trip: $value")
        prefs.edit().putBoolean(PREF_ON_TRIP, value).apply()
        offerManager.setPaused(value)
        refreshOngoingNotification()
    }

    fun isOnTrip(): Boolean = onTrip.get()

    /** Accept or decline, on behalf of a notification tap. */
    fun submitRideAction(action: String, rideId: String) {
        if (rideId.isBlank()) return
        // Stop the moment the driver answers, not when the network call comes
        // back. accept/reject post to the backend first and only clear the offer
        // afterwards, which would leave the alert ringing for the whole round
        // trip — the same reason the Decline receiver cancels its notification
        // before doing any work.
        alertPlayer.stop()
        serviceScope.launch {
            when (action) {
                RIDE_ACTION_ACCEPT -> offerManager.accept(rideId)
                RIDE_ACTION_REJECT -> offerManager.reject(rideId)
                else -> Log.w(TAG, "Unknown ride action: $action")
            }
        }
    }

    /**
     * Drop an offer the app resolved itself, so the notification and the native
     * poller follow the in-app dialog instead of re-raising a ride the driver
     * has already answered.
     */
    fun dismissOffer(rideId: String) {
        if (rideId.isBlank()) return
        alertPlayer.stop()
        offerManager.dismiss(rideId)
    }

    private fun handleRideActionIntent(intent: Intent?) {
        val action = intent?.getStringExtra(EXTRA_RIDE_ACTION) ?: return
        val rideId = intent.getStringExtra(EXTRA_RIDE_ID) ?: return
        submitRideAction(action, rideId)
    }

    /**
     * Hands the app the result of a notification tap it was not alive to hear,
     * and clears it — a result must be delivered exactly once, or the dashboard
     * re-navigates to a finished trip on every resume.
     */
    fun consumePendingRideAction(): Map<String, Any?>? {
        val pending = pendingRideAction
        pendingRideAction = null
        return pending
    }

    /**
     * What the ongoing notification should currently say.
     *
     * This is the fix for the notification that always read "Searching for ride
     * requests…": the text is derived from session state on every refresh
     * rather than baked in once at startForeground().
     */
    private fun describeSession(): Pair<DriverNotificationHelper.SessionState, String?> {
        if (!isOnline.get()) {
            return DriverNotificationHelper.SessionState.STARTING to null
        }
        if (onTrip.get()) {
            return DriverNotificationHelper.SessionState.ON_TRIP to null
        }

        val offer = if (::offerManager.isInitialized) offerManager.current() else null
        if (offer != null) {
            return DriverNotificationHelper.SessionState.OFFER_PENDING to offer.ongoingDetail()
        }

        if (lastLat == null) {
            return DriverNotificationHelper.SessionState.WAITING_GPS to null
        }
        return DriverNotificationHelper.SessionState.SEARCHING to null
    }

    /** Keeps the ongoing notification honest about what the session is doing. */
    private fun refreshOngoingNotification() {
        if (!isOnline.get() || !foregroundStarted.get()) return
        val (state, detail) = describeSession()
        notificationHelper.updateNotification(state, detail, lastPushedAtMs)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Internal — tracking machinery
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * Enter, or refresh, the foreground state.
     *
     * Returns false if foreground status could not be acquired. Callers must
     * treat that as fatal rather than carrying on: a service that cannot legally
     * be in the foreground has no business running location jobs, and swallowing
     * the failure is what previously left the service alive with the
     * startForegroundService obligation unmet — which the system answers by
     * killing the app with ForegroundServiceDidNotStartInTimeException.
     */
    private fun ensureForeground(force: Boolean = false): Boolean {
        if (force || foregroundStarted.compareAndSet(false, true)) {
            return try {
                // Built from live state, not a fixed "starting" string: a forced
                // refresh mid-session must not wind the notification back to
                // something the session left behind minutes ago.
                val (state, detail) = describeSession()
                startForeground(
                    NOTIFICATION_ID,
                    notificationHelper.buildNotification(state, detail, lastPushedAtMs)
                )
                foregroundStarted.set(true)
                Log.d(TAG, "startForeground called")
                true
            } catch (e: Exception) {
                Log.e(TAG, "startForeground failed — cannot run as a foreground service", e)
                foregroundStarted.set(false)
                false
            }
        }

        // Already foreground — refresh to reassure OEM process managers, and to
        // keep the text describing what the session is actually doing.
        try { refreshOngoingNotification() } catch (_: Exception) {}
        return true
    }

    private fun startLocationStream() {
        val previous = locationJob

        // A new session must not inherit the previous one's position anchor.
        // The driver may have travelled a long way while offline; comparing the
        // first new fix against where they were before would imply an
        // impossible speed and reject it — and, because a rejected fix never
        // updates the anchor, keep rejecting for hours until enough notional
        // time had elapsed to make the jump plausible.
        lastLat = null
        lastLng = null
        lastFixTimeMs = 0L
        lastUpdateReceivedMs = System.currentTimeMillis()

        locationJob = serviceScope.launch {
            // Wait for the previous collector to finish unwinding before
            // starting a new one. cancel() alone is asynchronous, so a fast
            // offline→online toggle could start this collector while the old
            // one still held collectorActive — which the manager rejects,
            // leaving the service with no collector at all (M7).
            previous?.cancelAndJoin()

            try {
                // Seed stream with last known location if available to avoid
                // watchdog immediately detecting a stall when the fused provider
                // takes time to deliver its first update.
                try {
                    val last = locationManager.getLastKnownLocation()
                    if (last != null) {
                        Log.d(TAG, "Seeding with last known location: lat=${last.latitude} lng=${last.longitude}")
                        processLocations(listOf(last))
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "Failed to seed last known location: ${e.message}")
                }

                locationManager.getLocationUpdates().collect { locations ->
                    processLocations(locations)
                }
            } catch (e: SecurityException) {
                // Below API 34 startForeground() succeeds without location
                // permission, so the failure only surfaces here. Previously this
                // logged and left the service running foreground forever,
                // holding a notification for a session that could never produce
                // a single fix. Tear down and tell the app instead.
                Log.e(TAG, "Location permission denied — aborting session", e)
                mainHandler.post {
                    tearDownSession("location permission denied", ABORT_LOCATION_PERMISSION)
                }
            } catch (e: Exception) {
                Log.e(TAG, "Location stream error", e)
                emit(mapOf("type" to "error", "message" to e.message))
            }
        }
    }

    private fun startHeartbeat() {
        heartbeatJob?.cancel()
        // Write first heartbeat immediately
        prefs.edit().putLong(PREF_LAST_HEARTBEAT, System.currentTimeMillis()).apply()

        heartbeatJob = serviceScope.launch(Dispatchers.IO) {
            while (isOnline.get()) {
                delay(HEARTBEAT_INTERVAL_MS)
                try {
                    prefs.edit().putLong(PREF_LAST_HEARTBEAT, System.currentTimeMillis()).apply()
                    Log.d(TAG, "Heartbeat written")
                } catch (e: Exception) {
                    Log.e(TAG, "Heartbeat write failed", e)
                }
            }
        }
    }

    private fun startLocationWatchdog() {
        watchdogJob?.cancel()
        watchdogJob = serviceScope.launch(Dispatchers.IO) {
            while (isOnline.get()) {
                delay(WATCHDOG_CHECK_INTERVAL_MS)
                val stall = System.currentTimeMillis() - lastUpdateReceivedMs
                if (stall > LOCATION_STALL_THRESHOLD_MS) {
                    Log.w(TAG, "Location stalled for ${stall}ms — restarting stream")
                    try {
                        locationManager.restartLocationUpdates()
                    } catch (e: SecurityException) {
                        // Permission was revoked mid-session. Retrying every 30s
                        // forever would fail silently each time; route into the
                        // same teardown the stream-start path already uses so
                        // the driver actually finds out.
                        Log.e(TAG, "Watchdog restart: location permission lost", e)
                        mainHandler.post {
                            tearDownSession(
                                "location permission lost mid-session",
                                ABORT_LOCATION_PERMISSION
                            )
                        }
                        return@launch
                    } catch (e: Exception) {
                        Log.e(TAG, "Watchdog restart failed", e)
                    }
                    // Bump the received clock to avoid the watchdog immediately
                    // triggering another restart while the provider warms up.
                    lastUpdateReceivedMs = System.currentTimeMillis()
                    // After a restart try to fetch last-known location and
                    // process it immediately to break stalls while the provider
                    // warms up. This helps on devices/OEMs where first updates
                    // can be delayed.
                    try {
                        val last = locationManager.getLastKnownLocation()
                        if (last != null) {
                            Log.d(TAG, "Watchdog fetched last known location: lat=${last.latitude} lng=${last.longitude}")
                            processLocations(listOf(last))
                        } else {
                            Log.d(TAG, "Watchdog: no last known location available")
                        }
                    } catch (e: Exception) {
                        Log.w(TAG, "Watchdog last-known read failed: ${e.message}")
                    }
                }
            }
        }
    }

    /**
     * Ticker fires an API push every LOCATION_PUSH_INTERVAL_MS regardless of
     * how frequently GPS updates arrive. This mirrors the old Dart-side 12s timer
     * but runs natively so it survives Flutter engine pause.
     */
    private fun startPushTicker() {
        pushTickerJob?.cancel()
        pushTickerJob = serviceScope.launch(Dispatchers.IO) {
            while (isOnline.get()) {
                delay(LOCATION_PUSH_INTERVAL_MS)
                val lat = lastLat ?: continue
                val lng = lastLng ?: continue
                // The fix's own timestamp, not now(): the ticker fires on its
                // own schedule and may well be resending a fix that is already
                // seconds old, which is precisely what the server needs to know.
                pushLocation(lat, lng, lastFixTimeMs)
            }
        }
    }

    private suspend fun processLocations(locations: List<Location>) {
        if (!isOnline.get()) return
        if (locations.isEmpty()) return

        val sorted = locations.sortedBy { it.time }

        for (loc in sorted) {
            val accuracy = loc.accuracy
            val isMocked = if (Build.VERSION.SDK_INT >= 31) loc.isMock
                          else @Suppress("DEPRECATION") loc.isFromMockProvider

            if (accuracy > MAX_ACCURACY_M) {
                Log.d(TAG, "Rejected: accuracy=${accuracy}m")
                continue
            }
            if (isMocked) {
                Log.w(TAG, "Mocked location rejected")
                continue
            }

            // Speed plausibility. Both sides of the elapsed-time calculation are
            // now fix timestamps; mixing loc.time with a processing-time clock
            // is what previously made this reject almost everything it saw.
            val prevLat = lastLat
            val prevLng = lastLng
            if (prevLat != null && prevLng != null) {
                val elapsedMs = loc.time - lastFixTimeMs
                if (elapsedMs <= 0L) {
                    // Same age or older than the fix we already accepted — a
                    // repeat or an out-of-order delivery. It carries nothing new
                    // and there is no meaningful speed to derive from it.
                    Log.d(TAG, "Rejected: stale fix (elapsed=${elapsedMs}ms)")
                    continue
                }
                val dist = FloatArray(1)
                Location.distanceBetween(prevLat, prevLng, loc.latitude, loc.longitude, dist)
                val speed = dist[0] / (elapsedMs / 1000.0)
                if (speed > MAX_SPEED_MPS) {
                    Log.d(TAG, "Rejected: implied speed=${speed}m/s")
                    continue
                }
            }

            val wasWaitingForFirstFix = lastLat == null

            lastLat = loc.latitude
            lastLng = loc.longitude
            lastFixTimeMs = loc.time
            lastUpdateReceivedMs = System.currentTimeMillis()

            // "Waiting for a GPS signal" has to stop saying that the moment a
            // signal arrives, or it becomes the same lie the old fixed text was.
            if (wasWaitingForFirstFix) {
                mainHandler.post { refreshOngoingNotification() }
            }

            Log.d(TAG, "Accepted location: lat=${loc.latitude} lng=${loc.longitude} acc=${accuracy}")

            // Emit live position to Flutter EventChannel
            emit(mapOf(
                "type" to "location",
                "lat" to loc.latitude,
                "lng" to loc.longitude,
                "accuracy" to accuracy.toDouble(),
                "ts" to loc.time
            ))
        }
    }

    /**
     * One location sample, as it will be sent.
     *
     * [recordedAtMs] is [Location.time] — when the GPS actually produced the
     * fix, not when we got round to sending it. Without it the server cannot
     * tell a fresh position from one that sat in a retry queue for ten minutes,
     * nor spot a gap in the trail.
     *
     * [key] is generated once, when the sample is first queued for sending, and
     * travels with it through every retry. That is what makes a retry safe: if
     * the original attempt reached the server but the response was lost, the
     * server sees the same key twice and can drop the duplicate.
     */
    private data class LocationSample(
        val lat: Double,
        val lng: Double,
        val recordedAtMs: Long,
        val key: String,
    ) {
        fun toJson(): JSONObject = JSONObject()
            .put("lat", lat)
            .put("lng", lng)
            .put("recordedAt", recordedAtMs)
            .put("key", key)

        companion object {
            fun fromJson(obj: JSONObject): LocationSample? {
                val lat = obj.optDouble("lat", Double.NaN)
                val lng = obj.optDouble("lng", Double.NaN)
                val key = obj.optString("key")
                // A sample with no key cannot be retried safely — it would be
                // indistinguishable from a fresh one if it had already landed.
                if (lat.isNaN() || lng.isNaN() || key.isBlank()) return null
                return LocationSample(
                    lat = lat,
                    lng = lng,
                    recordedAtMs = obj.optLong("recordedAt", 0L),
                    key = key,
                )
            }
        }
    }

    private fun pushLocation(lat: Double, lng: Double, recordedAtMs: Long) {
        val sample = LocationSample(
            lat = lat,
            lng = lng,
            recordedAtMs = recordedAtMs,
            key = java.util.UUID.randomUUID().toString(),
        )

        serviceScope.launch(Dispatchers.IO) {
            val token = authToken
            if (token.isNullOrBlank()) {
                Log.w(TAG, "Push skipped: missing auth token")
                emit(mapOf("type" to "push_status", "status" to "auth_missing"))
                return@launch
            }

            val base = baseUrl?.takeIf { it.isNotBlank() } ?: run {
                Log.w(TAG, "Push skipped: base URL not set")
                emit(mapOf("type" to "push_status", "status" to "config_missing"))
                return@launch
            }

            val outcome = sendSample(base, token, sample)

            when (outcome) {
                PushOutcome.SUCCESS -> {
                    lastPushedAtMs = System.currentTimeMillis()
                    mainHandler.post { refreshOngoingNotification() }
                    emit(mapOf("type" to "push_status", "status" to "success"))
                    // Only ever drained behind a fix that just succeeded, so a
                    // backlog is never replayed into a connection that is still
                    // down — the retry costs nothing when there is nothing to
                    // retry, and is not attempted at all when the link is bad.
                    drainPendingPushes(base, token)
                }

                PushOutcome.AUTH_REVOKED -> {
                    // Nothing is queued: a revoked credential will not become
                    // valid, and this session is about to end.
                    emit(mapOf("type" to "auth_revoked", "code" to 401))
                    // Hop to the main thread: tearDownSession() may destroy the
                    // service, which cancels serviceScope and would abort this
                    // very coroutine partway through.
                    mainHandler.post { tearDownSession("server rejected credential (401)") }
                }

                PushOutcome.REJECTED -> {
                    // The server understood and refused. Retrying an identical
                    // body would be refused identically, so this is dropped
                    // rather than queued.
                    emit(mapOf("type" to "push_status", "status" to "failed"))
                }

                PushOutcome.RETRYABLE -> {
                    enqueuePendingPush(sample)
                    emit(mapOf("type" to "push_status", "status" to "queued"))
                }
            }
        }
    }

    private enum class PushOutcome { SUCCESS, RETRYABLE, REJECTED, AUTH_REVOKED }

    /** Sends one sample. Never throws. */
    private fun sendSample(
        base: String,
        token: String,
        sample: LocationSample,
    ): PushOutcome {
        val url = "$base$locationEndpoint"
        // `sentAt` is deliberately outside the sample and recomputed per
        // attempt: it describes this delivery, while everything in the sample
        // describes the fix and must not change between retries.
        val body = sample.toJson()
            .put("sentAt", System.currentTimeMillis())
            .toString()

        return try {
            val request = Request.Builder()
                .url(url)
                .post(body.toRequestBody("application/json".toMediaType()))
                .addHeader("Authorization", "Bearer $token")
                .addHeader("Content-Type", "application/json")
                // Same value as the body's `key`, so a backend that dedupes on
                // a header does not need to parse the body to do it.
                .addHeader("Idempotency-Key", sample.key)
                .build()

            httpClient.newCall(request).execute().use { response ->
                val code = response.code
                Log.d(TAG, "Push ${if (response.isSuccessful) "success" else "failed"}: code=$code")

                when {
                    response.isSuccessful -> PushOutcome.SUCCESS
                    code == 401 -> PushOutcome.AUTH_REVOKED
                    // 5xx and 408/429 are the server saying "not now"; every
                    // other 4xx is it saying "not ever" for this body.
                    code >= 500 || code == 408 || code == 429 -> PushOutcome.RETRYABLE
                    else -> PushOutcome.REJECTED
                }
            }
        } catch (e: Exception) {
            // Transport-level: no route, timeout, TLS. The sample is good, the
            // link is not — exactly what the queue is for.
            Log.e(TAG, "Push exception: ${e.message}")
            PushOutcome.RETRYABLE
        }
    }

    // ── Pending push queue ────────────────────────────────────────────────────
    //
    // Persisted rather than in-memory: the process being killed is one of the
    // main reasons a push is lost in the first place, so a queue that dies with
    // it would miss the case it exists for.

    private val pendingPushLock = Any()

    private fun readPendingPushes(): MutableList<LocationSample> {
        val raw = prefs.getString(PREF_PENDING_PUSHES, null) ?: return mutableListOf()
        return try {
            val array = JSONArray(raw)
            (0 until array.length())
                .mapNotNull { array.optJSONObject(it) }
                .mapNotNull { LocationSample.fromJson(it) }
                .toMutableList()
        } catch (e: Exception) {
            Log.w(TAG, "Pending push queue unreadable, dropping it: ${e.message}")
            mutableListOf()
        }
    }

    private fun writePendingPushes(samples: List<LocationSample>) {
        val array = JSONArray()
        samples.forEach { array.put(it.toJson()) }
        prefs.edit().putString(PREF_PENDING_PUSHES, array.toString()).apply()
    }

    private fun enqueuePendingPush(sample: LocationSample) {
        synchronized(pendingPushLock) {
            val queue = readPendingPushes()
            queue.add(sample)
            // Oldest first: a driver coming out of a long dead zone should send
            // where they are now, not where they were forty minutes ago.
            while (queue.size > MAX_PENDING_PUSHES) queue.removeAt(0)
            writePendingPushes(queue)
            Log.d(TAG, "Push queued for retry (${queue.size} pending)")
        }
    }

    /**
     * Replays queued samples oldest-first, stopping at the first one that fails
     * again so the queue keeps its order and nothing is sent twice in a row
     * into a link that has just gone down again.
     */
    private fun drainPendingPushes(base: String, token: String) {
        val queue = synchronized(pendingPushLock) { readPendingPushes() }
        if (queue.isEmpty()) return

        Log.d(TAG, "Draining ${queue.size} queued push(es)")
        var sent = 0

        for (sample in queue) {
            if (!isOnline.get()) break
            val outcome = sendSample(base, token, sample)
            if (outcome == PushOutcome.RETRYABLE) break
            // SUCCESS, REJECTED and AUTH_REVOKED all mean "stop carrying this
            // one": it landed, or it never will.
            sent++
            if (outcome == PushOutcome.AUTH_REVOKED) break
        }

        if (sent == 0) return

        synchronized(pendingPushLock) {
            // Re-read rather than reusing the snapshot: the ticker may have
            // enqueued a fresh failure while this drain was in flight, and that
            // one must not be dropped.
            val current = readPendingPushes()
            val drainedKeys = queue.take(sent).map { it.key }.toSet()
            writePendingPushes(current.filterNot { drainedKeys.contains(it.key) })
        }
        Log.d(TAG, "Drained $sent queued push(es)")
    }

    private fun cancelAllJobs() {
        locationJob?.cancel(); locationJob = null
        heartbeatJob?.cancel(); heartbeatJob = null
        watchdogJob?.cancel(); watchdogJob = null
        pushTickerJob?.cancel(); pushTickerJob = null
        offerCountdownJob?.cancel(); offerCountdownJob = null
    }

    // ─────────────────────────────────────────────────────────────────────────
    // EventChannel emission
    // ─────────────────────────────────────────────────────────────────────────

    private fun emit(event: Map<String, Any?>) {
        lastEvent = event
        mainHandler.post { eventCallback?.invoke(event) }
    }
}
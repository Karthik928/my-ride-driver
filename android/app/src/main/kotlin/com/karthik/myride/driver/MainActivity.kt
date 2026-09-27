package com.karthik.myride.driver

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.IBinder
import android.util.Log
import com.karthik.myride.driver.native.DriverLocationService
import com.karthik.myride.driver.native.DriverNotificationHelper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    private companion object {
        const val TAG = "MainActivity"

        // Outcomes reported back over the MethodChannel, mirrored by
        // NativeCallOutcome in lib/services/driver_location_bridge.dart.
        //
        // These exist because the handlers below used to return success
        // unconditionally after a `driverService?.x()` that did nothing when
        // unbound — the shape clearSession was already written to avoid.

        /** Reached the live, bound service and took effect immediately. */
        const val OUTCOME_APPLIED = "applied"

        /** Nothing bound; written to the store the service restores from. */
        const val OUTCOME_PERSISTED = "persisted"

        /** Nothing bound and no backstop exists — the call did not happen. */
        const val OUTCOME_UNAVAILABLE = "unavailable"
    }

    /**
     * Accept/decline through the bound service when there is one, and through
     * the service's own intent surface when there is not.
     *
     * The static path is not a fallback invented here: it is the same one
     * [RideActionReceiver] and [handleRideNotificationIntent] already use for
     * the cold-start case, so an unbound accept is as real as a bound one.
     */
    private fun submitRideActionWithBackstop(action: String, rideId: String): String {
        if (rideId.isBlank()) return OUTCOME_UNAVAILABLE

        val service = driverService
        if (service != null) {
            service.submitRideAction(action, rideId)
            return OUTCOME_APPLIED
        }

        DriverLocationService.submitRideAction(this, action, rideId)
        bindIfRunning()
        return OUTCOME_APPLIED
    }

    private var driverService: DriverLocationService? = null
    private var eventSink: EventChannel.EventSink? = null
    private var bound = false

    /**
     * Foreground state recorded before the service connection exists.
     *
     * onResume routinely beats onServiceConnected, and a service that never
     * learns the app came to the front keeps posting ride notifications over a
     * dialog the driver is already looking at.
     */
    private var pendingForegroundState: Boolean? = null

    /**
     * What the driver tapped in the notification, held until Flutter asks.
     *
     * The Accept path almost always arrives on a cold start, so there is no
     * Dart listener yet — the tap has to wait somewhere it cannot be lost.
     */
    private var pendingNotificationAction: MutableMap<String, Any?>? = null

    private val serviceConnection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName, service: IBinder) {
            val bridged = (service as DriverLocationService.LocalBinder).getService()
            driverService = bridged
            bridged.setEventCallback { event ->
                runOnUiThread { eventSink?.success(event) }
            }
            pendingForegroundState?.let {
                bridged.setAppForeground(it)
                pendingForegroundState = null
            }
        }

        override fun onServiceDisconnected(name: ComponentName) {
            driverService = null
        }
    }

    // -------------------------------------------------------------------------
    // Lifecycle
    // -------------------------------------------------------------------------

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        bindIfRunning()
        handleRideNotificationIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // Keeps getIntent() consistent with what actually arrived, so a later
        // re-read does not resurrect the intent this activity launched with.
        setIntent(intent)
        handleRideNotificationIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        reportForeground(true)
    }

    override fun onPause() {
        super.onPause()
        reportForeground(false)
    }

    override fun onDestroy() {
        // The driver leaving the app is exactly when notifications have to take
        // over, so make sure the service is not left believing otherwise.
        driverService?.setAppForeground(false)
        if (bound) {
            try { unbindService(serviceConnection) } catch (_: Exception) {}
            bound = false
        }
        super.onDestroy()
    }

    /**
     * Binds to the session service only if one is already running.
     *
     * Deliberately without BIND_AUTO_CREATE: creating the service here would
     * start a driver session for someone who merely opened the app.
     */
    private fun bindIfRunning() {
        if (bound) return
        val prefs = getSharedPreferences(DriverLocationService.PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(DriverLocationService.PREF_IS_ONLINE, false)) return
        try {
            bound = bindService(
                Intent(this, DriverLocationService::class.java),
                serviceConnection,
                0
            )
        } catch (e: Exception) {
            Log.w(TAG, "bindIfRunning failed: " + e.message)
        }
    }

    private fun reportForeground(value: Boolean) {
        val service = driverService
        if (service != null) {
            service.setAppForeground(value)
        } else {
            pendingForegroundState = value
            bindIfRunning()
        }
    }

    // -------------------------------------------------------------------------
    // Notification taps
    // -------------------------------------------------------------------------

    /**
     * Consumes a launch intent that came from the ride offer notification.
     *
     * Accept is submitted here rather than being left to Dart because the whole
     * point of an Accept button is that it commits immediately. Waiting for a
     * cold Flutter engine to boot, restore a session and re-issue the call costs
     * several seconds, which on a live dispatch is the difference between having
     * the trip and losing it.
     */
    private fun handleRideNotificationIntent(intent: Intent?) {
        val action = intent?.getStringExtra(DriverNotificationHelper.EXTRA_RIDE_ACTION) ?: return
        val rideId = intent.getStringExtra(DriverNotificationHelper.EXTRA_RIDE_ID) ?: return
        if (rideId.isBlank()) return

        // Strip the extras so a configuration change, or any later re-read of
        // this intent, does not accept the same trip twice.
        intent.removeExtra(DriverNotificationHelper.EXTRA_RIDE_ACTION)
        intent.removeExtra(DriverNotificationHelper.EXTRA_RIDE_ID)

        Log.d(TAG, "Ride notification action: " + action + " -> " + rideId)
        pendingNotificationAction = mutableMapOf<String, Any?>(
            "action" to action,
            "rideId" to rideId,
        )

        if (action == DriverNotificationHelper.RIDE_ACTION_ACCEPT) {
            val service = driverService
            if (service != null) {
                service.submitRideAction(DriverLocationService.RIDE_ACTION_ACCEPT, rideId)
            } else {
                // Not bound yet — the common cold-start case. Route it through
                // the service's own intent surface instead of waiting.
                DriverLocationService.submitRideAction(
                    this,
                    DriverLocationService.RIDE_ACTION_ACCEPT,
                    rideId
                )
                bindIfRunning()
            }
        }
    }

    /**
     * Hands Flutter the tap and, if the network call has already come back, its
     * result. A null result means the call is still in flight and the answer
     * will arrive on the event channel as `ride_action_result`.
     */
    private fun consumeRideNotificationAction(): Map<String, Any?>? {
        val pending = pendingNotificationAction ?: return null
        pendingNotificationAction = null
        driverService?.consumePendingRideAction()?.let { pending["result"] = it }
        return pending
    }

    // -------------------------------------------------------------------------
    // Channels
    // -------------------------------------------------------------------------

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.karthik.myride.driver/location_service"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "startTracking" -> {
                    val token = call.argument<String>("token") ?: ""
                    val baseUrl = call.argument<String>("baseUrl") ?: ""
                    val locationEndpoint = call.argument<String>("locationEndpoint")
                        ?: "/api/drivers/update-location"
                    val offerEndpoint = call.argument<String>("offerEndpoint")
                        ?: "/api/drivers/available-ride"
                    val acceptEndpoint = call.argument<String>("acceptEndpoint")
                        ?: "/api/rides/accept"
                    val rejectEndpoint = call.argument<String>("rejectEndpoint")
                        ?: "/api/rides/reject"
                    DriverLocationService.startService(
                        this,
                        token,
                        baseUrl,
                        locationEndpoint,
                        offerEndpoint,
                        acceptEndpoint,
                        rejectEndpoint
                    )
                    val intent = Intent(this, DriverLocationService::class.java)
                    bound = bindService(intent, serviceConnection, Context.BIND_AUTO_CREATE)
                    // The dashboard is on screen when this runs, so seed the
                    // state rather than waiting for the next onResume.
                    pendingForegroundState = true
                    result.success(null)
                }
                "stopTracking" -> {
                    driverService?.stopTracking()
                        ?: DriverLocationService.stopService(this)
                    result.success(null)
                }
                "clearSession" -> {
                    // Two statements, deliberately NOT an elvis chain like
                    // "stopTracking" above. An elvis would make the static call
                    // an either/or, skipped whenever a binding happens to exist.
                    //
                    // The instance call is best-effort: it only exists so that a
                    // bound service tears down synchronously, with its jobs and
                    // notification gone before this returns to Dart. It is
                    // wrapped so that a failure there cannot skip the backstop
                    // below and still report success to Dart — that would be the
                    // same shape as the setToken/isTracking bug.
                    try {
                        driverService?.tearDownSession("logout")
                    } catch (e: Exception) {
                        Log.e(TAG, "clearSession: bound teardown failed", e)
                    }

                    // The backstop, and the only path that works when nothing is
                    // bound — which is exactly the state the credential leak
                    // lives in. Left unguarded on purpose: if the wipe itself
                    // fails, Dart must hear about it rather than see success.
                    DriverLocationService.clearSession(this)
                    pendingNotificationAction = null
                    result.success(null)
                }
                "setToken" -> {
                    val token = call.argument<String>("token") ?: ""
                    val service = driverService
                    if (service != null) {
                        service.setAuthToken(token)
                        result.success(OUTCOME_APPLIED)
                    } else {
                        // Persisted rather than dropped: the service reads this
                        // back in onCreate, so the new credential is the one it
                        // comes up with. It does NOT reach a service that is
                        // running-but-unbound until that service restarts,
                        // which is why this is not reported as "applied".
                        DriverLocationService.persistAuthToken(this, token)
                        result.success(OUTCOME_PERSISTED)
                    }
                }
                "setBaseUrl" -> {
                    val url = call.argument<String>("url") ?: ""
                    val service = driverService
                    if (service != null) {
                        service.setBaseUrl(url)
                        result.success(OUTCOME_APPLIED)
                    } else {
                        DriverLocationService.persistBaseUrl(this, url)
                        result.success(OUTCOME_PERSISTED)
                    }
                }
                "isTracking" -> {
                    // Falls back to the persisted flag instead of `false`. An
                    // unbound activity knows nothing about whether the service
                    // is running; answering "no" was a wrong answer, not a
                    // missing one.
                    result.success(
                        driverService?.isTracking()
                            ?: DriverLocationService.isOnlinePersisted(this)
                    )
                }
                "setOnTrip" -> {
                    val value = call.argument<Boolean>("onTrip") ?: false
                    val service = driverService
                    if (service != null) {
                        service.setOnTrip(value)
                        result.success(OUTCOME_APPLIED)
                    } else {
                        DriverLocationService.persistOnTrip(this, value)
                        result.success(OUTCOME_PERSISTED)
                    }
                }
                "isOnTrip" -> {
                    result.success(
                        driverService?.isOnTrip()
                            ?: DriverLocationService.isOnTripPersisted(this)
                    )
                }
                "acceptRide" -> {
                    val rideId = call.argument<String>("rideId") ?: ""
                    result.success(submitRideActionWithBackstop(
                        DriverLocationService.RIDE_ACTION_ACCEPT, rideId
                    ))
                }
                "rejectRide" -> {
                    val rideId = call.argument<String>("rideId") ?: ""
                    result.success(submitRideActionWithBackstop(
                        DriverLocationService.RIDE_ACTION_REJECT, rideId
                    ))
                }
                "dismissRideOffer" -> {
                    val rideId = call.argument<String>("rideId") ?: ""
                    val service = driverService
                    if (service != null) {
                        service.dismissOffer(rideId)
                        result.success(OUTCOME_APPLIED)
                    } else {
                        // The only one of these with no backstop: an offer is
                        // in-memory state on a live service, and there is
                        // nothing to persist it into. Dart is told so rather
                        // than being left believing the offer was dropped.
                        result.success(OUTCOME_UNAVAILABLE)
                    }
                }
                "consumeRideNotificationAction" -> {
                    result.success(consumeRideNotificationAction())
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.karthik.myride.driver/location_events"
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
                eventSink = sink
                driverService?.setEventCallback { event ->
                    runOnUiThread { sink.success(event) }
                }
            }

            override fun onCancel(arguments: Any?) {
                eventSink = null
            }
        })
    }
}

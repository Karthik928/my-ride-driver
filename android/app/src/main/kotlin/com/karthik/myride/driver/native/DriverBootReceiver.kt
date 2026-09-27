package com.karthik.myride.driver.native

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log

class DriverBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED &&
            intent.action != "android.intent.action.QUICKBOOT_POWERON") return

        Log.d("DriverBootReceiver", "Boot received — checking driver online state")

        val prefs = context.getSharedPreferences(DriverLocationService.PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean("isOnline", false)) {
            Log.d("DriverBootReceiver", "Driver was offline — not restarting service")
            return
        }

        Log.d("DriverBootReceiver", "Driver was online — restarting location service")
        val serviceIntent = Intent(context, DriverLocationService::class.java).apply {
            action = "RESTORE_AFTER_BOOT"
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.startForegroundService(serviceIntent)
        } else {
            context.startService(serviceIntent)
        }
    }
}
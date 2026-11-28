package com.example.cloud_and_pendrive

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.util.Log

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action
        Log.d("BootReceiver", "Received broadcast action: $action")

        val launchApp = {
            try {
                val directIntent = Intent(context, MainActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
                    addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                }
                context.startActivity(directIntent)
                Log.d("BootReceiver", "Successfully launched MainActivity directly")
            } catch (e: Exception) {
                Log.e("BootReceiver", "Direct launch failed, attempting packageManager launch intent", e)
                try {
                    val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
                    if (launchIntent != null) {
                        launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        launchIntent.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP)
                        launchIntent.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
                        context.startActivity(launchIntent)
                        Log.d("BootReceiver", "Successfully launched MainActivity via packageManager")
                    } else {
                        Log.e("BootReceiver", "Launch intent is null for package: ${context.packageName}")
                    }
                } catch (e2: Exception) {
                    Log.e("BootReceiver", "Failed to launch main activity via packageManager", e2)
                }
            }
        }

        // Trigger immediate launch
        launchApp()

        // Also trigger delayed launch after 2.5s in case Android window manager is initializing
        try {
            Handler(Looper.getMainLooper()).postDelayed({
                launchApp()
            }, 2500)
        } catch (e: Exception) {
            Log.e("BootReceiver", "Failed to schedule delayed launch", e)
        }
    }
}
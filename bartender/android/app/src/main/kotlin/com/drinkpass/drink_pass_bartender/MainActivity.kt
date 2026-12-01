package com.drinkpass.drink_pass_bartender

import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private companion object {
        var launchClaimed = false
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Bartenders scan all shift; don't let the phone dim or lock.
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { it.remove() }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.drinkpass.bartender/launch"
        ).setMethodCallHandler { call, result ->
            if (call.method == "claimReveal") {
                val firstLaunch = !launchClaimed
                launchClaimed = true
                result.success(firstLaunch)
            } else {
                result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.drinkpass.bartender/confirmation"
        ).setMethodCallHandler { call, result ->
            if (call.method == "filePath") {
                result.success(File(noBackupFilesDir, "confirmation.json").path)
            } else {
                result.notImplemented()
            }
        }
    }
}

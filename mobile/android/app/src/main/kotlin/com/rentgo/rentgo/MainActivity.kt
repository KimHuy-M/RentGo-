package com.rentgo.rentgo

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "rentgo/push").setMethodCallHandler { call, result ->
            if (call.method != "token") result.notImplemented()
            else if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                if (call.arguments != true || pending != null) result.error("permission", "Enable notifications in Settings", null)
                else {
                    pending = result
                    requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 713)
                }
            } else token(result)
        }
    }
    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, permissions, grants)
        if (code != 713) return
        val result = pending ?: return
        pending = null
        if (grants.firstOrNull() == PackageManager.PERMISSION_GRANTED) token(result)
        else result.error("permission", "Notifications were not allowed", null)
    }
    private fun token(result: MethodChannel.Result) {
        if (FirebaseApp.initializeApp(this) == null) {
            result.error("config", "Missing Firebase app configuration", null)
            return
        }
        FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
            if (task.isSuccessful) result.success("fcm:" + task.result)
            else result.error("registration", "Cannot register this Android device", null)
        }
    }
}

package com.perol.pixez

import android.animation.ValueAnimator
import android.app.ActivityManager
import android.net.ConnectivityManager
import android.net.Network
import io.flutter.plugin.common.EventChannel
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.os.Build
import android.os.Bundle
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    private var imageNetwork: ConnectivityManager.NetworkCallback? = null

    private fun stopNetworkListener() {
        imageNetwork?.let { getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(it) }
        imageNetwork = null
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        stopNetworkListener()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "com.perol.pixez/image-network")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
                    stopNetworkListener()
                    val callback = object : ConnectivityManager.NetworkCallback() {
                        override fun onAvailable(network: Network) {
                            runOnUiThread { if (imageNetwork === this) events.success(true) }
                        }
                    }
                    getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(callback)
                    imageNetwork = callback
                }

                override fun onCancel(arguments: Any?) = stopNetworkListener()
            })
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.perol.pixez/viewer")
            .setMethodCallHandler { call, result ->
                if (call.method != "immersive") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val bars = WindowInsetsCompat.Type.systemBars()
                val controller = WindowCompat.getInsetsController(window, window.decorView)
                if (call.arguments == true) {
                    controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                    controller.hide(bars)
                } else {
                    controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_DEFAULT
                    controller.show(bars)
                }
                result.success(null)
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.perol.pixez/monet")
            .setMethodCallHandler { call, result ->
                if (call.method != "surfaces") {
                    result.notImplemented()
                } else if (Build.VERSION.SDK_INT >= 34) {
                    result.success(listOf(
                        android.R.color.system_surface_container_light,
                        android.R.color.system_surface_container_high_light,
                        android.R.color.system_surface_container_highest_light,
                        android.R.color.system_surface_container_dark,
                        android.R.color.system_surface_container_high_dark,
                        android.R.color.system_surface_container_highest_dark,
                    ).map { getColor(it) })
                } else {
                    result.success(null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.perol.pixez/memory")
            .setMethodCallHandler { call, result ->
                if (call.method == "imageCacheMiB") {
                    val manager = getSystemService(ACTIVITY_SERVICE) as ActivityManager
                    val budget = if (manager.isLowRamDevice) 24 else (manager.memoryClass / 4).coerceIn(32, 80)
                    result.success(budget)
                } else {
                    result.notImplemented()
                }
            }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // Flutter's first frame has the same stationary mark. Don't keep it
            // waiting for an icon animation; dissolve the native layer over it.
            splashScreen.setOnExitAnimationListener { view ->
                if (ValueAnimator.areAnimatorsEnabled()) {
                    view.animate().alpha(0f).setDuration(180L).withEndAction { view.remove() }.start()
                } else {
                    view.remove()
                }
            }
        }
        super.onCreate(savedInstanceState)
    }
}

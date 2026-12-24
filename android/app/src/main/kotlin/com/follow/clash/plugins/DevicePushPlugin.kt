package com.follow.clash.plugins

import android.content.Context
import android.net.TrafficStats
import android.os.Process
import android.provider.Settings
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class DevicePushPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {

    private lateinit var channel: MethodChannel

    private lateinit var context: Context

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "com.follow.clash/device_push")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getAndroidId" -> getAndroidId(result)
            "getUidTraffic" -> getUidTraffic(result)
            else -> result.notImplemented()
        }
    }

    private fun getAndroidId(result: MethodChannel.Result) {
        try {
            val androidId = Settings.Secure.getString(
                context.contentResolver,
                Settings.Secure.ANDROID_ID,
            )
            if (androidId.isNullOrBlank()) {
                result.error("unavailable", null, null)
            } else {
                result.success(androidId)
            }
        } catch (_: Exception) {
            result.error("unavailable", null, null)
        }
    }

    private fun getUidTraffic(result: MethodChannel.Result) {
        try {
            val uid = Process.myUid()
            val rx = TrafficStats.getUidRxBytes(uid)
            val tx = TrafficStats.getUidTxBytes(uid)
            if (rx < 0 || tx < 0) {
                result.success(null)
            } else {
                result.success(rx + tx)
            }
        } catch (_: Exception) {
            result.success(null)
        }
    }
}

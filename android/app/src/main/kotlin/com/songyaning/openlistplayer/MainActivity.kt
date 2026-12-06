package com.songyaning.openlistplayer

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
// audio_service 要求 Activity 继承 AudioServiceActivity（提供共享 FlutterEngine）
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private var systemChannel: MethodChannel? = null

    /** 等着通知权限结果的那次调用。 */
    private var notificationResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 系统层的小事：通知权限。OpenP2P 节点是前台服务，Android 13 起通知要用户授权才看得见
        // （不授权节点照样跑，只是抽屉里看不到那条常驻通知）。
        systemChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SYSTEM_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestNotifications" -> requestNotifications(result)
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        systemChannel?.setMethodCallHandler(null)
        systemChannel = null
        notificationResult = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /** 申请通知权限，结果通过 [onRequestPermissionsResult] 回给 Dart 侧：现在是否已授权。 */
    private fun requestNotifications(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        notificationResult = result
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_NOTIFICATIONS)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_NOTIFICATIONS) return
        val granted = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
        notificationResult?.success(granted)
        notificationResult = null
    }

    private companion object {
        const val SYSTEM_CHANNEL = "olp/system"
        const val REQUEST_NOTIFICATIONS = 7301
    }
}

package io.github.uniuxify.uni_vpn_client

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var consentResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "uni_vpn/app_info")
            .setMethodCallHandler { call, result ->
                if (call.method == "version") {
                    @Suppress("DEPRECATION")
                    val info = packageManager.getPackageInfo(packageName, 0)
                    @Suppress("DEPRECATION")
                    val build = info.versionCode
                    result.success("${info.versionName}+$build")
                } else {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "uni_vpn/android_tunnel")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "ruleDataPath" -> UniVpnService.ruleDataPath(applicationContext) { path ->
                            result.success(path)
                        }
                        "validate" -> UniVpnService.validate(applicationContext, configuration(call.arguments)) { valid ->
                            result.success(valid)
                        }
                        "consent" -> requestVpnConsent(result)
                        "start" -> {
                            UniVpnService.start(this, configuration(call.arguments))
                            result.success(null)
                        }
                        "stop" -> {
                            UniVpnService.stop()
                            result.success(null)
                        }
                        "status" -> result.success(UniVpnService.status())
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    result.error("android_tunnel", "Android VPN operation failed.", null)
                }
            }
    }

    private fun configuration(argument: Any?): String {
        require(argument is String && argument.length <= 4 * 1024 * 1024)
        return argument
    }

    @Suppress("DEPRECATION")
    private fun requestVpnConsent(result: MethodChannel.Result) {
        check(consentResult == null)
        val permission = VpnService.prepare(this)
        if (permission == null) {
            result.success(true)
            return
        }
        startActivityForResult(permission, 901)
        consentResult = result
    }

    @Deprecated("Used by Android's VPN consent contract.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 901) return
        val pending = consentResult
        consentResult = null
        pending?.success(resultCode == Activity.RESULT_OK)
    }

    override fun onDestroy() {
        consentResult?.success(false)
        consentResult = null
        super.onDestroy()
    }
}

package io.github.uniuxify.uni_vpn_client

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import libXray.DialerController
import libXray.LibXray
import org.json.JSONArray
import org.json.JSONObject
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

class UniVpnService : VpnService() {
    companion object {
        private const val STOP = "io.github.uniuxify.uni_vpn_client.DISCONNECT"
        private const val CHANNEL = "univpn_tunnel"
        private const val NOTIFICATION_ID = 1
        private const val IPV4_TUN_ADDRESS = "172.19.0.1"
        private const val IPV6_TUN_ADDRESS = "fd00:19::1"
        private const val ROUTE_CHECK_TIMEOUT_MS = 5000L
        private val main = Handler(Looper.getMainLooper())
        private val worker = Executors.newSingleThreadExecutor()

        // Activity and service share process memory. Credentials never enter an Intent.
        private var pendingConfig: String? = null
        private var activeService: UniVpnService? = null
        private var state = "idle"
        private var message: String? = null

        @Volatile private var socketOwner: UniVpnService? = null
        private var protectorRegistered = false
        private val protector = DialerController { fd ->
            fd in 0..Int.MAX_VALUE.toLong() && socketOwner?.protect(fd.toInt()) == true
        }

        fun status(): Map<String, Any?> = mapOf(
            "state" to state,
            "message" to message,
            "diagnostics" to activeService?.diagnosticPipe?.takeLines(),
        )

        fun ruleDataPath(context: Context, result: (String?) -> Unit) {
            worker.execute {
                val path = runCatching { XrayRuleData.directory(context).absolutePath }.getOrNull()
                main.post { result(path) }
            }
        }

        fun validate(context: Context, config: String, result: (Boolean) -> Unit) {
            worker.execute {
                val valid = runCatching {
                    val validation = JSONObject(config)
                    // Android's descriptor only exists after consent and establishment.
                    validation.put("inbounds", JSONArray())
                    validation.put("env", xrayEnvironment(context))
                    validation.put("log", JSONObject().put("loglevel", "none").put("access", "none"))
                    invoke("testXray", validation)
                }.isSuccess
                main.post { result(valid) }
            }
        }

        fun start(context: Context, config: String) {
            check(state == "idle" || state == "error")
            check(VpnService.prepare(context) == null)
            state = "starting"
            message = null
            pendingConfig = config
            try {
                val intent = Intent(context, UniVpnService::class.java)
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
                else context.startService(intent)
            } catch (failure: Exception) {
                pendingConfig = null
                state = "idle"
                throw failure
            }
        }

        fun stop() {
            pendingConfig = null
            when (state) {
                "idle" -> return
                "error" -> {
                    state = "idle"
                    message = null
                }
                else -> {
                    state = "stopping"
                    activeService?.stopTunnel()
                }
            }
        }

        private fun invoke(method: String, configuration: JSONObject? = null) {
            val request = JSONObject().put("apiVersion", 3).put("method", method)
            if (configuration != null) {
                request.put("payload", JSONObject().put("xrayJson", configuration.toString()))
            }
            check(JSONObject(LibXray.invoke(request.toString())).optBoolean("success"))
        }

        private fun xrayEnvironment(context: Context): JSONObject =
            JSONObject().put("xray.location.asset", XrayRuleData.directory(context).absolutePath)
    }

    private val stopping = AtomicBoolean(false)
    private var coreStarted = false
    private var resolverInstalled = false
    private var tunnel: ParcelFileDescriptor? = null
    @Volatile private var diagnosticPipe: XrayLogPipe? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP && activeService === this) {
            stop()
            return START_NOT_STICKY
        }
        if (activeService === this) return START_NOT_STICKY
        activeService = this
        val config = pendingConfig
        pendingConfig = null
        try {
            val notification = tunnelNotification()
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SYSTEM_EXEMPTED)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (_: Exception) {
            stopTunnel("Android could not start the foreground VPN service.")
            return START_NOT_STICKY
        }
        if (config == null || state != "starting") stopTunnel()
        else worker.execute { startTunnel(config) }
        return START_NOT_STICKY
    }

    private fun startTunnel(json: String) {
        if (stopping.get()) return
        var failure = "Android could not establish the VPN interface."
        try {
            val config = JSONObject(json)
            val mtu = config.getJSONArray("inbounds").getJSONObject(0).getJSONObject("settings").getInt("mtu")
            val resolvers = config.getJSONObject("dns").getJSONArray("servers")
            val builder = Builder()
                .setSession("Uni VPN")
                .setBlocking(true)
                .setMtu(mtu)
                .addAddress(IPV4_TUN_ADDRESS, 16)
                .addAddress(IPV6_TUN_ADDRESS, 64)
                .addRoute("0.0.0.0", 0)
                .addRoute("::", 0)
            for (i in 0 until resolvers.length()) builder.addDnsServer(resolvers.getString(i))
            tunnel = checkNotNull(builder.establish())
            if (stopping.get()) return
            failure = "Xray could not start the Android tunnel."
            socketOwner = this
            if (!protectorRegistered) {
                LibXray.registerDialerController(protector)
                protectorRegistered = true
            }
            LibXray.setDNS(protector, resolvers.getString(0) + ":53")
            resolverInstalled = true
            config.put("env", xrayEnvironment(this).put("xray.tun.fd", checkNotNull(tunnel).fd.toString()))
            val diagnostics = runCatching { XrayLogPipe.open() }.getOrNull()
            diagnosticPipe = diagnostics
            val logging = JSONObject().put("access", "none")
                .put("loglevel", if (diagnostics == null) "none" else "info")
            if (diagnostics != null) logging.put("error", diagnostics.path)
            config.put("log", logging)
            invoke("runXray", config)
            coreStarted = true
            failure = "Android did not publish both VPN default routes."
            awaitTunRoutes()
            main.post {
                if (activeService === this && !stopping.get()) state = "connected"
            }
        } catch (_: Exception) {
            main.post { if (activeService === this && !stopping.get()) stopTunnel(failure) }
        }
    }

    private fun awaitTunRoutes() {
        val manager = getSystemService(ConnectivityManager::class.java)
        val ipv4 = InetAddress.getByName(IPV4_TUN_ADDRESS)
        val ipv6 = InetAddress.getByName(IPV6_TUN_ADDRESS)
        val ready = CountDownLatch(1)
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) {
                val hasIpv4 = properties.linkAddresses.any { it.address == ipv4 && it.prefixLength == 16 }
                val hasIpv6 = properties.linkAddresses.any { it.address == ipv6 && it.prefixLength == 64 }
                val capturesIpv4 = properties.routes.any {
                    it.isDefaultRoute && it.destination.address is Inet4Address
                }
                val capturesIpv6 = properties.routes.any {
                    it.isDefaultRoute && it.destination.address is Inet6Address
                }
                if (hasIpv4 && hasIpv6 && capturesIpv4 && capturesIpv6) ready.countDown()
            }
        }
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_VPN)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()
        manager.registerNetworkCallback(request, callback)
        try {
            val deadline = SystemClock.elapsedRealtime() + ROUTE_CHECK_TIMEOUT_MS
            while (!stopping.get()) {
                val remaining = deadline - SystemClock.elapsedRealtime()
                check(remaining > 0)
                if (ready.await(minOf(remaining, 100L), TimeUnit.MILLISECONDS)) return
            }
        } finally {
            manager.unregisterNetworkCallback(callback)
        }
    }

    private fun stopTunnel(reason: String? = null) {
        if (!stopping.compareAndSet(false, true)) return
        state = "stopping"
        worker.execute {
            var clean = true
            if (coreStarted) {
                clean = runCatching { invoke("stopXray") }.isSuccess
                if (clean) coreStarted = false
            }
            val pipeClosed = runCatching { diagnosticPipe?.close() }.isSuccess
            if (pipeClosed) diagnosticPipe = null else clean = false
            if (resolverInstalled) {
                val reset = runCatching { LibXray.resetDNS() }.isSuccess
                if (reset) resolverInstalled = false else clean = false
            }
            socketOwner = null
            val closed = runCatching { tunnel?.close() }.isSuccess
            if (closed) tunnel = null else clean = false
            main.post {
                if (activeService === this) {
                    if (clean) {
                        activeService = null
                        message = reason
                        state = if (reason == null) "idle" else "error"
                        stopForeground(STOP_FOREGROUND_REMOVE)
                        stopSelf()
                    } else {
                        message = "Android VPN cleanup failed. Retry Disconnect."
                        state = "cleanupFailed"
                        stopping.set(false)
                    }
                }
            }
        }
    }

    override fun onRevoke() {
        main.post {
            if (activeService === this) stopTunnel("Android revoked VPN permission.")
        }
    }

    override fun onDestroy() {
        if (activeService === this) stopTunnel("Android stopped the VPN service.")
        super.onDestroy()
    }

    @Suppress("DEPRECATION")
    private fun tunnelNotification(): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "VPN connection", NotificationManager.IMPORTANCE_LOW),
            )
        }
        val disconnect = PendingIntent.getService(
            this, 0, Intent(this, UniVpnService::class.java).setAction(STOP), PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL)
        else Notification.Builder(this)
        return builder.setSmallIcon(android.R.drawable.ic_lock_lock)
            .setContentTitle("Uni VPN")
            .setContentText("Android VPN service")
            .setOngoing(true)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Disconnect", disconnect)
            .build()
    }
}

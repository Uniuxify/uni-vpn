package io.github.uniuxify.uni_vpn_client

import android.content.Context
import android.util.AtomicFile
import java.io.File

internal object XrayRuleData {
    // Android clears codeCacheDir on upgrade. Xray needs real files, not APK asset names.
    fun directory(context: Context): File {
        val directory = File(context.codeCacheDir, "xray-geodata")
        check(directory.isDirectory || directory.mkdir())
        for (name in listOf("geoip.dat", "geosite.dat")) {
            val target = File(directory, name)
            if (target.isFile) continue
            val output = AtomicFile(target)
            val stream = output.startWrite()
            try {
                context.assets.open("xray-geodata/$name").use { it.copyTo(stream) }
                output.finishWrite(stream)
            } catch (failure: Exception) {
                output.failWrite(stream)
                throw failure
            }
        }
        return directory
    }
}

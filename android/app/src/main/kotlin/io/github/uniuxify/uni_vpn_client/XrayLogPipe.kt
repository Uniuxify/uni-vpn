package io.github.uniuxify.uni_vpn_client

import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.system.StructPollfd
import java.io.Closeable
import java.util.concurrent.atomic.AtomicBoolean

internal class XrayLogPipe private constructor(
    private val writer: ParcelFileDescriptor,
) : Closeable {
    val path = "/proc/self/fd/${writer.fd}"
    private val closed = AtomicBoolean(false)
    private val pending = ArrayDeque<String>()
    private var collectUntil = SystemClock.elapsedRealtime() + collectionWindowMs

    @Synchronized
    fun takeLines(): List<String> {
        expire()
        collectUntil = SystemClock.elapsedRealtime() + collectionWindowMs
        val lines = pending.toList()
        pending.clear()
        return lines
    }

    @Synchronized
    private fun expire() {
        if (SystemClock.elapsedRealtime() >= collectUntil) pending.clear()
    }

    @Synchronized
    private fun addLine(line: String) {
        if (closed.get() || SystemClock.elapsedRealtime() >= collectUntil) return
        if (pending.size == maxPendingLines) pending.removeFirst()
        pending.addLast(line)
    }

    private fun read(reader: ParcelFileDescriptor) {
        ParcelFileDescriptor.AutoCloseInputStream(reader).use { input ->
            val descriptor = StructPollfd().apply {
                fd = reader.fileDescriptor
                events = OsConstants.POLLIN.toShort()
            }
            val descriptors = arrayOf(descriptor)
            val buffer = ByteArray(4096)
            val line = ByteArray(8192)
            var length = 0
            var oversized = false
            while (!closed.get()) {
                expire()
                try {
                    if (Os.poll(descriptors, 500) == 0) continue
                } catch (interrupted: ErrnoException) {
                    if (interrupted.errno == OsConstants.EINTR) continue
                    throw interrupted
                }
                val count = input.read(buffer)
                if (count < 0) return
                for (index in 0 until count) {
                    val byte = buffer[index]
                    if (byte == 10.toByte()) {
                        if (!oversized) addLine(line.decodeToString(0, length))
                        length = 0
                        oversized = false
                    } else if (!oversized) {
                        if (length == line.size) oversized = true
                        else line[length++] = byte
                    }
                }
            }
        }
    }

    override fun close() {
        closed.set(true)
        synchronized(this) { pending.clear() }
        writer.close()
    }

    companion object {
        private const val collectionWindowMs = 2500L
        private const val maxPendingLines = 64

        fun open(): XrayLogPipe {
            val (reader, writer) = ParcelFileDescriptor.createPipe()
            try {
                val pipe = XrayLogPipe(writer)
                // Xray reopens the write end by name without creating a disk log.
                Os.close(Os.open(pipe.path, OsConstants.O_WRONLY or OsConstants.O_APPEND, 0))
                Thread({ runCatching { pipe.read(reader) } }, "Uni VPN core log").start()
                return pipe
            } catch (failure: Exception) {
                runCatching { reader.close() }
                runCatching { writer.close() }
                throw failure
            }
        }
    }
}

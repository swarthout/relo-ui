package com.relo_ui.examples

import android.graphics.Bitmap
import androidx.test.platform.app.InstrumentationRegistry
import com.relo_ui.views.images.DefaultImageLoader
import com.relo_ui.views.images.RemoteImageRequest
import java.io.ByteArrayOutputStream
import java.net.ServerSocket
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Test

class ImageLoaderTest {
    private val context
        get() = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext

    private class Server(private val respond: (String, java.net.Socket) -> Unit) : AutoCloseable {
        private val server = ServerSocket(0, 4, java.net.InetAddress.getByName("127.0.0.1"))
        val count = AtomicInteger()
        val url = "http://127.0.0.1:${server.localPort}"
        private val worker =
            thread(isDaemon = true) {
                while (!server.isClosed) {
                    val socket =
                        try {
                            server.accept()
                        } catch (_: Exception) {
                            break
                        }
                    thread(isDaemon = true) {
                        socket.use {
                            try {
                                count.incrementAndGet()
                                val input = socket.getInputStream().bufferedReader()
                                val first = input.readLine()
                                while (!input.readLine().isNullOrEmpty()) {}
                                respond(first.split(' ')[1], socket)
                            } catch (_: Exception) {}
                        }
                    }
                }
            }

        override fun close() {
            server.close()
            worker.join(1000)
        }
    }

    private fun send(
        socket: java.net.Socket,
        body: ByteArray,
        status: String = "200 OK",
        headers: String = "",
    ) {
        socket.getOutputStream().apply {
            write(
                "HTTP/1.1 $status\r\nContent-Length: ${body.size}\r\nConnection: close\r\n$headers\r\n"
                    .toByteArray()
            )
            write(body)
            flush()
        }
    }

    @Test
    fun realHttpDecodesAtSampledSizeAndCachesBySourceAndDimensions() = runBlocking {
        val original = Bitmap.createBitmap(2400, 1600, Bitmap.Config.ARGB_8888)
        val bytes =
            ByteArrayOutputStream()
                .also { original.compress(Bitmap.CompressFormat.PNG, 100, it) }
                .toByteArray()
        original.recycle()
        Server { _, socket -> send(socket, bytes) }
            .use { server ->
                val loader = DefaultImageLoader()
                val request = RemoteImageRequest(server.url + "/image", 120, 80)
                val first = loader.load(context, request)
                assertTrue(first.width in 120..300)
                assertTrue(first.height in 80..200)
                assertSame(first, loader.load(context, request))
                assertEquals(1, server.count.get())
                loader.clearMemoryCache()
                assertNotSame(first, loader.load(context, request))
                assertFalse(
                    "Displayed bitmaps must never be recycled by eviction",
                    first.isRecycled,
                )
            }
    }

    @Test
    fun failuresRedirectLimitsAndUnsupportedSchemesStayBounded() = runBlocking {
        Server { path, socket ->
                when (path) {
                    "/redirect" ->
                        send(socket, byteArrayOf(), "302 Found", "Location: /redirect\r\n")
                    "/large" ->
                        socket.getOutputStream().apply {
                            write(
                                "HTTP/1.1 200 OK\r\nContent-Length: 9000000\r\n\r\n".toByteArray()
                            )
                            flush()
                        }
                    "/missing" -> send(socket, byteArrayOf(), "404 Not Found")
                    else -> send(socket, "not an image".toByteArray())
                }
            }
            .use { server ->
                val loader = DefaultImageLoader()
                for (source in
                    listOf(
                        server.url + "/invalid",
                        server.url + "/missing",
                        server.url + "/large",
                        server.url + "/redirect",
                        "file:///etc/passwd",
                    )) {
                    try {
                        loader.load(context, RemoteImageRequest(source, 100, 100))
                        fail("Expected image failure")
                    } catch (_: IllegalArgumentException) {}
                }
                assertEquals(
                    7,
                    server.count.get(),
                ) // Three errors and at most four redirect responses.
            }
    }

    @Test
    fun cancellingDisconnectsAnInFlightHttpBody() = runBlocking {
        val headersSent = CountDownLatch(1)
        val peerDisconnected = CountDownLatch(1)
        Server { _, socket ->
                socket.soTimeout = 3000
                socket.getOutputStream().apply {
                    write("HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\n".toByteArray())
                    flush()
                }
                headersSent.countDown()
                try {
                    if (socket.getInputStream().read() == -1) peerDisconnected.countDown()
                } catch (_: java.net.SocketException) {
                    peerDisconnected.countDown()
                }
            }
            .use { server ->
                val job =
                    launch(Dispatchers.Default) {
                        DefaultImageLoader()
                            .load(context, RemoteImageRequest(server.url + "/slow", 100, 100))
                    }
                assertTrue(headersSent.await(3, TimeUnit.SECONDS))
                withTimeout(2000) { job.cancelAndJoin() }
                assertTrue(
                    "Cancellation must close the response stream",
                    peerDisconnected.await(3, TimeUnit.SECONDS),
                )
            }
    }
}

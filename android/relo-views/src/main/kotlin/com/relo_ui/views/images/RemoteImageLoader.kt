package com.relo_ui.views.images

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.security.NetworkSecurityPolicy
import android.util.LruCache
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext

/** Request dimensions are physical pixels, excluding the Image View's padding. */
data class RemoteImageRequest(val source: String, val width: Int, val height: Int)

/**
 * Attachment-owned integration point. Never receives a View or Activity. Implementations must
 * support cancellation and must not recycle a returned bitmap while a consumer can display it.
 */
fun interface RemoteImageLoader {
    suspend fun load(context: Context, request: RemoteImageRequest): Bitmap
}

/**
 * Dependency-free HTTP(S) loader. Uses application Context only, a 16MiB memory LRU, bounded
 * downloads, and sampled decoding. Hosts can replace this with their existing loader.
 */
class DefaultImageLoader : RemoteImageLoader {
    private val permits = Semaphore(4)
    private val cache =
        object : LruCache<String, Bitmap>(16 * 1024 * 1024) {
            override fun sizeOf(key: String, value: Bitmap) = value.allocationByteCount
        }

    override suspend fun load(context: Context, request: RemoteImageRequest): Bitmap {
        val key = "${request.source}\n${request.width}x${request.height}"
        cache.get(key)?.let {
            return it
        }
        val bitmap =
            permits.withPermit {
                withContext(Dispatchers.IO) {
                    val bytes = fetch(request.source)
                    runInterruptible { decode(bytes, request) }
                }
            }
        cache.put(key, bitmap)
        return bitmap
    }

    fun clearMemoryCache() = cache.evictAll()

    private suspend fun fetch(source: String): ByteArray =
        suspendCancellableCoroutine { continuation ->
            val activeConnection = AtomicReference<HttpURLConnection?>()
            val future =
                workers.submit {
                    try {
                        val bytes =
                            download(source) { connection ->
                                activeConnection.set(connection)
                                if (!continuation.isActive) {
                                    connection.disconnect()
                                    throw InterruptedException()
                                }
                            }
                        continuation.resumeWith(Result.success(bytes))
                    } catch (error: Exception) {
                        continuation.resumeWith(Result.failure(error))
                    } finally {
                        activeConnection.set(null)
                    }
                }
            continuation.invokeOnCancellation {
                activeConnection.getAndSet(null)?.disconnect()
                future.cancel(true)
            }
        }

    private fun download(source: String, register: (HttpURLConnection) -> Unit): ByteArray {
        var url = URL(source)
        repeat(4) { redirect ->
            require(url.protocol in setOf("http", "https")) { "Unsupported image scheme" }
            require(url.userInfo == null) { "Image URL must not contain credentials" }
            if (url.protocol == "http")
                require(NetworkSecurityPolicy.getInstance().isCleartextTrafficPermitted(url.host)) {
                    "Cleartext image loading is disabled by the host"
                }
            val connection = url.openConnection() as HttpURLConnection
            try {
                register(connection)
                connection.connectTimeout = 5000
                connection.readTimeout = 5000
                connection.instanceFollowRedirects = false
                connection.setRequestProperty("Accept", "image/png,image/jpeg,image/webp,image/gif")
                val status = connection.responseCode
                if (status in setOf(301, 302, 303, 307, 308)) {
                    require(redirect < 3) { "Too many image redirects" }
                    val next =
                        URL(
                            url,
                            connection.getHeaderField("Location")
                                ?: error("Missing redirect location"),
                        )
                    require(!(url.protocol == "https" && next.protocol != "https")) {
                        "Insecure image redirect"
                    }
                    url = next
                } else {
                    require(status in 200..299) { "Image HTTP error" }
                    require(connection.contentLengthLong <= MAX_BYTES) {
                        "Image download exceeds limit"
                    }
                    return connection.inputStream.use { input ->
                        val output = ByteArrayOutputStream()
                        val buffer = ByteArray(8192)
                        while (true) {
                            if (Thread.currentThread().isInterrupted) throw InterruptedException()
                            val count = input.read(buffer)
                            if (count < 0) break
                            require(output.size() + count <= MAX_BYTES) {
                                "Image download exceeds limit"
                            }
                            output.write(buffer, 0, count)
                        }
                        output.toByteArray()
                    }
                }
            } finally {
                connection.disconnect()
            }
        }
        error("Too many redirects")
    }

    private fun decode(bytes: ByteArray, request: RemoteImageRequest): Bitmap {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        require(bounds.outWidth > 0 && bounds.outHeight > 0) { "Invalid image data" }
        require(
            bounds.outWidth <= 32768 &&
                bounds.outHeight <= 32768 &&
                bounds.outWidth.toLong() * bounds.outHeight <= 64_000_000
        ) {
            "Image dimensions exceed limit"
        }
        var sample = 1
        val targetWidth = request.width.coerceIn(1, 2048)
        val targetHeight = request.height.coerceIn(1, 2048)
        while (
            (bounds.outWidth / (sample * 2) >= targetWidth &&
                bounds.outHeight / (sample * 2) >= targetHeight) ||
                bounds.outWidth.toLong() / sample * (bounds.outHeight / sample) > 4_000_000
        ) {
            sample *= 2
        }
        if (Thread.currentThread().isInterrupted) throw InterruptedException()
        return requireNotNull(
            BitmapFactory.decodeByteArray(
                bytes,
                0,
                bytes.size,
                BitmapFactory.Options().apply {
                    inSampleSize = sample
                    inPreferredConfig = Bitmap.Config.ARGB_8888
                },
            )
        ) {
            "Invalid image data"
        }
    }

    companion object {
        private val workers =
            Executors.newFixedThreadPool(4) { task ->
                Thread(task, "relo-image").apply { isDaemon = true }
            }
        private const val MAX_BYTES = 8 * 1024 * 1024
        val shared: DefaultImageLoader by lazy { DefaultImageLoader() }
    }
}

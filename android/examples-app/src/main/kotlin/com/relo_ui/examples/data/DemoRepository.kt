package com.relo_ui.examples.data

import com.relo_ui.core.ReloError
import com.relo_ui.core.decodeJson
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/** HTTP transport shared by screen models; no Android Context or UI references. */
class DemoRepository(private val baseUrl: String = "http://127.0.0.1:8080") {
    private val sessionId = UUID.randomUUID().toString()

    private data class CachedResponse(val etag: String, val body: JsonElement)

    private val cache = mutableMapOf<String, CachedResponse>()

    suspend fun get(path: String): JsonElement =
        withContext(Dispatchers.IO) { request(path, payload = null) }

    suspend fun post(path: String, payload: JsonElement): JsonElement =
        withContext(Dispatchers.IO) { request(path, payload) }

    @Synchronized
    private fun request(path: String, payload: JsonElement?): JsonElement {
        val connection = URL(baseUrl + path).openConnection() as HttpURLConnection
        try {
            connection.connectTimeout = 5_000
            connection.readTimeout = 5_000
            connection.setRequestProperty("X-Demo-Session", sessionId)
            if (payload == null) {
                cache[path]?.let { connection.setRequestProperty("If-None-Match", it.etag) }
            } else {
                connection.requestMethod = "POST"
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json")
                connection.outputStream.use { it.write(payload.toString().toByteArray()) }
            }

            val status = connection.responseCode
            if (status == HttpURLConnection.HTTP_NOT_MODIFIED) {
                return cache[path]?.body
                    ?: throw ReloError("unavailable", "Server returned 304 without cached body")
            }
            val value = readResponse(connection, status)
            if (status !in 200..299) {
                val error = value.jsonObject["error"]?.jsonObject
                throw ReloError(
                    error?.get("code")?.jsonPrimitive?.content ?: "unavailable",
                    error?.get("message")?.jsonPrimitive?.content ?: "Demo service rejected request",
                )
            }
            if (payload == null) {
                connection.getHeaderField("ETag")?.let { cache[path] = CachedResponse(it, value) }
            }
            return value
        } catch (error: ReloError) {
            throw error
        } catch (error: Exception) {
            throw ReloError(
                "unavailable",
                "Cannot reach local demo service. Start the backend and adb reverse port 8080.",
            )
        } finally {
            connection.disconnect()
        }
    }

    private fun readResponse(connection: HttpURLConnection, status: Int): JsonElement {
        val stream = if (status in 200..299) connection.inputStream else connection.errorStream
        val bytes = ByteArrayOutputStream()
        stream?.use { input ->
            val buffer = ByteArray(8192)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                if (bytes.size() + count > 2 * 1024 * 1024) {
                    throw ReloError("limitExceeded", "Response exceeds demo size limit")
                }
                bytes.write(buffer, 0, count)
            }
        }
        return decodeJson(bytes.toString("UTF-8"))
    }
}

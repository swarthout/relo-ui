package com.relo_ui.core

import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Test

/** Verifies the compiler plugin/runtime on plain JVM; not a Relo parser test. */
class ToolchainSmokeTest {
    @Serializable
    data class Draft(val name: String, val enabled: Boolean)

    @Test fun serializationWorksInsideCoroutine() = runBlocking {
        val original = Draft("Relo \uD83D\uDE80", true)
        val decoded = async { Json.decodeFromString<Draft>(Json.encodeToString(original)) }
        assertEquals(original, decoded.await())
    }
}

package com.relo_ui.core

import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import java.io.File

class SharedParityTest {
    private fun root(): File = generateSequence(File(".").canonicalFile) { it.parentFile }
        .first { File(it, "fixtures/core-parity.json").isFile }

    @Test fun sharedPortableContract() {
        val cases = decodeJson(File(root(), "fixtures/core-parity.json").readText()).list()
        for (value in cases) {
            val case = value.record()
            val source = case.getValue("source").string()
            val name = case.getValue("name").string()
            val expectedValid = case["valid"]?.bool() ?: true
            try {
                if (case.getValue("kind").string() == "expression") {
                    val result = evaluateExpression(source)
                    if (expectedValid) assertTrue(name, equal(case.getValue("expected"), result))
                } else ReloRuntime().session(RemoteDocument(source)).close()
                assertTrue("$name should fail", expectedValid)
            } catch (error: ReloError) {
                assertFalse("$name: ${error.message}", expectedValid)
            }
        }
    }

    @Test fun exportAndroidBuiltinContractForRust() {
        val snapshot = JsonObject(builtins.toSortedMap().mapValues { (_, contract) -> buildJsonObject {
            put("props", JsonObject(contract.props.toSortedMap().mapValues { JsonPrimitive(it.value) }))
            put("required", JsonArray(contract.required.sorted().map(::JsonPrimitive)))
            put("events", JsonArray(contract.events.sorted().map(::JsonPrimitive)))
            put("commands", JsonArray(contract.commands.sorted().map(::JsonPrimitive)))
        } })
        val file = File(root(), "artifacts/rust/parity/android-contracts.json")
        file.parentFile.mkdirs(); file.writeText(snapshot.toString())
        assertEquals(decodeJson(File(root(), "fixtures/builtin-contracts.json").readText()), snapshot)
    }
}

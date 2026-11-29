package com.relo_ui.core

import java.io.File
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class DocumentationExamplesTest {
    @Test fun focusedPrimitiveExamplesPrepareAndInteract() {
        val root = generateSequence(File(".").canonicalFile) { it.parentFile }
            .first { File(it, "examples/docs/catalog.json").isFile }
        val catalog = decodeJson(File(root, "examples/docs/catalog.json").readText()).list()
        var checked = 0
        for (item in catalog) {
            val example = item.record()
            val name = example.getValue("id").string()
            val source = File(root, "examples/docs/$name.xml").readText()
            // Library XML is assembled/exported separately and covered by browser checks.
            if (source.contains("urn:relo:registry:relo")) continue
            val runtime = ReloRuntime().action("account.save") { payload: JsonElement -> payload }
            val session = runtime.session(RemoteDocument(source, example.getValue("data").jsonObject))
            val errors = mutableListOf<ReloError>()
            session.onError = { errors += it }
            fun nodes(node: RenderNode): List<RenderNode> =
                if (node.shown) listOf(node) + node.children.flatMap(::nodes) else emptyList()
            nodes(session.graph).firstOrNull { it.type == "Button" }?.let {
                session.dispatch(it.id, "press", JsonObject(emptyMap()))
            }
            assertTrue("$name: $errors", errors.isEmpty())
            session.close()
            checked++
        }
        assertTrue("Expected the focused primitive corpus", checked > 30)
    }
}

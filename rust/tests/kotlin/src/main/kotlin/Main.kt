import com.relo_ui.internal.rust.validateDocument
import com.relo_ui.internal.rust.validateSource
import kotlinx.serialization.json.*
import java.io.File

fun main(args: Array<String>) {
    val cases = Json.parseToJsonElement(File(args[0]).readText()).jsonArray
    for (item in cases) {
        val case = item.jsonObject
        val input = case.getValue("input").jsonPrimitive.content
        val report = if (case.getValue("kind").jsonPrimitive.content == "xml") validateSource(input) else validateDocument(input)
        check(report.valid == case.getValue("valid").jsonPrimitive.boolean) { case.getValue("name").jsonPrimitive.content }
        check(!report.complete && report.scope == "envelope-xml-structure")
    }
    println("Kotlin UniFFI: ${cases.size} cases passed")
}

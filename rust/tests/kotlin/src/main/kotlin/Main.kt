import com.relo_ui.internal.rust.verifyDocument
import com.relo_ui.internal.rust.RustSession
import com.relo_ui.internal.rust.validateDocument
import com.relo_ui.internal.rust.validateSource
import com.relo_ui.internal.rust.validatePortableDocument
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
    val portable=Json.parseToJsonElement(validatePortableDocument("""{"source":"<Column><Map if='false'/><Button title='Save' on-press='call app.save'/></Column>"}""")).jsonObject
    check(portable.getValue("valid").jsonPrimitive.boolean)
    check(portable.getValue("requirements").jsonObject.getValue("components").jsonArray.single().jsonPrimitive.content=="Map")
    RustSession("""{"source":"<Text bind-text='data.title'/>","data":{"title":"old"}}""", "{}", "{}").use { session ->
        val original=session.snapshot()
        val candidate=Json.parseToJsonElement(session.prepareUpdate("""{"title":"new"}""",false)).jsonObject
        check(session.snapshot()==original)
        session.commit(candidate.getValue("token").jsonPrimitive.long.toULong())
        check(session.snapshot().contains("new"))
    }
    val traces=Json.parseToJsonElement(File(File(args[0]).parentFile.parentFile,"runtime-traces.json").readText()).jsonArray
    for (trace in traces) {
        val report=Json.parseToJsonElement(verifyDocument(trace.toString())).jsonObject
        check(report.getValue("valid").jsonPrimitive.boolean)
        check(report.getValue("texts")==trace.jsonObject.getValue("expectedTexts"))
    }
}

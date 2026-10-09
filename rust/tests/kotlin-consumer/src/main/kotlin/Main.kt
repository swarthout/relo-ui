import com.relo_ui.core.*
import kotlinx.serialization.json.*
fun main() {
    check(evaluateExpression("1 + 2") == JsonPrimitive(3))
    val session=ReloRuntime().session(RemoteDocument("<Text text='Prebuilt SDK'/>") )
    check(session.graph.props["text"] == JsonPrimitive("Prebuilt SDK"))
    session.close()
    println("Published native facade loads its transitive prebuilt library")
}

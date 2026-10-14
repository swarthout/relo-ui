import com.relo_ui.core.*
import kotlinx.serialization.json.*
fun main() {
    check(evaluateExpression("1 + 2") == JsonPrimitive(3))
    val session=ReloRuntime().session(RemoteDocument("<Text text='Prebuilt SDK'/>") )
    check(session.graph.props["text"] == JsonPrimitive("Prebuilt SDK"))
    session.close()
    val settings=MotionPlan.compile("transition-transform spring-fast").settings
    val buffer=MotionBuffer();val slot=checkNotNull(buffer.allocate(doubleArrayOf(0.0)))
    buffer.set(slot,10.0,settings,0.0,true);buffer.sample(6.0)
    check(buffer.value(slot)==10.0);buffer.free(slot)
    println("Published native facade loads its transitive prebuilt library")
}

package com.relo_ui.components
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import com.relo_ui.core.*
import kotlinx.coroutines.CompletableDeferred
import java.io.File
class ServicesTest {
    private fun json(s:String)=Json.parseToJsonElement(s)
    @Test fun concurrentToastExpirationsRejectStaleReducerResults() {
        val gates=listOf(CompletableDeferred<Unit>(),CompletableDeferred<Unit>())
        var calls=0
        val runtime=ReloRuntime()
        runtime.action("uiToast.remove") {input:JsonElement->val index=calls++;val result=ComponentServices.toastRemove(input);gates[index].await();result}
        runtime.component("RcNativeTimer"){Unit}.event("change")
        val source="""<ui:Theme xmlns:ui="urn:relo:registry:relo"><Column state="{queue:[{id:'a',title:'Alpha',description:'',duration:5000,active:true},{id:'b',title:'Beta',description:'',duration:5000,active:true},{id:'c',title:'Gamma',description:'',duration:5000,active:true}]}"><ui:Toaster model="queue"/></Column></ui:Theme>"""
        val compiler = ProcessBuilder("python3", File("../tools/test_documents.py").absolutePath, "source")
            .redirectError(ProcessBuilder.Redirect.INHERIT).start()
        compiler.outputStream.bufferedWriter().use { it.write(source) }
        val document = compiler.inputStream.bufferedReader().use { it.readText() }
        assertEquals(0, compiler.waitFor())
        val session = runtime.session(RemoteDocument(document))
        fun nodes(node:RenderNode):List<RenderNode> = listOf(node)+node.children.flatMap(::nodes)
        val timers=nodes(session.graph).filter {it.type=="RcNativeTimer"}
        assertEquals(3,timers.size)
        session.dispatch(timers[0].id,"change",buildJsonObject {put("value",false)})
        session.dispatch(timers[1].id,"change",buildJsonObject {put("value",false)})
        assertEquals(2,calls)
        gates[1].complete(Unit);gates[0].complete(Unit)
        assertEquals(1,nodes(session.graph).count {it.type=="RcNativeTimer"})
        assertFalse(nodes(session.graph).any {it.props["text"] in setOf(JsonPrimitive("Alpha"),JsonPrimitive("Beta"))})
        session.close()
    }
    @Test fun calendarRangeAndQuery(){val page=ComponentServices.calendarPage(json("""{"month":"2024-02","weekStart":1,"today":"2024-02-29"}""")).jsonObject;assertEquals(42,page.getValue("days").jsonArray.size);assertEquals(JsonPrimitive("2024-01-29"),page.getValue("days").jsonArray.first().jsonObject["id"]);val first=ComponentServices.select(json("""{"mode":"range","value":null,"item":"2026-10-08"}"""));val next=ComponentServices.select(buildJsonObject {put("mode","range");put("value",first);put("item","2026-10-04")});assertEquals(json("""{"start":"2026-10-04","end":"2026-10-08"}"""),next);assertEquals(1,ComponentServices.query(json("""{"query":"CAFE","items":[{"id":"a","label":"Café"},{"id":"b","label":"Tea"}]}""")).jsonArray.size)}
    @Test fun toastQueueAdvancesAndRejectsDuplicates(){var queue:JsonElement=JsonArray(emptyList());for(i in 0..3)queue=ComponentServices.toastPush(buildJsonObject {put("value",queue);put("item",buildJsonObject {put("id",i);put("title","Saved")})});assertEquals(listOf(true,true,true,false),queue.jsonArray.map {it.jsonObject.getValue("active").jsonPrimitive.boolean});queue=ComponentServices.toastRemove(buildJsonObject {put("value",queue);put("id",0)});assertTrue(queue.jsonArray.all {it.jsonObject.getValue("active")==JsonPrimitive(true)})}
}

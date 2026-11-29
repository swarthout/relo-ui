package com.relo_ui.core

import java.io.File
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class ComponentPrimitiveTest {
    private val root=File("../../components")
    @Test fun completeCopiedCatalogPreflightsOnAndroid() {
        val runtime=ReloRuntime()
        listOf("uiCalendar.page","uiSelection.change","uiQuery.match","uiToast.push","uiToast.remove").forEach {runtime.action(it){_:JsonElement->JsonNull}}
        runtime.component("RcNativeOTP"){Unit}.children(1).event("change").event("complete")
        runtime.component("RcNativeTimer"){Unit}.event("change")
        val compiler = ProcessBuilder("python3", root.resolve("tools/test_documents.py").absolutePath, "catalog")
            .redirectError(ProcessBuilder.Redirect.INHERIT).start()
        val documents = compiler.inputStream.bufferedReader().use { it.readText() }
        assertEquals(0, compiler.waitFor())
        Json.parseToJsonElement(documents).jsonArray.forEach { document ->
            val session = runtime.session(RemoteDocument(document.jsonPrimitive.content))
            assertEquals("Theme", session.graph.type)
            session.close()
        }
    }
    @Test fun allPinnedLucideGeometryPassesAndHostileSourcesFail() {
        val icons=Json.parseToJsonElement(root.resolve("registry/lucide.json").readText()).jsonObject.getValue("icons").jsonObject
        assertTrue(icons.size>1800)
        icons.forEach {(name,item)->item.jsonObject.getValue("layers").jsonArray.forEach {layer->try{IconGeometry.parse(layer.jsonObject.getValue("paths").jsonArray.map {it.jsonPrimitive.content})}catch(e:Exception){throw AssertionError(name,e)}}}
        for(source in listOf("<svg/>","M0,0 LNaN 1","M0 0 A1 1 0 2 0 4 4","M0 0L99999 0","M,0 0","M0 0 Z 4 4","M0 0 L1e999 0"))try{IconGeometry.parse(listOf(source));fail(source)}catch(_:ReloError){}
        assertEquals('C',IconGeometry.parse(listOf("M0 0Q2 2 4 0T8 0C9 0 10 1 11 1S12 2 13 2")).commands.last().kind)
    }
    @Test fun documentGeometryBudgetCountsCachedInstances() {
        val paths=JsonArray(listOf(JsonPrimitive("M0 0"+"L1 1".repeat(1023))))
        fun data(count:Int)=buildJsonObject {put("paths",paths);put("items",JsonArray((0 until count).map(::JsonPrimitive)))}
        val source="""<Column><For each="i" in="data.items" key="i"><Icon bind-paths="data.paths"/></For></Column>"""
        val session=ReloRuntime().session(RemoteDocument(source,data(16)))
        assertEquals(16,session.graph.children.size)
        try{session.updateData(data(17));fail("Document geometry budget")}catch(_:ReloError){}
        assertEquals(16,session.graph.children.size);session.close()
    }
    @Test fun membershipAndTransparentModelForwarding() {
        assertEquals(JsonArray(listOf(JsonPrimitive(1),JsonPrimitive(2),JsonPrimitive(3))),evaluateExpression("[1,2]+[3]"))
        try{evaluateExpression("["+List(1024){"0"}.joinToString(",")+"]+[1]");fail("List limit")}catch(_:ReloError){}
        assertEquals(JsonPrimitive(true),evaluateExpression("'a' in ['b','a']"));assertEquals(JsonPrimitive(false),evaluateExpression("'a' in {b:1}"))
        val source="""<UI><Component name="Inner" props="value='' "><TextField bind-value="props.value" on-change="emit change with event"/></Component><Component name="Outer" props="value='' "><Inner bind-value="props.value" on-change="emit change with event"/></Component><Column state="{value:''}"><Outer model="value"/><Text bind-text="value"/></Column></UI>"""
        val s=ReloRuntime().session(RemoteDocument(source));val id=s.graph.children.first().id
        for(value in listOf("a","ab","abc")){s.dispatch(id,"change",buildJsonObject {put("value",value)});assertEquals(JsonPrimitive(value),s.graph.children.last().props["text"])};s.close()
    }
}

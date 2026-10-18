package com.relo_ui.core
import kotlinx.coroutines.*
import kotlinx.coroutines.test.*
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class RustFacadeTest {
    @OptIn(ExperimentalCoroutinesApi::class)
    @Test fun navigationAndOutputsSurviveCallerGraphCheckpoint() = runTest {
        val runtime = ReloRuntime(StandardTestDispatcher(testScheduler))
        lateinit var session: RemoteSession
        val observed = mutableListOf<String>()
        runtime.navigation = object : RemoteNavigation {
            override suspend fun navigate(route: String, payload: JsonElement, present: Boolean) {
                observed.add(session.graph.children[1].props.getValue("text").jsonPrimitive.content)
            }
            override suspend fun dismiss() {}
        }
        session = runtime.session(RemoteDocument("""
            <UI><Component name="Launcher"><Button title="Go" on-press="emit change with {value:false}; navigate 'next'"/></Component>
              <Column state="{open:true}"><Launcher on-change="emit closing with {}; set open to event.value"/><Text bind-text="open ? 'open' : 'closed'"/></Column>
            </UI>
        """.trimIndent()))
        session.onEvent = { name, _ -> observed.add(name) }
        session.dispatch(session.graph.children[0].id, "press")
        runCurrent()
        assertEquals(listOf("closing", "closed"), observed)
        session.close()
    }
    @Test fun rejectedCustomUpdateKeepsGraphDataAndDecodedObjects() {
        val runtime=ReloRuntime().apply {component("Custom") {props->if(props["value"]?.value != JsonPrimitive("ok"))fail("Rejected custom input");Any()}}
        val session=runtime.session(RemoteDocument("<Custom bind-value='data.value'/>",buildJsonObject {put("value","ok")}))
        val old=session.graph
        try {session.updateData(buildJsonObject {put("value","bad")});fail("Expected custom decode rejection")}catch(_:ReloError){}
        assertSame(old,session.graph);assertEquals(JsonPrimitive("ok"),session.data["value"]);session.close()
    }
    @Test fun rendererMutationIsDeferredUntilCandidateAcknowledgement() {
        val session=ReloRuntime().session(RemoteDocument("<Text bind-text='data.value'/>",buildJsonObject {put("value","initial")}))
        val owner=Any();var renders=0
        session.attach(owner,render={graph->renders++;if(graph.props["text"]==JsonPrimitive("first"))session.updateData(buildJsonObject {put("value","second")})},command={_,_,_->JsonNull})
        session.updateData(buildJsonObject {put("value","first")});assertEquals(JsonPrimitive("second"),session.graph.props["text"]);assertEquals(3,renders);session.close()
    }
    @OptIn(ExperimentalCoroutinesApi::class)
    @Test fun deadlineClearsBusyEvenWhenHostIgnoresCancellation()=runTest {
        val dispatcher=StandardTestDispatcher(testScheduler)
        val host=CompletableDeferred<JsonElement>()
        val runtime=ReloRuntime(dispatcher).action("test.wait") {_:JsonElement->withContext(NonCancellable){host.await()}}
        val session=runtime.session(RemoteDocument("<Button title='Run' state='{busy:false}' on-press='call test.wait' on-press.busy='busy'/>"))
        val errors=mutableListOf<ReloError>();session.onError={errors+=it}
        session.dispatch(session.graph.id,"press");runCurrent();advanceTimeBy(30_001);runCurrent()
        assertEquals("timeout",errors.single().code)
        host.complete(JsonNull);runCurrent();assertEquals(1,errors.size);session.close()
    }
}

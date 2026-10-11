package com.relo_ui.core

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.runCurrent
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class PerformanceContractTest {
    @Test fun equalInputsAndUnchangedPresentationDoNotPublish() = runTest {
        val binding=HostBinding(JsonPrimitive("same"))
        val runtime=ReloRuntime(StandardTestDispatcher(testScheduler)).apply {binding("name",binding)}
        val session=runtime.session(RemoteDocument("""<Text text="Fixed"/>""",buildJsonObject {put("unused",0)}))
        var publications=0
        session.attach(Any(),render={publications++},command={_,_,_->JsonNull})
        repeat(20){binding.update(binding.value);session.updateData(session.data)}
        session.updateData(buildJsonObject {put("unused",1)})
        assertEquals(1,publications);assertTrue(session.graph.revision>0);session.close()
    }
    @Test fun batchFlushesBeforeEffectAndRetainsSiblingRevision() = runTest {
        val runtime=ReloRuntime(StandardTestDispatcher(testScheduler))
        var observed=""
        lateinit var session:RemoteSession
        runtime.action("test.observe"){_:JsonElement->observed=session.graph.children[0].props.getValue("text").string();JsonNull}
        session=runtime.session(RemoteDocument("""<Column state="{value:'a'}"><Text bind-text="value"/><Text text="Sibling"/><Button title="Update" on-press="set value to 'b'; set value to 'c'; call test.observe with {}; set value to 'd'"/></Column>"""))
        val values=mutableListOf<String>()
        session.attach(Any(),render={values+=it.children[0].props.getValue("text").string()},command={_,_,_->JsonNull})
        val sibling=session.graph.children[1].revision
        session.dispatch(session.graph.children[2].id,"press");runCurrent()
        assertEquals(listOf("a","c","d"),values);assertEquals("c",observed)
        assertEquals(sibling,session.graph.children[1].revision);session.close()
    }
}

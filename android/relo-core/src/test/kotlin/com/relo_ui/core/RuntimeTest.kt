package com.relo_ui.core

import kotlinx.coroutines.*
import kotlinx.coroutines.test.*
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class RuntimeTest {
    private fun runtime()=ReloRuntime().apply {
        listOf("settings.save","feed.like","cart.add","hotels.search","chat.send","favorites.save").forEach{action(it){p:JsonElement->p}}
        component("Map"){props->props}.command("fit")
        component("NativeRating"){props->props}
        binding("favorites",HostBinding(JsonObject(emptyMap())))
        navigation=object:RemoteNavigation {override suspend fun navigate(route:String,payload:JsonElement,present:Boolean){};override suspend fun dismiss(){}}
    }
    private fun nodes(n:RenderNode):List<RenderNode> = listOf(n)+n.children.flatMap(::nodes)
    private fun node(s:RemoteSession,type:String)=nodes(s.graph).first{it.type==type}
    private fun texts(s:RemoteSession)=nodes(s.graph).mapNotNull{it.props["text"]?.jsonPrimitive?.content}
    private fun reject(block:()->Unit){try{block();fail("Expected rejection")}catch(e:ReloError){assertTrue(e.message.isNotBlank())}}
    @Test fun allEightUnmodifiedExamplesMount() {
        for(name in listOf("settings","map","social-feed","ecommerce","travel-hotels","ai-chat","shared-explore","shared-hotel-details")) {
            val json=javaClass.getResource("/examples/$name.json")!!.readText()
            runtime().session(RemoteDocument.decode(json)).use{assertTrue(nodes(it.graph).isNotEmpty())}
        }
    }
    @Test fun expressionPrecedenceAndShortCircuit(){
        assertEquals(7.0,evaluateExpression("1 + 2 * 3").number(),0.0)
        assertEquals(JsonPrimitive(false),evaluateExpression("false and missing"))
        assertEquals(JsonPrimitive(true),evaluateExpression("true or missing"))
        assertEquals(JsonPrimitive("x"),evaluateExpression("'x' ?? missing"))
        assertEquals(JsonPrimitive(true),evaluateExpression("1 == 1.0 and -0 == 0"))
        assertEquals(JsonPrimitive(true),evaluateExpression("{a: 1, b: [2]} == {b: [2.0], a: 1.0}"))
        assertEquals(JsonPrimitive(true),evaluateExpression("'\\uE000' < '\\uD800\\uDC00'"))
    }
    @Test fun expressionsRejectCoercionAndInvalidAccess(){
        listOf("'1' + 2","1 and true","1 / 0","1e309","[1][-1]","[1][0.5]","'x'[0]","null.x","missing","{a:1,a:2}","[1,]","01","'\\uD800'").forEach{s->reject{evaluateExpression(s)}}
        assertEquals(JsonNull,evaluateExpression("{}.missing"))
    }
    @Test fun strictEnvelope(){
        val bare=RemoteDocument.decode("""{"source":"<Text text='Hello'/>"}""")
        assertEquals(JsonObject(emptyMap()),bare.data)
        listOf("""{"source":"<Text/>","data":{"a":1,"a":2}}""","""{"source":"<Text/>","format":2}""","""{"source":"<Text/>","props":{}}""","""{"source":"<Text/>","data":null}""","{source:'x'}").forEach{reject{RemoteDocument.decode(it)}}
    }
    @Test fun hostileAndMalformedXmlRejected(){
        listOf("<!DOCTYPE x [<!ENTITY x SYSTEM 'file:///etc/passwd'>]><Text text='&x;'/> ","<UI/>","<UI><Text/><Text/></UI>","<Component name='X'><Text/></Component>","<Column><UI/></Column>","<Text>inline</Text>","<Text text='a' text='b'/>").forEach{reject{runtime().session(RemoteDocument(it))}}
    }
    @Test fun structuralValidation(){
        listOf("<Column><Item name='x' key='x'><Text text='x'/></Item></Column>","<Slot/>","<List bind-items='[]'/>","<Text text='x'><Text text='y'/></Text>","<Column typo='1'/>","<Button title='x' on-missing='return'/>","<Text text='a' bind-text=\"'b'\"/>","<Button title='x' on-press.busy='saving'/>").forEach{reject{runtime().session(RemoteDocument(it))}}
    }
    @Test fun horizontalPagingContract(){
        val fixture=generateSequence(java.io.File(".").canonicalFile){it.parentFile}
            .map{java.io.File(it,"fixtures/horizontal-paging.json")}.first{it.isFile}.readText()
        runtime().session(RemoteDocument.decode(fixture)).close()
        val source="""<Scroll axis="horizontal" paging="true" on-pageChange="emit changed with event"><Row><Text text="A"/></Row></Scroll>"""
        val session=runtime().session(RemoteDocument(source))
        assertEquals(JsonPrimitive(true), node(session,"Scroll").props["paging"])
        session.close()
        reject{runtime().session(RemoteDocument("<Scroll paging='true'><Text text='A'/></Scroll>"))}
        reject{runtime().session(RemoteDocument("<Scroll axis='vertical' paging='true'><Text text='A'/></Scroll>"))}
    }
    @Test fun composedMediaPrimitives(){
        val fixture=generateSequence(java.io.File(".").canonicalFile){it.parentFile}
            .map{java.io.File(it,"fixtures/composed-media-controls.json")}.first{it.isFile}.readText()
        val session=runtime().session(RemoteDocument.decode(fixture))
        assertEquals(JsonPrimitive(0),node(session,"Scroll").props["page"])
        assertTrue(nodes(session.graph).any{it.type=="Icon"})
        session.close()
        reject{runtime().session(RemoteDocument("<Scroll page='0'><Text text='x'/></Scroll>"))}
        reject{runtime().session(RemoteDocument("<Icon name='unknown'/>"))}
        reject{runtime().session(RemoteDocument("<Pressable label='x'/>"))}
    }
    @Test fun preflightChecksHiddenDependenciesButNotUnusedDefinitions(){
        reject{ReloRuntime().session(RemoteDocument("<Column><Map if='false'/></Column>"))}
        ReloRuntime().session(RemoteDocument("<UI><Component name='Unused'><Map/></Component><Text text='ok'/></UI>")).close()
        reject{ReloRuntime().session(RemoteDocument("<Button title='x' on-press='call absent.action'/>"))}
        reject{runtime().session(RemoteDocument("<UI><Component name='Cycle'><Cycle/></Component><Cycle/></UI>"))}
    }
    @Test fun bareAndWrappedRootAgree(){
        val source="<Column state='{x: 1}'><Text bind-text=\"'hello'\"/><Button title='x' on-press='set x to 2'/></Column>"
        val a=runtime().session(RemoteDocument(source));val b=runtime().session(RemoteDocument("<UI>$source</UI>"));assertEquals(texts(a),texts(b));a.close();b.close()
    }
    @Test fun draftSurvivesDataRefreshAndResetClearsIt(){
        val s=runtime().session(RemoteDocument("<Column state='{name: data.name}'><TextField model='name'/><Text bind-text='name'/></Column>",buildJsonObject{put("name","Scott")}))
        s.dispatch(node(s,"TextField").id,"change",buildJsonObject{put("value","Edited")})
        s.updateData(buildJsonObject{put("name","Server")});assertEquals(listOf("Edited"),texts(s))
        s.reset();assertEquals(listOf("Server"),texts(s));s.close()
    }
    @Test fun slotReadsCallerStateAndEventsReturnToCaller(){
        val s=runtime().session(RemoteDocument("""<UI><Component name="Box"><Column state="{privateName: 'callee'}"><Slot/></Column></Component><Column state="{value: 'caller'}"><Box><Text bind-text="value"/><Button title="emit" on-press="emit result with value"/></Box></Column></UI>"""))
        var event:JsonElement?=null;s.onEvent={_,p->event=p};assertEquals(listOf("caller"),texts(s));s.dispatch(node(s,"Button").id,"press");assertEquals(JsonPrimitive("caller"),event);s.close()
    }
    @Test fun templateModelAssignsBeforeExplicitHandler(){
        val source="""<UI><Component name="Picker" props="value"><Button title="next" on-press="emit change with {value: props.value + 1}"/></Component><Column state="{count: 0, observed: 0}"><Picker model="count" on-change="set observed to count"/><Text bind-text="'ok'"/><Text bind-text="observed == 1 and count == 1"/></Column></UI>"""
        // Bool text is rejected: use an explicit expression producing a string for presentation.
        val valid=source.replace("<Text bind-text=\"observed == 1 and count == 1\"/>","<Text if=\"observed == 1 and count == 1\" text=\"ordered\"/>")
        val s=runtime().session(RemoteDocument(valid));s.dispatch(node(s,"Button").id,"press");assertTrue("ordered" in texts(s));s.close()
    }
    @Test fun stagedUpdateAndReplacementPreserveOldGraph(){
        val s=runtime().session(RemoteDocument("<Text bind-text='data.text'/>",buildJsonObject{put("text","old")}));val old=s.graph
        reject{s.updateData(buildJsonObject{put("text",42)})};assertSame(old,s.graph);assertEquals("old",s.data["text"]!!.string())
        reject{s.replace(RemoteDocument("<Unknown/>"))};assertSame(old,s.graph)
        s.updateData(buildJsonObject{put("text","new")});assertEquals(listOf("new"),texts(s));s.close()
    }
    @Test fun badDynamicRenderRecoversWithoutRollingBackScriptState(){
        val s=runtime().session(RemoteDocument("""<Column state="{value: 'ok'}"><Text bind-text="value"/><Button title="bad" on-press="set value to 1"/><Button title="good" on-press="set value to 'fixed'"/></Column>"""));val errors=mutableListOf<ReloError>();s.onError={errors+=it}
        val buttons=nodes(s.graph).filter{it.type=="Button"};s.dispatch(buttons[0].id,"press");assertEquals(listOf("ok"),texts(s));assertEquals(1,errors.size)
        s.dispatch(buttons[1].id,"press");assertEquals(listOf("fixed"),texts(s));s.close()
    }
    @Test fun keyedStateSurvivesReorderAndRemovedStateIsDestroyed(){
        fun data(vararg ids:String)=buildJsonObject{put("items",JsonArray(ids.map{JsonPrimitive(it)}))}
        val s=runtime().session(RemoteDocument("""<List bind-items="data.items"><Item name="item" key="item"><Column state="{open: false}"><Button bind-title="item" on-press="toggle open"/><Text if="open" bind-text="item"/></Column></Item></List>""",data("a","b")))
        s.dispatch(node(s,"Button").id,"press");s.updateData(data("b","a"));assertEquals(listOf("a"),texts(s));s.updateData(data("b"));s.updateData(data("a","b"));assertTrue(texts(s).isEmpty());reject{s.updateData(data("a","a"))};s.close()
    }
    @Test fun showRetainsIdentityWhileIfRemoves(){
        val s=runtime().session(RemoteDocument("""<Column state="{visible: true}"><Button title="toggle" on-press="toggle visible"/><Text show="visible" text="retained"/><Text if="visible" text="conditional"/></Column>"""));val id=nodes(s.graph).first{it.props["text"]==JsonPrimitive("retained")}.id
        s.dispatch(node(s,"Button").id,"press");assertEquals(id,node(s,"Text").id);assertFalse(node(s,"Text").shown);assertEquals(1,nodes(s.graph).count{it.type=="Text"});s.close()
    }
    @Test fun scriptBlocksRequireSeparatorsAndFinallyRuns(){
        for (script in listOf("set x to 1 set y to 2", "set x to 1\nset y to 2", "try return end")) {
            reject { RemoteDocument("<Button title='Run' on-press='$script'/>") }
        }
        val s=runtime().session(RemoteDocument("""<Column state="{done: false}"><Button title="run" on-press="try return finally set done to true end"/><Text if="done" text="done"/></Column>"""));s.dispatch(node(s,"Button").id,"press");assertEquals(listOf("done"),texts(s));s.close()
    }
    @Test fun busyDropsDuplicatesAndClearsAfterAction()=runTest {
        val deferred=CompletableDeferred<JsonElement>();var calls=0
        val r=ReloRuntime(UnconfinedTestDispatcher(testScheduler)).apply{action("test.save"){_:JsonElement->calls++;deferred.await()}}
        val s=r.session(RemoteDocument("""<Column state="{busy: false, done: false}"><Button title="save" on-press.busy="busy" on-press="call test.save; set done to true"/><Progress show="busy"/><Text if="done" text="done"/></Column>"""));val id=node(s,"Button").id
        s.dispatch(id,"press");s.dispatch(id,"press");assertEquals(1,calls);assertTrue(node(s,"Progress").shown)
        deferred.complete(JsonNull);runCurrent();assertFalse(node(s,"Progress").shown);assertEquals(listOf("done"),texts(s));s.close()
    }
    @Test fun latestCancelsOldContinuation()=runTest {
        val calls=mutableListOf<CompletableDeferred<JsonElement>>()
        val r=ReloRuntime(UnconfinedTestDispatcher(testScheduler)).apply{action("test.search"){_:JsonElement->CompletableDeferred<JsonElement>().also{calls+=it}.await()}}
        val s=r.session(RemoteDocument("""<Column state="{query: '', result: ''}"><TextField model="query" on-change.latest="call test.search with event into response; set result to response"/><Text bind-text="result"/></Column>"""));val id=node(s,"TextField").id
        s.dispatch(id,"change",buildJsonObject{put("value","first")});s.dispatch(id,"change",buildJsonObject{put("value","second")});calls[1].complete(JsonPrimitive("latest"));calls[0].complete(JsonPrimitive("stale"));runCurrent();assertEquals(listOf("latest"),texts(s));s.close()
    }
    @Test fun attachmentConflictClosedSessionAndHostBinding(){
        val binding=HostBinding(JsonPrimitive("initial"));val r=ReloRuntime().binding("name",binding);val s=r.session(RemoteDocument("<Text bind-text='host.name'/>"));val a=Any();s.attach(a,render={},command={_,_,_->JsonNull});reject{s.attach(Any(),render={},command={_,_,_->JsonNull})};binding.update(JsonPrimitive("updated"));assertEquals(listOf("updated"),texts(s));s.detach(a);s.close();s.close();reject{s.updateData(JsonObject(emptyMap()))};reject{s.attach(a,render={},command={_,_,_->JsonNull})}
    }
    @Serializable data class Props(val count:Int,val label:String="default")
    @Test fun inferredLiteralDecoding(){
        assertEquals(Props(3),decodeProps(Props.serializer(),mapOf("count" to PropValue(JsonPrimitive("3"),true))))
        reject{decodeProps(Props.serializer(),mapOf("count" to PropValue(JsonPrimitive("3"))))}
        reject{decodeProps(Props.serializer(),mapOf("count" to PropValue(JsonPrimitive(1.5))))}
        reject{decodeProps(Props.serializer(),mapOf("count" to PropValue(JsonPrimitive(1)),"unknown" to PropValue(JsonNull)))}
    }
    @Test fun duplicateRegistrationPoisonsSetupWithoutReplacingOriginal(){val r=ReloRuntime();r.action("test.call"){_:JsonElement->JsonNull};r.action("test.call"){_:JsonElement->JsonNull};reject{r.session(RemoteDocument("<Text text='x'/>"))}}
}

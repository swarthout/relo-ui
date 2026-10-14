package com.relo_ui.core

import com.relo_ui.internal.rust.RustSession
import com.relo_ui.internal.rust.validatePortableDocument
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

/** Native scheduling/decoding facade; document semantics and logical state live in Rust. */
class RemoteSession internal constructor(runtime:ReloRuntime,document:RemoteDocument):AutoCloseable {
    private val ownerThread=Thread.currentThread()
    private val scope=CoroutineScope(SupervisorJob()+runtime.dispatcher)
    private val components=runtime.components.toMap()
    private val adapters=components.mapValues {it.value.platformAdapter}
    private val actions=runtime.actions.toMap()
    private val bindings=runtime.bindings.toMap()
    private val navigation=runtime.navigation
    private val jobs=mutableMapOf<ULong,Job>()
    private val deadlines=mutableMapOf<ULong,Job>()
    private val unsubscribers=mutableListOf<()->Unit>()
    private val turns=ArrayDeque<String>()
    private val deferred=ArrayDeque<()->Unit>()
    private var drainingDeferred=false
    private var processing=false
    private var mutating=false
    private var publishing=false
    private var writingBinding=false
    private var attachment:Any?=null
    private var attachmentToken:String?=null
    private var render:((RenderNode)->Unit)?=null
    private var command:(suspend (String,String,JsonElement)->JsonElement)?=null
    private var release:(()->Unit)?=null
    private var active:()->Boolean={true}
    private val engine:RustSession
    var document:RemoteDocument=document;private set
    var data:JsonObject=document.data;private set
    var graph:RenderNode;private set
    var isClosed=false;private set
    var onError:((ReloError)->Unit)?=null
    var onEvent:((String,JsonElement)->Unit)?=null
    fun nativeAdapter(name:String):Any?=adapters[name]
    init {
        val portable=Json.parseToJsonElement(rustCall {validatePortableDocument(document.envelope().toString())}).jsonObject
        val routes=portable["requirements"]?.jsonObject?.get("routes")?.jsonArray.orEmpty()
        val registrations=buildJsonObject {
            put("components",JsonObject(components.mapValues {(_,c)->buildJsonObject {put("events",JsonArray(c.events.map(::JsonPrimitive)));put("commands",JsonArray(c.commands.map(::JsonPrimitive)));put("maximum_children",c.maximumChildren)}}))
            put("actions",JsonArray(actions.keys.map(::JsonPrimitive)));put("bindings",JsonArray(bindings.keys.map(::JsonPrimitive)))
            put("navigation",navigation!=null);put("unsupported_routes",JsonArray(routes.filter {navigation?.supports(it.jsonPrimitive.content)==false}))
        }
        engine=rustCall {RustSession(document.envelope().toString(),registrations.toString(),host().toString())}
        try {graph=decodeGraph(Json.parseToJsonElement(engine.snapshot()).jsonObject)} catch(e:Throwable) {engine.shutdown();engine.close();scope.cancel();throw e}
        bindings.values.forEach {binding->unsubscribers+=binding.observe {checkThread();if(!isClosed&&!writingBinding)perform {rustCall {engine.updateHost(host().toString())}}}}
    }
    private fun host()=JsonObject(bindings.mapValues {it.value.value})
    private fun checkThread(){if(Thread.currentThread()!=ownerThread)fail("Session must be used on its owning thread")}
    private fun checkOpen(){checkThread();if(isClosed)fail("Session is closed","closedSession")}
    private fun report(error:Throwable){onError?.invoke(error as? ReloError ?: ReloError("unavailable","Host operation failed"))}
    private fun decodeGraph(snapshot:JsonObject):RenderNode {
        val inputs=snapshot.getValue("native_inputs").jsonObject
        // Decode all custom inputs before accepting any graph/native update.
        fun node(value:JsonObject):RenderNode {
            val id=value.getValue("id").jsonPrimitive.content;val type=value.getValue("type").jsonPrimitive.content
            val custom=components[type]
            val native=if(custom!=null) {
                val props=inputs.getValue(id).jsonObject.mapValues {(_,item)->val prop=item.jsonObject;PropValue(prop.getValue("value"),prop.getValue("literal").jsonPrimitive.boolean)}
                try {custom.decode(props)}catch(e:ReloError){throw e}catch(e:Exception){fail("Invalid native props")}
            }else value["geometry"]?.takeUnless {it==JsonNull}?.jsonArray?.let {list->IconGeometry(list.map {item->val c=item.jsonObject;IconCommand(c.getValue("kind").jsonPrimitive.content.single(),c.getValue("values").jsonArray.map {it.jsonPrimitive.double})})}
            val theme=value.getValue("theme").jsonObject
            return RenderNode(id,type,value.getValue("props").jsonObject,native,value.getValue("classes").jsonPrimitive.content,value.getValue("shown").jsonPrimitive.boolean,value.getValue("children").jsonArray.map {node(it.jsonObject)},value["ref"]?.takeUnless {it==JsonNull}?.jsonPrimitive?.content,
                DocumentTheme(theme.getValue("colors").jsonObject,theme.getValue("radii").jsonObject,theme.getValue("fonts").jsonObject,theme.getValue("recipes").jsonObject),value["presentation_anchor"]?.takeUnless {it==JsonNull}?.jsonPrimitive?.content,value["label_target"]?.takeUnless {it==JsonNull}?.jsonPrimitive?.content)
        }
        return node(snapshot.getValue("graph").jsonObject)
    }
    private fun cancelled(turn:JsonObject){turn.getValue("cancelled").jsonArray.forEach {val token=it.jsonPrimitive.content.toULong();jobs.remove(token)?.cancel();deadlines.remove(token)?.cancel()}}
    private fun perform(operation:()->String) {
        if(processing||publishing||mutating){deferred.add {perform(operation)};return}
        accept(operation())
    }
    private fun drainDeferred() {
        if(processing||publishing||mutating||drainingDeferred)return
        drainingDeferred=true
        try {
        var count=0
        while(deferred.isNotEmpty()&&!isClosed){if(++count>64){deferred.clear();report(ReloError("limitExceeded","Deferred mutation limit"));break};deferred.removeFirst().invoke()}
        }finally {drainingDeferred=false}
    }
    private fun accept(raw:String) {
        if(isClosed)return
        if(turns.size>=64){report(ReloError("limitExceeded","Event queue limit"));return}
        turns.add(raw);if(processing)return
        processing=true;var count=0
        try {
            while(turns.isNotEmpty()&&!isClosed) {
                if(++count>64){turns.clear();report(ReloError("limitExceeded","Event cycle limit"));break}
                var turn=Json.parseToJsonElement(turns.removeFirst()).jsonObject
                var graphs=0
                while(!isClosed) {
                    if(++graphs>128){report(ReloError("limitExceeded","Graph checkpoint limit"));break}
                    cancelled(turn)
                    turn.getValue("errors").jsonArray.forEach {d->val e=d.jsonObject;report(ReloError(e.getValue("code").jsonPrimitive.content,e.getValue("message").jsonPrimitive.content,e["location"]?.takeUnless {it==JsonNull}?.jsonPrimitive?.content))}
                    if(isClosed)break
                    val candidate=turn["candidate"]?.takeUnless {it==JsonNull}?.jsonObject
                    if(candidate!=null) {
                        val next=try {decodeGraph(candidate)}catch(e:Exception){report(e);if(isClosed)return;turn=Json.parseToJsonElement(engine.abort()).jsonObject;continue}
                        if(isClosed)return
                        turn=Json.parseToJsonElement(rustCall {engine.commit(candidate.getValue("token").jsonPrimitive.content.toULong())}).jsonObject
                        graph=next;publish();continue
                    }
                    turn.getValue("outputs").jsonArray.forEach {output->val value=output.jsonObject;if(!isClosed)onEvent?.invoke(value.getValue("name").jsonPrimitive.content,value.getValue("payload"))}
                    turn.getValue("effects").jsonArray.forEach {effect->if(!isClosed)execute(effect.jsonObject)}
                    break
                }
            }
        }catch(e:Exception){report(e)}finally {processing=false}
        drainDeferred()
    }
    private fun publish() {
        publishing=true
        try {render?.invoke(graph)}finally {publishing=false}

    }
    private fun execute(effect:JsonObject) {
        val token=effect.getValue("id").jsonPrimitive.content.toULong()
        val kind=effect.getValue("kind").jsonPrimitive.content;val name=effect.getValue("name").jsonPrimitive.content;val payload=effect.getValue("payload")
        val job=scope.launch(start=CoroutineStart.LAZY) {
            val response=try {
                val result=withTimeout(effect.getValue("timeout_ms").jsonPrimitive.long) {
                    when(kind) {
                        "call"->actions[name]?.invoke(payload) ?: fail("Missing action","unavailable")
                        "command"->command?.invoke(effect.getValue("target").jsonPrimitive.content,name,payload) ?: fail("Surface detached","missingRef")
                        "binding"->{writingBinding=true;try {bindings[name]?.write(payload) ?: fail("Unknown binding")}finally {writingBinding=false};JsonObject(emptyMap())}
                        "navigate","present"->{navigation?.navigate(name,payload,kind=="present") ?: fail("Route unavailable","routeUnavailable");JsonObject(emptyMap())}
                        "dismiss"->{navigation?.dismiss() ?: fail("Route unavailable","routeUnavailable");JsonObject(emptyMap())}
                        else->fail("Unknown effect")
                    }
                }
                buildJsonObject {put("result",snapshot(result))}
            }catch(e:CancellationException) {
                if(e !is TimeoutCancellationException)return@launch
                buildJsonObject {put("error",ReloError("timeout","Action timed out").value())}
            }catch(e:Exception) {buildJsonObject {put("error",(e as? ReloError ?: ReloError("unavailable","Host operation failed")).value())}}
            if(!isClosed&&jobs.remove(token)!=null){deadlines.remove(token)?.cancel();perform {rustCall {engine.complete(token,response.toString())}};if(kind=="binding"&&!isClosed)perform {rustCall {engine.updateHost(host().toString())}}}
        }
        jobs[token]=job
        deadlines[token]=scope.launch(start=CoroutineStart.LAZY) {
            delay(effect.getValue("timeout_ms").jsonPrimitive.long)
            if(!isClosed){jobs.remove(token)?.let {it.cancel();deadlines.remove(token);perform {rustCall {engine.timeout(token)}}}}
        }
        deadlines[token]!!.start();job.start()
    }
    fun updateData(data:JsonObject) {checkOpen();if(publishing||processing||mutating){deferred.add {updateData(data)};return};mutating=true;try{update(data,false)}finally{mutating=false;drainDeferred()}}
    private fun update(value:JsonObject,reset:Boolean) {
        val candidate=Json.parseToJsonElement(rustCall {engine.prepareUpdate(value.toString(),reset)}).jsonObject
        val next=try {decodeGraph(candidate)}catch(e:Exception){if(!isClosed)engine.abort();throw e}
        checkOpen()
        val turn=rustCall {engine.commit(candidate.getValue("token").jsonPrimitive.content.toULong())}
        data=snapshot(value).record();graph=next;publish();accept(turn)
    }
    fun reset(data:JsonObject=this.data){replace(RemoteDocument(document.source,data,document.format))}
    fun replace(document:RemoteDocument) {
        checkOpen();if(publishing||processing||mutating){deferred.add {replace(document)};return}
        mutating=true
        try {
        val candidate=Json.parseToJsonElement(rustCall {engine.prepareReplace(document.envelope().toString())}).jsonObject
        val next=try {decodeGraph(candidate)}catch(e:Exception){if(!isClosed)engine.abort();throw e}
        checkOpen()
        val turn=rustCall {engine.commit(candidate.getValue("token").jsonPrimitive.content.toULong())}
        this.document=document;data=document.data;graph=next;publish();accept(turn)
        }finally {mutating=false;drainDeferred()}
    }
    fun attach(owner:Any,active:()->Boolean={true},render:(RenderNode)->Unit,command:suspend (String,String,JsonElement)->JsonElement,onClose:()->Unit={}) {
        checkOpen();if(attachment!=null&&attachment!==owner)fail("Session already attached","attachmentConflict")
        val token=attachmentToken ?: "surface-${System.identityHashCode(owner)}"
        rustCall {engine.attach(token,active())};attachment=owner;attachmentToken=token;this.active=active;this.render=render;this.command=command;release=onClose
        try {render(graph)}catch(e:Exception){detach(owner);throw e}
    }
    fun detach(owner:Any){checkThread();if(attachment===owner){attachmentToken?.let(engine::detach);attachment=null;attachmentToken=null;render=null;command=null;release=null;active={true}}}
    fun dispatch(id:String,event:String,payload:JsonElement=JsonObject(emptyMap())) {checkOpen();val value=snapshot(payload);perform {engine.setEnabled(active());rustCall {engine.dispatch(id,event,value.toString())}}}
    override fun close() {
        checkThread();if(isClosed)return;isClosed=true
        engine.shutdown();engine.close();scope.cancel();jobs.clear();deadlines.clear();unsubscribers.forEach {it()};unsubscribers.clear();turns.clear();deferred.clear()
        val callback=release;release=null;attachment=null;render=null;command=null;onEvent=null;onError=null;callback?.invoke()
    }
}

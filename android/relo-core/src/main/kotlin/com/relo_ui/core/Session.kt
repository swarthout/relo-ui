package com.relo_ui.core

import kotlinx.coroutines.*
import kotlinx.serialization.json.*
import kotlin.coroutines.coroutineContext

/** Immutable, evaluated native node. No Android objects are stored in a logical session. */
data class RenderNode(val id:String,val type:String,val props:JsonObject,val decoded:Any?,val classes:String,val shown:Boolean,val children:List<RenderNode>,val ref:String?=null,val theme:DocumentTheme=DocumentTheme(),val presentationAnchor:String?=null,val labelTarget:String?=null,val revision:Long=0)
internal data class Environment(val values:Map<String,JsonElement>,val scopes:List<String>,val boundary:String,val refScope:String,val theme:DocumentTheme=DocumentTheme(),val parentRefScope:String?=null,val gridColumns:JsonElement?=null)
internal data class Target(val element:Element,val env:Environment)
internal data class Boundary(val caller:String?,val root:Boolean)
internal data class FillContent(val children:List<Element>,val env:Environment,val inheritedFills:Map<String,FillContent> = emptyMap())
private class Returned:RuntimeException()

class RemoteSession internal constructor(runtime:ReloRuntime,document:RemoteDocument) : AutoCloseable {
    var motionEpoch=0L;private set
    var hasPresented=false;private set
    var motionPolicy:MotionPolicy=runtime.motionPolicy
        set(value){if(field!=value){field=value;render?.invoke(graph)}}
    private val owner=Thread.currentThread()
    private val dispatcher=runtime.dispatcher
    private val scope=CoroutineScope(SupervisorJob()+dispatcher)
    private val components=runtime.components.toMap()
    private val nativeAdapters=runtime.components.mapValues {it.value.platformAdapter}
    fun nativeAdapter(name:String):Any? = nativeAdapters[name]
    private val actions=runtime.actions.toMap()
    private val bindings=runtime.bindings.toMap()
    private val navigation=runtime.navigation
    var document:RemoteDocument=document;private set
    var data:JsonObject=document.data;private set
    var graph:RenderNode;private set
    var isClosed=false;private set
    var onError:((ReloError)->Unit)?=null
    var onEvent:((String,JsonElement)->Unit)?=null
    private var states=linkedMapOf<String,JsonObject>()
    private var targets=mapOf<String,Target>()
    private var boundaries=mapOf<String,Boundary>()
    private var refs=mapOf<String,String>()
    private var busyOwners=mapOf<Pair<String,String>,String>()
    private val jobs=mutableMapOf<String,Job>()
    private val generations=mutableMapOf<String,Int>()
    private val unsubscribers=mutableListOf<()->Unit>()
    private var attachment:Any?=null
    private var closeAttachment: (() -> Unit)? = null
    private var render:((RenderNode)->Unit)?=null
    private var command: (suspend (String,String,JsonElement)->JsonElement)?=null
    private var eventsEnabled:()->Boolean={true}
    private val queue=ArrayDeque<Triple<String,String,JsonElement>>()
    private var draining=false
    private var renderDirty=false
    private var nextRevision=0L
    private data class ExpressionKey(val expression:Expr,val refScope:String)
    private data class CachedExpression(val dependencies:Set<ExpressionDependency>,val inputs:Map<ExpressionDependency,JsonElement?>,val value:JsonElement,val work:Int)
    private data class CachedProps(val raw:Map<String,PropValue>,val values:JsonObject,val decoded:Any?)
    private data class CachedClasses(val authored:String,val theme:DocumentTheme,val expanded:String)
    private var expressionCache=emptyMap<ExpressionKey,CachedExpression>()
    private var propsCache=emptyMap<String,CachedProps>()
    private var classesCache=emptyMap<String,CachedClasses>()
    private val outputs=ArrayDeque<()->Unit>()
    private var destroying=false
    private var publishing=false
    private val deferred=ArrayDeque<()->Unit>()
    init {
        validateDocument(document,components,actions.keys,navigation,bindings.keys)
        val stage=prepare(document,data,emptyMap());graph=stage.graph;commit(stage,false)
        bindings.values.forEach{b->unsubscribers+=b.observe{checkThread();if(!isClosed){renderDirty=true;flush()}}}
    }
    private fun checkThread(){if(Thread.currentThread()!=owner)fail("Session must be used on its owning thread")}
    private fun checkOpen(){checkThread();if(isClosed)fail("Session is closed","closedSession")}
    private fun report(e:Throwable){val error=e as? ReloError?:ReloError("unavailable","Host operation failed");onError?.invoke(error)}
    private fun read(env:Environment,name:String,store:Map<String,JsonObject> = states):JsonElement {
        if(name=="host")return JsonObject(bindings.mapValues{it.value.value})
        for(id in env.scopes.asReversed())store[id]?.get(name)?.let{return it}
        return env.values[name]?:fail("Unbound identifier: $name","expressionError")
    }
    private data class Stage(val graph:RenderNode,val states:LinkedHashMap<String,JsonObject>,val targets:Map<String,Target>,val boundaries:Map<String,Boundary>,val refs:Map<String,String>,val busy:Map<Pair<String,String>,String>,val expressions:Map<ExpressionKey,CachedExpression>,val props:Map<String,CachedProps>,val classes:Map<String,CachedClasses>)
    private fun prepare(doc:RemoteDocument,data:JsonObject,old:Map<String,JsonObject>):Stage {
        val cachedExpressions=linkedMapOf<ExpressionKey,CachedExpression>();val cachedProps=linkedMapOf<String,CachedProps>();val cachedClasses=linkedMapOf<String,CachedClasses>()
        val budget=Budget();val next=linkedMapOf<String,JsonObject>();val infos=linkedMapOf<String,Target>();val bounds=linkedMapOf("root" to Boundary(null,true));val refMap=linkedMapOf<String,String>();val busy=linkedMapOf<Pair<String,String>,String>()
        var count=0;var iconSegments=0;var iconBytes=0
        fun eval(e:Expr,env:Environment):JsonElement {
            val key=ExpressionKey(e,env.refScope);val cached=expressionCache[key]
            val dependencies=cached?.dependencies?:e.dependencies()
            val inputs=dependencies.associateWith { d->val value=try{read(env,d.name,next)}catch(_:ReloError){null};if(d.field!=null)(value as? JsonObject)?.get(d.field)else value }
            if(cached!=null&&cached.inputs==inputs){budget.tick(cached.work);cachedExpressions[key]=cached;return cached.value}
            val before=budget.work;val value=e.eval({read(env,it,next)},budget)
            cachedExpressions[key]=CachedExpression(dependencies,inputs,value,budget.work-before);return value
        }
        fun key(v:JsonElement):String = when {v is JsonPrimitive&&v.isString->"s${v.content.length}:${v.content}";v is JsonPrimitive&&v.doubleOrNull!=null->"n${v.number()}";else->fail("Key must be string or number")}
        fun expand(e:Element,outer:Environment,parent:String,fills:Map<String,FillContent> = emptyMap(),extraClass:String="",root:Boolean=false):List<RenderNode> {
            budget.tick();if(++count>10_000)fail("Instance limit","limitExceeded")
            if(e.tag=="Slot") {
                val content=fills[e.attributes["name"]?:"default"]
                return (content?.children?:e.children).flatMap{expand(it,content?.env?.copy(theme=outer.theme,gridColumns=outer.gridColumns)?:outer,"$parent/slot${e.site}",content?.inheritedFills?:fills)}
            }
            if(e.tag=="For") {
                val variable=e.attributes.getValue("each");if(outer.scopes.any{next[it]?.containsKey(variable)==true}||variable in outer.values)fail("Item variable shadows scope")
                val items=eval(e.expressions.getValue("in"),outer).list();val seen=mutableSetOf<String>()
                return items.flatMap{item->val env=outer.copy(values=outer.values+(variable to item));val k=key(eval(expression(e.attributes.getValue("key")),env));if(!seen.add(k))fail("Duplicate repetition key");e.children.flatMap{expand(it,env.copy(refScope="${outer.refScope}/for${e.site}/$k"),"$parent/for${e.site}/$k",fills)}}
            }
            if(e.tag in structural)fail("Unexpected structural node ${e.tag}")
            if(e.expressions["if"]?.let{!eval(it,outer).bool()}==true)return emptyList()
            val explicit=e.expressions["bind-key"]?.let{key(eval(it,outer))}?:e.attributes["key"]?.let{"s${it.length}:$it"}?:""
            val id="$parent/${e.site}:${e.tag}:$explicit"
            var env=outer
            e.expressions["state"]?.let { initializer->
                val value=old[id]?:eval(initializer,outer).record()
                value.keys.forEach{field->localName(field);if(outer.scopes.any{next[it]?.containsKey(field)==true}||field in outer.values)fail("State shadows scope: $field")}
                next[id]=value;env=outer.copy(scopes=outer.scopes+id)
            }
            infos[id]=Target(e,env)
            for((event,h) in e.handlers)h.busy?.let{field->val ownerId=env.scopes.lastOrNull{next[it]?.containsKey(field)==true}?:fail("Missing busy field");next.getValue(ownerId).getValue(field).bool();val ownerKey=ownerId to field;if(busy.put(ownerKey,"$id/$event")!=null)fail("Busy field has multiple owners");if(old[ownerId]==null&&next.getValue(ownerId)[field]!=JsonPrimitive(false))fail("Busy must initialize false")}
            val shown=e.expressions["show"]?.let{eval(it,env).bool()}?:true
            val classes=listOf(e.expressions["bind-class"]?.let{eval(it,env).string()}?:e.attributes["class"]?:"",extraClass).filter{it.isNotBlank()}.joinToString(" ")
            val props=linkedMapOf<String,PropValue>()
            for((a,v)in e.attributes){if(a.startsWith("on-")||a in setOf("if","show","state","key","bind-key","class","bind-class","model","ref"))continue;val name=a.removePrefix("bind-");props[name]=if(a.startsWith("bind-"))PropValue(eval(e.expressions.getValue(a),env))else PropValue(JsonPrimitive(v),true)}
            e.attributes["model"]?.let{props["value"]=PropValue(eval(expression(it),env))}
            val definition=doc.definitions[e.tag]
            if(definition!=null) {
                val resolved=linkedMapOf<String,JsonElement>();for((name,default)in definition.props)resolved[name]=props[name]?.value?:default?.eval({fail("Nonconstant default")},budget)?:fail("Missing template prop $name")
                bounds[id]=Boundary(id,root)
                val childEnv=Environment(mapOf("props" to JsonObject(resolved)),emptyList(),id,id,env.theme,env.refScope,env.gridColumns)
                val supplied=linkedMapOf<String,FillContent>();e.children.filter{it.tag=="Fill"}.forEach{supplied[it.attributes.getValue("slot")]=FillContent(it.children,env,fills)}
                val default=e.children.filter{it.tag!="Fill"};if(default.isNotEmpty())supplied["default"]=FillContent(default,env,fills)
                val rendered=expand(definition.root,childEnv,"$id/component",supplied,classes).map{it.copy(shown=shown&&it.shown)}
                e.attributes["ref"]?.let {ref->if(rendered.size!=1)fail("Template ref requires one native root");val k="${env.refScope}/$ref";if(refMap.put(k,rendered.single().id)!=null)fail("Duplicate ref")}
                return rendered
            }
            if(e.tag=="Grid"&&"columns" !in props)props["columns"]=PropValue(env.gridColumns?:JsonPrimitive(1))
            val native=components[e.tag]
            val cached=propsCache[id]?.takeIf {it.raw==props}
            val decoded=try{if(cached!=null)cached.decoded else native?.decode?.invoke(props)}catch(error:ReloError){throw error}catch(error:Exception){fail("Invalid ${e.tag} props")}
            if(e.tag=="Grid"&&"columns" !in props)props["columns"]=PropValue(env.gridColumns?:JsonPrimitive(1))
            val values=if(cached!=null)cached.values else if(native==null)validateBuiltin(e.tag,props)else JsonObject(props.mapValues{it.value.value})
            cachedProps[id]=CachedProps(props.toMap(),values,decoded)
            if(values["semantics"]==JsonPrimitive("table"))env=env.copy(gridColumns=values["columns"]?:JsonPrimitive(3))
            if(e.tag=="Theme")env=env.copy(theme=env.theme.merging(values.getValue("tokens").record()))
            if(e.tag=="Theme"&&values.containsKey("motion")){val policy=when(values.getValue("motion").string()){ "system"->MotionPolicy.System;"reduced"->MotionPolicy.Reduced;"off"->MotionPolicy.Off;else->fail("Invalid motion policy") };if(env.theme.motion!=MotionPolicy.Off&&(policy==MotionPolicy.Off||env.theme.motion==MotionPolicy.System))env=env.copy(theme=env.theme.copy(motion=policy))}
            val classCache=classesCache[id]?.takeIf {it.authored==classes&&it.theme==env.theme}
            val expandedClasses=if(classCache!=null)classCache.expanded else {env.theme.validateTokens(classes);val expanded=env.theme.expand(classes,e.tag in setOf("Pressable","Button","TextField","TextArea","Toggle","Checkable","Range","Split"));env.theme.validateTokens(expanded);validateClasses(expanded,e.tag);expanded}
            cachedClasses[id]=CachedClasses(classes,env.theme,expandedClasses)
            e.attributes["ref"]?.let{ref->val k="${env.refScope}/$ref";if(refMap.put(k,id)!=null)fail("Duplicate ref: $ref")}
            val children=if(e.tag=="List") {
                val item=e.children[0];val variable=item.attributes.getValue("name");val seen=mutableSetOf<String>();val entries=values.getValue("items").list()
                if(entries.isEmpty())e.children.getOrNull(1)?.children?.flatMap{expand(it,env,"$id/empty",fills)}?:emptyList()
                else entries.flatMap{value->if(variable in reserved||env.scopes.any{next[it]?.containsKey(variable)==true}||variable in env.values)fail("Item variable shadows scope");val itemEnv=env.copy(values=env.values+(variable to value));val k=key(eval(expression(item.attributes.getValue("key")),itemEnv));if(!seen.add(k))fail("Duplicate list key");expand(item.children.single(),itemEnv.copy(refScope="${env.refScope}/list${e.site}/$k"),"$id/item/$k",fills)}
            }else e.children.flatMap{expand(it,env,id,fills)}
            if(e.tag=="View"&&children.size>1||e.tag in setOf("Scroll","Theme","Direction","Popup","Checkable","Gesture")&&children.size!=1||e.tag=="Split"&&children.size!=3)fail("Invalid child count for ${e.tag}")
            if(native!=null&&children.size>native.maximumChildren)fail("Native child limit")
            val geometry=if(e.tag=="Icon"&&"paths" in values) {
                val paths=values.getValue("paths").list().map {it.string()}
                val result=IconGeometry.cached(paths)
                iconSegments+=result.commands.size;iconBytes+=paths.sumOf {it.toByteArray(Charsets.UTF_8).size}+result.commands.sumOf {8+it.values.size*8}
                if(iconSegments>16384||iconBytes>524288)fail("Document icon geometry limit","limitExceeded")
                budget.tick(result.commands.size);result
            }else null
            return listOf(RenderNode(id,e.tag,values,decoded?:geometry,expandedClasses,shown,children,e.attributes["ref"],env.theme))
        }
        val roots=expand(doc.root,Environment(mapOf("data" to data),emptyList(),"root","root"),"root",root=true)
        if(roots.size!=1)fail("Document root must render exactly one node")
        val total=next.values.sumOf{it.toString().length}+data.toString().length
        if(total>8*1024*1024)fail("Retained value limit","limitExceeded")
        fun anchors(node:RenderNode):RenderNode {
            val target=infos[node.id]
            val anchor=if(node.type=="Popup"&&node.props["mode"]==JsonPrimitive("anchored"))listOfNotNull(target?.env?.refScope,target?.env?.parentRefScope).firstNotNullOfOrNull {refMap["$it/${node.props["anchor"]?.string()}"]}else null
            if(node.type=="Popup"&&node.props["mode"]==JsonPrimitive("anchored")&&node.props["value"]==JsonPrimitive(true)&&anchor==null)fail("Popup anchor unavailable","missingRef")
            val name=(node.props["target"] as? JsonPrimitive)?.content?.takeIf {it.isNotEmpty()}
            val labelTarget=if(node.type=="Text"&&name!=null)listOfNotNull(target?.env?.refScope,target?.env?.parentRefScope).firstNotNullOfOrNull {refMap["$it/$name"]}else null
            if(node.type=="Text"&&name!=null&&labelTarget==null)fail("Label target unavailable","missingRef")
            return node.copy(children=node.children.map(::anchors),presentationAnchor=anchor,labelTarget=labelTarget)
        }
        return Stage(anchors(roots.single()),next,infos,bounds,refMap,busy,cachedExpressions,cachedProps,cachedClasses)
    }
    private fun commit(stage:Stage,publish:Boolean=true,forcePublish:Boolean=false) {
        val removed=targets.keys-stage.targets.keys
        destroying=true;try{for(id in removed)jobs.keys.filter{it.startsWith("$id/")}.toList().forEach{generations[it]=(generations[it]?:0)+1;jobs.remove(it)?.cancel()}}finally{destroying=false}
        val previous=linkedMapOf<String,RenderNode>()
        fun collect(node:RenderNode){previous[node.id]=node;node.children.forEach(::collect)}
        collect(graph)
        fun retain(node:RenderNode):RenderNode {
            val children=node.children.map(::retain);val old=previous[node.id]
            if(old!=null&&old.revision!=0L&&old.type==node.type&&equal(old.props,node.props)&&old.classes==node.classes&&old.shown==node.shown&&old.ref==node.ref&&old.theme==node.theme&&old.presentationAnchor==node.presentationAnchor&&old.labelTarget==node.labelTarget&&old.children.map {it.revision}==children.map {it.revision})return old
            return node.copy(children=children,revision=++nextRevision)
        }
        val nextGraph=retain(stage.graph);val changed=nextGraph.revision!=graph.revision
        expressionCache=stage.expressions;propsCache=stage.props;classesCache=stage.classes;renderDirty=false
        states=stage.states;targets=stage.targets;boundaries=stage.boundaries;refs=stage.refs;busyOwners=stage.busy;graph=nextGraph
        if(publish&&(changed||forcePublish)){publishing=true;try{render?.invoke(graph)}finally{publishing=false};while(deferred.isNotEmpty())deferred.removeFirst().invoke()}
    }
    private fun flush(){if(isClosed)return;if(renderDirty)try{commit(prepare(document,data,states))}catch(e:ReloError){report(e)};var count=0;while(outputs.isNotEmpty()&&!isClosed){if(++count>64){outputs.clear();report(ReloError("limitExceeded","Event cycle limit"));break};outputs.removeFirst().invoke()}}
    fun updateData(data:JsonObject){checkOpen();if(publishing){deferred.add{updateData(data)};return};val value=snapshot(data).record();if(equal(value,this.data)&&!renderDirty)return;val stage=prepare(document,value,states);this.data=value;commit(stage)}
    fun reset(data:JsonObject=this.data){replace(RemoteDocument(document.source,data,document.format))}
    fun replace(document:RemoteDocument){checkOpen();validateDocument(document,components,actions.keys,navigation,bindings.keys);val stage=prepare(document,document.data,emptyMap());destroying=true;try{jobs.values.toList().forEach{it.cancel()}}finally{destroying=false};jobs.clear();outputs.clear();generations.keys.toList().forEach{generations[it]=generations.getValue(it)+1};this.document=document;data=document.data;motionEpoch++;commit(stage,forcePublish=true)}
    /** Acquiring a second presentation is forbidden even if both use the same logical session. */
    fun attach(
        owner: Any,
        active: () -> Boolean = { true },
        render: (RenderNode) -> Unit,
        command: suspend (String, String, JsonElement) -> JsonElement,
        onClose: () -> Unit = {},
    ) {
        checkOpen()
        if (attachment != null && attachment !== owner)
            fail("Session already attached", "attachmentConflict")
        attachment = owner
        closeAttachment = onClose
        this.render = render
        this.command = command
        eventsEnabled = active
        try {
            render(graph)
            hasPresented=true
        } catch (error: Exception) {
            detach(owner)
            throw error
        }
    }

    fun detach(owner: Any) {
        checkThread()
        if (attachment === owner) {
            attachment = null
            closeAttachment = null
            render = null
            command = null
            eventsEnabled = { true }
        }
    }

    fun dispatch(id:String,event:String,payload:JsonElement=JsonObject(emptyMap())) {checkOpen();if(!eventsEnabled())return;enqueue(id,event,snapshot(payload))}
    private fun enqueue(id:String,event:String,payload:JsonElement) {
        if(queue.size>=64)fail("Event queue limit","limitExceeded")
        queue.add(Triple(id,event,payload));if(draining)return
        draining=true;var iterations=0
        try{while(queue.isNotEmpty()&&!isClosed){if(++iterations>64){queue.clear();fail("Event cycle limit","limitExceeded")};val(n,e,p)=queue.removeFirst();start(n,e,p)}}catch(e:ReloError){report(e)}finally{draining=false}
    }
    private fun assign(env:Environment,path:String,value:JsonElement,cleanup:Boolean=false,allowBusy:Boolean=false) {
        val parts=path.split('.')
        if(parts[0]=="host") {if(cleanup)fail("Host writes forbidden during cancellation");if(parts.size!=2)fail("Host write requires binding name");bindings[parts[1]]?.write(value)?:fail("Unknown host binding");return}
        val state=env.scopes.lastOrNull{states[it]?.containsKey(parts[0])==true}?:fail("Not writable: $path")
        if(!allowBusy&&(state to parts[0]) in busyOwners)fail("Busy field is runtime-owned")
        fun patch(record:JsonObject,index:Int):JsonObject {val key=parts[index];if(key !in record)fail("Cannot create state field");return JsonObject(record+(key to if(index==parts.lastIndex)value else patch(record.getValue(key).record(),index+1)))}
        val updated=patch(states.getValue(state),0)
        if(!equal(updated,states.getValue(state))){states[state]=updated;renderDirty=true}
    }
    private fun assignAndFlush(env:Environment,path:String,value:JsonElement,cleanup:Boolean=false) {
        assign(env,path,value,cleanup);flush()
    }
    private fun start(id:String,event:String,payload:JsonElement) {
        val target=targets[id]?:return
        val contract=builtins[target.element.tag]
        if(contract!=null&&event !in contract.events)fail("Unsupported event")
        if(event=="change")target.element.attributes["model"]?.let{path->val obj=payload.record();val value=obj["value"]?:fail("change requires value");when(target.element.tag){"TextField","TextArea"->value.string();"Toggle"->value.bool()};assignAndFlush(target.env,path,value)}
        val handler=target.element.handlers[event]?:return
        val passthrough=handler.statements.singleOrNull()
        if(event=="change"&&handler.busy==null&&passthrough?.kind=="emit"&&passthrough.name=="change"&&passthrough.value==Expr.Name("event")) {
            val boundary=boundaries[target.env.boundary]
            if(boundary!=null&&!boundary.root&&boundary.caller!=null){enqueue(boundary.caller,event,payload);return}
        }
        val jobKey="$id/$event"
        if(jobs[jobKey]?.isActive==true){if(!handler.latest)return;generations[jobKey]=(generations[jobKey]?:0)+1;jobs.remove(jobKey)?.cancel()}
        if(jobs.size>=64)fail("Pending invocation limit","limitExceeded")
        val generation=(generations[jobKey]?:0)+1;generations[jobKey]=generation
        handler.busy?.let{assign(target.env,it,JsonPrimitive(true),allowBusy=true)}
        val job=scope.launch(start=CoroutineStart.LAZY){
            var budget=Budget()
            fun env()=targets[id]?.env?:throw CancellationException("Instance destroyed")
            fun current(){if(isClosed||generations[jobKey]!=generation||id !in targets)throw CancellationException("Stale invocation")}
            fun evaluate(expr:Expr,locals:Map<String,JsonElement>):JsonElement=expr.eval({name->if(name=="event")payload else locals[name]?:read(env(),name)},budget)
            suspend fun execute(block:List<Statement>,outer:Map<String,JsonElement>,cleanup:Boolean=false) {
                val locals=outer.toMutableMap()
                fun bind(name:String,value:JsonElement){localName(name);if(name in locals||env().scopes.any{states[it]?.containsKey(name)==true}||name in env().values)fail("Local shadows scope: $name");locals[name]=value}
                for(s in block){if(!cleanup){current();coroutineContext.ensureActive()};budget.tick()
                    when(s.kind){
                        "let"->bind(s.name,evaluate(s.value!!,locals))
                        "set"->assign(env(),s.name,evaluate(s.value!!,locals),cleanup)
                        "toggle"->assign(env(),s.name,JsonPrimitive(!evaluate(expression(s.name),locals).bool()),cleanup)
                        "if"->execute(if(evaluate(s.value!!,locals).bool())s.body else s.alternative,locals,cleanup)
                        "return"->throw Returned()
                        "try"->{var canceled=false;try{execute(s.body,locals,cleanup)}catch(e:CancellationException){canceled=true;throw e}catch(e:Returned){throw e}catch(e:Exception){if(s.name.isEmpty())throw e;execute(s.alternative,locals+(s.name to (e as? ReloError?:ReloError("unavailable","Host operation failed")).value()),cleanup)}finally{if(!isClosed&&!destroying&&id in targets)execute(s.cleanup,locals,cleanup||canceled)}}
                        "emit"->{if(cleanup)fail("Emit forbidden during cancellation");val value=evaluate(s.value!!,locals);val boundary=boundaries[env().boundary]?:return;if(s.name=="change"&&!boundary.root&&boundary.caller!=null)enqueue(boundary.caller,s.name,value)else{if(outputs.size>=64)fail("Event queue limit","limitExceeded");outputs.add{if(boundary.root)onEvent?.invoke(s.name,value)else boundary.caller?.let{enqueue(it,s.name,value)}}}}
                        else->{if(cleanup)fail("Async operation forbidden during cancellation");val value=s.value?.let{evaluate(it,locals)}?:JsonObject(emptyMap());flush();current()
                            val result=try{withTimeout(30_000){when(s.kind){
                                "call"->if(s.name.startsWith("refs.")){val p=s.name.split('.');val targetId=refs["${env().refScope}/${p[1]}"]?:fail("Ref unavailable","missingRef");val invoke=command?:fail("Surface detached","missingRef");invoke(targetId,p[2],value)}else actions.getValue(s.name)(value)
                                "navigate","present"->{navigation!!.navigate(s.name,value,s.kind=="present");JsonObject(emptyMap())}
                                "dismiss"->{navigation!!.dismiss();JsonObject(emptyMap())}
                                else->fail("Unknown instruction")
                            }}}catch(e:TimeoutCancellationException){throw ReloError("timeout","Action timed out")}
                            current();coroutineContext.ensureActive();budget=Budget();s.into?.let{bind(it,snapshot(result))}
                        }
                    }
                }
            }
            try{execute(handler.statements,emptyMap())}catch(e:Returned){}catch(e:CancellationException){if(e is TimeoutCancellationException)report(ReloError("timeout","Action timed out"))}catch(e:Exception){report(e)}finally{
                if(generations[jobKey]==generation){jobs.remove(jobKey);if(!isClosed&&id in targets){handler.busy?.let{assign(env(),it,JsonPrimitive(false),allowBusy=true)};flush()}}
            }
        }
        jobs[jobKey]=job;job.start()
    }
    override fun close() {
        checkThread()
        if (isClosed) return
        isClosed = true
        val release = closeAttachment
        closeAttachment = null
        scope.cancel()
        jobs.clear()
        unsubscribers.forEach { it() }
        unsubscribers.clear()
        attachment = null
        render = null
        command = null
        queue.clear()
        outputs.clear()
        deferred.clear()
        states.clear()
        targets = emptyMap()
        refs = emptyMap()
        onEvent = null
        onError = null
        // The presentation cancels native work without transferring session ownership.
        release?.invoke()
    }
}

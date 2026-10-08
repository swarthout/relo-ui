package com.relo_ui.core

internal fun validateDocument(document:RemoteDocument,components:Map<String,NativeRegistration>,actions:Set<String>,navigation:RemoteNavigation?,bindings:Set<String>) {
    document.definitions.keys.forEach{if(it in builtins||it in components||it in structural)fail("Component shadows registration: $it")}
    fun validateSyntax(e:Element,parent:String?,definition:Definition?) {
        val structuralAttrs=mapOf("For" to setOf("each","in","key"),"Slot" to setOf("name"),"Fill" to setOf("slot"),"Item" to setOf("name","key"),"Empty" to emptySet())
        if(e.tag in structuralAttrs) {
            if(e.attributes.keys.any{it !in structuralAttrs.getValue(e.tag)})fail("Invalid ${e.tag} directive")
            when(e.tag){
                "For"->{if(!e.attributes.keys.containsAll(setOf("each","in","key"))||e.children.isEmpty())fail("Invalid For");localName(e.attributes.getValue("each"));expression(e.attributes.getValue("key"))}
                "Item"->{if(parent!="List"||e.children.size!=1||e.attributes.keys!=setOf("name","key"))fail("Invalid Item");localName(e.attributes.getValue("name"));expression(e.attributes.getValue("key"))}
                "Empty"->if(parent!="List"||e.children.size!=1)fail("Invalid Empty")
                "Fill"->if(parent !in document.definitions||e.attributes["slot"]==null)fail("Invalid Fill")
                "Slot"->if(definition==null)fail("Slot outside definition")
            }
        }else {
            if(e.tag in structural)fail("Invalid structural position")
            val inputs=mutableSetOf<String>()
            for((key,value)in e.attributes){
                if(key.startsWith("on-"))continue
                if(key in setOf("state","if","show","ref","model","key","bind-key","class","bind-class"))continue
                val name=key.removePrefix("bind-");if(!identifier(name)||!inputs.add(name))fail("Duplicate or invalid prop $key")
                if(e.tag in builtins && name !in builtins.getValue(e.tag).props)fail("Unknown ${e.tag} prop $name")
                if(e.tag in document.definitions && name !in document.definitions.getValue(e.tag).props)fail("Unknown template prop $name")
            }
            for(pair in listOf("key" to "bind-key","class" to "bind-class"))if(e.attributes.containsKey(pair.first)&&e.attributes.containsKey(pair.second))fail("Duplicate ${pair.first}")
            if("model" in e.attributes && ("value" in inputs))fail("model conflicts with value")
            e.attributes["model"]?.let {val p=Language(it);p.path();p.end()}
            e.attributes["ref"]?.let{localName(it)}
            val events=builtins[e.tag]?.events ?: document.definitions[e.tag]?.events
            if(events!=null && e.handlers.keys.any{it !in events})fail("Unknown ${e.tag} event")
            if("model" in e.attributes && events!=null && ("change" !in events || (e.tag in document.definitions&&"value" !in document.definitions.getValue(e.tag).props)))fail("Component does not support model")
            if(e.tag in builtins)e.attributes["class"]?.let{validateClasses(it,e.tag)}
            if(e.tag=="List") {
                if(e.children.size !in 1..2 || e.children[0].tag!="Item" || (e.children.size==2&&e.children[1].tag!="Empty"))fail("List requires Item and optional Empty")
            }else if(e.tag in builtins && e.tag !in setOf("View","Row","Column","Overlay","Scroll","Pressable","Theme","Direction","Popup","Checkable","SelectionGroup","Grid","Gesture","Split") && e.children.isNotEmpty())fail("${e.tag} is a leaf")
            if(e.tag in setOf("Pressable","Theme","Direction","Popup","Checkable","Gesture") && e.children.size!=1)fail("Pressable requires one child")
            if(e.tag in document.definitions) {
                val d=document.definitions.getValue(e.tag)
                val filled=mutableSetOf<String>()
                e.children.filter{it.tag=="Fill"}.forEach{if(!filled.add(it.attributes["slot"]?:fail("Fill needs slot")))fail("Duplicate fill")}
                if(e.children.any{it.tag!="Fill"}&&!filled.add("default"))fail("Conflicting default fill")
                if(!d.slots.containsAll(filled))fail("Unknown slot")
                val provided=inputs+if("model" in e.attributes)setOf("value")else emptySet()
                if(d.props.any{(n,v)->v==null&&n !in provided})fail("Missing required ${e.tag} prop")
            }
            e.handlers.values.forEach{h->h.busy?.let{localName(it)};walkStatements(h.statements){s->
                if(s.kind in setOf("let")||s.into!=null)localName(s.into?:s.name)
                if(s.kind=="try"&&s.name.isNotEmpty())localName(s.name)
                if(s.kind=="emit"&&!identifier(s.name))fail("Invalid event name")
                if(s.kind=="call"&&!s.name.startsWith("refs.")&&(s.name.split('.').size!=2||s.name.split('.').any{!identifier(it)||it in reserved}))fail("Invalid action name")
            }}
        }
        e.children.forEach{validateSyntax(it,e.tag,definition)}
    }
    document.definitions.values.forEach{validateSyntax(it.root,null,it)};validateSyntax(document.root,null,null)
    val visiting=mutableSetOf<String>()
    fun reachable(e:Element, refs:Map<String,String>) {
        var localRefs=refs
        if(e.tag in document.definitions) {
            if(!visiting.add(e.tag))fail("Recursive component: ${e.tag}")
            val def=document.definitions.getValue(e.tag)
            val names=linkedMapOf<String,String>()
            walk(def.root){n->n.attributes["ref"]?.let{names[it]=n.tag}}
            reachable(def.root,names);visiting.remove(e.tag)
        } else if(e.tag !in structural && e.tag !in builtins && e.tag !in components)fail("Missing component: ${e.tag}")
        if(e.tag in components) {
            val c=components.getValue(e.tag)
            if(e.handlers.keys.any{it !in c.events}||("model" in e.attributes&&"change" !in c.events))fail("Unsupported native event")
            if(e.children.size>c.maximumChildren)fail("Native child contract exceeded")
        }
        e.handlers.values.forEach{h->walkStatements(h.statements){s->
            if(s.kind=="call") {
                if(s.name.startsWith("refs.")){
                    val parts=s.name.split('.');if(parts.size!=3)fail("Invalid ref command")
                    val target=localRefs[parts[1]]?:fail("Unknown ref: ${parts[1]}")
                    fun commands(tag:String,seen:Set<String> = emptySet()):Set<String> = builtins[tag]?.commands?:components[tag]?.commands?:if(tag in seen)emptySet()else document.definitions[tag]?.let {commands(it.root.tag,seen+tag)}?:emptySet()
                    val commands=commands(target)
                    if(parts[2] !in commands)fail("Unsupported command: ${s.name}")
                }else if(s.name !in actions)fail("Missing action: ${s.name}")
            }
            if(s.kind in setOf("navigate","present","dismiss")){
                if(navigation==null)fail("Missing navigation adapter")
                if(s.kind!="dismiss"&&navigation.supports(s.name)==false)fail("Unsupported route: ${s.name}","routeUnavailable")
            }
        }}
        // Expressions derive host binding requirements, including inactive branches.
        e.attributes.values.forEach {source->
            Regex("\\bhost\\.([A-Za-z_][A-Za-z0-9_]*)").findAll(source).forEach{if(it.groupValues[1] !in bindings)fail("Missing host binding: ${it.groupValues[1]}")}
        }
        e.children.forEach{reachable(it,localRefs)}
    }
    val refs=linkedMapOf<String,String>();walk(document.root){it.attributes["ref"]?.let{r->refs[r]=it.tag}}
    reachable(document.root,refs)
}

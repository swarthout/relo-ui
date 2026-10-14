package com.relo_ui.core

import kotlinx.serialization.json.*
import org.xml.sax.Attributes
import org.xml.sax.InputSource
import org.xml.sax.Locator
import org.xml.sax.helpers.DefaultHandler
import java.io.StringReader
import javax.xml.parsers.SAXParserFactory

/** Strict JSON parsing rejects duplicate keys before kotlinx.serialization can discard them. */
fun decodeJson(source:String):JsonElement {
    if(source.toByteArray(Charsets.UTF_8).size>8*1024*1024)fail("JSON size limit","limitExceeded")
    val tokens=Lexer(source).tokens;var i=0
    fun parse(depth:Int):JsonElement {
        if(depth>64)fail("JSON nesting limit","limitExceeded")
        fun accept(s:String):Boolean {if(tokens[i].text!=s)return false;i++;return true}
        fun expect(s:String){if(!accept(s))fail("Expected JSON $s at ${tokens[i].offset}")}
        fun string():String {val t=tokens[i++];if(t.text!="string"||source[t.offset]!='"')fail("JSON requires quoted strings");return t.value!!.string()}
        return when {
            accept("{")-> {val entries=linkedMapOf<String,JsonElement>();if(!accept("}")){do{val key=string();expect(":");if(key in entries)fail("Duplicate JSON key: $key");entries[key]=parse(depth+1)}while(accept(","));expect("}")};JsonObject(entries)}
            accept("[")-> {val entries=mutableListOf<JsonElement>();if(!accept("]")){do{entries+=parse(depth+1)}while(accept(","));expect("]")};JsonArray(entries)}
            tokens[i].text=="string"->JsonPrimitive(string())
            accept("true")->JsonPrimitive(true);accept("false")->JsonPrimitive(false);accept("null")->JsonNull
            else->{val negative=accept("-");val t=tokens[i++];if(t.text!="number")fail("Expected JSON value");if(negative)number(-t.value!!.number())else t.value!!}
        }
    }
    val value=parse(0);if(tokens[i].text!="EOF")fail("Trailing JSON content");return value
}
internal fun snapshot(value:JsonElement):JsonElement = decodeJson(value.toString())
internal data class Element(val tag:String,val attributes:Map<String,String>,val children:List<Element>,val site:Int,val location:String) {
    val expressions = attributes.filterKeys { it.startsWith("bind-") || it in setOf("state","if","show","in") }.mapValues { expression(it.value) }
    val handlers:Map<String,Handler> = run {
        val result=linkedMapOf<String,Handler>()
        for((key,value) in attributes.filterKeys {it.startsWith("on-")&&!it.endsWith(".busy")}) {
            val parts=key.removePrefix("on-").split('.')
            if(parts.size>2 || (parts.size==2 && parts[1]!="latest"))fail("Unknown event modifier: $key")
            if(result.containsKey(parts[0]))fail("Duplicate handler: ${parts[0]}")
            result[parts[0]]=Handler(script(value),parts.size==2,attributes["on-${parts[0]}.busy"])
        }
        for(key in attributes.keys.filter {it.endsWith(".busy")}) if(key.removePrefix("on-").removeSuffix(".busy") !in result)fail("Busy requires a handler")
        result
    }
}
internal data class Handler(val statements:List<Statement>,val latest:Boolean,val busy:String?)
internal data class Definition(val name:String,val props:Map<String,Expr?>,val root:Element,val slots:Set<String>,val events:Set<String>)
class RemoteDocument(val source:String, data:JsonObject=JsonObject(emptyMap()), val format:Int=1) {
    val data:JsonObject=snapshot(data).record()
    internal val root:Element
    internal val definitions:Map<String,Definition>
    init {
        if(format!=1)fail("Unsupported document format: $format")
        if(source.toByteArray(Charsets.UTF_8).size>1024*1024)fail("Source size limit","limitExceeded")
        if(Regex("<!\\s*(DOCTYPE|ENTITY)",RegexOption.IGNORE_CASE).containsMatchIn(source))fail("DTD and entities are forbidden")
        val nodes=mutableListOf<MutableElement>();var result:Element?=null;var count=0
        val factory=SAXParserFactory.newInstance().apply {isNamespaceAware=false;isValidating=false}
        val reader=factory.newSAXParser().xmlReader
        listOf("http://xml.org/sax/features/external-general-entities","http://xml.org/sax/features/external-parameter-entities","http://apache.org/xml/features/nonvalidating/load-external-dtd").forEach { runCatching {reader.setFeature(it,false)} }
        val handler=object:DefaultHandler(){
            var locator:Locator?=null
            override fun setDocumentLocator(value:Locator){locator=value}
            override fun resolveEntity(publicId:String?,systemId:String?):InputSource = throw ReloError("invalidArguments","External entity forbidden")
            override fun startElement(uri:String?,localName:String?,qName:String,attrs:Attributes){
                if(++count>10_000||nodes.size>=64)fail("XML complexity limit","limitExceeded")
                if(!identifier(qName))fail("Invalid element name: $qName")
                val attributes=linkedMapOf<String,String>();for(i in 0 until attrs.length)attributes[attrs.getQName(i)]=attrs.getValue(i)
                nodes+=MutableElement(qName,attributes,count,"line ${locator?.lineNumber}, column ${locator?.columnNumber}")
            }
            override fun characters(ch:CharArray,start:Int,length:Int){if(String(ch,start,length).isNotBlank())fail("Text must use a Text element")}
            override fun endElement(uri:String?,localName:String?,qName:String){
                val n=nodes.removeAt(nodes.lastIndex);val e=try{Element(n.tag,n.attrs,n.children.toList(),n.site,n.location)}catch(error:ReloError){throw ReloError(error.code,error.message,"${n.tag} ${n.location}")}
                if(nodes.isEmpty())result=e else nodes.last().children+=e
            }
        }
        reader.contentHandler=handler;reader.entityResolver=handler;reader.errorHandler=handler
        try {reader.parse(InputSource(StringReader(source)))}catch(e:ReloError){throw e}catch(e:Exception){throw ReloError("invalidArguments","Invalid XML: ${e.message}")}
        val top=result?:fail("Missing root")
        val defs=linkedMapOf<String,Definition>()
        if(top.tag=="UI") {
            if(top.attributes.isNotEmpty())fail("UI accepts no attributes")
            if(top.children.isEmpty()||top.children.last().tag=="Component"||top.children.dropLast(1).any{it.tag!="Component"})fail("UI requires definitions followed by one rendered root")
            for(node in top.children.dropLast(1)){
                if(node.attributes.keys.any{it !in setOf("name","props")}||node.children.size!=1)fail("Invalid Component definition")
                val name=node.attributes["name"]?:fail("Component needs name");if(!identifier(name)||name in defs)fail("Duplicate or invalid component: $name")
                val props=linkedMapOf<String,Expr?>();val parser=Language(node.attributes["props"]?:"")
                if(parser.token.text!="EOF")do{val key=parser.name();localName(key);if(key=="class"||key in props)fail("Invalid prop $key");val default=if(parser.accept("="))parser.expression() else null;default?.eval({fail("Prop defaults must be constant")},Budget());props[key]=default}while(parser.accept(","))
                parser.end()
                val slots=mutableSetOf<String>();val events=mutableSetOf<String>()
                walk(node.children.single()){e->if(e.tag=="Slot"&&!slots.add(e.attributes["name"]?:"default"))fail("Duplicate slot");e.handlers.values.forEach{h->walkStatements(h.statements){if(it.kind=="emit")events+=it.name}}}
                defs[name]=Definition(name,props,node.children.single(),slots,events)
            }
            root=top.children.last()
        }else root=top
        definitions=defs.toMap()
        if(root.tag in structural)fail("A rendered root is required")
        walk(root){if(it.tag in setOf("Component","UI"))fail("Nested document/definition")}
        definitions.values.forEach{d->if(d.root.tag in structural)fail("Component needs a rendered root");walk(d.root){if(it.tag in setOf("Component","UI"))fail("Nested definition")}}
    }
    companion object {
        fun decode(envelope:String):RemoteDocument {
            val obj=decodeJson(envelope).record()
            if(obj.keys.any{it in setOf("entry","requires","props")})fail("Removed envelope fields: migrate to source/data")
            val format=obj["format"]?.number()?:1.0;if(format!=1.0)fail("Unsupported format")
            return RemoteDocument(obj["source"]?.string()?:fail("Missing source"),obj["data"]?.record()?:JsonObject(emptyMap()))
        }
    }
}
private data class MutableElement(val tag:String,val attrs:Map<String,String>,val site:Int,val location:String,val children:MutableList<Element> = mutableListOf())
internal val structural=setOf("UI","Component","For","Item","Empty","Slot","Fill")
internal fun walk(root:Element,visit:(Element)->Unit){visit(root);root.children.forEach{walk(it,visit)}}
internal fun walkStatements(statements:List<Statement>,visit:(Statement)->Unit){for(s in statements){visit(s);walkStatements(s.body,visit);walkStatements(s.alternative,visit);walkStatements(s.cleanup,visit)}}

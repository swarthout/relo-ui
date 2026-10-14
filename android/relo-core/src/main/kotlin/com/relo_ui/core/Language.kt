package com.relo_ui.core

import kotlinx.serialization.json.*

/** Safe, structured error suitable for a host fallback or an inline error message. */
class ReloError(val code: String, override val message: String, val location: String? = null) : RuntimeException(message) {
    fun value() = buildJsonObject { put("code", code); put("message", message) }
}
internal fun fail(message: String, code: String = "invalidArguments"): Nothing = throw ReloError(code, message)
internal fun JsonElement.string(): String = (this as? JsonPrimitive)?.takeIf { it.isString }?.content ?: fail("Expected string")
internal fun JsonElement.number(): Double = (this as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull?.takeIf { it.isFinite() } ?: fail("Expected finite number")
internal fun JsonElement.bool(): Boolean = (this as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull ?: fail("Expected boolean")
internal fun JsonElement.record(): JsonObject = this as? JsonObject ?: fail("Expected record")
internal fun JsonElement.list(): JsonArray = this as? JsonArray ?: fail("Expected list")
internal fun number(value: Double): JsonPrimitive = if (value.isFinite()) if (value % 1.0 == 0.0 && value >= -9007199254740991.0 && value <= 9007199254740991.0) JsonPrimitive(value.toLong()) else JsonPrimitive(value) else fail("Nonfinite number", "expressionError")
internal fun equal(a: JsonElement, b: JsonElement): Boolean = when {
    a === b -> true
    a is JsonObject && b is JsonObject -> a.keys == b.keys && a.all { (k,v) -> equal(v,b.getValue(k)) }
    a is JsonArray && b is JsonArray -> a.size == b.size && a.indices.all { equal(a[it],b[it]) }
    a is JsonPrimitive && b is JsonPrimitive && a != JsonNull && b != JsonNull && !a.isString && !b.isString && a.doubleOrNull != null && b.doubleOrNull != null -> a.number() == b.number()
    else -> a == b
}
internal class Budget {
    var work = 0; private set
    private val start = System.nanoTime()
    fun tick(amount: Int = 1) { work += amount; if (work > 100_000 || System.nanoTime()-start > 100_000_000L) fail("Evaluation budget exceeded", "limitExceeded") }
}
internal data class Token(val text: String, val offset: Int, val value: JsonElement? = null)
internal val reserved = setOf("data","props","host","event","refs")
internal val keywords = setOf("let","be","set","to","toggle","call","with","into","emit","navigate","present","dismiss","if","then","else","try","catch","finally","end","return","true","false","null","not","and","or")
internal fun identifier(s: String): Boolean = s.matches(Regex("[A-Za-z_][A-Za-z0-9_]*")) && s !in keywords
internal fun localName(s: String) { if (!identifier(s) || s in reserved) fail("Invalid local name: $s") }
internal class Lexer(val source: String) {
    val tokens = mutableListOf<Token>()
    init {
        var i = 0
        while (i < source.length) {
            val c = source[i]; val start = i
            if (c.isWhitespace()) { i++; continue }
            if (c == '\'' || c == '"') {
                i++; val out = StringBuilder(); var closed = false
                while (i < source.length) {
                    val x=source[i++]
                    if (x == c) { closed=true; break }
                    if (x < ' ') fail("Control character in string at $i")
                    if (x != '\\') out.append(x) else {
                        if (i == source.length) fail("Unfinished escape")
                        when (val e=source[i++]) {
                            '"','\'','\\','/' -> out.append(e)
                            'b' -> out.append('\b'); 'f' -> out.append('\u000c'); 'n' -> out.append('\n'); 'r' -> out.append('\r'); 't' -> out.append('\t')
                            'u' -> { if (i+4 > source.length) fail("Unfinished Unicode escape"); out.append(source.substring(i,i+4).toIntOrNull(16)?.toChar() ?: fail("Invalid Unicode escape")); i+=4 }
                            else -> fail("Invalid escape")
                        }
                    }
                }
                if (!closed) fail("Unterminated string at $start")
                val s=out.toString(); var n=0
                while (n<s.length) { val x=s[n++]; if (x.isHighSurrogate()) { if (n==s.length || !s[n++].isLowSurrogate()) fail("Unpaired surrogate") } else if (x.isLowSurrogate()) fail("Unpaired surrogate") }
                tokens += Token("string",start,JsonPrimitive(s))
            } else if (c in '0'..'9') {
                val match=Regex("(?:0|[1-9][0-9]*)(?:\\.[0-9]+)?(?:[eE][+-]?[0-9]+)?").find(source,i)!!
                i=match.range.last+1
                tokens += Token("number",start,number(match.value.toDoubleOrNull() ?: fail("Invalid number")))
            } else if (c.isLetter() || c=='_') {
                i++; while (i<source.length && (source[i].isLetterOrDigit() || source[i]=='_')) i++
                val word=source.substring(start,i)
                if (!word.matches(Regex("[A-Za-z_][A-Za-z0-9_]*"))) fail("Invalid identifier")
                tokens += Token(word,start)
            } else {
                val two=source.substring(i,minOf(i+2,source.length))
                val op=if (two in setOf("??","==","!=","<=",">=")) two else c.toString()
                if (op !in setOf("?","??","==","!=","<=",">=","<",">","+","-","*","/","(",")","[","]","{","}",".",",",":",";","=")) fail("Unknown token at $i")
                tokens += Token(op,start); i+=op.length
            }
            if (tokens.size > 100_000) fail("Too many tokens", "limitExceeded")
        }
        tokens += Token("EOF",source.length)
    }
}
internal data class ExpressionDependency(val name:String,val field:String?=null)
internal fun Expr.dependencies():Set<ExpressionDependency> = when(this) {
    is Expr.Value -> emptySet()
    is Expr.Name -> setOf(ExpressionDependency(name))
    is Expr.Access -> if(base is Expr.Name && base.name in setOf("data","props","host") && key is Expr.Value && key.value is JsonPrimitive && key.value.isString) setOf(ExpressionDependency(base.name,key.value.content)) else base.dependencies()+key.dependencies()
    is Expr.ArrayValue -> entries.flatMap {it.dependencies()}.toSet()
    is Expr.RecordValue -> entries.values.flatMap {it.dependencies()}.toSet()
    is Expr.Unary -> expr.dependencies()
    is Expr.Binary -> left.dependencies()+right.dependencies()
    is Expr.Conditional -> condition.dependencies()+yes.dependencies()+no.dependencies()
}
internal sealed interface Expr {
    fun eval(read: (String)->JsonElement, budget: Budget): JsonElement
    data class Value(val value: JsonElement): Expr { override fun eval(read:(String)->JsonElement,budget:Budget)=value.also { budget.tick() } }
    data class Name(val name:String): Expr { override fun eval(read:(String)->JsonElement,budget:Budget)=read(name).also { budget.tick() } }
    data class Conditional(val condition:Expr,val yes:Expr,val no:Expr):Expr {
        override fun eval(read:(String)->JsonElement,budget:Budget):JsonElement {
            budget.tick();return (if(condition.eval(read,budget).bool())yes else no).eval(read,budget)
        }
    }
    data class Access(val base:Expr,val key:Expr): Expr {
        override fun eval(read:(String)->JsonElement,budget:Budget):JsonElement {
            budget.tick(); val obj=base.eval(read,budget); val k=key.eval(read,budget)
            return when(obj) {
                is JsonObject -> obj[k.string()] ?: JsonNull
                is JsonArray -> { val n=k.number(); if (n<0 || n>=obj.size || n%1.0!=0.0) fail("Index out of range","expressionError"); obj[n.toInt()] }
                else -> fail("Cannot access this value","expressionError")
            }
        }
    }
    data class ArrayValue(val entries:List<Expr>):Expr { override fun eval(read:(String)->JsonElement,budget:Budget)=JsonArray(entries.map { it.eval(read,budget) }) }
    data class RecordValue(val entries:Map<String,Expr>):Expr { override fun eval(read:(String)->JsonElement,budget:Budget)=JsonObject(entries.mapValues { it.value.eval(read,budget) }) }
    data class Unary(val op:String,val expr:Expr):Expr { override fun eval(read:(String)->JsonElement,budget:Budget):JsonElement { val v=expr.eval(read,budget); return if(op=="not") JsonPrimitive(!v.bool()) else number(-v.number()) } }
    data class Binary(val op:String,val left:Expr,val right:Expr):Expr {
        override fun eval(read:(String)->JsonElement,budget:Budget):JsonElement {
            budget.tick(); val a=left.eval(read,budget)
            if(op=="??") return if(a!=JsonNull) a else right.eval(read,budget)
            if(op=="and" && !a.bool()) return JsonPrimitive(false)
            if(op=="or" && a.bool()) return JsonPrimitive(true)
            val b=right.eval(read,budget)
            return when(op) {
                "and","or" -> JsonPrimitive(b.bool())
                "in" -> JsonPrimitive(when(b) { is JsonArray -> b.any { budget.tick(); equal(a,it) }; is JsonObject -> b.containsKey(a.string()); else -> fail("Membership requires list or record", "expressionError") })
                "==","!=" -> { budget.tick(a.toString().length+b.toString().length); JsonPrimitive(equal(a,b) == (op=="==")) }
                "+" -> if(a is JsonArray && b is JsonArray) { if(a.size+b.size>1024)fail("List concatenation limit","limitExceeded");budget.tick(a.size+b.size);JsonArray(a+b) } else if(a is JsonPrimitive && a.isString) JsonPrimitive(a.string()+b.string()) else number(a.number()+b.number())
                "-" -> number(a.number()-b.number()); "*" -> number(a.number()*b.number())
                "/" -> { if(b.number()==0.0) fail("Division by zero","expressionError"); number(a.number()/b.number()) }
                else -> {
                    val cmp=if(a is JsonPrimitive && a.isString) compareScalars(a.string(),b.string()) else a.number().compareTo(b.number())
                    JsonPrimitive(when(op) { "<"->cmp<0; ">"->cmp>0; "<="->cmp<=0; else->cmp>=0 })
                }
            }
        }
    }
}
internal fun compareScalars(a:String,b:String):Int {
    var x=0; var y=0
    while(x<a.length && y<b.length) { val ac=Character.codePointAt(a,x); val bc=Character.codePointAt(b,y); if(ac!=bc)return ac.compareTo(bc); x+=Character.charCount(ac);y+=Character.charCount(bc) }
    return (a.length-x).compareTo(b.length-y)
}
internal data class Statement(val kind:String, val name:String="", val value:Expr?=null, val into:String?=null, val body:List<Statement> = emptyList(), val alternative:List<Statement> = emptyList(), val cleanup:List<Statement> = emptyList())
internal class Language(source:String) {
    private val tokens=Lexer(source).tokens; var index=0
    private var depth=0
    val token get()=tokens[index]
    fun take()=tokens[index++]
    fun accept(s:String):Boolean { if(token.text!=s)return false;index++;return true }
    fun expect(s:String) { if(!accept(s)) fail("Expected '$s' at ${token.offset}, found '${token.text}'") }
    fun name():String { val s=take().text; if(!identifier(s))fail("Expected identifier: $s");return s }
    fun end()=expect("EOF")
    private val precedence=mapOf("??" to 1,"or" to 2,"and" to 3,"==" to 4,"!=" to 4,"in" to 5,"<" to 5,">" to 5,"<=" to 5,">=" to 5,"+" to 6,"-" to 6,"*" to 7,"/" to 7)
    fun expression(min:Int=1):Expr {
        if(++depth>64) fail("Expression nesting limit","limitExceeded")
        var e=when {
            token.text=="not" || token.text=="-" -> Expr.Unary(take().text,expression(8))
            accept("(") -> expression().also { expect(")") }
            accept("[") -> { val entries=mutableListOf<Expr>();if(!accept("]")) { do { entries+=expression() } while(accept(","));expect("]") };Expr.ArrayValue(entries) }
            accept("{") -> { val entries=linkedMapOf<String,Expr>();if(!accept("}")) { do { val key=if(token.text=="string")take().value!!.string() else name();expect(":");if(entries.containsKey(key))fail("Duplicate record key: $key");entries[key]=expression() }while(accept(","));expect("}") };Expr.RecordValue(entries) }
            token.value!=null -> Expr.Value(take().value!!)
            accept("true") -> Expr.Value(JsonPrimitive(true)); accept("false") -> Expr.Value(JsonPrimitive(false));accept("null") -> Expr.Value(JsonNull)
            else -> Expr.Name(name())
        }
        while(true) {
            e=when {
                accept(".") -> Expr.Access(e,Expr.Value(JsonPrimitive(name())))
                accept("[") -> Expr.Access(e,expression()).also { expect("]") }
                else -> break
            }
        }
        while((precedence[token.text] ?: 0)>=min) { val op=take().text;e=Expr.Binary(op,e,expression(precedence.getValue(op)+1)) }
        if(min==1&&accept("?")){val yes=expression();expect(":");e=Expr.Conditional(e,yes,expression())}
        depth--;return e
    }
    fun path():String { var p=name();while(accept("."))p+="."+name();return p }
    fun block(stops:Set<String> = setOf("EOF")):List<Statement> {
        if(++depth>64)fail("Script nesting limit","limitExceeded")
        val result=mutableListOf<Statement>()
        while(token.text !in stops) {
            if(accept(";"))continue
            val kind=take().text
            val statement=when(kind) {
                "let" -> { val n=name();expect("be");Statement(kind,n,expression()) }
                "set" -> { val n=path();expect("to");Statement(kind,n,expression()) }
                "toggle" -> Statement(kind,path())
                "call" -> { val n=path();val value=if(accept("with"))expression()else Expr.Value(JsonObject(emptyMap()));val into=if(accept("into"))name()else null;Statement(kind,n,value,into) }
                "emit" -> { val n=name();Statement(kind,n,if(accept("with"))expression()else Expr.Value(JsonNull)) }
                "navigate","present" -> { if(token.text!="string")fail("Route must be a static string");val route=take().value!!.string();if(route.isEmpty())fail("Empty route");Statement(kind,route,if(accept("with"))expression()else Expr.Value(JsonObject(emptyMap()))) }
                "dismiss","return" -> Statement(kind)
                "if" -> { val cond=expression();expect("then");val yes=block(setOf("else","end"));val no=if(accept("else"))block(setOf("end"))else emptyList();expect("end");Statement(kind,value=cond,body=yes,alternative=no) }
                "try" -> { val body=block(setOf("catch","finally","end"));var n="";val catch=if(accept("catch")){n=name();block(setOf("finally","end"))}else emptyList();val hasFinally=accept("finally");val cleanup=if(hasFinally)block(setOf("end"))else emptyList();if(n.isEmpty()&&!hasFinally)fail("try requires catch or finally");expect("end");Statement(kind,n,body=body,alternative=catch,cleanup=cleanup) }
                else -> fail("Unknown command $kind at ${token.offset}")
            }
            result+=statement
            if(kind !in setOf("if","try") && token.text !in stops && token.text!=";")fail("Missing command separator at ${token.offset}")
        }
        depth--;return result
    }
}
/** Evaluate a pure Relo expression with explicitly supplied roots (also useful in fixture tests). */
fun evaluateExpression(source:String, values:Map<String,JsonElement> = emptyMap()):JsonElement {
    val p=Language(source);val e=p.expression();p.end();return e.eval({values[it]?:fail("Unbound identifier: $it","expressionError")},Budget())
}
internal fun expression(source:String):Expr = Language(source).let { p->p.expression().also {p.end()} }
internal fun script(source:String):List<Statement> = Language(source).let {p->p.block().also {p.end()} }

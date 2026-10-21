package com.relo_ui.core

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlinx.serialization.json.*

enum class MotionPolicy { System, Reduced, Off }

/** Production Rust ABI. There is intentionally no JVM or legacy solver fallback. */
object MotionNative {
    init {
        val host = System.getProperty("relo.motion.library")
        if (host != null) System.load(host) else {
            try {System.loadLibrary("relo_motion")}
            catch (_:UnsatisfiedLinkError) {
                // Standalone JVM consumers receive this library through relo-rust resources.
                System.load(com.sun.jna.Native.extractFromResourcePath("relo_motion",MotionNative::class.java.classLoader).absolutePath)
            }
        }
    }
    external fun transition(state: Int, features: Int, mask: Int): IntArray
    external fun compile(source: String, states: Int, reduced: Int): String
    external fun retarget(rows:ByteBuffer,index:Int,target:Double,now:Double,animated:Int)
    external fun rebase(rows:ByteBuffer,index:Int,delta:Double,now:Double,animated:Int)
    external fun color(rows:ByteBuffer)
    external fun sample(rows: ByteBuffer, count: Int, now: Double): Int
}
data class MotionSettings(val engine: Int, val mass: Double, val stiffness: Double, val damping: Double, val duration: Double, val ease: Int, val delay: Double)
data class MotionEndpoint(val logicalX:Boolean,val transform:Array<Double?>,val full:BooleanArray,val opacity:Double?,val borderWidth:Double?,val shadow:Double?,val width:Double?,val height:Double?,val background:String?,val foreground:String?,val border:String?,val radius:String?)
data class MotionPlan(val mask: Int, val settings: MotionSettings, val enterSettings: MotionSettings, val exitSettings: MotionSettings, val layout: Boolean, val disabled: Boolean, val looping: Int, val style: String, val enter: List<String>, val exit: List<String>, val transform: DoubleArray, val full: BooleanArray, val origin: DoubleArray, val recognized: Set<String>,val enterTarget:MotionEndpoint,val exitTarget:MotionEndpoint,val logicalX:Boolean) {
    companion object {
        private val cache=LinkedHashMap<Triple<String,Int,Boolean>,MotionPlan>()
        @Synchronized
        fun compile(source: String, states: Int = 0, reduced: Boolean = false): MotionPlan {
            val key=Triple(source,states,reduced)
            cache[key]?.let {return it}
            val o = Json.parseToJsonElement(MotionNative.compile(source, states, if (reduced) 1 else 0)).jsonObject
            o["error"]?.let { fail(it.jsonPrimitive.content) }
            fun settings(key: String): MotionSettings { val s=o.getValue(key).jsonObject
                fun n(k:String)=s.getValue(k).jsonPrimitive.double
                return MotionSettings(n("engine").toInt(),n("mass"),n("stiffness"),n("damping"),n("duration"),n("ease").toInt(),n("delay")) }
            fun strings(k:String)=o.getValue(k).jsonArray.map { it.jsonPrimitive.content }
            fun doubles(k:String)=o.getValue(k).jsonArray.map { it.jsonPrimitive.double }.toDoubleArray()
            fun b(k:String)=o.getValue(k).jsonPrimitive.boolean
            fun endpoint(k:String):MotionEndpoint {val e=o.getValue(k).jsonObject
                fun n(k:String)=(e[k] as? JsonPrimitive)?.doubleOrNull
                fun s(k:String)=(e[k] as? JsonPrimitive)?.takeIf {it.isString}?.content
                return MotionEndpoint(e.getValue("logical_x").jsonPrimitive.boolean,e.getValue("transform").jsonArray.map {(it as? JsonPrimitive)?.doubleOrNull}.toTypedArray(),e.getValue("full").jsonArray.map {it.jsonPrimitive.boolean}.toBooleanArray(),n("opacity"),n("border_width"),n("shadow"),n("width"),n("height"),s("background"),s("foreground"),s("border"),s("radius"))}
            val plan=MotionPlan(o.getValue("mask").jsonPrimitive.int,settings("settings"),settings("enter_settings"),settings("exit_settings"),b("layout"),b("disabled"),o.getValue("looping").jsonPrimitive.int,o.getValue("style").jsonPrimitive.content,strings("enter"),strings("exit"),doubles("transform"),o.getValue("full").jsonArray.map { it.jsonPrimitive.boolean }.toBooleanArray(),doubles("origin"),strings("recognized").toSet(),endpoint("enter_target"),endpoint("exit_target"),b("logical_x"))
            if(cache.size>=512)cache.clear();cache[key]=plan;return plan
        }
    }
}
/** One direct buffer per attachment, reused for every batch and retarget. */
class MotionBuffer {
    companion object { const val CAPACITY=1024; const val STRIDE=32 }
    private val bytes = ByteBuffer.allocateDirect(CAPACITY*STRIDE*8).order(ByteOrder.nativeOrder())
    private val rows = bytes.asDoubleBuffer()
    private val colorBytes = ByteBuffer.allocateDirect(32).order(ByteOrder.nativeOrder())
    private val colorRows = colorBytes.asDoubleBuffer()
    private val used = BooleanArray(CAPACITY)
    private var count=0
    private var firstFree = 0
    fun allocate(values: DoubleArray, normalized: Boolean = false, color: Boolean = false): Int? {
        if (values.isEmpty() || values.size > CAPACITY) return null
        var start = firstFree
        while (start <= CAPACITY - values.size) {
            var available = 0
            while (available < values.size && !used[start + available]) available++
            if (available != values.size) {
                start += available + 1
                continue
            }
            values.forEachIndexed { offset, value ->
                val index = start + offset
                used[index] = true
                val row = index * STRIDE
                for (column in 0 until STRIDE) rows.put(row + column, 0.0)
                rows.put(row, value); rows.put(row + 2, value); rows.put(row + 3, value)
                rows.put(row + 13, if (normalized) 0.001 else 0.1)
                rows.put(row + 14, if (normalized) 0.01 else 1.0)
                rows.put(row + 15, if (normalized) 0.0 else -Double.MAX_VALUE)
                rows.put(row + 16, if (normalized) 1.0 else Double.MAX_VALUE)
                rows.put(row + 18, if (color && offset == 0) 1.0 else 0.0)
            }
            count = maxOf(count, start + values.size)
            // A full pool now fails immediately, rather than scanning it for
            // every channel of every newly mounted control.
            while (firstFree < CAPACITY && used[firstFree]) firstFree++
            return start
        }
        return null
    }
    fun free(index: Int, n: Int = 1) {
        for (i in index until index + n) {
            used[i] = false
            rows.put(i * STRIDE + 17, 0.0)
            rows.put(i * STRIDE + 18, 0.0)
        }
        if (n > 0) firstFree = minOf(firstFree, index)
        while (count > 0 && !used[count - 1]) count--
    }
    fun value(i:Int)=rows.get(i*STRIDE)
    fun seed(i:Int,value:Double,velocity:Double){val r=i*STRIDE;rows.put(r,value);rows.put(r+1,velocity);rows.put(r+2,value);rows.put(r+3,value);rows.put(r+4,velocity);rows.put(r+17,0.0)}
    fun display(i:Int)=rows.get(i*STRIDE+20)
    fun color(rgba:DoubleArray):DoubleArray { for(i in 0..3)colorRows.put(i,rgba[i]);MotionNative.color(colorBytes);return DoubleArray(4){colorRows.get(it)} }
    fun velocity(i:Int)=rows.get(i*STRIDE+1)
    fun active(i:Int)=rows.get(i*STRIDE+17)!=0.0
    fun target(i:Int)=rows.get(i*STRIDE+2)
    fun set(i:Int,target:Double,settings:MotionSettings,now:Double,animated:Boolean,lower:Double?=null,upper:Double?=null){
        val r=i*STRIDE;lower?.let {rows.put(r+15,it)};upper?.let {rows.put(r+16,it)}
        configure(r,settings)
        MotionNative.retarget(bytes,i,target,now,if(animated)1 else 0)
    }
    private fun configure(r:Int,s:MotionSettings){rows.put(r+6,s.mass);rows.put(r+7,s.stiffness);rows.put(r+8,s.damping);rows.put(r+9,s.engine.toDouble());rows.put(r+10,s.duration);rows.put(r+11,s.ease.toDouble());rows.put(r+21,s.delay)}
    fun rebase(i:Int,delta:Double,settings:MotionSettings,now:Double,animated:Boolean){configure(i*STRIDE,settings);MotionNative.rebase(bytes,i,delta,now,if(animated)1 else 0)}
    fun loop(i:Int,mode:Int,start:Double){val r=i*STRIDE;rows.put(r+9,if(mode==0)0.0 else (mode+1).toDouble());rows.put(r+5,start);rows.put(r+17,if(mode==0)0.0 else 1.0)}
    fun sample(now:Double)=MotionNative.sample(bytes,count,now)
}

/** Shared presence policy; no platform-specific enter/exit eligibility rules. */
class MotionTransition private constructor(private val words:IntArray) {
    val phaseActive get()=words[0] and 4!=0
    val seedEnter get()=words[1] and 1!=0
    val resetVelocity get()=words[1] and 2!=0
    val useExit get()=words[1] and 4!=0
    val heightReveal get()=words[1] and 32!=0
    fun settings(plan:MotionPlan)=if(words[1] and 16!=0)plan.exitSettings else if(words[1] and 8!=0)plan.enterSettings else plan.settings
    fun selects(channel:Int)=words[2] and (1 shl channel)!=0
    fun animates(channel:Int)=words[3] and (1 shl channel)!=0
    companion object {
        fun resolve(plan:MotionPlan,initialized:Boolean,shown:Boolean,phaseActive:Boolean,requested:Boolean,enabled:Boolean,running:Boolean,visible:Boolean):MotionTransition {
            val state=(if(initialized)1 else 0) or (if(shown)2 else 0) or (if(phaseActive)4 else 0)
            var features=(if(requested)1 else 0) or (if(enabled)2 else 0) or (if(running)4 else 0) or (if(visible)8 else 0)
            if(plan.enter.isNotEmpty())features=features or 16
            if(plan.exit.isNotEmpty())features=features or 32
            if(plan.enterTarget.width!=null||plan.exitTarget.width!=null)features=features or 64
            if(plan.enterTarget.height!=null||plan.exitTarget.height!=null)features=features or 128
            return MotionTransition(MotionNative.transition(state,features,plan.mask))
        }
    }
}

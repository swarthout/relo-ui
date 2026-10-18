package com.relo_ui.core

import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import java.io.File

class MotionTest {
    @Test fun fragmentedMotionSlotsKeepFirstFitAndResetReusedRows() {
        val buffer = MotionBuffer()
        assertEquals(0, buffer.allocate(DoubleArray(MotionBuffer.CAPACITY)))
        assertNull(buffer.allocate(doubleArrayOf(1.0)))
        for (index in 0 until MotionBuffer.CAPACITY step 2) buffer.free(index)
        assertNull(buffer.allocate(doubleArrayOf(1.0, 2.0)))
        buffer.free(1)
        assertEquals(0, buffer.allocate(doubleArrayOf(3.0, 4.0, 5.0)))
        assertEquals(3.0, buffer.value(0), 0.0)
        assertEquals(5.0, buffer.value(2), 0.0)
        assertFalse(buffer.active(0))
        assertEquals(4, buffer.allocate(doubleArrayOf(6.0)))
        buffer.free(MotionBuffer.CAPACITY - 1)
        assertEquals(MotionBuffer.CAPACITY - 2, buffer.allocate(doubleArrayOf(7.0, 8.0)))
    }

    @Test fun rustContractFixtures(){
        val cases=Json.parseToJsonElement(File("../../fixtures/motion/contract.json").readText()).jsonArray
        for(row in cases){val o=row.jsonObject;val classes=o.getValue("classes").jsonPrimitive.content
            if(o["error"]==JsonPrimitive(true)){try{MotionPlan.compile(classes);fail("Accepted $classes")}catch(_:ReloError){};continue}
            val p=MotionPlan.compile(classes);assertEquals(o.getValue("mask").jsonPrimitive.int,p.mask);assertEquals(o.getValue("engine").jsonPrimitive.int,p.settings.engine)
            assertArrayEquals(o.getValue("transform").jsonArray.map {it.jsonPrimitive.double}.toDoubleArray(),p.transform,1e-9)
            o["ratio"]?.let {assertEquals(it.jsonPrimitive.double,p.settings.damping/(2*kotlin.math.sqrt(p.settings.mass*p.settings.stiffness)),1e-9)}
        }
    }
    @Test fun momentumAndCapacity(){val b=MotionBuffer();val s=MotionPlan.compile("spring-fast").settings;val slot=b.allocate(doubleArrayOf(0.0))!!
        b.set(slot,100.0,s,0.0,true);b.sample(.08);val x=b.value(slot);val v=b.velocity(slot);assertTrue(x<100&&v>0)
        b.set(slot,20.0,s,.08,true);assertEquals(x,b.value(slot),0.0);assertEquals(v,b.velocity(slot),0.0)
        b.rebase(slot,10.0,s,.08,true);assertEquals(x+10,b.value(slot),0.0);assertEquals(v,b.velocity(slot),0.0)
        b.sample(6.0);assertEquals(20.0,b.value(slot),0.0);assertEquals(0.0,b.velocity(slot),0.0);b.free(slot);assertNotNull(b.allocate(DoubleArray(MotionBuffer.CAPACITY)))
    }
    @Test fun lazyConditionalAndStableNode(){assertEquals(JsonPrimitive("yes"),evaluateExpression("true ? 'yes' : 1 / 0"));assertEquals(JsonPrimitive(2),evaluateExpression("false ? 1 : true ? 2 : 3"))
        try {evaluateExpression("1 ? true : false");fail("Nonboolean condition")}catch(_:ReloError){}
        val runtime=ReloRuntime();runtime.motionPolicy=MotionPolicy.Off
        val session=runtime.session(RemoteDocument("""<View bind-class="data.value ? 'translate-x-3 transition-transform' : 'translate-x-0 transition-transform'"/>""",buildJsonObject {put("value",false)}))
        assertEquals(MotionPolicy.Off,session.motionPolicy);val id=session.graph.id;session.updateData(buildJsonObject {put("value",true)});assertEquals(id,session.graph.id);assertTrue(session.graph.classes.contains("translate-x-3"));session.close()
    }
}

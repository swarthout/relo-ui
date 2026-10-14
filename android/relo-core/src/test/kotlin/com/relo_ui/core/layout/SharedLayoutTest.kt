package com.relo_ui.core.layout
import com.relo_ui.core.*
import com.relo_ui.internal.rust.*
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import java.io.File
class SharedLayoutTest {
    @Test fun invalidMeasurementUsesTheNativeErrorFacade() {
        try {
            FlexLayout.layout(listOf(FlexLayout.Item(20f)),FlexLayout.Config()){_,_->Float.NaN}
            org.junit.Assert.fail("Invalid native measurement was accepted")
        }catch(error:ReloError){assertEquals("invalidArguments",error.code)}
        val valid=FlexLayout.layout(listOf(FlexLayout.Item(20f)),FlexLayout.Config()){_,_->10f}
        assertEquals(10f,valid.crossSize,0f)
    }
    @Test fun sharedStylePolicyAndMutableCacheIsolation() {
        val classes="w-999.5 gap-2.5 flex-row-reverse self-center"
        val first=LayoutStyle.parse(classes)
        assertEquals(Length.Fixed(3998f),first.width);assertEquals(10f,first.gapX,0f);assertTrue(first.reverse)
        first.gapX=999f;assertEquals(10f,LayoutStyle.parse(classes).gapX,0f)
        assertFalse(LayoutStyle.accepts("w-01"))
    }
    @Test fun authoredGeometryCorpus() {
        val cases=Json.parseToJsonElement(File("../../fixtures/layout-parity.json").readText()).jsonArray
        for(case in cases) {val v=case.jsonObject;val request=v.getValue("request").toString();val expected=v.getValue("expected")
            val sizes=flexMeasureSizes(request);assertEquals(expected.jsonObject.getValue("boxes").jsonArray.map {it.jsonObject.getValue("mainSize").jsonPrimitive.double},sizes)
            val result=Json.parseToJsonElement(flexFinish(request,v.getValue("crosses").jsonArray.map {it.jsonPrimitive.double}))
            // JSON textual integer/floating representations differ; compare numeric fields.
            val e=expected.jsonObject;val r=result.jsonObject
            for(key in listOf("mainSize","crossSize"))assertEquals(e.getValue(key).jsonPrimitive.double,r.getValue(key).jsonPrimitive.double,0.0001)
            for((a,b)in e.getValue("boxes").jsonArray.zip(r.getValue("boxes").jsonArray))for(key in listOf("main","cross","mainSize","crossSize"))assertEquals(a.jsonObject.getValue(key).jsonPrimitive.double,b.jsonObject.getValue(key).jsonPrimitive.double,0.0001)
        }
    }
    @Test fun nativeMeasurementUsesResolvedMainSize() {
        val measured=mutableListOf<Float>()
        val result=FlexLayout.layout(listOf(FlexLayout.Item(20f,1f),FlexLayout.Item(20f,1f)),FlexLayout.Config(mainLimit=100f,exactMain=true)) {_,size->measured+=size;15f}
        assertEquals(listOf(50f,50f),measured);assertEquals(15f,result.crossSize,0f)
        assertEquals(listOf(50f,50f),result.boxes.map {it.mainSize})
    }
}

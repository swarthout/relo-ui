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
        assertEquals(LayoutStyle.legacyParse(classes),LayoutStyle.parse(classes))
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
    @Test fun nativeMeasurementDifferentialAndProfile() {
        for(count in listOf(0,1,2,8,32))for(reverse in listOf(false,true))for(wrap in listOf(false,true)) {
            val items=(0 until count).map {i->FlexLayout.Item((20+i%5*5).toFloat(),(i%3).toFloat(),1f,(i%2*5).toFloat(),(40+i%5*10).toFloat(),if(i%2==0)FlexLayout.Align.Center else null)}
            val c=FlexLayout.Config(mainLimit=120f,exactMain=true,crossLimit=180f,exactCross=true,mainGap=3f,crossGap=4f,wrap=wrap,reverseMain=reverse,reverseCross=reverse)
            val measure:(Int,Float)->Float={i,n->(10+i%3)*100/kotlin.math.max(1f,n)}
            val old=LegacyFlexLayout.layout(items,c,measure);var measurements=0
            val shared=SharedLayout.layout(items,c) {i,n->measurements++;measure(i,n)}
            assertEquals(count,measurements);assertEquals(old.mainSize,shared.mainSize,0.01f);assertEquals(old.crossSize,shared.crossSize,0.01f)
            for((a,b)in old.boxes.zip(shared.boxes)){assertEquals(a.main,b.main,0.01f);assertEquals(a.cross,b.cross,0.01f);assertEquals(a.mainSize,b.mainSize,0.01f);assertEquals(a.crossSize,b.crossSize,0.01f)}
        }
        val items=(0 until 20).map {FlexLayout.Item(20f,1f)};val c=FlexLayout.Config(mainLimit=400f,exactMain=true)
        repeat(100){SharedLayout.layout(items,c){_,_->20f}}
        val start=System.nanoTime();repeat(200){SharedLayout.layout(items,c){_,_->20f}};val shared=(System.nanoTime()-start)/200.0/1e6
        val oldStart=System.nanoTime();repeat(200){LegacyFlexLayout.layout(items,c){_,_->20f}}
        println("LAYOUT_PROFILE kotlin JVM 20 items: shared=${shared}ms native=${(System.nanoTime()-oldStart)/200.0/1e6}ms; two batched FFI calls, 20 native measurements")
    }
    @Test fun publicPrimitivePolicyMatchesLegacy() {
        val paths=listOf("M0 0h10v10z","M0 0 A10 10 0 0 1 20 0")
        val a=IconGeometry.parse(paths);val b=IconGeometry.legacyParse(paths);assertEquals(b.commands.size,a.commands.size)
        for((x,y)in a.commands.zip(b.commands)){assertEquals(y.kind,x.kind);for((u,v)in x.values.zip(y.values))assertEquals(v,u,0.0001)}
        val tokens=Json.parseToJsonElement("""{"colors":{"rc-accent":"#123456"},"recipes":{"rc-button":{"base":{"foreground":"rc-accent"}}}}""").jsonObject
        val theme=DocumentTheme().merging(tokens);val legacy=DocumentTheme().legacyMerging(tokens)
        assertEquals(legacy,theme);assertEquals(legacy.legacyExpand("rc-button font-bold"),theme.expand("rc-button font-bold"))
    }
}

package com.relo_ui.examples

import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.relo_ui.core.*
import com.relo_ui.views.ViewRuntime
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class MotionRendererTest {
    @Test fun borderMotionPaintsSubpixelSamples() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            lateinit var session: RemoteSession
            lateinit var box: View
            val samples = mutableListOf<IntArray>()
            scenario.onActivity { activity ->
                session = ViewRuntime().session(RemoteDocument("""<Column><View label="Stroke" bind-class="'w-16 h-16 border-accent transition-border tween duration-2000 ease-linear ' + (data.border ? 'border' : 'border-0')"/></Column>""", buildJsonObject { put("border", false) }))
                activity.remote.attach(session, activity)
            }
            Thread.sleep(100)
            scenario.onActivity { activity ->
                box = all(activity.remote).first { it.contentDescription == "Stroke" }
                session.updateData(buildJsonObject { put("border", true) })
            }
            repeat(40) {
                Thread.sleep(50)
                scenario.onActivity {
                    val bitmap = android.graphics.Bitmap.createBitmap(box.width, box.height, android.graphics.Bitmap.Config.ARGB_8888)
                    box.background.draw(android.graphics.Canvas(bitmap))
                    val row = IntArray(bitmap.width)
                    bitmap.getPixels(row, 0, bitmap.width, 0, bitmap.height / 2, bitmap.width, 1)
                    if (samples.none { previous -> previous.contentEquals(row) }) samples += row
                    bitmap.recycle()
                }
            }
            scenario.onActivity { activity ->
                // Whole-pixel widths from 0 to one dp can produce at most this many images.
                val integerSamples = kotlin.math.ceil(activity.resources.displayMetrics.density.toDouble()).toInt() + 1
                assertTrue("Thin strokes must retain subpixel samples, got ${samples.size}; integer bound $integerSamples", samples.size > integerSamples)
                activity.remote.detach(); session.close()
            }
        }
    }
    @Test fun capsuleEnterEndpointUsesMeasuredRadius() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            lateinit var session: RemoteSession
            scenario.onActivity { activity ->
                session = ViewRuntime().session(RemoteDocument("""<Column><View show="data.open" label="Capsule" class="w-16 h-16 bg-accent rounded-none enter:rounded-full tween duration-1000 ease-linear"/></Column>""", buildJsonObject { put("open", false) }))
                activity.remote.attach(session, activity)
            }
            Thread.sleep(100)
            scenario.onActivity { session.updateData(buildJsonObject { put("open", true) }) }
            val radii = mutableListOf<Float>()
            repeat(10) {
                Thread.sleep(50)
                scenario.onActivity { activity ->
                    val shape = all(activity.remote).first { it.contentDescription == "Capsule" }
                    radii += (shape.background as android.graphics.drawable.GradientDrawable).cornerRadius / activity.resources.displayMetrics.density
                }
            }
            scenario.onActivity { activity ->
                assertTrue("Expected intermediate capsule radii, got $radii", radii.any { it > 12 && it < 30 })
                activity.remote.detach(); session.close()
            }
        }
    }
    @Test fun retainedOpacityExitPreservesSubtreeFrames() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            lateinit var session: RemoteSession
            lateinit var label: TextView
            var before = IntArray(4)
            fun geometry(view: View): IntArray { val p = IntArray(2); view.getLocationOnScreen(p); return intArrayOf(p[0], p[1], view.width, view.height) }
            scenario.onActivity { activity ->
                session = ViewRuntime().session(RemoteDocument("""<Column class="p-4 gap-3"><Text text="Heading"/><Column show="data.open" class="exit:opacity-0 tween duration-1000 ease-linear"><Text text="Retained message"/><TextField label="Retained draft" value="draft"/></Column><Text text="Following"/></Column>""", buildJsonObject { put("open", true) }))
                activity.remote.attach(session, activity)
            }
            Thread.sleep(100)
            scenario.onActivity { activity ->
                label = all(activity.remote).filterIsInstance<TextView>().first { it.text == "Retained message" }
                before = geometry(label)
                session.updateData(buildJsonObject { put("open", false) })
            }
            Thread.sleep(200)
            scenario.onActivity { activity ->
                assertArrayEquals("Exiting text must keep its frame", before, geometry(label))
                activity.remote.detach(); session.close()
            }
        }
    }
    @Test fun paddedCollapseAllocatesBelowInsetsAndRetainsEditor() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            lateinit var session: RemoteSession
            lateinit var editor: android.widget.EditText
            lateinit var following: TextView
            var start = 0
            scenario.onActivity { activity ->
                session = ViewRuntime().session(RemoteDocument("""<Column><Column show="data.open" class="h-40 p-6 border transition-size exit:h-0 tween duration-600 overflow-hidden"><TextField label="Padded" value="draft"/></Column><Text text="Following"/></Column>""", buildJsonObject { put("open", true) }))
                activity.remote.attach(session, activity)
            }
            Thread.sleep(70)
            scenario.onActivity { activity ->
                editor = all(activity.remote).filterIsInstance<android.widget.EditText>().single()
                following = all(activity.remote).filterIsInstance<TextView>().single { it.text == "Following" }
                start = following.top
                session.updateData(buildJsonObject { put("open", false) })
            }
            Thread.sleep(500)
            scenario.onActivity { activity ->
                assertTrue(following.top < start - 110 * activity.resources.displayMetrics.density)
                session.updateData(buildJsonObject { put("open", true) })
            }
            Thread.sleep(700)
            scenario.onActivity { activity ->
                assertTrue(all(activity.remote).any { it === editor })
                assertEquals("draft", editor.text.toString())
                assertEquals(start, following.top)
                activity.remote.detach(); session.close()
            }
        }
    }
    @Test fun textDestinationMeasurementPreservesScrollOffset(){
        ActivityScenario.launch(TestHostActivity::class.java).use {scenario->
            lateinit var session:RemoteSession;lateinit var scroll:android.widget.ScrollView
            scenario.onActivity {a->session=ViewRuntime().session(RemoteDocument("""<Column><Scroll class="h-25"><Column><View class="h-100"/><Column bind-class="data.wide ? 'w-70 transition-size spring-soft' : 'w-30 transition-size spring-soft'"><Text text="A long paragraph changes its line wrapping as the container grows, but measuring the destination must never scroll the current content before the animation begins."/></Column></Column></Scroll></Column>""",buildJsonObject {put("wide",false)}));a.remote.attach(session,a)}
            Thread.sleep(70)
            scenario.onActivity {a->scroll=all(a.remote).filterIsInstance<android.widget.ScrollView>().single();scroll.scrollTo(0,scroll.getChildAt(0).height-scroll.height);val offset=scroll.scrollY;val content=scroll.getChildAt(0).height;session.updateData(buildJsonObject {put("wide",true)});assertEquals(offset,scroll.scrollY);assertEquals(content,scroll.getChildAt(0).height);assertNotNull(all(a.remote).filterIsInstance<TextView>().single().getTag(com.relo_ui.views.R.id.relo_text_crossfade));a.remote.detach();session.close()}
        }
    }
    @Test fun textCrossfadeRetargetsAndReleasesOnSettleAndOffPolicy(){
        ActivityScenario.launch(TestHostActivity::class.java).use {scenario->
            lateinit var session:RemoteSession;lateinit var label:TextView;var first:Any?=null
            scenario.onActivity {a->session=ViewRuntime().session(RemoteDocument("""<Column><Column bind-class="data.narrow ? 'w-30 h-40 transition-size spring-soft' : 'w-70 h-24 transition-size spring-soft'"><Text text="Text wrapping follows its current allocated width."/></Column></Column>""",buildJsonObject {put("narrow",false)}));a.remote.attach(session,a)}
            Thread.sleep(70)
            scenario.onActivity {a->label=all(a.remote).filterIsInstance<TextView>().single();session.updateData(buildJsonObject {put("narrow",true)});first=label.getTag(com.relo_ui.views.R.id.relo_text_crossfade);assertNotNull(first)}
            Thread.sleep(70)
            scenario.onActivity {a->
                // ActivityScenario can wait for native traversal before invoking
                // this callback. Retain the effect whenever size is still moving.
                if(label.width>120*a.resources.displayMetrics.density+1)assertSame("Text effect disappeared at width ${label.width}",first,label.getTag(com.relo_ui.views.R.id.relo_text_crossfade))
                session.updateData(buildJsonObject {put("narrow",false)});assertNotSame(first,label.getTag(com.relo_ui.views.R.id.relo_text_crossfade));assertNotNull(label.getTag(com.relo_ui.views.R.id.relo_text_crossfade))
            }
            Thread.sleep(1000)
            scenario.onActivity {assertNull(label.getTag(com.relo_ui.views.R.id.relo_text_crossfade));session.updateData(buildJsonObject {put("narrow",true)});assertNotNull(label.getTag(com.relo_ui.views.R.id.relo_text_crossfade));session.motionPolicy=MotionPolicy.Off;assertNull(label.getTag(com.relo_ui.views.R.id.relo_text_crossfade))}
            scenario.onActivity {session.motionPolicy=MotionPolicy.System;session.updateData(buildJsonObject {put("narrow",false)});assertNotNull(label.getTag(com.relo_ui.views.R.id.relo_text_crossfade));session.reset();assertNull(label.getTag(com.relo_ui.views.R.id.relo_text_crossfade))}
            Thread.sleep(70)
            scenario.onActivity {a->session.updateData(buildJsonObject {put("narrow",true)});assertNotNull(label.getTag(com.relo_ui.views.R.id.relo_text_crossfade));a.remote.detach();assertNull(label.getTag(com.relo_ui.views.R.id.relo_text_crossfade));session.close()}
        }
    }
    @Test fun spacingMovesContinuouslyAndReversesFromPresentedPositions(){
        ActivityScenario.launch(TestHostActivity::class.java).use {scenario->
            lateinit var session:RemoteSession;lateinit var column:ViewGroup;lateinit var second:TextView
            var before=0;var previous=0;var gapBefore=0;var gapPrevious=0
            scenario.onActivity {a->session=ViewRuntime().session(RemoteDocument("""<Column bind-class="data.roomy ? 'p-8 gap-8 transition-spacing spring-soft' : 'p-2 gap-2 transition-spacing spring-soft'"><Text text="First row"/><Text text="Second row"/></Column>""",buildJsonObject {put("roomy",false)}));a.remote.attach(session,a)}
            Thread.sleep(70)
            scenario.onActivity {a->column=a.remote.getChildAt(0) as ViewGroup;second=all(column).filterIsInstance<TextView>().single {it.text=="Second row"};before=column.paddingLeft;previous=before;gapBefore=second.top-column.getChildAt(0).bottom;gapPrevious=gapBefore;session.updateData(buildJsonObject {put("roomy",true)});assertEquals(before,column.paddingLeft)}
            repeat(6){
                Thread.sleep(30)
                scenario.onActivity {
                    val gap=second.top-column.getChildAt(0).bottom
                    assertTrue(column.paddingLeft>=previous);assertTrue(gap>=gapPrevious)
                    previous=column.paddingLeft;gapPrevious=gap
                }
            }
            scenario.onActivity {assertTrue(previous>before);assertTrue(gapPrevious>gapBefore);session.updateData(buildJsonObject {put("roomy",false)});assertEquals(previous,column.paddingLeft)}
            Thread.sleep(900)
            scenario.onActivity {a->assertEquals(before,column.paddingLeft);assertEquals(gapBefore,second.top-column.getChildAt(0).bottom);a.remote.detach();session.close()}
        }
    }
    @Test fun textReflowsAtAnimatedWidthAndCentersAtAnimatedHeight(){
        ActivityScenario.launch(TestHostActivity::class.java).use {scenario->
            lateinit var session:RemoteSession;lateinit var tile:ViewGroup;lateinit var label:TextView
            scenario.onActivity {a->session=ViewRuntime().session(RemoteDocument("""<Column><Column bind-class="data.wide ? 'w-70 h-40 transition-size spring-soft justify-center' : 'w-30 h-24 transition-size spring-soft justify-center'"><Text text="Text wrapping follows its current allocated width."/></Column></Column>""",buildJsonObject {put("wide",false)}));a.remote.attach(session,a)}
            Thread.sleep(70)
            scenario.onActivity {a->label=all(a.remote).filterIsInstance<TextView>().single();tile=label.parent as ViewGroup;assertEquals(120*a.resources.displayMetrics.density,tile.width.toFloat(),1f);session.updateData(buildJsonObject {put("wide",true)})}
            repeat(10){
                Thread.sleep(25)
                scenario.onActivity {
                    assertEquals(tile.width,label.width)
                    assertEquals(tile.height/2f,label.top+label.height/2f,1f)
                    assertEquals(label.width-label.compoundPaddingLeft-label.compoundPaddingRight,label.layout.width)
                }
            }
            Thread.sleep(700)
            scenario.onActivity {a->assertEquals(280*a.resources.displayMetrics.density,tile.width.toFloat(),1f);assertEquals(160*a.resources.displayMetrics.density,tile.height.toFloat(),1f);a.remote.detach();session.close()}
        }
    }
    private fun all(view:View):List<View> = listOf(view)+if(view is ViewGroup)(0 until view.childCount).flatMap {all(view.getChildAt(it))}else emptyList()
    @Test fun nativeIdentityAndRapidRetargeting(){
        ActivityScenario.launch(TestHostActivity::class.java).use {scenario->
            lateinit var session:RemoteSession;lateinit var view:View
            scenario.onActivity {a->
                session=ViewRuntime().session(RemoteDocument("""<View bind-class="data.right ? 'w-8 h-8 transition-transform translate-x-10' : 'w-8 h-8 transition-transform translate-x-0'"/>""",buildJsonObject {put("right",false)}))
                a.remote.attach(session,a);view=a.remote.getChildAt(0);session.updateData(buildJsonObject {put("right",true)})
                assertEquals(0f,view.translationX,1f)
            }
            Thread.sleep(90)
            scenario.onActivity {a->val distance=40*a.resources.displayMetrics.density;assertTrue(view.translationX>0&&view.translationX<distance);val before=view.translationX;session.updateData(buildJsonObject {put("right",false)});assertSame(view,a.remote.getChildAt(0));assertTrue(view.translationX>=before-.5f&&view.translationX<distance)}
            Thread.sleep(900)
            scenario.onActivity {a->assertEquals(0f,view.translationX,.5f);a.remote.detach();session.close()}
        }
    }
    @Test fun expansionReversesAndOffPolicySnaps(){
        ActivityScenario.launch(TestHostActivity::class.java).use {scenario->
            lateinit var session:RemoteSession;lateinit var label:TextView;var before=0;var intermediate=false
            scenario.onActivity {a->session=ViewRuntime().session(RemoteDocument("""<Column><Column show="data.open" class="h-40 transition-size spring-fast overflow-hidden"><Text text="Panel"/></Column><Text text="Following"/></Column>""",buildJsonObject {put("open",false)}));a.remote.attach(session,a)}
            Thread.sleep(70)
            scenario.onActivity {a->label=all(a.remote).filterIsInstance<TextView>().single {it.text=="Following"};before=label.top;label.addOnLayoutChangeListener {_,_,top,_,_,_,_,_,_->if(top>before&&top<before+160*a.resources.displayMetrics.density)intermediate=true};session.updateData(buildJsonObject {put("open",true)})}
            Thread.sleep(80)
            scenario.onActivity {a->assertTrue("Expansion never presented an intermediate height",intermediate);session.updateData(buildJsonObject {put("open",false)});session.motionPolicy=MotionPolicy.Off}
            Thread.sleep(70)
            scenario.onActivity {a->assertEquals(before,label.top);a.remote.detach();session.close()}
        }
    }
    @Test fun resetAndReattachSnapWithoutEntryReplay(){
        ActivityScenario.launch(TestHostActivity::class.java).use {scenario->scenario.onActivity {a->
            val session=ViewRuntime().session(RemoteDocument("""<View bind-class="data.right ? 'w-8 h-8 transition-transform translate-x-10 enter:opacity-0' : 'w-8 h-8 transition-transform enter:opacity-0'"/>""",buildJsonObject {put("right",false)}))
            a.remote.attach(session,a);session.updateData(buildJsonObject {put("right",true)});session.reset()
            val view=a.remote.getChildAt(0);assertEquals(40*a.resources.displayMetrics.density,view.translationX,.5f);assertEquals(1f,view.alpha,.001f)
            a.remote.detach();a.remote.attach(session,a);val next=a.remote.getChildAt(0)
            assertNotSame(view,next);assertEquals(40*a.resources.displayMetrics.density,next.translationX,.5f);assertEquals(1f,next.alpha,.001f)
            a.remote.detach();session.close()
        }}
    }
    @Test fun inheritedForegroundUsesPresentationColor(){
        ActivityScenario.launch(TestHostActivity::class.java).use {scenario->
            lateinit var session:RemoteSession;lateinit var label:TextView;var before=0
            scenario.onActivity {a->session=ViewRuntime().session(RemoteDocument("""<Column bind-class="data.danger ? 'transition-colors text-danger' : 'transition-colors text-accent'"><Text text="Inherited"/></Column>""",buildJsonObject {put("danger",false)}));a.remote.attach(session,a);label=all(a.remote).filterIsInstance<TextView>().single {it.text=="Inherited"};before=label.currentTextColor;session.updateData(buildJsonObject {put("danger",true)});assertEquals(before,label.currentTextColor)}
            Thread.sleep(700)
            scenario.onActivity {a->assertTrue(android.graphics.Color.red(label.currentTextColor)>android.graphics.Color.red(before)+20);a.remote.detach();session.close()}
        }
    }
    @Test fun presenceClassesDoNotEnableOrdinaryTransitions(){
        ActivityScenario.launch(TestHostActivity::class.java).use {scenario->
            lateinit var session:RemoteSession
            scenario.onActivity {a->session=ViewRuntime().session(RemoteDocument("""<View bind-class="data.dim ? 'w-8 h-8 enter:opacity-0 exit:opacity-0 opacity-50' : 'w-8 h-8 enter:opacity-0 exit:opacity-0'"/>""",buildJsonObject {put("dim",false)}));a.remote.attach(session,a)}
            Thread.sleep(700)
            scenario.onActivity {a->session.updateData(buildJsonObject {put("dim",true)});assertEquals(.5f,a.remote.getChildAt(0).alpha,.001f);a.remote.detach();session.close()}
        }
    }
    @Test fun loopsPauseOutsideScrollViewportAndResume(){
        ActivityScenario.launch(TestHostActivity::class.java).use {scenario->
            lateinit var session:RemoteSession;lateinit var spinner:TextView;lateinit var scroll:android.widget.ScrollView;var paused=0f
            scenario.onActivity {a->session=ViewRuntime().session(RemoteDocument("""<Column><Scroll class="h-25"><Column><View class="h-100"/><Text text="Spinner" class="w-8 h-8 animate-spin"/></Column></Scroll></Column>"""));a.remote.attach(session,a)}
            Thread.sleep(100)
            scenario.onActivity {a->spinner=all(a.remote).filterIsInstance<TextView>().single {it.text=="Spinner"};scroll=all(a.remote).filterIsInstance<android.widget.ScrollView>().single();assertEquals(0f,spinner.rotation,.01f);scroll.scrollTo(0,scroll.getChildAt(0).height-scroll.height)}
            Thread.sleep(100)
            scenario.onActivity {assertTrue(spinner.rotation>5f);scroll.scrollTo(0,0)}
            Thread.sleep(50)
            scenario.onActivity {paused=spinner.rotation}
            Thread.sleep(100)
            scenario.onActivity {a->assertEquals(paused,spinner.rotation,.01f);a.remote.detach();session.close()}
        }
    }
    @Test fun failedMotionPatchKeepsPriorNativeTarget(){
        ActivityScenario.launch(TestHostActivity::class.java).use {scenario->scenario.onActivity {a->
            val session=ViewRuntime().session(RemoteDocument("""<View bind-class="data.classes"/>""",buildJsonObject {put("classes","w-8 h-8 transition-transform translate-x-3")}));a.remote.attach(session,a);val view=a.remote.getChildAt(0)
            try {session.updateData(buildJsonObject {put("classes","transition-all")});fail("Bad patch accepted")}catch(_:ReloError){}
            assertSame(view,a.remote.getChildAt(0));assertEquals(12*a.resources.displayMetrics.density,view.translationX,.5f);a.remote.detach();session.close()
        }}
    }
}

package com.relo_ui.examples

import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.relo_ui.core.*
import com.relo_ui.components.ReloUIComponents
import com.relo_ui.views.*
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ComponentsRendererTest {
    private fun all(view:View):List<View> = listOf(view)+if(view is ViewGroup)(0 until view.childCount).flatMap {all(view.getChildAt(it))}else emptyList()
    @Test fun controlledWrappersRangeSplitAndGeometryMount() {
        ActivityScenario.launch(TestHostActivity::class.java).use {scenario->
            lateinit var session:RemoteSession
            scenario.onActivity {activity->
                val runtime=ViewRuntime();ReloUIComponents.install(runtime)
                session=runtime.session(RemoteDocument("""<UI><Component name="Input" props="value=''"><TextField presentation="editor" bind-value="props.value" on-change="emit change with event"/></Component><Column class="fill" state="{name:'',choice:'a',size:50}"><Input model="name"/><SelectionGroup model="choice"><Pressable label="Alpha" itemValue="a"><Text text="Alpha"/></Pressable><Pressable label="Beta" itemValue="b"><Text text="Beta"/></Pressable></SelectionGroup><Range label="Range" bind-value="[20,80]"/><Split model="size" label="Size" class="h-40"><Text text="First"/><Column/><Text text="Second"/></Split><Icon bind-paths="['M0 0C4 0 8 4 12 12S20 24 24 24']" class="w-6 h-6"/></Column></UI>"""))
                activity.remote.attach(session,activity,RemoteSizing.Viewport)
            }
            InstrumentationRegistry.getInstrumentation().waitForIdleSync()
            scenario.onActivity {activity->
                val editor=all(activity.remote).filterIsInstance<EditText>().single();val connection=editor.onCreateInputConnection(android.view.inputmethod.EditorInfo())!!
                connection.commitText("A",1);connection.commitText("d",1);connection.commitText("a",1)
                assertEquals(JsonPrimitive("Ada"),session.graph.children[0].props["value"])
                all(activity.remote).first {it.contentDescription=="Beta"}.performClick()
                assertEquals(JsonPrimitive("b"),session.graph.children[1].props["value"])
                assertEquals(2,all(activity.remote).filterIsInstance<android.widget.SeekBar>().size)
                activity.remote.detach();session.close()
            }
        }
    }
    @Test fun tableLabelsScrollbarAndViewportPages() {
        ActivityScenario.launch(TestHostActivity::class.java).use {scenario->
            lateinit var session:RemoteSession
            scenario.onActivity {activity->
                session=ViewRuntime().session(RemoteDocument("""<Column class="fill" state="{position:0.25}"><Column semantics="table" columns="3" label="Team"><Grid semantics="row"><Text semantics="columnHeader" text="Name"/><Text semantics="columnHeader" text="Email"/><Text semantics="columnHeader" text="Role"/></Grid><Grid semantics="row"><Text semantics="rowHeader" text="Ada"/><Text semantics="cell" text="Email value"/><Text semantics="cell" text="Admin"/></Grid></Column><Text text="Account name" target="editor"/><TextField ref="editor" value="Ada" presentation="editor"/><Scrollbar model="position" thumbFraction="0.25" label="Position" class="w-11 h-24"/><Scroll axis="horizontal" paging="true" pageExtent="viewport" page="1" class="h-24"><Row><Column class="h-24"><Text text="Page one"/></Column><Column class="h-24"><Text text="Page two"/></Column></Row></Scroll></Column>"""))
                activity.remote.attach(session,activity,RemoteSizing.Viewport)
            }
            InstrumentationRegistry.getInstrumentation().waitForIdleSync()
            scenario.onActivity {activity->
                val views=all(activity.remote)
                val table=views.first {it.contentDescription=="Team"}.createAccessibilityNodeInfo().collectionInfo!!
                assertEquals(2,table.rowCount);assertEquals(3,table.columnCount)
                val header=views.filterIsInstance<android.widget.TextView>().first {it.text.toString()=="Role"}
                val cell=views.filterIsInstance<android.widget.TextView>().first {it.text.toString()=="Admin"}
                assertEquals(header.width,cell.width)
                val label=views.filterIsInstance<android.widget.TextView>().first {it.text.toString()=="Account name"}
                assertEquals(views.filterIsInstance<EditText>().single().id,label.labelFor)
                views.first {it.contentDescription=="Position"}.performAccessibilityAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_SCROLL_FORWARD,null)
                assertEquals(.35,session.graph.children[3].props["value"]!!.jsonPrimitive.double,.001)
                val scroll=views.filterIsInstance<android.widget.HorizontalScrollView>().single()
                assertEquals(scroll.width*2,scroll.getChildAt(0).width);assertEquals(scroll.width,scroll.scrollX)
                activity.remote.detach();session.close()
            }
        }
    }
    @Test fun otpAutofillUsesSingleBufferAndTimerPausesOnHide() {
        ActivityScenario.launch(TestHostActivity::class.java).use {scenario->
            lateinit var session:RemoteSession;var expired=0
            scenario.onActivity {activity->val runtime=ViewRuntime();ReloUIComponents.install(runtime);session=runtime.session(RemoteDocument("""<Column state="{code:''}"><RcNativeOTP model="code" label="Code" bind-length="4" class="h-12"><Row><View part="otp-slot" class="w-8 h-8"/><View part="otp-slot" class="w-8 h-8"/><View part="otp-slot" class="w-8 h-8"/><View part="otp-slot" class="w-8 h-8"/></Row></RcNativeOTP><RcNativeTimer bind-value="true" bind-duration="250" bind-paused="data.paused" on-change="emit expired"/></Column>""",buildJsonObject {put("paused",true)}));session.onEvent={_,_->expired++};activity.remote.attach(session,activity)}
            InstrumentationRegistry.getInstrumentation().waitForIdleSync()
            scenario.onActivity {activity->assertEquals(4,nativeLayoutParts(activity.remote,"otp-slot").size);val editor=all(activity.remote).filterIsInstance<EditText>().single();editor.setText("12-34");assertEquals(JsonPrimitive("1234"),session.graph.children.first().props["value"]);assertEquals(0,expired);session.updateData(buildJsonObject {put("paused",false)})}
            Thread.sleep(400)
            scenario.onActivity {activity->assertEquals(1,expired);activity.remote.detach();session.close()}
        }
    }
}

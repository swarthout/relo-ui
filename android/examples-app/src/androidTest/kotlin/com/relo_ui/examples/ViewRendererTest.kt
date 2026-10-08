package com.relo_ui.examples

import android.view.*
import android.view.inputmethod.EditorInfo
import android.widget.*
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.relo_ui.core.*
import com.relo_ui.views.*
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ViewRendererTest {
    private fun all(v: View): List<View> =
        listOf(v) +
            if (v is ViewGroup) (0 until v.childCount).flatMap { all(v.getChildAt(it)) }
            else emptyList()

    @Test
    fun patchesPreserveEditorAndDoNotEmitChanges() {
        ActivityScenario.launch(TestHostActivity::class.java).use { s ->
            s.onActivity { a ->
                val session =
                    ViewRuntime()
                        .session(
                            RemoteDocument(
                                "<Column><TextField bind-value='data.name' on-change='emit changed'/><Text bind-text='data.name'/></Column>",
                                buildJsonObject { put("name", "Initial") },
                            )
                        )
                var events = 0
                session.onEvent = { _, _ -> events++ }
                a.remote.attach(session, a)
                val input = all(a.remote).filterIsInstance<EditText>().single()
                input.requestFocus()
                input.setSelection(2)
                session.updateData(buildJsonObject { put("name", "Updated") })
                assertSame(input, all(a.remote).filterIsInstance<EditText>().single())
                assertEquals("Updated", input.text.toString())
                assertEquals(2, input.selectionStart)
                assertEquals(0, events)
                a.remote.detach()
                session.close()
            }
        }
    }

    @Test
    fun composingInputSurvivesUnrelatedPatchAndCommitsOnce() {
        ActivityScenario.launch(TestHostActivity::class.java).use { s ->
            s.onActivity { a ->
                val session =
                    ViewRuntime()
                        .session(
                            RemoteDocument(
                                "<Column state=\"{name: ''}\"><TextField model='name' on-change='emit changed with event'/><Text bind-text='data.label'/></Column>",
                                buildJsonObject { put("label", "before") },
                            )
                        )
                var events = 0
                session.onEvent = { _, _ -> events++ }
                a.remote.attach(session, a)
                val input = all(a.remote).filterIsInstance<EditText>().single()
                input.requestFocus()
                val connection = input.onCreateInputConnection(EditorInfo())!!
                connection.setComposingText("draft", 1)
                session.updateData(buildJsonObject { put("label", "after") })
                assertEquals("draft", input.text.toString())
                assertEquals(0, events)
                connection.finishComposingText()
                assertEquals(1, events)
                assertEquals(
                    "draft",
                    session.graph.children[0].props["value"]?.jsonPrimitive?.content,
                )
                a.remote.detach()
                session.close()
            }
        }
    }

    @Test
    fun detachReattachAndSecondAttachmentRejection() {
        ActivityScenario.launch(TestHostActivity::class.java).use { s ->
            s.onActivity { a ->
                val session = ViewRuntime().session(RemoteDocument("<Text text='Retained'/>"))
                a.remote.attach(session, a)
                val other = RemoteView(a)
                try {
                    other.attach(session, a)
                    fail("Expected attachment conflict")
                } catch (e: ReloError) {
                    assertEquals("attachmentConflict", e.code)
                }
                a.remote.detach()
                assertEquals(0, a.remote.childCount)
                other.attach(session, a)
                assertTrue(all(other).filterIsInstance<TextView>().any { it.text == "Retained" })
                other.detach()
                session.close()
            }
        }
    }

    @Test
    fun badUpdateDoesNotMutateNativeText() {
        ActivityScenario.launch(TestHostActivity::class.java).use { s ->
            s.onActivity { a ->
                val session =
                    ViewRuntime()
                        .session(
                            RemoteDocument(
                                "<Text bind-text='data.text'/>",
                                buildJsonObject { put("text", "safe") },
                            )
                        )
                a.remote.attach(session, a)
                val view = all(a.remote).filterIsInstance<TextView>().single()
                try {
                    session.updateData(buildJsonObject { put("text", 42) })
                    fail("Expected invalid prop")
                } catch (_: ReloError) {}
                assertEquals("safe", view.text.toString())
                a.remote.detach()
                session.close()
            }
        }
    }

    @Test
    fun listVirtualizesLargeLogicalGraph() {
        ActivityScenario.launch(TestHostActivity::class.java).use { s ->
            lateinit var session: RemoteSession
            s.onActivity { a ->
                session =
                    ViewRuntime()
                        .session(
                            RemoteDocument(
                                "<List bind-items='data.items' class='fill'><Item name='item' key='item'><Text bind-text='item'/></Item></List>",
                                buildJsonObject {
                                    put(
                                        "items",
                                        JsonArray((0 until 200).map { JsonPrimitive("Row $it") }),
                                    )
                                },
                            )
                        )
                a.remote.attach(session, a, RemoteSizing.Viewport)
            }
            InstrumentationRegistry.getInstrumentation().waitForIdleSync()
            s.onActivity { a ->
                val rows = all(a.remote).filterIsInstance<TextView>()
                assertTrue(rows.isNotEmpty())
                assertTrue("Expected virtualized native rows", rows.size < 100)
                a.remote.detach()
                session.close()
            }
        }
    }

    @Test
    fun horizontalScrollSnapsAndReportsPage() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            lateinit var session: RemoteSession
            val events = mutableListOf<JsonElement>()
            scenario.onActivity { activity ->
                session = ViewRuntime().session(RemoteDocument(
                    """<Scroll axis="horizontal" paging="true" class="fill" on-pageChange.latest="emit changed with event"><Row class="w-400 h-25"><View class="w-200 h-25"/><View class="w-200 h-25"/></Row></Scroll>"""
                ))
                session.onEvent = { name, value -> if (name == "changed") events += value }
                activity.remote.attach(session, activity, RemoteSizing.Viewport)
            }
            InstrumentationRegistry.getInstrumentation().waitForIdleSync()
            scenario.onActivity { activity ->
                val scroll = all(activity.remote).filterIsInstance<HorizontalScrollView>().single()
                assertTrue(scroll.getChildAt(0).width > scroll.width * 2)
                scroll.fling(5000)
            }
            Thread.sleep(750)
            scenario.onActivity { activity ->
                val scroll = all(activity.remote).filterIsInstance<HorizontalScrollView>().single()
                assertEquals(scroll.width, scroll.scrollX)
                val count = kotlin.math.ceil(scroll.getChildAt(0).width.toDouble() / scroll.width).toInt()
                assertTrue(events.any { it.jsonObject["index"] == JsonPrimitive(1) && it.jsonObject["count"] == JsonPrimitive(count) })
                assertTrue(scroll.performAccessibilityAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD, null))
                assertEquals(0, scroll.scrollX)
                assertTrue(scroll.performAccessibilityAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_SCROLL_FORWARD, null))
                assertEquals(scroll.width, scroll.scrollX)
                activity.remote.detach(); session.close()
            }
        }
    }
}

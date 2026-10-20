package com.relo_ui.examples

import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.TextView
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.relo_ui.core.RemoteDocument
import com.relo_ui.views.RemoteTheme
import com.relo_ui.views.ViewRuntime
import com.relo_ui.views.NativeViewAdapter
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@Serializable private data class MeasurementProbeProps(val height: Int)

@RunWith(AndroidJUnit4::class)
class FlexRendererTest {
    @Test fun singleLineMetricsRefreshAfterContentFontAndWidthChanges() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val session = ViewRuntime().session(RemoteDocument(
                    """<Column><Text bind-text="data.label" bind-class="data.large ? 'font-title' : 'font-body'" maxLines="1"/><Text text="After" maxLines="1"/></Column>""",
                    buildJsonObject { put("label", "Short"); put("large", false) },
                ))
                activity.remote.attach(session, activity)
                measure(activity.remote, 240, 500)
                val label = text(activity.remote, "Short")
                val height = label.height
                session.updateData(buildJsonObject { put("label", "ALongSingleLineLabelRemainsOneLine"); put("large", false) })
                measure(activity.remote, 60, 500)
                assertEquals(height, label.height)
                session.updateData(buildJsonObject { put("label", "Larger"); put("large", true) })
                measure(activity.remote, 60, 500)
                assertTrue(label.height > height)
                assertEquals(1, label.maxLines)
                assertEquals(label.bottom, text(activity.remote, "After").top)
                activity.remote.detach(); session.close()
            }
        }
    }

    @Test fun flattenedWrappersKeepAncestorOffsetsAndEditors() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val session = ViewRuntime().session(RemoteDocument("""<Column class="p-4"><Row class="p-3"><Column class="p-2"><Text text="Flattened leaf"/></Column></Row><TextField label="Editor" value="draft"/></Column>"""))
                activity.remote.attach(session, activity)
                measure(activity.remote, 320, 500)
                val leaf = text(activity.remote, "Flattened leaf")
                assertEquals(dp(leaf, 36), leaf.left)
                assertSame((activity.remote as ViewGroup).getChildAt(0), leaf.parent)
                assertEquals("draft", descendants(activity.remote).filterIsInstance<android.widget.EditText>().single().text.toString())
                activity.remote.detach(); session.close()
            }
        }
    }
    @Test
    fun aControlUpdatePreservesUnchangedSiblingMeasurements() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                var measurements = 0
                val runtime = ViewRuntime()
                runtime.viewComponent<MeasurementProbeProps>("Probe") { context, _ ->
                    object : NativeViewAdapter<MeasurementProbeProps> {
                        override val view = object : View(context) {
                            override fun onMeasure(w: Int, h: Int) {
                                measurements++
                                setMeasuredDimension(resolveSize(dp(this, 80), w), resolveSize(dp(this, 20), h))
                            }
                        }
                        override fun update(props: MeasurementProbeProps) {}
                    }
                }
                val session = runtime.session(RemoteDocument(
                    "<Column><Toggle bind-value='data.on'/><Probe height='20' class='w-20 h-5'/></Column>",
                    buildJsonObject { put("on", false) }
                ))
                activity.remote.attach(session, activity)
                measure(activity.remote, 300, 500)
                measurements = 0
                session.updateData(buildJsonObject { put("on", true) })
                measure(activity.remote, 300, 500)
                assertEquals("A control edit remeasured its unchanged sibling", 0, measurements)
                session.close()
            }
        }
    }

    @Test
    fun nativeScrollViewportsClipContentBeforeFollowingSiblings() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                for (axis in listOf("vertical", "horizontal")) {
                    val runtime = ViewRuntime()
                    runtime.viewComponent<MeasurementProbeProps>("Paint") { context, _ ->
                        object : NativeViewAdapter<MeasurementProbeProps> {
                            override val view = object : View(context) {
                                override fun onMeasure(w: Int, h: Int) {
                                    setMeasuredDimension(resolveSize(dp(this, 200), w), resolveSize(dp(this, 200), h))
                                }
                                override fun onDraw(canvas: android.graphics.Canvas) { canvas.drawColor(Color.RED) }
                            }
                            override fun update(props: MeasurementProbeProps) {}
                        }
                    }
                    val session = runtime.session(RemoteDocument(
                        "<Column><Scroll axis='$axis' class='w-20 h-20'><Paint height='200'/></Scroll><View class='h-60'/></Column>"
                    ))
                    activity.remote.attach(session, activity)
                    measure(activity.remote, 200, 300)
                    val bitmap = android.graphics.Bitmap.createBitmap(activity.remote.width, activity.remote.height, android.graphics.Bitmap.Config.ARGB_8888)
                    val scroll = descendants(activity.remote).first {
                        it is android.widget.ScrollView || it is android.widget.HorizontalScrollView
                    }
                    for (offset in listOf(0, 20)) {
                        scroll.scrollTo(if (axis == "horizontal") dp(scroll, offset) else 0,
                            if (axis == "vertical") dp(scroll, offset) else 0)
                        bitmap.eraseColor(Color.TRANSPARENT)
                        activity.remote.draw(android.graphics.Canvas(bitmap))
                        assertEquals(Color.RED, bitmap.getPixel(dp(activity.remote, 10), dp(activity.remote, 10)))
                        val x = if (axis == "horizontal") 100 else 10
                        val y = if (axis == "vertical") 100 else 10
                        assertNotEquals("$axis content escaped its viewport at $offset", Color.RED, bitmap.getPixel(dp(activity.remote, x), dp(activity.remote, y)))
                    }
                    bitmap.recycle()
                    session.close()
                }
            }
        }
    }

    @Test
    fun deeplyNestedProposalsKeepIntrinsicWorkBoundedAndRespectUpdates() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                var measurements = 0
                lateinit var probe: View
                val runtime = ViewRuntime()
                runtime.viewComponent<MeasurementProbeProps>("Probe") { context, _ ->
                    object : NativeViewAdapter<MeasurementProbeProps> {
                        private var intrinsicHeight = 20
                        override val view = object : View(context) {
                            override fun onMeasure(widthSpec: Int, heightSpec: Int) {
                                measurements++
                                setMeasuredDimension(resolveSize(dp(this, 80), widthSpec),
                                    resolveSize(dp(this, intrinsicHeight), heightSpec))
                            }
                        }.also { probe = it }
                        override fun update(props: MeasurementProbeProps) {
                            intrinsicHeight = props.height
                            view.requestLayout()
                        }
                    }
                }
                val nested = (0 until 6).fold("<Probe bind-height='data.height'/>") { child, _ ->
                    "<Column><Row>$child</Row></Column>"
                }
                val session = runtime.session(RemoteDocument(
                    "<Column>$nested<Text text='After'/></Column>",
                    buildJsonObject { put("height", 20) }
                ))
                activity.remote.attach(session, activity)
                measure(activity.remote, 300, 500)
                assertTrue("Repeated intrinsic work: $measurements", measurements < 1000)
                assertEquals(dp(probe, 20), probe.height)
                session.updateData(buildJsonObject { put("height", 40) })
                measure(activity.remote, 160, 500)
                assertEquals(dp(probe, 40), probe.height)
                assertTrue(text(activity.remote, "After").top >= probe.height)
                session.close()
            }
        }
    }

    private fun descendants(view: View): List<View> =
        listOf(view) +
            if (view is ViewGroup)
                (0 until view.childCount).flatMap { descendants(view.getChildAt(it)) }
            else emptyList()

    private fun text(root: View, value: String) =
        descendants(root).filterIsInstance<TextView>().single { it.text.toString() == value }

    private fun measure(view: View, width: Int, height: Int) {
        val density = view.resources.displayMetrics.density
        val w = (width * density).toInt()
        val h = (height * density).toInt()
        view.measure(
            View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY),
        )
        view.layout(0, 0, w, h)
    }

    private fun dp(view: View, value: Int) =
        (value * view.resources.displayMetrics.density + 0.5f).toInt()

    @Test
    fun rowWrapsChipsAndHiddenItemsDoNotLeaveGaps() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val session =
                    ViewRuntime()
                        .session(
                            RemoteDocument(
                                """
                    <Row class="fill flex-wrap gap-x-2 gap-y-3 items-start content-start">
                      <Text text="A" class="w-20 h-10 shrink-0" />
                      <Text text="hidden" show="false" class="w-20 h-10" />
                      <Text text="B" class="w-20 h-10 shrink-0" />
                      <Text text="C" class="w-20 h-10 shrink-0" />
                    </Row>
                """
                                    .trimIndent()
                            )
                        )
                activity.remote.attach(session, activity)
                measure(activity.remote, 180, 200)
                assertEquals(dp(activity.remote, 88), text(activity.remote, "B").left)
                assertEquals(dp(activity.remote, 52), text(activity.remote, "C").top)
                measure(activity.remote, 300, 200)
                assertEquals(0, text(activity.remote, "C").top)
                session.close()
            }
        }
    }

    @Test
    fun flexTextRemeasuresAtAllocatedWidthAndDeterminesRowHeight() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val label = "A long label that must wrap into multiple lines beside a fixed action."
                val session =
                    ViewRuntime()
                        .session(
                            RemoteDocument(
                                """
                    <Column class="fill">
                      <Row class="gap-2 items-center">
                        <Text text="$label" class="flex-1" />
                        <Button title="Action" class="w-20 shrink-0 button-bordered" />
                      </Row>
                      <Text text="Below" />
                    </Column>
                """
                                    .trimIndent()
                            )
                        )
                activity.remote.attach(session, activity)
                measure(activity.remote, 220, 500)
                val labelView = text(activity.remote, label)
                assertTrue(labelView.lineCount > 1)
                assertTrue(
                    "Row should hug wrapped content",
                    text(activity.remote, "Below").top < dp(activity.remote, 200),
                )
                assertEquals(dp(activity.remote, 132).toFloat(), labelView.width.toFloat(), 1f)
                assertTrue(text(activity.remote, "Below").top >= labelView.height)
                session.close()
            }
        }
    }

    @Test
    fun rtlAndReverseComposeAndSizeConstraintsRedistribute() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val session =
                    ViewRuntime()
                        .session(
                            RemoteDocument(
                                """
                    <Row class="fill items-start">
                      <Text text="A" class="flex-1 max-w-20" />
                      <Text text="B" class="flex-1" />
                    </Row>
                """
                                    .trimIndent()
                            )
                        )
                activity.remote.attach(session, activity)
                measure(activity.remote, 240, 100)
                assertEquals(dp(activity.remote, 80), text(activity.remote, "A").width)
                assertEquals(dp(activity.remote, 160), text(activity.remote, "B").width)
                activity.remote.layoutDirection = View.LAYOUT_DIRECTION_RTL
                measure(activity.remote, 240, 100)
                assertEquals(dp(activity.remote, 160), text(activity.remote, "A").left)
                assertEquals(0, text(activity.remote, "B").left)
                session.close()
            }
        }
    }

    @Test
    fun unboundedScrollKeepsFlexContentAndContainerPadding() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val session =
                    ViewRuntime()
                        .session(
                            RemoteDocument(
                                """
                    <Scroll class="fill"><Column class="p-4 gap-3">
                      <Text text="First" class="flex-1" />
                      <Text text="Second" class="flex-1" />
                      <Text text="Fixed" class="basis-20" />
                    </Column></Scroll>
                """
                                    .trimIndent()
                            )
                        )
                activity.remote.attach(session, activity)
                measure(activity.remote, 240, 200)
                val first = text(activity.remote, "First")
                val second = text(activity.remote, "Second")
                assertEquals(dp(activity.remote, 80), text(activity.remote, "Fixed").height)
                assertTrue(first.height > 0)
                assertEquals(dp(activity.remote, 16), first.left)
                assertEquals(
                    (first.bottom + dp(activity.remote, 12)).toFloat(),
                    second.top.toFloat(),
                    1f,
                )
                session.close()
            }
        }
    }

    @Test
    fun dynamicStylesResetAndThemeChangesPreserveNativeIdentity() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val session =
                    ViewRuntime()
                        .session(
                            RemoteDocument(
                                "<Text text='Theme' bind-class='data.style'/>",
                                buildJsonObject { put("style", "bg-accent p-4 rounded-xl") },
                            )
                        )
                activity.remote.attach(session, activity)
                val view = text(activity.remote, "Theme")
                assertEquals(dp(view, 16), view.paddingLeft)
                session.updateData(buildJsonObject { put("style", "text-foreground") })
                assertSame(view, text(activity.remote, "Theme"))
                assertEquals(0, view.paddingLeft)
                assertEquals(
                    Color.TRANSPARENT,
                    (view.background as GradientDrawable).color!!.defaultColor,
                )
                activity.remote.theme = RemoteTheme(colors = mapOf("foreground" to Color.MAGENTA))
                assertEquals(Color.MAGENTA, view.currentTextColor)
                session.close()
            }
        }
    }

    @Test
    fun pressedAndDisabledVariantsReactWithoutSessionPatch() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val session =
                    ViewRuntime()
                        .session(
                            RemoteDocument(
                                "<Button title='State' class='button-prominent pressed:text-danger disabled:text-secondary'/>"
                            )
                        )
                activity.remote.attach(session, activity)
                val button = text(activity.remote, "State") as Button
                val theme = RemoteTheme()
                button.isPressed = true
                assertEquals(theme.color(activity, "danger"), button.currentTextColor)
                button.isEnabled = false
                assertEquals(theme.color(activity, "secondary"), button.currentTextColor)
                button.isPressed = false
                button.isEnabled = true
                assertEquals(theme.color(activity, "on-accent"), button.currentTextColor)
                session.close()
            }
        }
    }

    @Test
    fun nullValidationMessageDoesNotActivateInvalidStyle() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val session =
                    ViewRuntime()
                        .session(
                            RemoteDocument(
                                "<TextField value='Name' bind-validationMessage='data.error' class='invalid:text-danger'/>",
                                buildJsonObject {
                                    put("error", kotlinx.serialization.json.JsonNull)
                                },
                            )
                        )
                activity.remote.attach(session, activity)
                val editor =
                    descendants(activity.remote)
                        .filterIsInstance<android.widget.EditText>()
                        .single()
                assertEquals(RemoteTheme().color(activity, "foreground"), editor.currentTextColor)
                session.updateData(buildJsonObject { put("error", "Required") })
                assertEquals(RemoteTheme().color(activity, "danger"), editor.currentTextColor)
                session.updateData(
                    buildJsonObject { put("error", kotlinx.serialization.json.JsonNull) }
                )
                assertEquals(RemoteTheme().color(activity, "foreground"), editor.currentTextColor)
                session.close()
            }
        }
    }

    @Test
    fun crossAxisMaximumWidthIsAppliedBeforeTextHeightIsMeasured() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val label =
                    "A constrained paragraph must wrap before its intrinsic height is assigned."
                val session =
                    ViewRuntime()
                        .session(
                            RemoteDocument(
                                "<Column class='fill'><Text text='$label' class='max-w-24'/><Text text='After'/></Column>"
                            )
                        )
                activity.remote.attach(session, activity)
                measure(activity.remote, 300, 600)
                val paragraph = text(activity.remote, label)
                assertEquals(dp(activity.remote, 96), paragraph.width)
                assertTrue(paragraph.lineCount > 2)
                assertTrue(paragraph.height >= paragraph.layout.height)
                assertEquals(paragraph.bottom, text(activity.remote, "After").top)
                session.close()
            }
        }
    }
}

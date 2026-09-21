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
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class FlexRendererTest {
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

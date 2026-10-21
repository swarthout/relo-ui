package com.relo_ui.examples

import android.view.View
import android.widget.TextView
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.relo_ui.internal.rust.LayoutProbeMeasurer
import com.relo_ui.internal.rust.probeLayout
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class LayoutProbeTest {
    @Test fun sharedLayoutUsesAndroidWrappingMeasurements() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val density = activity.resources.displayMetrics.density
                val measurer = object : LayoutProbeMeasurer {
                    override fun measure(request: String): String {
                        assertEquals(android.os.Looper.getMainLooper(), android.os.Looper.myLooper())
                        val input = Json.parseToJsonElement(request).jsonObject
                        val label = TextView(activity).apply {
                            textSize = 16f
                            text = "Native text wraps at its allocated width. ".repeat(8)
                        }
                        val known = input["knownWidth"]?.jsonPrimitive?.floatOrNull
                        val available = (input["availableWidth"] as? JsonObject)?.get("definite")?.jsonPrimitive?.float
                        val mode = if (known != null) View.MeasureSpec.EXACTLY else if (available != null) View.MeasureSpec.AT_MOST else View.MeasureSpec.UNSPECIFIED
                        label.measure(View.MeasureSpec.makeMeasureSpec(((known ?: available ?: 0f) * density).toInt(), mode), View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED))
                        return buildJsonObject {
                            put("width", label.measuredWidth / density)
                            put("height", label.measuredHeight / density)
                            put("firstBaseline", label.baseline / density)
                        }.toString()
                    }
                }
                val description = """{"key":"root","style":{"width":{"percent":1}},"children":[{"key":"text","measurable":true}]}"""
                fun layout(width: Float) = Json.parseToJsonElement(probeLayout(description, width, null, measurer)).jsonObject
                val narrow = layout(160f)
                val wide = layout(320f)
                val first = narrow.getValue("frames").jsonObject.getValue("text").jsonObject
                val second = wide.getValue("frames").jsonObject.getValue("text").jsonObject
                assertEquals(160f, first.getValue("width").jsonPrimitive.float, 0.01f)
                assertEquals(320f, second.getValue("width").jsonPrimitive.float, 0.01f)
                assertTrue(first.getValue("height").jsonPrimitive.float > second.getValue("height").jsonPrimitive.float)
                assertTrue(narrow.getValue("work").jsonObject.getValue("measurements").jsonPrimitive.int > 0)
            }
        }
    }
}

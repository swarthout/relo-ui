package com.relo_ui.examples

import android.os.SystemClock
import android.os.Build
import android.graphics.Rect
import android.view.Choreographer
import android.view.View
import android.view.ViewGroup
import android.widget.HorizontalScrollView
import android.widget.ScrollView
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice
import com.relo_ui.core.*
import com.relo_ui.views.ViewRuntime
import com.relo_ui.views.RemoteSizing
import com.relo_ui.components.ReloUIComponents
import com.relo_ui.examples.data.DemoRepository
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.cos
import kotlin.math.max

/** Opt-in, real View attachments; no timing instrumentation is shipped in the SDK. */
@RunWith(AndroidJUnit4::class)
class ScreenPerformanceTest {
    private fun views(root: View): List<View> = listOf(root) +
        if (root is ViewGroup) (0 until root.childCount).flatMap { views(root.getChildAt(it)) }
        else emptyList()

    private fun nodes(root: RenderNode): List<RenderNode> = listOf(root) + root.children.flatMap(::nodes)

    private fun summary(values: List<Double>): JsonObject = buildJsonObject {
        put("count", values.size)
        if (values.isNotEmpty()) {
            val sorted = values.sorted()
            fun percentile(p: Double) = sorted[(kotlin.math.ceil(sorted.size * p).toInt() - 1).coerceAtLeast(0)]
            put("p50_ms", percentile(.5))
            put("p95_ms", percentile(.95))
            put("max_ms", sorted.last())
        }
    }

    private fun scrollMeasurements(scenario: ActivityScenario<TestHostActivity>, root: View): JsonObject {
        val intervals = mutableListOf<Double>()
        val scrollWork = mutableListOf<Double>()
        val mainThreadCPU = mutableListOf<Double>()
        val nextCallback = mutableListOf<Double>()
        val finished = CountDownLatch(1)
        var offsetChanges = 0
        var surfaces = JsonArray(emptyList())
        val beforeMemory = android.os.Debug.MemoryInfo().also(android.os.Debug::getMemoryInfo)
        scenario.onActivity {
            val scrolls = views(root).filter { it is ScrollView || it is HorizontalScrollView }
            assertTrue("No native scroll surfaces", scrolls.isNotEmpty())
            surfaces = JsonArray(scrolls.filter { it.isShown && it.width > 0 && it.height > 0 }.map { view ->
                val child = (view as ViewGroup).getChildAt(0)
                buildJsonObject {
                    put("width", view.width); put("height", view.height)
                    put("contentWidth", child?.width ?: 0); put("contentHeight", child?.height ?: 0)
                }
            })
            assertTrue("No overflowing native scroll surfaces", surfaces.any { surface ->
                val box = surface.jsonObject
                box.getValue("contentHeight").jsonPrimitive.int > box.getValue("height").jsonPrimitive.int ||
                    box.getValue("contentWidth").jsonPrimitive.int > box.getValue("width").jsonPrimitive.int
            })
            var requested = 0L
            val workload = object : Choreographer.FrameCallback {
                var first = 0L
                var previous = 0L
                var previousCPU = -1L
                override fun doFrame(now: Long) {
                    val began = System.nanoTime()
                    val cpu = android.os.Debug.threadCpuTimeNanos()
                    if (previousCPU >= 0 && cpu >= previousCPU) mainThreadCPU.add((cpu - previousCPU) / 1e6)
                    previousCPU = cpu
                    if (requested != 0L) nextCallback.add((began - requested) / 1e6)
                    requested = 0
                    if (first == 0L) first = now
                    if (previous != 0L) intervals.add((now - previous) / 1e6)
                    previous = now
                    if (now - first >= 30_000_000_000L) {
                        finished.countDown()
                        return
                    }
                    val fraction = (1 - cos((now - first) / 1e9 * Math.PI / 3)) / 2
                    for (view in scrolls) {
                        if (!view.isShown) continue
                        val child = (view as ViewGroup).getChildAt(0) ?: continue
                        val x = (max(0, child.width - view.width) * fraction).toInt()
                        val y = (max(0, child.height - view.height) * fraction).toInt()
                        if (x != view.scrollX || y != view.scrollY) {
                            if (requested == 0L) requested = began
                            view.scrollTo(x, y)
                            offsetChanges++
                        }
                    }
                    scrollWork.add((System.nanoTime() - began) / 1e6)
                    Choreographer.getInstance().postFrameCallback(this)
                }
            }
            Choreographer.getInstance().postFrameCallback(workload)
        }
        assertTrue("Scroll workload stalled", finished.await(40, TimeUnit.SECONDS))
        assertTrue("Scroll workload did not move native offsets", offsetChanges > 100)
        val afterMemory = android.os.Debug.MemoryInfo().also(android.os.Debug::getMemoryInfo)
        return buildJsonObject {
            put("scroll_surfaces", surfaces)
            put("scroll_offset_changes", offsetChanges)
            put("process_pss_before_scroll_kib", beforeMemory.totalPss)
            put("process_pss_after_scroll_kib", afterMemory.totalPss)
            put("frame_interval", summary(intervals))
            put("intervals_over_25ms", intervals.count { it > 25 })
            put("scroll_callback_work", summary(scrollWork))
            put("main_thread_cpu_between_callbacks", summary(mainThreadCPU))
            put("scroll_request_to_next_callback", summary(nextCallback))
        }
    }

    private fun nativeReference(context: android.content.Context): ScrollView {
        fun dp(value: Int) = (value * context.resources.displayMetrics.density).toInt()
        val scroll = ScrollView(context)
        val column = android.widget.LinearLayout(context).apply { orientation = android.widget.LinearLayout.VERTICAL }
        scroll.addView(column)
        repeat(60) { index ->
            val row = android.widget.FrameLayout(context)
            row.addView(android.widget.ImageView(context).apply { setImageResource(android.R.drawable.ic_menu_gallery) },
                android.widget.FrameLayout.LayoutParams(dp(120), dp(160)))
            row.addView(android.widget.TextView(context).apply {
                text = "Stay $index\nA description and a price for the native reference."
            }, android.widget.FrameLayout.LayoutParams(dp(220), dp(120)).apply { leftMargin = dp(150) })
            row.addView(android.widget.Button(context).apply { text = "Save stay" },
                android.widget.FrameLayout.LayoutParams(dp(180), dp(44)).apply { leftMargin = dp(150); topMargin = dp(120) })
            column.addView(row, android.widget.LinearLayout.LayoutParams(-1, dp(180)))
        }
        return scroll
    }

    @Test fun representativeScreens() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("reloPerformance") == "1")
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val device = UiDevice.getInstance(instrumentation)
        device.wakeUp()
        device.executeShellCommand("wm dismiss-keyguard")
        val selected = InstrumentationRegistry.getArguments().getString("reloScreen")
        val screens = listOf("components-controls", "airbnb-explore", "steam-home", "native-reference")
        require(selected == null || selected in screens) { "Unknown performance screen: $selected" }
        val reports = mutableListOf<JsonObject>()
        val repository = DemoRepository(
            InstrumentationRegistry.getArguments().getString("reloBackendURL")
                ?: "http://127.0.0.1:8080"
        )
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            scenario.onActivity { it.window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
            for (screen in screens.filter { selected == null || selected == it }) {
                if (screen == "native-reference") {
                    lateinit var root: View
                    scenario.onActivity { activity ->
                        root = nativeReference(activity)
                        activity.setContentView(root)
                    }
                    instrumentation.waitForIdleSync()
                    reports.add(buildJsonObject {
                        put("screen", screen)
                        scrollMeasurements(scenario, root).forEach { (key, value) -> put(key, value) }
                    })
                    continue
                }
                val envelope = runBlocking { repository.get("/ui/$screen") }
                lateinit var session: RemoteSession
                lateinit var root: View
                val errors = mutableListOf<String>()
                scenario.onActivity { activity ->
                    val runtime = ViewRuntime()
                    ReloUIComponents.install(runtime)
                    runtime.binding("favorites", HostBinding(JsonObject(emptyMap())))
                    runtime.navigation = object : RemoteNavigation {
                        override suspend fun navigate(route: String, payload: JsonElement, present: Boolean) {}
                        override suspend fun dismiss() {}
                    }
                    val actions = listOf(
                        "favorites.save", "demo.search", "demo.refresh", "demo.snapshot",
                        "demo.cancel", "demo.cart", "demo.checkout", "demo.quote", "demo.book"
                    )
                    for (action in actions) {
                        runtime.action(action) {
                            buildJsonObject {
                                put("items", JsonArray(emptyList()))
                                put("cart", JsonArray(emptyList()))
                                put("bookings", JsonArray(emptyList()))
                                put("revision", 0)
                                put("total", "$0")
                            }
                        }
                    }
                    session = runtime.session(RemoteDocument.decode(envelope.toString()))
                    activity.remote.attach(session, activity, RemoteSizing.Viewport)
                    root = activity.remote
                    session.onError = { errors.add(it.message) }
                }
                InstrumentationRegistry.getInstrumentation().waitForIdleSync()
                val samples = linkedMapOf<String, MutableList<Double>>()
                val phases = linkedMapOf<String, MutableList<JsonObject>>()
                fun interaction(
                    label: String,
                    target: (RenderNode) -> Boolean,
                    event: String = "press",
                    payload: JsonElement = JsonObject(emptyMap())
                ) {
                    // Calendar/service updates are asynchronous. Bring their
                    // target into view before timing: offscreen updates need
                    // layout but correctly do not require another native draw.
                    scenario.onActivity {
                        val node = nodes(session.graph).firstOrNull(target) ?: error("Missing benchmark target: $label")
                        root.findViewWithTag<View>(node.id)
                            ?.let { it.requestRectangleOnScreen(Rect(0, 0, it.width, it.height), true) }
                    }
                    InstrumentationRegistry.getInstrumentation().waitForIdleSync()
                    SystemClock.sleep(80)
                    val laidOut = CountDownLatch(1)
                    var diagnose: () -> String = { "No UI dispatch" }
                    scenario.onActivity {
                        val node = nodes(session.graph).firstOrNull(target) ?: error("Missing benchmark target: $label")
                        val revision = session.graph.revision
                        var stopped = false
                        diagnose = {
                            stopped = true
                            "revision ${session.graph.revision} (was $revision), errors $errors"
                        }
                        val started = System.nanoTime()
                        android.os.Trace.beginSection("ReloBenchmark.dispatch.$label")
                        try { session.dispatch(node.id, event, payload) }
                        finally { android.os.Trace.endSection() }
                        val dispatched = System.nanoTime()
                        // Stay on the UI thread while awaiting host continuation;
                        // instrumentation-thread coordination is outside the timer.
                        val checkpoint = object : Runnable {
                            override fun run() {
                                if (stopped) return
                                if (session.graph.revision == revision) {
                                    root.postDelayed(this, 1)
                                    return
                                }
                                val graphReady = System.nanoTime()
                                android.os.Trace.beginSection("ReloBenchmark.layout.$label")
                                try {
                                    root.measure(
                                        View.MeasureSpec.makeMeasureSpec(root.width, View.MeasureSpec.EXACTLY),
                                        View.MeasureSpec.makeMeasureSpec(root.height, View.MeasureSpec.EXACTLY)
                                    )
                                    root.layout(root.left, root.top, root.right, root.bottom)
                                } finally { android.os.Trace.endSection() }
                                val finished = System.nanoTime()
                                samples.getOrPut(label) { mutableListOf() }.add((finished - started) / 1e6)
                                phases.getOrPut(label) { mutableListOf() }.add(buildJsonObject {
                                    put("dispatch_call_ms", (dispatched - started) / 1e6)
                                    put("graph_ready_ms", (graphReady - started) / 1e6)
                                    put("root_layout_ms", (finished - graphReady) / 1e6)
                                })
                                stopped = true
                                laidOut.countDown()
                            }
                        }
                        checkpoint.run()
                    }
                    val didLayout = laidOut.await(2, TimeUnit.SECONDS)
                    var diagnostic = ""
                    if (!didLayout) scenario.onActivity { diagnostic = diagnose() }
                    assertTrue("Interaction did not reach layout: $label: $diagnostic", didLayout)
                    SystemClock.sleep(80)
                }
                repeat(20) { index ->
                    if (screen == "components-controls") {
                        for (label in listOf("Accept terms", "Notifications")) {
                            interaction(label, {
                                it.type == "Checkable" && it.props["label"]?.jsonPrimitive?.content == label
                            }, "change", buildJsonObject {
                                put("value", (index % 2 == 0) != (label == "Notifications"))
                            })
                        }
                        interaction("slider", {
                            it.type == "Range" && it.props["label"]?.jsonPrimitive?.content == "Monthly budget"
                        }, "change", buildJsonObject { put("value", if (index % 2 == 0) 60 else 50) })
                        interaction("disclosure", {
                            it.type == "Pressable" && it.props["label"]?.jsonPrimitive?.content == "How is this built?"
                        })
                        val month = if (index % 2 == 0) "Next month" else "Previous month"
                        interaction("calendar", {
                            it.type == "Pressable" && it.props["label"]?.jsonPrimitive?.content == month
                        })
                    } else {
                        val open = if (screen == "airbnb-explore") "Start your search" else "Search games"
                        interaction("search.open", { it.type == "Pressable" && it.props["label"]?.jsonPrimitive?.content == open })
                        val editor = if (screen == "airbnb-explore") "Where to?" else "Search games"
                        interaction("editor", { it.type == "TextField" && it.props["label"]?.jsonPrimitive?.content == editor }, "change", buildJsonObject { put("value", "query $index") })
                        interaction("search.close", { it.type == "Pressable" && it.props["label"]?.jsonPrimitive?.content == "Close" })
                    }
                }
                val scrolling = scrollMeasurements(scenario, root)
                reports.add(buildJsonObject {
                    put("screen", screen)
                    put("dispatch_to_layout", JsonObject(samples.mapValues { summary(it.value) }))
                    put("samples_ms", JsonObject(samples.mapValues { JsonArray(it.value.map(::JsonPrimitive)) }))
                    put("phase_samples", JsonObject(phases.mapValues { JsonArray(it.value) }))
                    scrolling.forEach { (key, value) -> put(key, value) }
                    put("errors", JsonArray(errors.map(::JsonPrimitive)))
                })
                assertEquals(emptyList<String>(), errors)
                scenario.onActivity { activity ->
                    activity.remote.detach()
                    session.close()
                }
            }
        }
        val report = buildJsonObject {
            val debuggable = instrumentation.targetContext.applicationInfo.flags and
                android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0
            val hostBuild = if (debuggable) "debug" else "release"
            put("host_build", hostBuild)
            put("device", Build.MODEL)
            put("android_api", Build.VERSION.SDK_INT)
            put("fingerprint", Build.FINGERPRINT)
            put("graphics", device.executeShellCommand("dumpsys SurfaceFlinger").lineSequence()
                .firstOrNull { it.trimStart().startsWith("GLES:") }?.trim() ?: "unavailable")
            put("method", "20 logical interactions per control on real Android Views, dispatch through changed graph and explicit activity-root measure/layout. Targets are revealed before timing. Timer starts on the UI thread, excluding test-thread handoff, OS input and compositor presentation. 30s Choreographer scroll/reverse with native scroll listeners; request-to-next-callback and frame intervals are main-thread proxies. Emulator, $hostBuild host with release Rust.")
            put("reports", JsonArray(reports))
        }
        val output = File(instrumentation.targetContext.getExternalFilesDir(null), "screen-performance.json")
        output.writeText(report.toString())
        // AGP uninstalls the target after connected tests, deleting private files.
        // Use the same shell-owned Downloads export as the screenshot suite.
        val exported = "/sdcard/Download/relo-performance/screen-performance.json"
        device.executeShellCommand("mkdir -p /sdcard/Download/relo-performance")
        device.executeShellCommand("cp ${output.absolutePath} $exported")
        assertEquals("Performance report export failed", report.toString(), device.executeShellCommand("cat $exported").trim())
    }
}

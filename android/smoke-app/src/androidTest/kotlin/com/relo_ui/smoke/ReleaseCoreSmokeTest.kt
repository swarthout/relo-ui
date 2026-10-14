package com.relo_ui.smoke
import android.content.Intent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.View
import android.view.ViewGroup
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
/** Uses the platform accessibility API so Compose test internals cannot distort shrinking. */
class ReleaseCoreSmokeTest {
    @Test fun nativeLibraryLoadsAndRustEventPatchesTheRealView() {
        val instrumentation=InstrumentationRegistry.getInstrumentation()
        // API 24 has no shell getconf; query libc from the real app process.
        InstrumentationRegistry.getArguments().getString("expectedPageSize")?.let {expected->
            assertEquals(expected.toLong(),android.system.Os.sysconf(android.system.OsConstants._SC_PAGESIZE))
        }
        val context=instrumentation.targetContext
        val monitor=instrumentation.addMonitor("com.relo_ui.smoke.MainActivity",null,false)
        context.startActivity(Intent().setClassName(context.packageName,"com.relo_ui.smoke.MainActivity").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK))
        val activity=instrumentation.waitForMonitorWithTimeout(monitor,10_000) ?: throw AssertionError("Activity did not start")
        instrumentation.removeMonitor(monitor)
        fun find(node:AccessibilityNodeInfo?,text:String):AccessibilityNodeInfo? {
            if(node==null)return null
            if(node.text?.toString()==text)return node
            for(i in 0 until node.childCount)find(node.getChild(i),text)?.let {return it}
            return null
        }
        fun await(text:String):AccessibilityNodeInfo {
            val deadline=System.nanoTime()+10_000_000_000L
            while(System.nanoTime()<deadline){find(instrumentation.uiAutomation.rootInActiveWindow,text)?.let {return it};Thread.sleep(50)}
            throw AssertionError("Missing native shared-core text: $text")
        }
        await("Relo shared core ready")
        assertTrue(await("Shared increment").performAction(AccessibilityNodeInfo.ACTION_CLICK))
        await("Shared count incremented")
        // Measure the real native surface in the shrunk app, including wrapped
        // text/view callbacks. This is emulator evidence, not physical-device data.
        instrumentation.runOnMainSync {
            val surface=activity.window.decorView.findViewWithTag<View>("shared-surface")
            assertNotNull(surface)
            fun invalidateMeasure(view:View) {view.requestLayout();view.forceLayout();if(view is ViewGroup)for(i in 0 until view.childCount)invalidateMeasure(view.getChildAt(i))}
            run {
                repeat(10){invalidateMeasure(surface);surface.measure(View.MeasureSpec.makeMeasureSpec(300+it,View.MeasureSpec.EXACTLY),View.MeasureSpec.makeMeasureSpec(0,View.MeasureSpec.UNSPECIFIED))}
                val start=System.nanoTime()
                repeat(200){invalidateMeasure(surface);surface.measure(View.MeasureSpec.makeMeasureSpec(400+it,View.MeasureSpec.EXACTLY),View.MeasureSpec.makeMeasureSpec(0,View.MeasureSpec.UNSPECIFIED))}
                android.util.Log.i("ReloLayoutProfile","shared=true actual native surface measure=${(System.nanoTime()-start)/200.0/1e6}ms")
                assertTrue(surface.measuredHeight>0)
            }
        }
    }
}

package com.relo_ui.examples

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.drawable.BitmapDrawable
import android.os.SystemClock
import android.view.View
import android.view.ViewGroup
import android.widget.ImageView
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import com.relo_ui.core.RemoteDocument
import com.relo_ui.core.RemoteSession
import com.relo_ui.views.ViewRuntime
import com.relo_ui.views.images.RemoteImageLoader
import com.relo_ui.views.images.RemoteImageRequest
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class ImageLifecycleTest {
    private class Pending(val request: RemoteImageRequest) {
        val result = CompletableDeferred<Bitmap>()
        @Volatile var cancelled = false
    }

    private class Loader(private val ignoreCancellation: Boolean = false) : RemoteImageLoader {
        val calls = CopyOnWriteArrayList<Pending>()

        override suspend fun load(context: Context, request: RemoteImageRequest): Bitmap {
            assertSame(context.applicationContext, context)
            val pending = Pending(request)
            calls += pending
            try {
                return if (ignoreCancellation)
                    withContext(NonCancellable) { pending.result.await() }
                else pending.result.await()
            } finally {
                pending.cancelled = true
            }
        }
    }

    private fun bitmap(color: Int) =
        Bitmap.createBitmap(10, 10, Bitmap.Config.ARGB_8888).apply { eraseColor(color) }

    private fun all(view: View): List<View> =
        listOf(view) +
            if (view is ViewGroup) (0 until view.childCount).flatMap { all(view.getChildAt(it)) }
            else emptyList()

    private fun image(activity: TestHostActivity) =
        all(activity.remote).filterIsInstance<ImageView>().single()

    private fun await(check: () -> Boolean) {
        val deadline = SystemClock.uptimeMillis() + 5000
        while (!check() && SystemClock.uptimeMillis() < deadline) SystemClock.sleep(20)
        assertTrue("Image condition timed out", check())
    }

    private fun onMain(block: () -> Unit) =
        InstrumentationRegistry.getInstrumentation().runOnMainSync(block)

    private fun document() =
        RemoteDocument(
            "<Column class='fill'><Image bind-source='data.source' show='data.visible' label='Photo' fit='cover' class='h-40 rounded-xl'/></Column>",
            data("first"),
        )

    private fun data(source: String, visible: Boolean = true) = buildJsonObject {
        put("source", source)
        put("visible", visible)
    }

    @Test
    fun sourceReplacementClearsOldPixelsAndRejectsLateCompletion() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            val loader = Loader(true)
            lateinit var session: RemoteSession
            lateinit var view: ImageView
            scenario.onActivity { a ->
                a.remote.imageLoader = loader
                session = ViewRuntime().session(document())
                a.remote.attach(session, a)
                view = image(a)
            }
            await { loader.calls.size == 1 }
            onMain {
                session.updateData(data("second"))
                assertNull(view.drawable)
            }
            await { loader.calls.size == 2 }
            loader.calls[1].result.complete(bitmap(Color.BLUE))
            await {
                var loaded = false
                onMain { loaded = view.drawable != null }
                loaded
            }
            loader.calls[0].result.complete(bitmap(Color.RED))
            await { loader.calls[0].cancelled }
            onMain {
                assertEquals(Color.BLUE, ((view.drawable as BitmapDrawable).bitmap).getPixel(0, 0))
                assertEquals(ImageView.ScaleType.CENTER_CROP, view.scaleType)
                session.close()
                assertNull(view.drawable)
            }
        }
    }

    @Test
    fun stopResumeHideRemoveAndCloseCancelMaterializedRequests() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            val loader = Loader()
            lateinit var session: RemoteSession
            lateinit var view: ImageView
            scenario.onActivity { a ->
                a.remote.imageLoader = loader
                session = ViewRuntime().session(document())
                a.remote.attach(session, a)
                view = image(a)
            }
            await { loader.calls.size == 1 }
            scenario.moveToState(Lifecycle.State.CREATED)
            await { loader.calls[0].cancelled }
            scenario.moveToState(Lifecycle.State.RESUMED)
            await { loader.calls.size == 2 }
            onMain { session.updateData(data("first", false)) }
            await { loader.calls[1].cancelled }
            onMain { session.updateData(data("first")) }
            await { loader.calls.size == 3 }
            onMain { session.replace(RemoteDocument("<Text text='Removed'/>")) }
            await { loader.calls[2].cancelled }
            onMain {
                assertNull(view.drawable)
                session.replace(document())
            }
            await { loader.calls.size == 4 }
            onMain { session.close() }
            await { loader.calls[3].cancelled }
            scenario.onActivity { assertEquals(0, it.remote.childCount) }
        }
    }

    @Test
    fun detachReattachDoesNotReuseAnOldTargetOrItsResult() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            val loader = Loader(true)
            lateinit var session: RemoteSession
            lateinit var old: ImageView
            scenario.onActivity { a ->
                a.remote.imageLoader = loader
                session = ViewRuntime().session(document())
                a.remote.attach(session, a)
                old = image(a)
            }
            await { loader.calls.size == 1 }
            scenario.onActivity { a ->
                a.remote.detach()
                a.remote.attach(session, a)
                assertNotSame(old, image(a))
            }
            await { loader.calls.size == 2 }
            loader.calls[0].result.complete(bitmap(Color.RED))
            await { loader.calls[0].cancelled }
            onMain { assertNull(old.drawable) }
            loader.calls[1].result.complete(bitmap(Color.GREEN))
            scenario.onActivity { session.close() }
        }
    }

    @Test
    fun failureIsLocalAndUnchangedSourceDoesNotRetryOnEveryPatch() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            val loader = Loader()
            lateinit var session: RemoteSession
            scenario.onActivity { a ->
                a.remote.imageLoader = loader
                session = ViewRuntime().session(document())
                a.remote.attach(session, a)
            }
            await { loader.calls.size == 1 }
            loader.calls[0].result.completeExceptionally(IllegalArgumentException("bad image"))
            await { loader.calls[0].cancelled }
            scenario.onActivity { a ->
                session.updateData(data("first"))
                assertNull(image(a).drawable)
                assertFalse(session.isClosed)
                assertEquals(1, loader.calls.size)
                session.close()
            }
        }
    }

    @Test
    fun offscreenListRowsCancelRequestsAndOnlyVisibleRowsLoad() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            val loader = Loader()
            lateinit var session: RemoteSession
            scenario.onActivity { a ->
                a.remote.imageLoader = loader
                session =
                    ViewRuntime()
                        .session(
                            RemoteDocument(
                                "<List bind-items='data.items' class='fill'><Item name='item' key='item'><Column><Image bind-source='item' class='h-48'/></Column></Item></List>",
                                buildJsonObject {
                                    put(
                                        "items",
                                        JsonArray((0..99).map { JsonPrimitive("image-$it") }),
                                    )
                                },
                            )
                        )
                a.remote.attach(session, a)
            }
            await { loader.calls.isNotEmpty() }
            assertTrue(loader.calls.size < 20)
            val first = loader.calls.first()
            scenario.onActivity { a ->
                all(a.remote)
                    .filterIsInstance<androidx.recyclerview.widget.RecyclerView>()
                    .single()
                    .scrollToPosition(99)
            }
            await { first.cancelled }
            await { loader.calls.any { it.request.source == "image-99" } }
            onMain { session.close() }
            await { loader.calls.all { it.cancelled } }
        }
    }

    @Test
    fun sizeAndLoaderChangesCancelOldRequestsButUnchangedPatchesDoNot() {
        ActivityScenario.launch(TestHostActivity::class.java).use { scenario ->
            val first = Loader()
            val second = Loader()
            lateinit var session: RemoteSession
            scenario.onActivity { a ->
                a.remote.imageLoader = first
                session =
                    ViewRuntime()
                        .session(
                            RemoteDocument(
                                "<Column class='fill'><Image source='photo' bind-class='data.style'/></Column>",
                                buildJsonObject { put("style", "h-40") },
                            )
                        )
                a.remote.attach(session, a)
            }
            await { first.calls.size == 1 }
            onMain { session.updateData(buildJsonObject { put("style", "h-40") }) }
            assertEquals(1, first.calls.size)
            onMain { session.updateData(buildJsonObject { put("style", "h-80") }) }
            await { first.calls.size == 2 }
            assertTrue(first.calls[0].cancelled)
            assertEquals(first.calls[0].request.height * 2, first.calls[1].request.height)
            onMain { session.updateData(buildJsonObject { put("style", "h-0") }) }
            await { first.calls[1].cancelled }
            onMain { session.updateData(buildJsonObject { put("style", "h-80") }) }
            await { first.calls.size == 3 }
            scenario.onActivity { it.remote.imageLoader = second }
            await { second.calls.size == 1 }
            assertTrue(first.calls[2].cancelled)
            scenario.recreate()
            await { second.calls[0].cancelled }
            assertFalse(
                "Activity destruction must not close a host-owned session",
                session.isClosed,
            )
            onMain { session.close() }
        }
    }
}

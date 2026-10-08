package com.relo_ui.views.images

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.widget.ImageView
import com.relo_ui.views.RemoteTheme
import java.lang.ref.WeakReference
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/** One materialized image owns one request. Logical sessions never retain image targets. */
// Framework widget: the renderer also supports hosts without an AppCompat theme.
@android.annotation.SuppressLint("AppCompatCustomView")
internal class RemoteImageView(context: Context) : ImageView(context) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var job: Job? = null
    private var generation = 0L
    private var source: String? = null
    private var loader: RemoteImageLoader? = null
    private var requested: RemoteImageRequest? = null
    private var started = false
    private var released = false
    private var failed = false
    var drawPlaceholder = true
    var onLoad: ((Boolean) -> Unit)? = null
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)

    init {
        // Stable fallback footprint: bitmap completion never changes intrinsic layout.
        minimumWidth = dp(96)
        minimumHeight = dp(160)
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    fun bind(source: String, loader: RemoteImageLoader, started: Boolean) {
        if (this.source != source || this.loader !== loader) {
            stop()
            this.source = source
            this.loader = loader
        }
        setStarted(started)
    }

    fun setStarted(value: Boolean) {
        started = value
        refresh()
    }

    fun release() {
        released = true
        stop()
        source = null
        loader = null
        onLoad = null
        scope.cancel()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        refresh()
    }

    override fun onDetachedFromWindow() {
        stop()
        super.onDetachedFromWindow()
    }

    override fun onVisibilityAggregated(isVisible: Boolean) {
        super.onVisibilityAggregated(isVisible)
        if (isVisible) refresh() else stop()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        refresh()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        // Do not let a downloaded bitmap's intrinsic dimensions move surrounding content.
        setMeasuredDimension(
            resolveSize(minimumWidth + paddingLeft + paddingRight, widthMeasureSpec),
            resolveSize(minimumHeight + paddingTop + paddingBottom, heightMeasureSpec),
        )
    }

    private fun refresh() {
        if (
            released || !started || !isAttachedToWindow || !isShown || windowVisibility != VISIBLE
        ) {
            stop()
            return
        }
        val source = source ?: return
        val loader = loader ?: return
        val width = width - paddingLeft - paddingRight
        val height = height - paddingTop - paddingBottom
        if (width <= 0 || height <= 0) {
            stop()
            return
        }
        val request = RemoteImageRequest(source, width, height)
        if (requested == request) return
        stop()
        requested = request
        val current = generation
        val application = context.applicationContext
        val target = WeakReference(this)
        job =
            scope.launch {
                try {
                    val bitmap = loader.load(application, request)
                    target.get()?.complete(current, bitmap)
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    // A failed image does not replace a coherent screen or log the source URL.
                    target.get()?.complete(current, null)
                }
            }
    }

    private fun complete(current: Long, bitmap: Bitmap?) {
        if (current != generation || released || !started || !isAttachedToWindow || !isShown) return
        onLoad?.invoke(bitmap != null)
        if (bitmap != null) setImageBitmap(bitmap)
        else {
            failed = true
            invalidate()
        }
    }

    private fun stop() {
        generation++
        job?.cancel()
        job = null
        requested = null
        failed = false
        setImageDrawable(null)
    }

    override fun onDraw(canvas: Canvas) {
        if (!drawPlaceholder && drawable == null) return
        if (drawable == null) {
            val theme = RemoteTheme()
            paint.color = theme.color(context, "muted")
            canvas.drawRect(0f, 0f, width.toFloat(), height.toFloat(), paint)
            paint.color = theme.color(context, "muted-foreground")
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = resources.displayMetrics.density * 2
            val cx = width / 2f
            val cy = height / 2f
            val size = dp(14).toFloat()
            canvas.drawRect(cx - size, cy - size, cx + size, cy + size, paint)
            canvas.drawLine(cx - size, cy + size, cx, cy, paint)
            canvas.drawLine(cx, cy, cx + size, cy + size, paint)
            if (failed) canvas.drawLine(cx - size, cy - size, cx + size, cy + size, paint)
            paint.style = Paint.Style.FILL
        }
        super.onDraw(canvas)
    }

    private fun dp(value: Int) = (value * resources.displayMetrics.density + 0.5f).toInt()
}

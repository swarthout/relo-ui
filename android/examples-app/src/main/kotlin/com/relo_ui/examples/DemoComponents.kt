package com.relo_ui.examples

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.view.MotionEvent
import android.view.View
import android.widget.TextView
import com.relo_ui.core.ReloError
import com.relo_ui.views.NativeViewAdapter
import com.relo_ui.views.ViewRuntime
import kotlin.math.roundToInt
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

@Serializable
data class MapProps(
    val latitude: Double,
    val longitude: Double,
    val latitudeDelta: Double,
    val longitudeDelta: Double,
)

@Serializable data class RatingProps(val value: Double, val label: String)

/** A deterministic native View adapter; replace it with a real map SDK in a host app. */
class DemoMap(context: Context) : View(context), NativeViewAdapter<MapProps> {
    override val view: View
        get() = this

    private var props: MapProps? = null
    private var offsetX = 0f
    private var offsetY = 0f
    private var touchX = 0f
    private var touchY = 0f
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)

    override fun update(props: MapProps) {
        if (this.props != props) {
            this.props = props
            resetPosition()
        }
    }

    private fun resetPosition() {
        offsetX = 0f
        offsetY = 0f
        contentDescription =
            "Demo map, ${props?.latitude}, ${props?.longitude}. Drag to pan; Recenter resets the view."
        invalidate()
    }

    fun fit(payload: JsonElement) {
        val arguments = payload.jsonObject
        val latitude =
            arguments["latitude"]?.jsonPrimitive?.double
                ?: throw ReloError("invalidArguments", "Missing latitude")
        val longitude =
            arguments["longitude"]?.jsonPrimitive?.double
                ?: throw ReloError("invalidArguments", "Missing longitude")
        val span =
            arguments["span"]?.jsonPrimitive?.double
                ?: throw ReloError("invalidArguments", "Missing span")
        if (
            arguments.keys != setOf("latitude", "longitude", "span") ||
                latitude !in -90.0..90.0 ||
                longitude !in -180.0..180.0 ||
                span <= 0 ||
                span > 180
        ) {
            throw ReloError("invalidArguments", "Invalid map region")
        }
        props = MapProps(latitude, longitude, span, span)
        resetPosition()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val density = resources.displayMetrics.density
        canvas.drawColor(0xfff0eee8.toInt())
        paint.color = 0xffcbdedb.toInt()
        val river =
            android.graphics.Path().apply {
                moveTo(width * .78f, 0f)
                cubicTo(
                    width * .45f,
                    height * .3f,
                    width * .95f,
                    height * .65f,
                    width * .62f,
                    height.toFloat(),
                )
                lineTo(width.toFloat(), height.toFloat())
                lineTo(width.toFloat(), 0f)
                close()
            }
        canvas.drawPath(river, paint)
        canvas.save()
        canvas.translate(offsetX % (100 * density), offsetY % (120 * density))
        for (column in -2..5) for (row in -2..9) {
            val x = column * 100 * density
            val y = row * 120 * density
            paint.color = if ((column + row) % 3 == 0) 0xffdae3ce.toInt() else 0xffe2ded4.toInt()
            canvas.drawRoundRect(
                x + 8 * density,
                y + 8 * density,
                x + 86 * density,
                y + 100 * density,
                8 * density,
                8 * density,
                paint,
            )
        }
        paint.strokeWidth = 12 * density
        paint.color = Color.WHITE
        for (index in -2..9) {
            val y = index * 120 * density
            canvas.drawLine(-200 * density, y, width + 200 * density, y, paint)
        }
        paint.strokeWidth = 8 * density
        for (index in -2..5) {
            val x = index * 100 * density
            canvas.drawLine(x, -200 * density, x, height + 200 * density, paint)
        }
        canvas.restore()
        // A clear river silhouette keeps this intentionally illustrated map readable.
        paint.color = 0xffcbdedb.toInt()
        canvas.drawPath(river, paint)
        paint.color = 0xff6a807b.toInt()
        paint.textSize = 12 * resources.displayMetrics.scaledDensity
        canvas.drawText("WATERFRONT", width * .56f, height * .75f, paint)
        paint.color = 0xff777568.toInt()
        canvas.drawText("OLD TOWN", 20 * density, height * .28f, paint)
        val markerX = width * .42f + offsetX
        val markerY = height * .48f + offsetY
        paint.color = 0x30146c52
        canvas.drawCircle(markerX, markerY, 28 * density, paint)
        paint.color = Color.WHITE
        canvas.drawCircle(markerX, markerY, 13 * density, paint)
        paint.color = 0xff146c52.toInt()
        canvas.drawCircle(markerX, markerY, 9 * density, paint)
        paint.color = 0xff4b5e58.toInt()
        paint.textSize = 11 * resources.displayMetrics.scaledDensity
        canvas.drawText("Illustrated demo", 16 * density, height - 16 * density, paint)
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                touchX = event.x
                touchY = event.y
                parent?.requestDisallowInterceptTouchEvent(true)
            }
            MotionEvent.ACTION_MOVE -> {
                offsetX += event.x - touchX
                offsetY += event.y - touchY
                touchX = event.x
                touchY = event.y
                invalidate()
            }
            MotionEvent.ACTION_UP -> {
                performClick()
                parent?.requestDisallowInterceptTouchEvent(false)
            }
            MotionEvent.ACTION_CANCEL -> parent?.requestDisallowInterceptTouchEvent(false)
        }
        return true
    }

    override fun performClick(): Boolean {
        super.performClick()
        return true
    }
}

fun ViewRuntime.registerMapComponent() {
    viewComponent<MapProps>(
            "Map",
            validate = { props ->
                if (
                    props.latitude !in -90.0..90.0 ||
                        props.longitude !in -180.0..180.0 ||
                        props.latitudeDelta <= 0 ||
                        props.latitudeDelta > 180 ||
                        props.longitudeDelta <= 0 ||
                        props.longitudeDelta > 360
                ) {
                    throw ReloError("invalidArguments", "Invalid map region")
                }
            },
        ) { context, _ ->
            DemoMap(context)
        }
        .command("fit") { adapter, payload ->
            (adapter as DemoMap).fit(payload)
            JsonObject(emptyMap())
        }
}

fun ViewRuntime.registerRatingComponent() {
    viewComponent<RatingProps>(
        "NativeRating",
        validate = { props ->
            if (props.value !in 0.0..5.0)
                throw ReloError("invalidArguments", "Rating outside range")
        },
    ) { context, _ ->
        object : NativeViewAdapter<RatingProps> {
            override val view =
                TextView(context).apply {
                    textSize = 18f
                    setTextColor(0xffad7100.toInt())
                }

            override fun update(props: RatingProps) {
                view.text = "★".repeat(props.value.roundToInt())
                view.contentDescription = props.label
            }
        }
    }
}

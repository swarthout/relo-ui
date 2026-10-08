package com.relo_ui.views

import android.content.Context
import android.content.res.Configuration

/** Semantic native tokens. Legacy primary/secondary remain foreground colors for compatibility. */
data class RemoteTheme(
    val colors: Map<String, Int> = emptyMap(),
    val fontSizes: Map<String, Float> = emptyMap(),
    val radii: Map<String, Float> = emptyMap(),
) {
    fun merging(context: Context, theme: com.relo_ui.core.DocumentTheme): RemoteTheme {
        val dark = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
        val resolved = theme.colors.mapValues { (_, value) ->
            val variants = value as kotlinx.serialization.json.JsonObject
            val text = (variants[if(dark) "dark" else "light"] ?: variants.values.first()) as kotlinx.serialization.json.JsonPrimitive
            val hex = text.content.removePrefix("#")
            if(hex.length==8) ((hex.takeLast(2)+hex.take(6)).toLong(16)).toInt() else android.graphics.Color.parseColor(text.content)
        }
        return copy(colors=colors+resolved, radii=radii+theme.radii.mapValues { (_,v)->(v as kotlinx.serialization.json.JsonPrimitive).content.toFloat() }, fontSizes=fontSizes+theme.fonts.mapValues { (_,v)->(v as kotlinx.serialization.json.JsonPrimitive).content.toFloat() })
    }
    fun color(context: Context, name: String): Int {
        colors[name]?.let {
            return it
        }
        val dark =
            context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
                Configuration.UI_MODE_NIGHT_YES
        val palette = if (dark) darkColors else lightColors
        return palette[name] ?: android.graphics.Color.TRANSPARENT
    }

    companion object {
        private fun palette(dark: Boolean): Map<String, Int> {
            val foreground = if (dark) 0xfffafafa else 0xff18181b
            val background = if (dark) 0xff09090b else 0xfffafafa
            val card = if (dark) 0xff18181b else 0xffffffff
            val muted = if (dark) 0xff27272a else 0xfff4f4f5
            val secondary = if (dark) 0xffa1a1aa else 0xff71717a
            val border = if (dark) 0xff3f3f46 else 0xffe4e4e7
            val accent = if (dark) 0xffa7f3d0 else 0xff146c52
            val onAccent = if (dark) 0xff052e22 else 0xffffffff
            val danger = if (dark) 0xfffca5a5 else 0xffb91c1c
            return mapOf(
                    "foreground" to foreground,
                    "primary" to foreground,
                    "background" to background,
                    "surface" to card,
                    "card" to card,
                    "card-foreground" to foreground,
                    "muted" to muted,
                    "secondary" to secondary,
                    "muted-foreground" to secondary,
                    "secondary-foreground" to foreground,
                    "border" to border,
                    "separator" to border,
                    "input" to border,
                    "ring" to accent,
                    "accent" to accent,
                    "accent-foreground" to onAccent,
                    "on-accent" to onAccent,
                    "primary-foreground" to background,
                    "danger" to danger,
                    "destructive" to danger,
                    "on-danger" to 0xffffffff,
                    "destructive-foreground" to 0xffffffff,
                    "surface-disabled" to muted,
                    "disabled" to secondary,
                    "success" to (if (dark) 0xffa4d33b else 0xff4c7b12),
                    "on-success" to 0xff102000,
                    "warning" to (if (dark) 0xffff9959 else 0xffc14d19),
                )
                .mapValues { it.value.toInt() }
        }

        private val lightColors = palette(false)
        private val darkColors = palette(true)
    }
}

internal fun android.view.View.dp(value: Float) =
    (value * resources.displayMetrics.density + 0.5f).toInt()

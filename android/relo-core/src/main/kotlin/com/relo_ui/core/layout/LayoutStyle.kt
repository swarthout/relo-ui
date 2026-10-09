package com.relo_ui.core.layout

/** Supported lengths: spacing units (4dp), common fractions, full and auto. */
sealed interface Length {
    data class Fixed(val dp: Float) : Length

    data class Fraction(val value: Float) : Length

    fun resolve(limit: Float?): Float? =
        when (this) {
            is Fixed -> dp
            is Fraction -> limit?.times(value)
        }
}

data class LayoutStyle(
    var horizontal: Boolean? = null,
    var reverse: Boolean = false,
    var wrap: Boolean = false,
    var wrapReverse: Boolean = false,
    var grow: Float = 0f,
    var shrink: Float = 1f,
    var basis: Length? = null,
    var width: Length? = null,
    var height: Length? = null,
    var aspect: Float? = null,
    var minWidth: Length? = null,
    var minHeight: Length? = null,
    var maxWidth: Length? = null,
    var maxHeight: Length? = null,
    var gapX: Float = 0f,
    var gapY: Float = 0f,
    var align: FlexLayout.Align = FlexLayout.Align.Stretch,
    var self: FlexLayout.Align? = null,
    var justify: FlexLayout.Justify = FlexLayout.Justify.Start,
    var content: FlexLayout.Justify = FlexLayout.Justify.Start,
    var stretchLines: Boolean = true,
) {
    companion object {
        private val alignments =
            mapOf(
                "start" to FlexLayout.Align.Start,
                "end" to FlexLayout.Align.End,
                "center" to FlexLayout.Align.Center,
                "stretch" to FlexLayout.Align.Stretch,
            )
        private val justifications =
            mapOf(
                "start" to FlexLayout.Justify.Start,
                "end" to FlexLayout.Justify.End,
                "center" to FlexLayout.Justify.Center,
                "between" to FlexLayout.Justify.Between,
                "around" to FlexLayout.Justify.Around,
                "evenly" to FlexLayout.Justify.Evenly,
            )
        private val number = Regex("(?:0|[1-9][0-9]{0,2})(?:\\.5)?")

        private fun length(value: String): Length? =
            when {
                value == "full" -> Length.Fraction(1f)
                value in setOf("1/2", "1/3", "2/3", "1/4", "3/4") -> {
                    val parts = value.split('/')
                    Length.Fraction(parts[0].toFloat() / parts[1].toFloat())
                }
                value.matches(number) -> Length.Fixed(value.toFloat() * 4)
                else -> null
            }

        fun accepts(token: String): Boolean = com.relo_ui.internal.rust.acceptsLayoutToken(token)

        fun parse(classes: String): LayoutStyle =
            SharedLayout.style(classes)

        internal fun legacyParse(classes:String):LayoutStyle = LayoutStyle().also {result ->classes.split(Regex("\\s+")).forEach {applyToken(result,it)}}

        private fun applyToken(style: LayoutStyle, token: String): Boolean {
            when (token) {
                "aspect-square" -> style.aspect = 1f
                "aspect-video" -> style.aspect = 16f / 9f
                "fill" -> {
                    style.width = Length.Fraction(1f)
                    style.height = Length.Fraction(1f)
                }
                "flex-row",
                "flex-row-reverse",
                "flex-col",
                "flex-col-reverse" -> {
                    style.horizontal = token.startsWith("flex-row")
                    style.reverse = token.endsWith("reverse")
                }
                "flex-wrap",
                "flex-wrap-reverse",
                "flex-nowrap" -> {
                    style.wrap = token != "flex-nowrap"
                    style.wrapReverse = token == "flex-wrap-reverse"
                }
                "flex-1" -> {
                    style.grow = 1f
                    style.shrink = 1f
                    style.basis = Length.Fixed(0f)
                }
                "flex-auto" -> {
                    style.grow = 1f
                    style.shrink = 1f
                    style.basis = null
                }
                "flex-initial" -> {
                    style.grow = 0f
                    style.shrink = 1f
                    style.basis = null
                }
                "flex-none" -> {
                    style.grow = 0f
                    style.shrink = 0f
                    style.basis = null
                }
                "grow",
                "grow-0" -> style.grow = if (token == "grow") 1f else 0f
                "shrink",
                "shrink-0" -> style.shrink = if (token == "shrink") 1f else 0f
                "self-auto" -> style.self = null
                "content-stretch" -> {
                    style.stretchLines = true
                    style.content = FlexLayout.Justify.Start
                }
                else -> {
                    val suffix = token.substringAfterLast('-')
                    when {
                        token.startsWith("items-") && suffix in alignments ->
                            style.align = alignments.getValue(suffix)
                        token.startsWith("self-") && suffix in alignments ->
                            style.self = alignments.getValue(suffix)
                        token.startsWith("justify-") && suffix in justifications ->
                            style.justify = justifications.getValue(suffix)
                        token.startsWith("content-") && suffix in justifications -> {
                            style.content = justifications.getValue(suffix)
                            style.stretchLines = false
                        }
                        token.startsWith("gap-") && suffix.matches(number) ->
                            when (token.substringBeforeLast('-')) {
                                "gap" -> {
                                    style.gapX = suffix.toFloat() * 4
                                    style.gapY = style.gapX
                                }
                                "gap-x" -> style.gapX = suffix.toFloat() * 4
                                "gap-y" -> style.gapY = suffix.toFloat() * 4
                                else -> return false
                            }
                        else -> {
                            val prefix = token.substringBeforeLast('-')
                            if (
                                prefix !in
                                    setOf("w", "h", "min-w", "min-h", "max-w", "max-h", "basis")
                            )
                                return false
                            val value = length(suffix)
                            if (
                                value == null &&
                                    suffix != "auto" &&
                                    !(suffix == "none" && prefix.startsWith("max-"))
                            )
                                return false
                            when (prefix) {
                                "w" -> style.width = value
                                "h" -> style.height = value
                                "min-w" -> style.minWidth = value
                                "min-h" -> style.minHeight = value
                                "max-w" -> style.maxWidth = value
                                "max-h" -> style.maxHeight = value
                                "basis" -> style.basis = value
                            }
                        }
                    }
                }
            }
            return true
        }
    }
}

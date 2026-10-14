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
        fun accepts(token: String): Boolean = com.relo_ui.internal.rust.acceptsLayoutToken(token)
        fun parse(classes: String): LayoutStyle = SharedLayout.style(classes)
    }
}

package dev.pith.android.ui.screens.settings

import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.input.OffsetMapping
import androidx.compose.ui.text.input.TransformedText
import androidx.compose.ui.text.input.VisualTransformation

object GroupedKeyTransformation : VisualTransformation {
    override fun filter(text: AnnotatedString): TransformedText {
        val grouped = KeyFieldGrouping.grouped(text.text)
        val mapping = object : OffsetMapping {
            override fun originalToTransformed(offset: Int): Int =
                KeyFieldGrouping.groupedOffset(offset).coerceIn(0, grouped.length)

            override fun transformedToOriginal(offset: Int): Int =
                KeyFieldGrouping.cleanOffset(offset).coerceIn(0, text.length)
        }
        return TransformedText(AnnotatedString(grouped), mapping)
    }
}

object KeyFieldGrouping {
    private const val GROUP = 4

    fun grouped(clean: String): String = clean.chunked(GROUP).joinToString(" ")

    fun groupedOffset(cleanOffset: Int): Int =
        if (cleanOffset == 0) 0 else cleanOffset + (cleanOffset - 1) / GROUP

    fun cleanOffset(groupedOffset: Int): Int = groupedOffset - groupedOffset / (GROUP + 1)
}

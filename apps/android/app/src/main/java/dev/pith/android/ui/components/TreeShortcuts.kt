package dev.pith.android.ui.components

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Typeface
import androidx.compose.ui.graphics.toArgb
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import dev.pith.android.MainActivity
import dev.pith.android.model.TreeUi

object TreeShortcuts {
    const val EXTRA_TREE_ID = "dev.pith.android.extra.TREE_ID"
    private const val MAX_SHORTCUTS = 4
    private const val ICON_PX = 192
    private const val TEXT_RATIO = 0.42f
    private const val ID_PREFIX = "tree-"

    fun publish(context: Context, trees: List<TreeUi>) {
        if (trees.size < 2) {
            ShortcutManagerCompat.removeAllDynamicShortcuts(context)
            return
        }
        val limit = minOf(MAX_SHORTCUTS, ShortcutManagerCompat.getMaxShortcutCountPerActivity(context))
        val shortcuts = trees.take(limit).mapIndexed { index, tree ->
            ShortcutInfoCompat.Builder(context, ID_PREFIX + tree.id)
                .setShortLabel(tree.name)
                .setLongLabel(tree.name)
                .setIcon(IconCompat.createWithBitmap(badge(tree.initial, index)))
                .setRank(index)
                .setIntent(
                    Intent(context, MainActivity::class.java)
                        .setAction(Intent.ACTION_VIEW)
                        .putExtra(EXTRA_TREE_ID, tree.id)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
                )
                .build()
        }
        ShortcutManagerCompat.setDynamicShortcuts(context, shortcuts)
    }

    private fun badge(initial: String, index: Int): Bitmap {
        val (background, content) = treeBadgeColors(index, isDark = false)
        val bitmap = Bitmap.createBitmap(ICON_PX, ICON_PX, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val radius = ICON_PX / 2f
        canvas.drawCircle(radius, radius, radius, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = background.toArgb() })
        val text = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = content.toArgb()
            textSize = ICON_PX * TEXT_RATIO
            textAlign = Paint.Align.CENTER
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        }
        val baseline = radius - (text.descent() + text.ascent()) / 2f
        canvas.drawText(initial, radius, baseline, text)
        return bitmap
    }
}

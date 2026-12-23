package dev.pith.android.icons

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.unit.dp

object LineIcons {
    private const val CLOUD = "M7 18a5 5 0 1 1 1-9.9A6 6 0 0 1 19.5 10 4 4 0 0 1 18 18H7z"

    val Cloud = lineIcon("Cloud", CLOUD)
    val CloudCheck = lineIcon("CloudCheck", CLOUD, "M10 13.5l1.6 1.6L15 11.7")
    val CloudAlert = lineIcon("CloudAlert", CLOUD, "M12 11v2.6M12 16v.1")
    val ChevronRight = lineIcon("ChevronRight", "M9 6l6 6-6 6", strokeWidth = 2f)
    val Theme = lineIcon("Theme", "M12 4a8 8 0 1 0 0 16a8 8 0 1 0 0-16z", "M12 4v16", "M12 8h3.5M12 12h8M12 16h3.5")
    val Surface = lineIcon(
        "Surface",
        "M8 4h8a4 4 0 0 1 4 4v8a4 4 0 0 1-4 4H8a4 4 0 0 1-4-4V8a4 4 0 0 1 4-4z",
        "M4 14h16"
    )
    val Scan = lineIcon(
        "Scan",
        "M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3",
        "M8 8h3v3H8z",
        "M13 13h3v3h-3z",
        "M13 8h3v2M8 13v3h2"
    )
    val PlusCircle = lineIcon("PlusCircle", "M12 3.5a8.5 8.5 0 1 0 0 17a8.5 8.5 0 1 0 0-17z", "M12 8v8M8 12h8")
    val Copy = lineIcon(
        "Copy",
        "M10.5 8h7A2.5 2.5 0 0 1 20 10.5v7a2.5 2.5 0 0 1-2.5 2.5h-7A2.5 2.5 0 0 1 8 17.5v-7A2.5 2.5 0 0 1 10.5 8z",
        "M16 8V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h2",
        strokeWidth = 2f
    )
    val Share = lineIcon("Share", "M12 4v11M7.5 8.5L12 4l4.5 4.5", "M5 14v4a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-4", strokeWidth = 2f)
    val Lock = lineIcon(
        "Lock",
        "M8 11V8a4 4 0 0 1 8 0v3",
        "M7.5 11h9A2.5 2.5 0 0 1 19 13.5v5a2.5 2.5 0 0 1-2.5 2.5h-9A2.5 2.5 0 0 1 5 18.5v-5A2.5 2.5 0 0 1 7.5 11z"
    )
    val Power = lineIcon("Power", "M12 3v8M7 6.5a7 7 0 1 0 10 0")
    val QrCode = lineIcon(
        "QrCode",
        "M5 4h4a1 1 0 0 1 1 1v4a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1z",
        "M15 4h4a1 1 0 0 1 1 1v4a1 1 0 0 1-1 1h-4a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1z",
        "M5 14h4a1 1 0 0 1 1 1v4a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1v-4a1 1 0 0 1 1-1z",
        "M14 14h2v2h-2zM18 18h2v2h-2zM14 18h2M18 14h2"
    )
    private const val EYE = "M2.5 12s3.5-6.5 9.5-6.5 9.5 6.5 9.5 6.5-3.5 6.5-9.5 6.5S2.5 12 2.5 12z"
    private const val PUPIL = "M12 9a3 3 0 1 0 0 6a3 3 0 1 0 0-6z"

    val Eye = lineIcon("Eye", EYE, PUPIL)
    val EyeOff = lineIcon("EyeOff", EYE, PUPIL, "M4 4l16 16")
    val Paste = lineIcon(
        "Paste",
        "M9.5 3.5h5a1 1 0 0 1 1 1v1.5a1 1 0 0 1-1 1h-5a1 1 0 0 1-1-1V4.5a1 1 0 0 1 1-1z",
        "M8.5 5H7a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V7a2 2 0 0 0-2-2h-1.5"
    )
    val Wallpaper = lineIcon(
        "Wallpaper",
        "M6 4h12a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z",
        "M4 16l4.5-4.5 3.5 3.5 2.5-2.5L20 18",
        "M15.5 7a1.5 1.5 0 1 0 0 3a1.5 1.5 0 1 0 0-3z"
    )
    val ThemeAuto = lineIcon("ThemeAuto", "M12 4a8 8 0 1 0 0 16a8 8 0 1 0 0-16z", "M12 4v16", "M12 9h4.5M12 12h8M12 15h4.5")
    val Sun = lineIcon(
        "Sun",
        "M12 8a4 4 0 1 0 0 8a4 4 0 1 0 0-8z",
        "M12 2.5v2M12 19.5v2M4.6 4.6l1.4 1.4M18 18l1.4 1.4M2.5 12h2M19.5 12h2M4.6 19.4l1.4-1.4M18 6l1.4-1.4"
    )
    val Moon = lineIcon("Moon", "M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z")
    val Settings = lineIcon("Settings", gearOutline(), "M12 9a3 3 0 1 0 0 6a3 3 0 1 0 0-6z")
    val Undo = lineIcon("Undo", "M9 14L4 9l5-5", "M4 9h10.5a5.5 5.5 0 0 1 0 11H11", strokeWidth = 2f)
    val Pen = lineIcon("Pen", "M15 5l4 4L9 19H5v-4z")
    val Trash = lineIcon("Trash", "M5 7h14M10 11v6M14 11v6M6 7l1 12a2 2 0 0 0 2 2h6a2 2 0 0 0 2-2l1-12M9 7V4h6v3")
    val Plus = lineIcon("Plus", "M12 5v14M5 12h14", strokeWidth = 2.2f)
    val Search = lineIcon("Search", "M11 4.5a6.5 6.5 0 1 0 0 13a6.5 6.5 0 1 0 0-13z", "M16 16l4 4")
    val Cycle = lineIcon("Cycle", "M5 12a7 7 0 0 1 12-4.9M19 5v4h-4", "M19 12a7 7 0 0 1-12 4.9M5 19v-4h4", strokeWidth = 2f)
    val Back = lineIcon("Back", "M19 12H5M11 18l-6-6 6-6", strokeWidth = 2f)
    val Check = lineIcon("Check", "M5 12.5l4.5 4.5L19 7.5", strokeWidth = 2.4f)
    val Journal = lineIcon("Journal", "M4 18.5h16", "M7.5 18.5a4.5 4.5 0 0 1 9 0", "M12 6v2.5M5.8 9.8l1.7 1.7M18.2 9.8l-1.7 1.7")
    val Tasks = lineIcon("Tasks", "M12 3.5a8.5 8.5 0 1 0 0 17a8.5 8.5 0 1 0 0-17z", "M8.5 12.2l2.4 2.4 4.6-4.8")
    val Page = lineIcon("Page", "M7 3.5h7l4.5 4.5v10.5a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2v-13a2 2 0 0 1 2-2z", "M14 3.5V8h4.5")
    val Calendar = lineIcon("Calendar", "M7 4.5h10A2.5 2.5 0 0 1 19.5 7v10a2.5 2.5 0 0 1-2.5 2.5H7A2.5 2.5 0 0 1 4.5 17V7A2.5 2.5 0 0 1 7 4.5z", "M4.5 9.5h15", "M8.5 3v3M15.5 3v3")
    val ChevronLeft = lineIcon("ChevronLeft", "M15 5.5L8.5 12l6.5 6.5", strokeWidth = 2f)
    val More = lineIcon("More", "M12 5.5v.01M12 12v.01M12 18.5v.01", strokeWidth = 2.6f)
    val Star = lineIcon("Star", "M12 4l2.5 5.1 5.6.8-4 3.9.9 5.6-5-2.6-5 2.6.9-5.6-4-3.9 5.6-.8z")
    val Lines = lineIcon("Lines", "M6 6h12M6 10h12M6 14h12M6 18h8")
    val Close = lineIcon("Close", "M6 6l12 12M18 6L6 18")
    val Hash = lineIcon("Hash", "M9 4L7 20M17 4l-2 16M4.5 9h16M3.5 15h16")

    private fun gearOutline(teeth: Int = 8, outer: Float = 9.6f, inner: Float = 7.4f): String {
        val step = 360f / teeth
        val points = (0 until teeth).flatMap { tooth ->
            val center = tooth * step
            listOf(
                center - step * 0.2f to outer,
                center + step * 0.2f to outer,
                center + step * 0.32f to inner,
                center + step * 0.68f to inner
            )
        }
        return points.mapIndexed { index, (degrees, radius) ->
            val radians = Math.toRadians(degrees.toDouble())
            val x = 12f + radius * kotlin.math.cos(radians).toFloat()
            val y = 12f + radius * kotlin.math.sin(radians).toFloat()
            (if (index == 0) "M" else "L") + "%.2f %.2f".format(java.util.Locale.ROOT, x, y)
        }.joinToString(" ") + "Z"
    }

    private fun lineIcon(name: String, vararg paths: String, strokeWidth: Float = 1.8f): ImageVector =
        ImageVector.Builder(
            name = name,
            defaultWidth = 24.dp,
            defaultHeight = 24.dp,
            viewportWidth = 24f,
            viewportHeight = 24f
        ).apply {
            paths.forEach { d ->
                addPath(
                    pathData = PathParser().parsePathString(d).toNodes(),
                    fill = null,
                    stroke = SolidColor(Color.Black),
                    strokeLineWidth = strokeWidth,
                    strokeLineCap = StrokeCap.Round,
                    strokeLineJoin = StrokeJoin.Round
                )
            }
        }.build()
}

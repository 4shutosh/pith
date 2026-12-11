package dev.pith.android.icons

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.PathMeasure
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import dev.pith.android.theme.PithTheme
import kotlin.math.cos

enum class TaskMarkState {
    TODO,
    DOING,
    WAITING,
    DONE,
    CANCELED
}

@Composable
fun JournalEditorialIcon(
    active: Boolean,
    tint: Color,
    modifier: Modifier = Modifier,
    size: Dp = 20.dp
) {
    val fillAlpha by animateFloatAsState(
        targetValue = if (active) 0.30f else 0f,
        animationSpec = tween(200),
        label = "journalFill"
    )
    Canvas(modifier = modifier.size(size)) {
        val u = this.size.width / 20f
        val stroke = Stroke(width = 1.5f * u, cap = StrokeCap.Round, join = StrokeJoin.Round)
        val sunPath = Path().apply {
            arcTo(
                rect = Rect(6f * u, 9.8f * u, 14f * u, 17.8f * u),
                startAngleDegrees = 180f,
                sweepAngleDegrees = 180f,
                forceMoveTo = false
            )
            close()
        }
        if (fillAlpha > 0f) {
            drawPath(sunPath, color = tint.copy(alpha = fillAlpha))
        }
        drawPath(sunPath, color = tint, style = stroke)
        drawLine(tint, Offset(3.2f * u, 13.8f * u), Offset(16.8f * u, 13.8f * u), strokeWidth = 1.5f * u, cap = StrokeCap.Round)
        drawLine(tint, Offset(10f * u, 4.2f * u), Offset(10f * u, 6.3f * u), strokeWidth = 1.45f * u, cap = StrokeCap.Round)
        drawLine(tint, Offset(5.1f * u, 6.7f * u), Offset(6.5f * u, 8.1f * u), strokeWidth = 1.45f * u, cap = StrokeCap.Round)
        drawLine(tint, Offset(14.9f * u, 6.7f * u), Offset(13.5f * u, 8.1f * u), strokeWidth = 1.45f * u, cap = StrokeCap.Round)
    }
}

@Composable
fun TasksEditorialIcon(
    active: Boolean,
    tint: Color,
    modifier: Modifier = Modifier,
    size: Dp = 20.dp
) {
    val fillAlpha by animateFloatAsState(
        targetValue = if (active) 0.26f else 0f,
        animationSpec = tween(200),
        label = "tasksFill"
    )
    Canvas(modifier = modifier.size(size)) {
        val u = this.size.width / 20f
        val radius = 6.8f * u
        val center = Offset(10f * u, 10f * u)
        if (fillAlpha > 0f) {
            drawCircle(tint.copy(alpha = fillAlpha), radius = radius, center = center)
        }
        drawCircle(
            color = tint.copy(alpha = if (active) 0.45f else 0.32f),
            radius = radius,
            center = center,
            style = Stroke(width = 1.45f * u)
        )
        drawArc(
            color = tint,
            startAngle = -90f,
            sweepAngle = 248f,
            useCenter = false,
            topLeft = Offset(3.2f * u, 3.2f * u),
            size = Size(13.6f * u, 13.6f * u),
            style = Stroke(width = 1.7f * u, cap = StrokeCap.Round)
        )
        val check = Path().apply {
            moveTo(7.2f * u, 10.2f * u)
            lineTo(9.1f * u, 12.1f * u)
            lineTo(12.9f * u, 8.1f * u)
        }
        drawPath(check, color = tint, style = Stroke(width = 1.55f * u, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

@Composable
fun LibraryEditorialIcon(
    active: Boolean,
    tint: Color,
    modifier: Modifier = Modifier,
    size: Dp = 20.dp
) {
    val fillAlpha by animateFloatAsState(
        targetValue = if (active) 0.28f else 0f,
        animationSpec = tween(200),
        label = "libraryFill"
    )
    Canvas(modifier = modifier.size(size)) {
        val u = this.size.width / 20f
        val topLeft = Offset(3.8f * u, 5.4f * u)
        val cardSize = Size(10.2f * u, 11.2f * u)
        val radius = CornerRadius(2.4f * u, 2.4f * u)
        if (fillAlpha > 0f) {
            drawRoundRect(tint.copy(alpha = fillAlpha), topLeft = topLeft, size = cardSize, cornerRadius = radius)
        }
        drawRoundRect(tint, topLeft = topLeft, size = cardSize, cornerRadius = radius, style = Stroke(width = 1.5f * u))
        val backPath = Path().apply {
            moveTo(7f * u, 5.4f * u)
            lineTo(7f * u, 4.3f * u)
            quadraticTo(7f * u, 2.5f * u, 8.8f * u, 2.5f * u)
            lineTo(14.3f * u, 2.5f * u)
            quadraticTo(16.1f * u, 2.5f * u, 16.1f * u, 4.3f * u)
            lineTo(16.1f * u, 13.3f * u)
            quadraticTo(16.1f * u, 15.1f * u, 14.3f * u, 15.1f * u)
            lineTo(14f * u, 15.1f * u)
        }
        drawPath(backPath, color = tint, style = Stroke(width = 1.4f * u, cap = StrokeCap.Round))
    }
}

@Composable
fun SearchEditorialIcon(
    active: Boolean,
    tint: Color,
    modifier: Modifier = Modifier,
    size: Dp = 20.dp
) {
    val fillAlpha by animateFloatAsState(
        targetValue = if (active) 0.24f else 0f,
        animationSpec = tween(200),
        label = "searchFill"
    )
    Canvas(modifier = modifier.size(size)) {
        val u = this.size.width / 20f
        val center = Offset(9f * u, 9f * u)
        val radius = 5.6f * u
        if (fillAlpha > 0f) {
            drawCircle(tint.copy(alpha = fillAlpha), radius = radius, center = center)
        }
        drawCircle(tint, radius = radius, center = center, style = Stroke(width = 1.55f * u))
        drawLine(tint, Offset(13.4f * u, 13.4f * u), Offset(17f * u, 17f * u), strokeWidth = 1.6f * u, cap = StrokeCap.Round)
    }
}

@Composable
fun PenEditorialIcon(
    tint: Color,
    modifier: Modifier = Modifier,
    size: Dp = 21.dp,
    syncWeight: Float = 0f,
    writePhase: Float = 0f,
    isError: Boolean = false,
    errorLineTint: Color = tint
) {
    Canvas(modifier = modifier.size(size)) {
        val u = this.size.width / 22f
        val hover = ((1f - cos(writePhase)) * 0.5f) * syncWeight
        val dx = 1.1f * u * hover
        val dy = -1.4f * u * hover

        translate(left = dx, top = dy) {
            val body = Path().apply {
                moveTo(14.8f * u, 3.8f * u)
                lineTo(17.6f * u, 6.6f * u)
                lineTo(8.8f * u, 15.4f * u)
                lineTo(4.9f * u, 16.5f * u)
                lineTo(6f * u, 12.6f * u)
                close()
            }
            drawPath(body, color = tint.copy(alpha = 0.22f))
            drawPath(body, color = tint, style = Stroke(width = 1.75f * u, join = StrokeJoin.Round))
            drawLine(tint, Offset(12.9f * u, 5.7f * u), Offset(15.7f * u, 8.5f * u), strokeWidth = 1.6f * u)
        }

        val lineStartX = 11.2f * u
        val lineEndX = 18.8f * u
        val lineY = 18.6f * u
        val lineLen = lineEndX - lineStartX

        when {
            isError -> {
                drawLine(
                    color = errorLineTint,
                    start = Offset(lineStartX, lineY),
                    end = Offset(lineEndX, lineY),
                    strokeWidth = 1.7f * u,
                    cap = StrokeCap.Round,
                    pathEffect = PathEffect.dashPathEffect(floatArrayOf(2.2f * u, 2.5f * u), 0f)
                )
            }
            syncWeight > 0.001f -> {
                val cycle = (writePhase / (2f * kotlin.math.PI.toFloat())).coerceIn(0f, 1f)
                val segStart = if (cycle < 0.5f) 0f else (cycle - 0.5f) * 2f
                val segEnd = if (cycle < 0.5f) cycle * 2f else 1f
                val blendedStart = segStart * syncWeight
                val blendedEnd = 1f - (1f - segEnd) * syncWeight
                val lineAlpha = 1f - 0.62f * syncWeight * (1f - (blendedEnd - blendedStart).coerceIn(0f, 1f))
                drawLine(
                    color = tint.copy(alpha = lineAlpha),
                    start = Offset(lineStartX + lineLen * blendedStart, lineY),
                    end = Offset(lineStartX + lineLen * blendedEnd, lineY),
                    strokeWidth = 1.7f * u,
                    cap = StrokeCap.Round
                )
            }
            else -> {
                drawLine(
                    color = tint,
                    start = Offset(lineStartX, lineY),
                    end = Offset(lineEndX, lineY),
                    strokeWidth = 1.7f * u,
                    cap = StrokeCap.Round
                )
            }
        }
    }
}

@Composable
fun BackChevronIcon(
    tint: Color,
    modifier: Modifier = Modifier,
    size: Dp = 20.dp
) {
    Canvas(modifier = modifier.size(size)) {
        val u = this.size.width / 20f
        val path = Path().apply {
            moveTo(12.5f * u, 4.5f * u)
            lineTo(7f * u, 10f * u)
            lineTo(12.5f * u, 15.5f * u)
        }
        drawPath(path, color = tint, style = Stroke(width = 1.65f * u, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

@Composable
fun MoreDotsIcon(
    tint: Color,
    modifier: Modifier = Modifier,
    size: Dp = 20.dp
) {
    Canvas(modifier = modifier.size(size)) {
        val u = this.size.width / 20f
        val r = 1.35f * u
        drawCircle(tint, r, Offset(10f * u, 4.8f * u))
        drawCircle(tint, r, Offset(10f * u, 10f * u))
        drawCircle(tint, r, Offset(10f * u, 15.2f * u))
    }
}

@Composable
fun IndentIcon(
    outdent: Boolean,
    tint: Color,
    modifier: Modifier = Modifier,
    size: Dp = 18.dp
) {
    Canvas(modifier = modifier.size(size)) {
        val u = this.size.width / 16f
        val stroke = 1.4f * u
        drawLine(tint, Offset(6f * u, 4f * u), Offset(13.5f * u, 4f * u), stroke, StrokeCap.Round)
        drawLine(tint, Offset(8f * u, 8f * u), Offset(13.5f * u, 8f * u), stroke, StrokeCap.Round)
        drawLine(tint, Offset(6f * u, 12f * u), Offset(13.5f * u, 12f * u), stroke, StrokeCap.Round)
        val arrow = Path().apply {
            if (outdent) {
                moveTo(4.5f * u, 5.5f * u)
                lineTo(2f * u, 8f * u)
                lineTo(4.5f * u, 10.5f * u)
            } else {
                moveTo(2f * u, 5.5f * u)
                lineTo(4.5f * u, 8f * u)
                lineTo(2f * u, 10.5f * u)
            }
        }
        drawPath(arrow, color = tint, style = Stroke(stroke, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

@Composable
fun ArrowVerticalIcon(
    up: Boolean,
    tint: Color,
    modifier: Modifier = Modifier,
    size: Dp = 17.dp
) {
    Canvas(modifier = modifier.size(size)) {
        val u = this.size.width / 16f
        val stroke = 1.45f * u
        drawLine(tint, Offset(8f * u, 3.5f * u), Offset(8f * u, 12.5f * u), stroke, StrokeCap.Round)
        val head = Path().apply {
            if (up) {
                moveTo(4.5f * u, 7f * u)
                lineTo(8f * u, 3.5f * u)
                lineTo(11.5f * u, 7f * u)
            } else {
                moveTo(4.5f * u, 9f * u)
                lineTo(8f * u, 12.5f * u)
                lineTo(11.5f * u, 9f * u)
            }
        }
        drawPath(head, color = tint, style = Stroke(stroke, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

@Composable
fun UndoIcon(
    tint: Color,
    modifier: Modifier = Modifier,
    size: Dp = 17.dp
) {
    Canvas(modifier = modifier.size(size)) {
        val u = this.size.width / 16f
        val stroke = 1.4f * u
        val path = Path().apply {
            moveTo(4.5f * u, 6.5f * u)
            lineTo(10f * u, 6.5f * u)
            arcTo(Rect(7f * u, 6.5f * u, 13f * u, 12.5f * u), -90f, 180f, false)
            lineTo(7.5f * u, 12.5f * u)
        }
        drawPath(path, color = tint, style = Stroke(stroke, cap = StrokeCap.Round, join = StrokeJoin.Round))
        val head = Path().apply {
            moveTo(6.5f * u, 4f * u)
            lineTo(4f * u, 6.5f * u)
            lineTo(6.5f * u, 9f * u)
        }
        drawPath(head, color = tint, style = Stroke(stroke, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

@Composable
fun TaskMark(
    state: TaskMarkState,
    progress: Float = 0.5f,
    modifier: Modifier = Modifier,
    size: Dp = 17.dp
) {
    val colors = PithTheme.colors
    val checkProgress = remember { Animatable(1f) }
    val scale = remember { Animatable(1f) }

    LaunchedEffect(state) {
        if (state == TaskMarkState.DONE) {
            checkProgress.snapTo(0f)
            scale.snapTo(0.78f)
            scale.animateTo(1f, spring(dampingRatio = Spring.DampingRatioMediumBouncy, stiffness = Spring.StiffnessMedium))
            checkProgress.animateTo(1f, tween(240))
        } else {
            checkProgress.snapTo(1f)
            scale.snapTo(1f)
        }
    }

    val animatedArc by animateFloatAsState(
        targetValue = progress.coerceIn(0.12f, 1f),
        animationSpec = spring(stiffness = Spring.StiffnessMediumLow),
        label = "taskArc"
    )

    Canvas(
        modifier = modifier
            .size(size)
            .graphicsLayer {
                scaleX = scale.value
                scaleY = scale.value
            }
    ) {
        val u = this.size.width / 16f
        val center = Offset(8f * u, 8f * u)
        val radius = 6.2f * u

        when (state) {
            TaskMarkState.TODO -> {
                drawCircle(
                    color = colors.textSecondary,
                    radius = radius,
                    center = center,
                    style = Stroke(width = 1.4f * u)
                )
            }
            TaskMarkState.DOING -> {
                drawCircle(
                    color = colors.accent.copy(alpha = 0.28f),
                    radius = radius,
                    center = center,
                    style = Stroke(width = 1.6f * u)
                )
                drawArc(
                    color = colors.accent,
                    startAngle = -90f,
                    sweepAngle = 360f * animatedArc,
                    useCenter = false,
                    topLeft = Offset(1.8f * u, 1.8f * u),
                    size = Size(12.4f * u, 12.4f * u),
                    style = Stroke(width = 1.8f * u, cap = StrokeCap.Round)
                )
            }
            TaskMarkState.WAITING -> {
                drawCircle(
                    color = colors.textSecondary,
                    radius = radius,
                    center = center,
                    style = Stroke(
                        width = 1.35f * u,
                        pathEffect = PathEffect.dashPathEffect(floatArrayOf(2.3f * u, 2.1f * u))
                    )
                )
                drawLine(colors.textSecondary, Offset(6.2f * u, 5.8f * u), Offset(6.2f * u, 10.2f * u), 1.35f * u, StrokeCap.Round)
                drawLine(colors.textSecondary, Offset(9.8f * u, 5.8f * u), Offset(9.8f * u, 10.2f * u), 1.35f * u, StrokeCap.Round)
            }
            TaskMarkState.DONE -> {
                drawCircle(color = colors.done, radius = 6.8f * u, center = center)
                val fullCheck = Path().apply {
                    moveTo(5f * u, 8.2f * u)
                    lineTo(7.1f * u, 10.3f * u)
                    lineTo(11.2f * u, 5.9f * u)
                }
                val measure = PathMeasure().apply { setPath(fullCheck, false) }
                val drawn = Path()
                measure.getSegment(0f, measure.length * checkProgress.value, drawn, true)
                drawPath(
                    drawn,
                    color = colors.surface,
                    style = Stroke(width = 1.8f * u, cap = StrokeCap.Round, join = StrokeJoin.Round)
                )
            }
            TaskMarkState.CANCELED -> {
                drawCircle(
                    color = colors.textTertiary,
                    radius = radius,
                    center = center,
                    style = Stroke(width = 1.35f * u)
                )
                drawLine(colors.textTertiary, Offset(5.4f * u, 10.6f * u), Offset(10.6f * u, 5.4f * u), 1.35f * u, StrokeCap.Round)
            }
        }
    }
}

package dev.pith.android.ui.screens.settings

import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.ripple
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.icons.LineIcons
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.JetBrainsMonoFamily
import dev.pith.android.theme.PithTheme

object SettingsMetrics {
    val Gutter = 16.dp
    val Inset = 16.dp
    val GroupGap = 2.dp
    val SectionGap = 24.dp
    val ButtonHeight = 56.dp
    val SmallButtonHeight = 40.dp
}

object SettingsShapes {
    val Outer = 24.dp
    val Inner = 6.dp
    val Card = 28.dp
    val ButtonPressed = 14.dp
    val SmallButtonPressed = 10.dp
}

enum class GroupPosition {
    ALONE, FIRST, MIDDLE, LAST;

    companion object {
        fun of(index: Int, count: Int): GroupPosition = when {
            count == 1 -> ALONE
            index == 0 -> FIRST
            index == count - 1 -> LAST
            else -> MIDDLE
        }
    }
}

private val morphSpring = spring<Dp>(dampingRatio = 0.6f, stiffness = Spring.StiffnessMediumLow)

@Composable
fun animatedCorner(isActive: Boolean, rest: Dp, active: Dp): Dp {
    val corner by animateDpAsState(if (isActive) active else rest, morphSpring, label = "cornerMorph")
    return corner
}

@Composable
fun groupShape(position: GroupPosition, isActive: Boolean = false): Shape {
    val inner = animatedCorner(isActive, SettingsShapes.Inner, SettingsShapes.Outer)
    val top = if (position == GroupPosition.ALONE || position == GroupPosition.FIRST) SettingsShapes.Outer else inner
    val bottom = if (position == GroupPosition.ALONE || position == GroupPosition.LAST) SettingsShapes.Outer else inner
    return RoundedCornerShape(topStart = top, topEnd = top, bottomStart = bottom, bottomEnd = bottom)
}

class SettingsGroupScope {
    internal val rows = mutableListOf<@Composable (GroupPosition) -> Unit>()

    fun row(content: @Composable (GroupPosition) -> Unit) {
        rows += content
    }
}

@Composable
fun SettingsGroup(
    modifier: Modifier = Modifier,
    gutter: Boolean = true,
    content: SettingsGroupScope.() -> Unit
) {
    val rows = SettingsGroupScope().apply(content).rows
    Column(
        modifier = modifier
            .padding(horizontal = if (gutter) SettingsMetrics.Gutter else 0.dp)
            .fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(SettingsMetrics.GroupGap)
    ) {
        rows.forEachIndexed { index, row -> row(GroupPosition.of(index, rows.size)) }
    }
}

@Composable
fun GroupItem(
    position: GroupPosition,
    modifier: Modifier = Modifier,
    color: Color = PithTheme.colors.surfaceContainer,
    onClick: (() -> Unit)? = null,
    toggled: Boolean? = null,
    toggleRole: Role = Role.Switch,
    onToggle: ((Boolean) -> Unit)? = null,
    content: @Composable () -> Unit
) {
    val source = remember { MutableInteractionSource() }
    val isPressed by source.collectIsPressedAsState()
    val interaction = when {
        toggled != null && onToggle != null -> Modifier.toggleable(
            value = toggled,
            interactionSource = source,
            indication = ripple(),
            role = toggleRole,
            onValueChange = onToggle
        )
        onClick != null -> Modifier.clickable(interactionSource = source, indication = ripple(), onClick = onClick)
        else -> Modifier
    }
    Box(
        modifier = modifier
            .fillMaxWidth()
            .clip(groupShape(position, isPressed))
            .background(color)
            .then(interaction)
    ) {
        content()
    }
}

enum class RowIconStyle { NEUTRAL, ACCENT, DANGER }

@Composable
fun SettingsRow(
    position: GroupPosition,
    title: String,
    detail: String? = null,
    detailMono: Boolean = false,
    icon: ImageVector? = null,
    iconStyle: RowIconStyle = RowIconStyle.NEUTRAL,
    titleColor: Color? = null,
    detailLeading: (@Composable () -> Unit)? = null,
    trailing: (@Composable () -> Unit)? = null,
    onClick: (() -> Unit)? = null,
    toggled: Boolean? = null,
    onToggle: ((Boolean) -> Unit)? = null
) {
    val colors = PithTheme.colors
    GroupItem(position = position, onClick = onClick, toggled = toggled, onToggle = onToggle) {
        ListItem(
            headlineContent = {
                Text(
                    text = title,
                    fontFamily = InterFontFamily,
                    fontSize = 16.sp,
                    fontWeight = FontWeight.Medium,
                    color = titleColor ?: colors.textStrong
                )
            },
            supportingContent = detail?.let {
                {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        detailLeading?.invoke()
                        Text(
                            text = it,
                            fontFamily = if (detailMono) JetBrainsMonoFamily else InterFontFamily,
                            fontSize = 14.sp,
                            lineHeight = 21.sp,
                            color = colors.textSecondary
                        )
                    }
                }
            },
            leadingContent = icon?.let { { RowIconBadge(it, iconStyle) } },
            trailingContent = trailing,
            colors = ListItemDefaults.colors(containerColor = Color.Transparent)
        )
    }
}

@Composable
private fun RowIconBadge(icon: ImageVector, style: RowIconStyle) {
    val colors = PithTheme.colors
    val (background, tint) = when (style) {
        RowIconStyle.NEUTRAL -> colors.surfaceContainerHigh to colors.textPrimary
        RowIconStyle.ACCENT -> colors.accentContainer to colors.accent
        RowIconStyle.DANGER -> colors.danger.copy(alpha = 0.12f) to colors.danger
    }
    Box(
        modifier = Modifier
            .size(40.dp)
            .clip(CircleShape)
            .background(background),
        contentAlignment = Alignment.Center
    ) {
        Icon(imageVector = icon, contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
    }
}

@Composable
fun RowChevron() {
    Icon(
        imageVector = LineIcons.ChevronRight,
        contentDescription = null,
        tint = PithTheme.colors.textTertiary,
        modifier = Modifier.size(20.dp)
    )
}

@Composable
fun StatusDot(color: Color) {
    Box(
        modifier = Modifier
            .size(8.dp)
            .clip(CircleShape)
            .background(color)
    )
}

@Composable
fun SettingsSectionLabel(text: String) {
    Text(
        text = text,
        fontFamily = InterFontFamily,
        fontSize = 14.sp,
        fontWeight = FontWeight.SemiBold,
        color = PithTheme.colors.accent,
        modifier = Modifier.padding(
            start = SettingsMetrics.Gutter + SettingsMetrics.Inset,
            end = SettingsMetrics.Gutter,
            bottom = 8.dp
        )
    )
}

@Composable
fun PrimaryButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    loading: Boolean = false,
    height: Dp = SettingsMetrics.ButtonHeight
) {
    val colors = PithTheme.colors
    val source = remember { MutableInteractionSource() }
    val isPressed by source.collectIsPressedAsState()
    val corner = animatedCorner(isPressed, height / 2, SettingsShapes.ButtonPressed)
    Button(
        onClick = onClick,
        enabled = enabled && !loading,
        shape = RoundedCornerShape(corner),
        interactionSource = source,
        colors = ButtonDefaults.buttonColors(
            containerColor = colors.accent,
            contentColor = colors.surface,
            disabledContainerColor = colors.accent.copy(alpha = 0.38f),
            disabledContentColor = colors.surface
        ),
        modifier = modifier
            .fillMaxWidth()
            .height(height)
    ) {
        if (loading) {
            CircularProgressIndicator(color = colors.surface, strokeWidth = 2.dp, modifier = Modifier.size(20.dp))
        } else {
            Text(text = text, fontFamily = InterFontFamily, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
fun TonalButton(text: String, icon: ImageVector, onClick: () -> Unit) {
    val colors = PithTheme.colors
    val source = remember { MutableInteractionSource() }
    val isPressed by source.collectIsPressedAsState()
    val corner = animatedCorner(isPressed, SettingsMetrics.SmallButtonHeight / 2, SettingsShapes.SmallButtonPressed)
    FilledTonalButton(
        onClick = onClick,
        shape = RoundedCornerShape(corner),
        interactionSource = source,
        colors = ButtonDefaults.filledTonalButtonColors(
            containerColor = colors.accentContainer,
            contentColor = colors.onAccentContainer
        ),
        contentPadding = PaddingValues(horizontal = 16.dp),
        modifier = Modifier.height(SettingsMetrics.SmallButtonHeight)
    ) {
        Icon(imageVector = icon, contentDescription = null, modifier = Modifier.size(18.dp))
        Spacer(modifier = Modifier.width(8.dp))
        Text(text = text, fontFamily = InterFontFamily, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
fun SettingsPage(
    footer: (@Composable () -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .navigationBarsPadding()
    ) {
        Column(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(top = 8.dp, bottom = 32.dp),
            content = content
        )
        if (footer != null) {
            Box(modifier = Modifier.padding(top = 8.dp, bottom = 16.dp)) { footer() }
        }
    }
}

@Composable
fun SettingsFlowScaffold(
    bottom: @Composable ColumnScope.() -> Unit,
    content: @Composable ColumnScope.() -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .imePadding()
            .navigationBarsPadding()
    ) {
        Column(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = SettingsMetrics.Gutter, vertical = 8.dp),
            content = content
        )
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = SettingsMetrics.Gutter, vertical = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
            content = bottom
        )
    }
}

@Composable
fun FlowBody(text: String, modifier: Modifier = Modifier) {
    Text(
        text = text,
        fontFamily = InterFontFamily,
        fontSize = 15.sp,
        lineHeight = 22.sp,
        color = PithTheme.colors.textSecondary,
        modifier = modifier
    )
}

@Composable
fun FieldHint(text: String, color: Color = PithTheme.colors.textSecondary) {
    Text(
        text = text,
        fontFamily = InterFontFamily,
        fontSize = 13.sp,
        color = color,
        modifier = Modifier.padding(start = SettingsMetrics.Inset, top = 8.dp, end = SettingsMetrics.Inset)
    )
}

@Composable
fun FlowError(text: String?) {
    if (text == null) return
    Text(
        text = text,
        fontFamily = InterFontFamily,
        fontSize = 14.sp,
        color = PithTheme.colors.danger
    )
}

@Composable
fun GroupTextField(
    position: GroupPosition,
    value: String,
    onValueChange: (String) -> Unit,
    label: String,
    modifier: Modifier = Modifier,
    prefix: String? = null,
    placeholder: String? = null,
    mono: Boolean = false,
    singleLine: Boolean = true,
    minLines: Int = 1,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default,
    visualTransformation: VisualTransformation = VisualTransformation.None,
    textStyle: TextStyle? = null,
    trailing: (@Composable () -> Unit)? = null
) {
    val colors = PithTheme.colors
    val source = remember { MutableInteractionSource() }
    val isFocused by source.collectIsFocusedAsState()
    TextField(
        value = value,
        onValueChange = onValueChange,
        label = { Text(label, fontFamily = InterFontFamily) },
        prefix = prefix?.let { { Text(it, fontFamily = InterFontFamily) } },
        placeholder = placeholder?.let { { Text(it, fontFamily = InterFontFamily) } },
        trailingIcon = trailing,
        singleLine = singleLine,
        minLines = minLines,
        keyboardOptions = keyboardOptions,
        visualTransformation = visualTransformation,
        textStyle = textStyle ?: TextStyle(
            fontFamily = if (mono) JetBrainsMonoFamily else InterFontFamily,
            fontSize = 16.sp
        ),
        interactionSource = source,
        shape = groupShape(position, isFocused),
        colors = TextFieldDefaults.colors(
            focusedContainerColor = colors.surfaceContainerHigh,
            unfocusedContainerColor = colors.surfaceContainer,
            focusedIndicatorColor = Color.Transparent,
            unfocusedIndicatorColor = Color.Transparent,
            cursorColor = colors.accent,
            focusedLabelColor = colors.accent,
            unfocusedLabelColor = colors.textTertiary,
            focusedTextColor = colors.textStrong,
            unfocusedTextColor = colors.textStrong,
            focusedPrefixColor = colors.textTertiary,
            unfocusedPrefixColor = colors.textTertiary,
            focusedPlaceholderColor = colors.textTertiary,
            unfocusedPlaceholderColor = colors.textTertiary
        ),
        modifier = modifier.fillMaxWidth()
    )
}

@Composable
fun ServerAddressField(position: GroupPosition, value: String, onValueChange: (String) -> Unit) {
    GroupTextField(
        position = position,
        value = value,
        onValueChange = onValueChange,
        label = "Server address",
        prefix = "https://",
        placeholder = "sync.example.com",
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false)
    )
}

@Composable
fun ServerPasswordField(position: GroupPosition, value: String, onValueChange: (String) -> Unit) {
    var isVisible by rememberSaveable { mutableStateOf(false) }
    GroupTextField(
        position = position,
        value = value,
        onValueChange = onValueChange,
        label = "Server password",
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false),
        visualTransformation = if (isVisible) VisualTransformation.None else PasswordVisualTransformation(),
        trailing = {
            IconButton(onClick = { isVisible = !isVisible }) {
                Icon(
                    imageVector = if (isVisible) LineIcons.EyeOff else LineIcons.Eye,
                    contentDescription = if (isVisible) "Hide password" else "Show password",
                    tint = PithTheme.colors.textSecondary
                )
            }
        }
    )
}

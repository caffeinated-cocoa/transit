package com.local.transitsf

import android.graphics.Paint
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

internal class TransitColors(val dark: Boolean) {
    private fun color(light: Long, dark: Long) = Color(if (this.dark) dark else light)
    val text = color(0xFF171819, 0xFFF2F2F5)
    val secondary = color(0xFF656A6B, 0xFFA8ADB2)
    val tertiary = color(0xFF8B9295, 0xFF838C94)
    val accent = color(0xFFBB7366, 0xFFCA8679)
    val accentButton = color(0xFFA65346, 0xFFB66759)
    val backdrop = color(0xFFF1F0F6, 0xFF17181C)
    val card = color(0xFFFCFCFD, 0xFF282A2E)
    val glass = color(0xD8F8F7F2, 0xD53B4148)
    val glassButton = color(0x96FFFFFF, 0x664F5962)
    val group = color(0x80D8DBD4, 0x884B5158)
    val divider = color(0x24474D50, 0x3B9FA6B2)
    val rim = color(0x3E858D8C, 0x427E8C9A)
}

internal val LocalTransitColors = staticCompositionLocalOf { TransitColors(false) }
internal val glassShape = RoundedCornerShape(30.dp)

@Composable
internal fun TransitTheme(dark: Boolean, content: @Composable () -> Unit) {
    val colors = TransitColors(dark)
    val scheme = if (dark) darkColorScheme(
        primary = colors.accent, onPrimary = Color.White, background = colors.backdrop, onBackground = colors.text,
        surface = colors.card, onSurface = colors.text, onSurfaceVariant = colors.secondary, outline = colors.rim,
    ) else lightColorScheme(
        primary = colors.accent, onPrimary = Color.White, background = colors.backdrop, onBackground = colors.text,
        surface = colors.card, onSurface = colors.text, onSurfaceVariant = colors.secondary, outline = colors.rim,
    )
    CompositionLocalProvider(LocalTransitColors provides colors) {
        MaterialTheme(colorScheme = scheme, content = content)
    }
}

@Composable
internal fun LoadingMap(failed: Boolean) {
    val colors = LocalTransitColors.current
    Box(Modifier.fillMaxSize().background(colors.backdrop), contentAlignment = Alignment.Center) {
        if (failed) Text("Map Not Available", fontSize = 19.sp, fontWeight = FontWeight.SemiBold, color = colors.text)
        else CircularProgressIndicator(Modifier.size(32.dp), color = colors.accent)
    }
}

@Composable
internal fun Badge(label: String, color: Int, modifier: Modifier = Modifier, small: Boolean = false) {
    Box(modifier.clip(CircleShape).background(Color(color)).defaultMinSize(
        minWidth = if (small) 25.dp else 33.dp, minHeight = if (small) 25.dp else 33.dp
    ).padding(horizontal = if (label.length > 2) 8.dp else 3.dp), contentAlignment = Alignment.Center) {
        Text(label, color = Color.White, fontSize = if (small) 11.sp else 13.sp, fontWeight = FontWeight.Bold,
            maxLines = 1, overflow = TextOverflow.Clip)
    }
}

@Composable
internal fun RoundButton(
    icon: String, label: String, modifier: Modifier = Modifier, primary: Boolean = false,
    enabled: Boolean = true, size: Dp = 46.dp, action: () -> Unit,
) {
    val colors = LocalTransitColors.current
    val base = if (primary) colors.accentButton else colors.glass
    Box(modifier.size(size).clip(CircleShape)
        .background(base.copy(alpha = if (enabled) base.alpha else base.alpha * 0.43f))
        .border(0.65.dp, colors.rim, CircleShape)
        .clickable(enabled = enabled, role = Role.Button, onClick = action)
        .semantics { contentDescription = label }, contentAlignment = Alignment.Center) {
        Glyph(icon, if (primary) Color.White else colors.text, Modifier.size(22.dp))
    }
}

@Composable
internal fun PillButton(
    text: String, modifier: Modifier = Modifier, icon: String? = null,
    primary: Boolean = false, enabled: Boolean = true, action: () -> Unit,
) {
    val colors = LocalTransitColors.current
    val background = when { !enabled -> colors.divider; primary -> colors.accentButton; else -> colors.glassButton }
    val color = when { !enabled -> colors.tertiary; primary -> Color.White; else -> colors.text }
    Row(modifier.clip(CircleShape).background(background).border(0.75.dp, colors.rim, CircleShape)
        .clickable(enabled = enabled, role = Role.Button, onClick = action)
        .heightIn(min = 46.dp).padding(horizontal = 11.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
        if (icon != null) Glyph(icon, if (primary) color else colors.accent, Modifier.size(19.dp))
        Text(text, color = color, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
            maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
internal fun StatusShade(modifier: Modifier = Modifier) {
    val colors = LocalTransitColors.current
    val status = with(LocalDensity.current) { WindowInsets.statusBars.getTop(this).toDp() }
    Box(modifier.heightIn(min = status + 17.dp).background(Brush.verticalGradient(
        listOf(colors.backdrop.copy(alpha = 0.69f), colors.backdrop.copy(alpha = 0f)))))
}

@Composable
internal fun Glyph(name: String, color: Color, modifier: Modifier = Modifier) {
    Canvas(modifier) {
        val ux = size.width / 24f
        val uy = size.height / 24f
        fun at(x: Float, y: Float) = Offset(x * ux, y * uy)
        fun line(startX: Float, startY: Float, endX: Float, endY: Float, width: Float = 2.1f) {
            drawLine(color, at(startX, startY), at(endX, endY), width * ux, androidx.compose.ui.graphics.StrokeCap.Round)
        }
        fun outline(vararg points: Float) { for (i in 2 until points.size step 2) line(points[i - 2], points[i - 1], points[i], points[i + 1]) }
        when (name) {
            "close" -> { line(6f, 6f, 18f, 18f); line(18f, 6f, 6f, 18f) }
            "search" -> {
                drawCircle(color, 6f * ux, at(10f, 10f), style = Stroke(2.1f * ux))
                line(14.8f, 14.8f, 21f, 21f)
            }
            "back" -> outline(15f, 3.5f, 6.5f, 12f, 15f, 20.5f)
            "forward" -> outline(8f, 4.5f, 15.5f, 12f, 8f, 19.5f)
            "check" -> outline(4.5f, 12f, 9.6f, 17.6f, 20f, 6f)
            "plus" -> { line(4f, 12f, 20f, 12f, 1.8f); line(12f, 4f, 12f, 20f, 1.8f) }
            "location", "locationOutline" -> {
                val path = Path().apply {
                    moveTo(21.5f * ux, 2.5f * uy); lineTo(15.4f * ux, 21f * uy)
                    lineTo(11.6f * ux, 12.4f * uy); lineTo(3f * ux, 8.6f * uy); close()
                }
                if (name == "location") drawPath(path, color) else drawPath(path, color, style = Stroke(1.9f * ux))
            }
            "pin" -> {
                drawOval(color, topLeft = at(2.6f, 13.6f), size = androidx.compose.ui.geometry.Size(18.8f * ux, 8.4f * uy),
                    style = Stroke(1.8f * ux))
                line(12f, 6.8f, 12f, 17.4f, 1.9f)
                drawCircle(color, 3.5f * ux, at(12f, 5.3f))
            }
            "lines" -> {
                for ((y, x) in listOf(5f to 9f, 12f to 15f, 19f to 8f)) {
                    line(2.5f, y, x - 2.4f, y, 1.5f); line(x + 2.4f, y, 21.5f, y, 1.5f)
                    drawCircle(color, 2.5f * ux, at(x, y), style = Stroke(1.4f * ux))
                }
            }
            "contact" -> {
                drawCircle(color, 9.1f * ux, at(12f, 12f), style = Stroke(1.6f * ux))
                drawCircle(color, 3.2f * ux, at(12f, 8.9f))
                drawOval(color, at(6f, 13.5f), androidx.compose.ui.geometry.Size(12f * ux, 6.5f * uy))
            }
            "info" -> {
                drawCircle(color, 9f * ux, at(12f, 12f), style = Stroke(1.6f * ux))
                drawCircle(color, 1f * ux, at(12f, 7f))
                line(12f, 11f, 12f, 16.6f, 1.7f)
            }
            "signal" -> {
                drawCircle(color, 2f * ux, at(12f, 12f))
                line(12f, 14f, 12f, 21f, 1.7f)
                for (side in listOf(1f, -1f)) {
                    outline(12f + side * 4f, 8.7f, 12f + side * 5f, 12f, 12f + side * 4f, 15.3f)
                    outline(12f + side * 7.7f, 5.6f, 12f + side * 9f, 12f, 12f + side * 7.7f, 18.4f)
                }
            }
            else -> drawIntoCanvas {
                drawMapIcon(it.nativeCanvas, Paint(Paint.ANTI_ALIAS_FLAG), Art(size.width / 2f, size.height / 2f), ux * 1.45f, name, color.toArgb())
            }
        }
    }
}

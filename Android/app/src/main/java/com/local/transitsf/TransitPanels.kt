package com.local.transitsf

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.local.transitsf.data.AgencyStatus
import com.local.transitsf.data.FeedFailure
import com.local.transitsf.data.Service
import com.local.transitsf.data.TransitState
import kotlinx.coroutines.delay
import java.text.DateFormat
import java.util.Date

@Composable
internal fun SearchField(
    query: String, label: String, onChange: (String) -> Unit, modifier: Modifier = Modifier,
    onFocus: (Boolean) -> Unit = {}, onSearch: () -> Unit = {},
) {
    val colors = LocalTransitColors.current
    BasicTextField(value = query, onValueChange = onChange, modifier = modifier.fillMaxWidth()
        .onFocusChanged { onFocus(it.isFocused) }.semantics { contentDescription = label }, singleLine = true,
        textStyle = TextStyle(color = colors.text, fontSize = 16.sp), cursorBrush = SolidColor(colors.accent),
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { onSearch() }),
        decorationBox = { inner ->
            Row(Modifier.heightIn(min = 46.dp).clip(CircleShape).background(colors.glassButton)
                .border(0.65.dp, colors.rim, CircleShape).padding(horizontal = 13.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                Glyph("search", colors.text, Modifier.size(19.dp))
                Box(Modifier.weight(1f)) {
                    if (query.isEmpty()) Text(label, color = colors.tertiary, fontSize = 16.sp)
                    inner()
                }
                if (query.isNotEmpty()) Box(Modifier.size(33.dp).clip(CircleShape)
                    .clickable(onClick = { onChange("") }).semantics { contentDescription = "Clear Search" },
                    contentAlignment = Alignment.Center) {
                    Glyph("close", colors.secondary, Modifier.size(15.dp))
                }
            }
        })
}

@Composable
internal fun LineChooser(
    data: MapData, terrain: MapTerrain, dark: Boolean, initial: Set<String>, editing: Boolean, demo: Boolean,
    arrives: Boolean = false,
    onCancel: () -> Unit, onDone: (Set<String>) -> Unit,
) {
    val colors = LocalTransitColors.current
    val density = LocalDensity.current
    val top = with(density) { WindowInsets.statusBars.getTop(this).toDp() }
    val bottom = with(density) { WindowInsets.navigationBars.getBottom(this).toDp() }
    val normal = remember(initial) { initial.flatMap { id -> if (id == "BART") data.choices.first { it.line.mode == "bart" }.ids else listOf(id) }.toSet() }
    var saved by rememberSaveable(normal) { mutableStateOf(normal.joinToString(",")) }
    val picked = remember(saved) { saved.split(',').filter(String::isNotBlank).toSet() }
    val yours = remember(normal) { data.choices.filter { it.selected(normal) }.toSet() }
    var query by rememberSaveable { mutableStateOf("") }
    var expanded by rememberSaveable { mutableStateOf(normal.isEmpty()) }
    var count by rememberSaveable { mutableIntStateOf(0) }
    var settled by rememberSaveable { mutableStateOf(normal.isNotEmpty()) }
    var collapseAfterPick by remember { mutableStateOf(false) }
    val focus = LocalFocusManager.current
    // How far below the screen the sheet still is, as a fraction of its height.
    val below = remember { Animatable(if (arrives && normal.isEmpty()) 1f else 0f) }
    LaunchedEffect(Unit) { below.animateTo(0f, tween(650, delayMillis = 150, easing = FastOutSlowInEasing)) }
    val tracks = remember(data, picked) { data.shown(picked) }
    val choices = remember(query) { data.choices.filter { it.matches(query) } }
    val groups = remember(choices, query, yours) {
        val first = if (query.isBlank()) choices.filter { it in yours } else emptyList()
        listOf("Your Lines" to first) + chooserSections.map { (title, mode) ->
            title to choices.filter { it.line.mode == mode && it !in first }
        }
    }
    fun toggle(choice: Choice) {
        val next = choice.toggle(picked)
        saved = next.joinToString(",")
        count++
        collapseAfterPick = expanded && next.isNotEmpty() && (!settled || query.isNotEmpty())
    }
    LaunchedEffect(count, collapseAfterPick) {
        if (!collapseAfterPick) return@LaunchedEffect
        delay(975)
        focus.clearFocus()
        query = ""
        expanded = false
        settled = true
        collapseAfterPick = false
    }
    BoxWithConstraints(Modifier.fillMaxSize().imePadding()) {
        val landscape = maxWidth > 600.dp && maxWidth > maxHeight * 1.3f
        val height by animateDpAsState(
            if (landscape) maxHeight - top - bottom - 10.dp else if (expanded) maxHeight - top - 9.dp else maxHeight * 0.52f,
            animationSpec = tween(420), label = "Choose Lines height")
        val camera = if (count == 0) null else CameraMove(count, CameraTarget.NETWORK)
        MapSurface(data, terrain, tracks, emptyList(), dark,
            insets = MapInsets(top.value, if (landscape) 0f else maxHeight.value * 0.52f, if (landscape) 316f else 0f),
            glass = if (!expanded) MapGlass(height.value, if (landscape) 308f else null) else null,
            move = camera, onSelect = { id ->
                data.choices.firstOrNull { id in it.ids }?.let(::toggle)
            })
        StatusShade(Modifier.fillMaxWidth().align(Alignment.TopCenter))
        Column(Modifier.align(if (landscape) Alignment.BottomStart else Alignment.BottomCenter)
            .padding(horizontal = 8.dp, vertical = 7.dp)
            .then(if (landscape) Modifier.width(308.dp) else Modifier.fillMaxWidth())
            .graphicsLayer { translationY = below.value * size.height }
            .height(height).clip(glassShape).background(if (expanded) colors.backdrop else colors.glass)
            .border(0.65.dp, colors.rim, glassShape)) {
            SheetHandle(expanded, onClick = { expanded = !expanded; if (!expanded) focus.clearFocus() },
                onDrag = { expanded = it < 0; if (!expanded) focus.clearFocus() })
            Box(Modifier.fillMaxWidth().height(48.dp).padding(horizontal = 13.dp)) {
                Text("Choose Lines", Modifier.align(Alignment.Center).semantics { heading() }, color = colors.text, fontSize = 17.sp,
                    fontWeight = FontWeight.SemiBold)
                if (editing) RoundButton("close", "Cancel", Modifier.align(Alignment.CenterStart), size = 42.dp, action = onCancel)
                if (demo && !editing) Text("Demo", Modifier.align(Alignment.CenterStart).padding(start = 4.dp),
                    color = colors.secondary, fontSize = 11.sp)
                RoundButton("check", if (editing) "Save" else "Next", Modifier.align(Alignment.CenterEnd),
                    primary = true, enabled = picked.isNotEmpty(), size = 44.dp) { focus.clearFocus(); onDone(picked) }
            }
            SearchField(query, "Search Lines", { query = it; collapseAfterPick = false }, Modifier.padding(horizontal = 14.dp, vertical = 7.dp),
                onFocus = { if (it) expanded = true }, onSearch = { focus.clearFocus() })
            LazyColumn(Modifier.fillMaxWidth().weight(1f).padding(horizontal = 15.dp)) {
                if (query.isBlank() && !editing) item {
                    Text("Choose the lines you ride most frequently to see them on your personalized transit map.",
                        Modifier.padding(top = 25.dp, bottom = 15.dp, start = 4.dp, end = 4.dp),
                        color = colors.secondary, fontSize = 16.sp, lineHeight = 21.sp)
                }
                if (choices.isEmpty()) item {
                    Text("No Lines Found", Modifier.fillMaxWidth().padding(vertical = 32.dp), color = colors.secondary,
                        fontSize = 16.sp, textAlign = TextAlign.Center)
                }
                for ((name, rows) in groups) if (rows.isNotEmpty()) {
                    item { Header(name) }
                    items(rows, key = { it.key }) { choice ->
                        val index = rows.indexOf(choice)
                        val shape = rowShape(index, rows.size)
                        val on = choice.selected(picked)
                        Row(Modifier.fillMaxWidth().clip(shape).background(colors.group)
                            .clickable(role = Role.Checkbox) { toggle(choice) }.semantics { selected = on }
                            .heightIn(min = 58.dp).padding(horizontal = 19.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(11.dp)) {
                            Badge(choice.badge, data.color(choice.line))
                            Text(choice.title, Modifier.weight(1f), color = colors.text, fontSize = 16.sp, maxLines = 2)
                            Box(Modifier.size(19.dp).clip(CircleShape).background(if (on) colors.accentButton else Color.Transparent)
                                .border(1.1.dp, if (on) colors.accentButton else colors.tertiary, CircleShape), contentAlignment = Alignment.Center) {
                                if (on) Glyph("check", Color.White, Modifier.size(12.dp))
                            }
                        }
                        if (index != rows.lastIndex) Box(Modifier.fillMaxWidth().background(colors.group)) { Hairline(start = 54.dp) }
                    }
                }
                item { Spacer(Modifier.height(bottom + 16.dp)) }
            }
        }
    }
}

private val chooserSections = listOf("Muni Metro" to "metro", "BART" to "bart", "Caltrain" to "train",
    "Streetcar" to "streetcar", "Cable Car" to "cable", "Bus" to "bus")

@Composable
internal fun SheetHandle(expanded: Boolean, onClick: () -> Unit, onDrag: (Int) -> Unit) {
    val colors = LocalTransitColors.current
    Box(Modifier.fillMaxWidth().height(24.dp)
        .pointerInput(onDrag) {
            var travel = 0f
            detectVerticalDragGestures(onDragStart = { travel = 0f }, onDragEnd = {
                if (travel < -24.dp.toPx()) onDrag(-1) else if (travel > 24.dp.toPx()) onDrag(1)
            }) { change, delta ->
                change.consume()
                travel += delta
            }
        }.clickable(role = Role.Button, onClick = onClick)
        .semantics { contentDescription = if (expanded) "Collapse" else "Expand" }, contentAlignment = Alignment.Center) {
        Box(Modifier.padding(bottom = 8.dp).size(56.dp, 4.dp).clip(CircleShape).background(colors.tertiary.copy(alpha = 0.64f)))
    }
}

@Composable
internal fun NearbyPanel(
    tracks: List<Track>, rider: RiderContext, fleet: Fleet, realtime: TransitState, now: Long, focused: String?, atHome: Boolean,
    panel: Int, height: Dp, landscape: Boolean, bottom: Dp, locating: Boolean, modifier: Modifier,
    onPanel: (Int) -> Unit, onSelect: (Track) -> Unit, onLocate: () -> Unit, onEditLines: () -> Unit, onEditPlaces: () -> Unit,
    onDialog: (String) -> Unit,
) {
    val colors = LocalTransitColors.current
    val title = if (atHome) "Near Home" else "Nearby"
    val nearby = rider.rows
    val credit = !realtime.demo && credits511(tracks.services())
    var split by rememberSaveable { mutableStateOf("") }
    val spread = split.split(',').toSet()
    fun pick(row: NearbyRow) {
        if (row.routes.size == 1) onSelect(row.routes.first().track)
        else {
            split = (spread + row.id).filter(String::isNotBlank).joinToString(",")
            if (panel == 0) onPanel(1)
        }
    }
    val shown = remember(nearby, split) { nearby.flatMap { row ->
        if (row.id in spread && row.routes.size > 1) row.routes.map { NearbyRow(listOf(it), row.name, row.away) } else listOf(row)
    } }
    Column(modifier.padding(start = 8.dp, end = 8.dp, bottom = 7.dp)
        .then(if (landscape) Modifier.width(282.dp) else Modifier.fillMaxWidth())
        .height(height).clip(glassShape).background(if (panel == 2) colors.backdrop else colors.glass)
        .border(0.65.dp, colors.rim, glassShape)) {
        SheetHandle(panel != 0, onClick = { onPanel(if (panel == 0) 1 else 0) },
            onDrag = { direction -> onPanel((panel + if (direction < 0) 1 else -1).coerceIn(0, 2)) })
        if (panel == 0) {
            Box(Modifier.fillMaxWidth().weight(1f)) {
                if (nearby.isNotEmpty()) NearbyStrip(shown, fleet, now, focused, ::pick)
                else Box(Modifier.fillMaxSize().clickable(onClick = { onPanel(1) }).padding(bottom = bottom),
                    contentAlignment = Alignment.Center) {
                    PanelTitle(title, realtime, tracks.services(), now)
                }
                if (credit) DataCredit(Modifier.align(Alignment.BottomCenter).padding(bottom = 8.dp))
            }
        } else {
            Box(Modifier.fillMaxWidth().heightIn(min = 26.dp).clickable { onPanel(0) },
                contentAlignment = Alignment.Center) { PanelTitle(title, realtime, tracks.services(), now) }
            Row(Modifier.fillMaxWidth().padding(start = 15.dp, end = 15.dp, top = 12.dp, bottom = 14.dp),
                horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                PillButton("Edit Lines", Modifier.weight(1f), icon = "lines", action = onEditLines)
                PillButton("Edit Places", Modifier.weight(1f), icon = "pin", action = onEditPlaces)
            }
            LazyColumn(Modifier.weight(1f).fillMaxWidth().padding(horizontal = 15.dp)) {
                if (shown.isNotEmpty()) {
                    items(shown, key = { it.id }) { row ->
                        val index = shown.indexOf(row)
                        NearbyLine(row, fleet, now, focused, rowShape(index, shown.size), onClick = { pick(row) })
                        if (index != shown.lastIndex) Box(Modifier.fillMaxWidth().background(colors.group)) { Hairline(start = 18.dp, end = 18.dp) }
                    }
                } else {
                    item {
                        SettingsRow(if (locating) "Locating…" else "Use Current Location", "locationOutline", rowShape(0, tracks.size + 1),
                            enabled = !locating, action = onLocate)
                    }
                    items(tracks, key = { it.id }) { track ->
                        val index = tracks.indexOf(track) + 1
                        Box(Modifier.fillMaxWidth().background(colors.group)) { Hairline(start = 18.dp, end = 18.dp) }
                        Row(Modifier.fillMaxWidth().clip(rowShape(index, tracks.size + 1)).background(colors.group)
                            .clickable { onSelect(track) }.semantics { selected = focused == track.id }
                            .heightIn(min = 53.dp).padding(horizontal = 17.dp, vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Badge(track.line.label, track.color)
                            Text(track.line.title, Modifier.weight(1f), color = colors.text, fontSize = 16.sp)
                            Glyph(if (focused == track.id) "check" else "forward", colors.tertiary, Modifier.size(15.dp))
                        }
                    }
                }
                item {
                    Spacer(Modifier.height(15.dp))
                    SettingsRow("Legal Notices", "info", rowShape(0, 2)) { onDialog("Legal Notices") }
                    Box(Modifier.fillMaxWidth().background(colors.group)) { Hairline(start = 18.dp, end = 18.dp) }
                    SettingsRow("Transit Data", "signal", rowShape(1, 2), detail = dataStatus(realtime, tracks.services(), now)) { onDialog("Transit Data") }
                    if (credit) Box(Modifier.fillMaxWidth().padding(top = 6.dp), contentAlignment = Alignment.Center) { DataCredit() }
                    Spacer(Modifier.height(bottom + 12.dp))
                }
            }
        }
    }
}

/** 511's terms require this credit and its link wherever its data shows. BART has its own feed. */
internal fun credits511(services: Set<Service>) = services.any { it != Service.BART }

@Composable
internal fun DataCredit(modifier: Modifier = Modifier) {
    val colors = LocalTransitColors.current
    val links = LocalUriHandler.current
    Text("Data provided by 511.org", modifier.clip(CircleShape)
        .clickable(role = Role.Button) { links.openUri("https://www.511.org") }
        .padding(horizontal = 9.dp, vertical = 2.dp),
        color = colors.secondary, fontSize = 10.sp)
}

@Composable
private fun PanelTitle(title: String, realtime: TransitState, services: Set<Service>, now: Long) {
    val colors = LocalTransitColors.current
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(title, Modifier.semantics { heading() }, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = colors.text)
        if (!realtime.demo && services.any { it in realtime.failures || realtime.status(it, now) == AgencyStatus.STALE }) {
            Glyph("signal", colors.accentButton, Modifier.size(15.dp).semantics { contentDescription = "Transit data unavailable or delayed" })
        }
    }
}

@Composable
private fun NearbyStrip(rows: List<NearbyRow>, fleet: Fleet, now: Long, focused: String?, onPick: (NearbyRow) -> Unit) {
    val colors = LocalTransitColors.current
    Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 3.dp, top = 0.dp),
        verticalAlignment = Alignment.Top) {
        Column(Modifier.width(52.dp).padding(top = 36.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text("Inbound", color = colors.secondary, fontSize = 11.sp, fontWeight = FontWeight.Medium)
            Text("Outbound", color = colors.secondary, fontSize = 11.sp, fontWeight = FontWeight.Medium)
        }
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (row in rows) {
                val inbound = earliest(fleet, row, true, now)
                val outbound = earliest(fleet, row, false, now)
                val selected = row.routes.any { it.track.id == focused }
                Column(Modifier.widthIn(min = 61.dp).clip(RoundedCornerShape(16.dp))
                    .background(if (selected) colors.glassButton else Color.Transparent).clickable { onPick(row) }
                    .semantics {
                        this.selected = selected
                        contentDescription = "${row.routes.joinToString(" ") { it.track.line.label }}, ${row.name}, " +
                            "inbound ${eta(inbound?.time, now, true)}, outbound ${eta(outbound?.time, now, true)}"
                    }.padding(horizontal = 5.dp, vertical = 3.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                        row.routes.forEach { Badge(it.track.line.label, it.track.color, small = true) }
                    }
                    Spacer(Modifier.height(2.dp))
                    Text(eta(inbound?.time, now), color = if (inbound != null) colors.text else colors.tertiary,
                        fontSize = 12.sp, fontWeight = if (inbound != null) FontWeight.Bold else FontWeight.Normal)
                    Text(eta(outbound?.time, now), color = if (outbound != null) colors.text else colors.tertiary,
                        fontSize = 12.sp, fontWeight = if (outbound != null) FontWeight.Bold else FontWeight.Normal)
                }
            }
        }
    }
}

@Composable
private fun NearbyLine(
    row: NearbyRow, fleet: Fleet, now: Long, focused: String?, shape: RoundedCornerShape, onClick: () -> Unit,
) {
    val colors = LocalTransitColors.current
    val selected = row.routes.any { it.track.id == focused }
    Row(Modifier.fillMaxWidth().clip(shape).background(if (selected) colors.accent.copy(alpha = 0.19f) else colors.group)
        .clickable(role = Role.Button, onClick = onClick).semantics { this.selected = selected }
        .heightIn(min = 76.dp).padding(horizontal = 18.dp, vertical = 11.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.widthIn(min = 74.dp, max = 95.dp).padding(end = 11.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            for (routes in row.routes.chunked(2)) Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                routes.forEach { Badge(it.track.line.label, it.track.color, small = row.routes.size > 1) }
            }
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(row.name, color = colors.text, fontSize = 16.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            for (inbound in listOf(true, false)) {
                for ((label, times) in branches(fleet, row, inbound, now)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(label, Modifier.weight(1f), color = colors.secondary,
                            fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        val reading = buildAnnotatedString {
                            if (times.isEmpty()) append("–")
                            else {
                                withStyle(SpanStyle(fontWeight = FontWeight.Bold, color = colors.text)) {
                                    append(eta(times.first().time, now))
                                }
                                times.drop(1).take(1).forEach { append(" · ${eta(it.time, now)}") }
                            }
                        }
                        Text(reading, color = colors.secondary, fontSize = 13.sp, textAlign = TextAlign.End)
                    }
                }
            }
        }
    }
}

private fun earliest(fleet: Fleet, row: NearbyRow, inbound: Boolean, now: Long) =
    row.routes.mapNotNull { fleet.departures(it, inbound, now).firstOrNull() }.minByOrNull { it.time }

private fun branches(fleet: Fleet, row: NearbyRow, inbound: Boolean, now: Long): List<Pair<String, List<Arrival>>> {
    if (row.routes.size > 1) {
        return if (inbound) listOf("Downtown" to row.routes.flatMap { fleet.departures(it, true, now) }.sortedBy { it.time })
        else row.routes.map { it.track.line.shortDestination(false) to fleet.departures(it, false, now) }
    }
    val route = row.routes.single()
    val usual = route.track.line.shortDestination(inbound)
    val arrivals = fleet.departures(route, inbound, now)
    if (arrivals.isEmpty()) return listOf(usual to emptyList())
    return arrivals.groupBy {
        when (val destination = it.destination.ifBlank { usual }) {
            "Pittsburg/Bay Point" -> "Bay Point"
            "Dublin/Pleasanton" -> "Dublin"
            "San Jose Diridon" -> "San Jose"
            else -> destination
        }
    }.toList().sortedBy { it.first }
}

private fun eta(time: Long?, now: Long, spoken: Boolean = false): String {
    if (time == null) return if (spoken) "no departure time" else "–"
    val minutes = ((time - now) / 60_000L).coerceAtLeast(0)
    return if (minutes == 0L) (if (spoken) "less than a minute" else "<1") else if (spoken) "$minutes minutes" else "$minutes"
}

@Composable
internal fun Header(title: String) {
    val colors = LocalTransitColors.current
    Text(title, Modifier.padding(start = 19.dp, top = 13.dp, bottom = 8.dp).semantics { heading() },
        color = colors.secondary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
}

@Composable
internal fun Hairline(start: Dp = 0.dp, end: Dp = 0.dp) {
    Box(Modifier.fillMaxWidth().padding(start = start, end = end).height(0.65.dp).background(LocalTransitColors.current.divider))
}

@Composable
private fun SettingsRow(
    title: String, icon: String, shape: RoundedCornerShape, enabled: Boolean = true, detail: String? = null, action: () -> Unit,
) {
    val colors = LocalTransitColors.current
    Row(Modifier.fillMaxWidth().clip(shape).background(colors.group).clickable(enabled = enabled, onClick = action)
        .heightIn(min = 49.dp).padding(horizontal = 16.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(11.dp)) {
        Glyph(icon, colors.accent, Modifier.size(20.dp))
        Text(title, Modifier.weight(1f), color = colors.text, fontSize = 15.sp)
        if (detail != null) Text(detail, color = colors.secondary, fontSize = 12.sp, maxLines = 1)
        Glyph("forward", colors.tertiary, Modifier.size(13.dp))
    }
}

internal fun rowShape(index: Int, size: Int) = RoundedCornerShape(
    topStart = if (index == 0) 24.dp else 0.dp, topEnd = if (index == 0) 24.dp else 0.dp,
    bottomStart = if (index == size - 1) 24.dp else 0.dp, bottomEnd = if (index == size - 1) 24.dp else 0.dp,
)

internal fun dataStatus(state: TransitState, services: Set<Service>, now: Long, detailed: Boolean = false): String {
    if (state.demo) return if (detailed) "Demo mode. Vehicles are simulated." else "Demo"
    val names = mapOf(Service.MUNI to "Muni", Service.BART to "BART", Service.CALTRAIN to "Caltrain")
    if (detailed) return services.joinToString("\n") { service ->
        val status = when {
            state.failures[service] == FeedFailure.RATE_LIMITED -> "Rate limited"
            state.status(service, now) == AgencyStatus.FRESH -> "Live"
            state.status(service, now) == AgencyStatus.STALE -> "Delayed"
            service !in state.failures -> "Waiting for data"
            else -> "Unavailable"
        }
        "${names.getValue(service)}: $status"
    }
    if (services.any { it in state.failures }) return "Unavailable"
    if (services.any { state.status(it, now) == AgencyStatus.STALE }) return "Delayed"
    return state.updates.filterKeys { it in services }.values.maxOrNull()?.let { "Updated ${DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(it))}" }
        ?: "Waiting"
}

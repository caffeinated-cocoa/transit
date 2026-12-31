package com.local.transitsf

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.view.accessibility.AccessibilityManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.fadeOut
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.local.transitsf.data.FileBudgetStorage
import com.local.transitsf.data.TransitRepository
import com.local.transitsf.data.TransitState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.withContext
import java.io.File

private enum class Page { INTRO, CHOOSER, LOCATION, PLACES, DASHBOARD, EDIT_LINES }
private val emptyFleet = Fleet()
private val emptyRider = RiderContext(emptyList(), null)
private val demoPlaces = listOf(
    Place("demo-home", "Home", "home", "Alamo Square", Geo(37.7764, -122.4346), "home"),
    Place("demo-work", "Work", "work", "Ferry Building", Geo(37.7955, -122.3937), "work"),
)

@Composable
internal fun TransitApp(data: MapData, prefs: Preferences, preview: Preview, dark: Boolean) {
    val context = LocalContext.current
    // A missing 511 token is a deliberate offline demo, not a failed live request.
    val demo = preview.demo || BuildConfig.TRANSIT_511_KEY.isBlank()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val reduceMotion = remember {
        context.getSystemService(AccessibilityManager::class.java)?.isTouchExplorationEnabled == true ||
            !android.animation.ValueAnimator.areAnimatorsEnabled()
    }
    var page by rememberSaveable {
        mutableStateOf(when {
            preview.demo -> when (preview.screen) {
                "intro" -> if (reduceMotion) Page.CHOOSER else Page.INTRO
                "chooser", "lines" -> Page.CHOOSER
                "location" -> Page.LOCATION
                "places" -> Page.PLACES
                else -> Page.DASHBOARD
            }
            prefs.welcomed && prefs.selection.isNotEmpty() -> Page.DASHBOARD
            prefs.selection.isNotEmpty() || reduceMotion -> Page.CHOOSER
            else -> Page.INTRO
        })
    }
    var selected by remember { mutableStateOf(if (preview.demo) preview.lines else prefs.selection) }
    var places by remember { mutableStateOf(if (preview.demo) demoPlaces else prefs.places) }
    fun savePlaces(next: List<Place>) { places = next; prefs.savePlaces(next) }
    var seenTip by rememberSaveable { mutableStateOf(prefs.seenTip || preview.demo) }
    var opened by remember { mutableStateOf(false) }
    var introduced by remember { mutableStateOf(false) }
    var focused by rememberSaveable { mutableStateOf(preview.selected) }
    var editPlaces by rememberSaveable { mutableStateOf(false) }
    var current by remember { mutableStateOf<Geo?>(null) }
    var locating by remember { mutableStateOf(false) }
    var locationError by remember { mutableStateOf<String?>(null) }
    var requestPurpose by remember { mutableStateOf<Page?>(null) }
    var locationRequest by remember { mutableIntStateOf(0) }
    var move by remember { mutableStateOf<CameraMove?>(null) }
    var serial by remember { mutableIntStateOf(0) }
    fun camera(target: CameraTarget) { move = CameraMove(++serial, target) }
    val location = remember { DeviceLocation(context.applicationContext) { current = it } }
    val permissions = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { result ->
        val permitted = result.values.any { it }
        if (permitted) location.start()
        if (requestPurpose == Page.LOCATION) page = Page.PLACES
        if (requestPurpose == Page.DASHBOARD && !permitted) {
            locating = false
            locationError = "denied"
        }
        requestPurpose = null
    }
    fun locate() {
        if (preview.demo) {
            if (preview.origin != null) camera(CameraTarget.RIDER) else camera(CameraTarget.CITY)
            return
        }
        if (current != null) { camera(CameraTarget.RIDER); return }
        locating = true
        locationRequest++
        if (location.permitted) location.start()
        else {
            requestPurpose = Page.DASHBOARD
            permissions.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
        }
    }
    LaunchedEffect(current, locating) {
        if (current != null && locating) { locating = false; camera(CameraTarget.RIDER) }
    }
    LaunchedEffect(locationRequest) {
        if (locationRequest == 0) return@LaunchedEffect
        delay(15_000)
        if (locating && current == null && requestPurpose == null) {
            locating = false
            locationError = "unavailable"
        }
    }
    DisposableEffect(lifecycle, location, preview.demo) {
        val observer = object : DefaultLifecycleObserver {
            override fun onResume(owner: LifecycleOwner) { if (!preview.demo) location.start() }
            override fun onPause(owner: LifecycleOwner) { location.stop() }
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer); location.stop() }
    }

    val tracks = remember(data, selected) { data.shown(selected) }
    val services = remember(tracks, page) { if (page == Page.DASHBOARD || page == Page.EDIT_LINES) tracks.services() else emptySet() }
    val updates = remember(demo) { MutableStateFlow(TransitState(demo = demo)) }
    val repository = remember(data, demo) {
        TransitRepository(BuildConfig.TRANSIT_511_KEY, demo, data.metadata,
            FileBudgetStorage(File(context.filesDir, "511-budget.json"))) { updates.value = it }
    }
    DisposableEffect(lifecycle, repository, services) {
        val observer = object : DefaultLifecycleObserver {
            override fun onResume(owner: LifecycleOwner) { repository.start(services) }
            override fun onPause(owner: LifecycleOwner) { repository.stop() }
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer); repository.stop() }
    }
    val realtime by updates.collectAsState()
    val demoStarted = remember { System.currentTimeMillis() }
    var fleet by remember { mutableStateOf(emptyFleet) }
    LaunchedEffect(tracks, realtime) {
        val previous = fleet
        fleet = withContext(Dispatchers.Default) { Fleet(tracks, realtime, demo, preview.animated || (!preview.demo && !reduceMotion), demoStarted, previous) }
    }
    val actualLocation = if (preview.demo) preview.origin else current
    val home = places.firstOrNull { it.kind == "home" }?.geo
    val origin = actualLocation ?: home
    val rider = remember(tracks, origin) { RiderContext(tracks, origin) }
    val focus = tracks.firstOrNull { it.id == focused || (focused == "BART" && it.line.mode == "bart") }
    fun selectLine(id: String?, frame: Boolean) {
        focused = id
        if (id != null) {
            seenTip = true
            prefs.markTip()
            if (frame) camera(CameraTarget.LINE)
        }
    }
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) {
        while (true) {
            now = System.currentTimeMillis()
            delay(15_000)
        }
    }
    val terrain = remember(data) { MapTerrain(data) }
    val colors = LocalTransitColors.current
    when (page) {
        Page.INTRO, Page.CHOOSER, Page.EDIT_LINES -> Box(Modifier.fillMaxSize()) {
            val editing = page == Page.EDIT_LINES
            if (page != Page.INTRO) {
                BackHandler(editing) { page = Page.DASHBOARD }
                LineChooser(data, terrain, dark, initial = selected, editing = editing, demo = preview.demo,
                    arrives = introduced,
                    onCancel = { page = Page.DASHBOARD }, onDone = { picked ->
                        selected = picked
                        prefs.select(picked)
                        if (focus?.id !in data.shown(picked).map { it.id }) focused = null
                        move = null
                        page = if (editing || prefs.welcomed) Page.DASHBOARD else Page.LOCATION
                    })
            }
            // Fades away over the chooser, whose sheet rises beneath it.
            AnimatedVisibility(page == Page.INTRO, enter = EnterTransition.None, exit = fadeOut(tween(600))) {
                Box(Modifier.fillMaxSize().background(colors.backdrop)) {
                    val next = { introduced = true; page = Page.CHOOSER; opened = true }
                    MapSurface(data, terrain, emptyList(), emptyList(), dark, insets = MapInsets(0f, 0f),
                        opening = (Pace.first.total * 1000).toLong(), onSkipOpening = next)
                    StatusShade(Modifier.fillMaxWidth().align(Alignment.TopCenter))
                }
            }
        }
        Page.LOCATION -> {
            BackHandler { page = Page.CHOOSER }
            SetupPage("location", "See What’s Nearby", "Transit SF uses your location to show nearby stops and the next buses and trains.",
                "Your location stays on your phone.", onBack = { page = Page.CHOOSER }, actions = {
                    PillButton("Continue", Modifier.fillMaxWidth(), primary = true) {
                        if (preview.demo || location.permitted) page = Page.PLACES
                        else {
                            requestPurpose = Page.LOCATION
                            permissions.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
                        }
                    }
                    PillButton("Set Up Later", Modifier.fillMaxWidth()) { page = Page.PLACES }
                })
        }
        Page.PLACES -> {
            BackHandler { page = Page.LOCATION }
            PlacesPage(data, terrain, dark, places, origin, preview.demo, setup = true, onBack = { page = Page.LOCATION },
                onChange = ::savePlaces, onDone = {
                    prefs.finishWelcome()
                    page = if (selected.isEmpty()) Page.CHOOSER else Page.DASHBOARD
                })
        }
        Page.DASHBOARD -> {
            val opening = if (opened || (preview.demo && !preview.opening)) 0L else 850L
            LaunchedEffect(Unit) { delay(900); opened = true }
            LaunchedEffect(Unit) {
                if (preview.demo && focus != null) camera(CameraTarget.LINE)
            }
            Box(Modifier.fillMaxSize()) {
                Dashboard(data, terrain, tracks, places, rider, fleet, realtime, dark, preview, demo, now, focus, actualLocation,
                    move, opening, locating, seenTip, onLocate = ::locate,
                    onCloseTip = { seenTip = true; prefs.markTip() },
                    onSelect = ::selectLine, onEditLines = { page = Page.EDIT_LINES },
                    onEditPlaces = { editPlaces = true })
                if (editPlaces) {
                    PlacesPage(data, terrain, dark, places, origin, preview.demo, setup = false, onBack = { editPlaces = false },
                        onChange = ::savePlaces, onDone = { editPlaces = false })
                }
            }
        }
    }
    locationError?.let { error ->
        AlertDialog(onDismissRequest = { locationError = null },
            title = { Text(if (error == "denied") "Location Access Is Off" else "Location Not Available") },
            text = { Text(if (error == "denied") "To see what’s nearby, allow location access in Settings."
                else "Your location couldn’t be determined, or it’s outside San Francisco.") },
            confirmButton = {
                TextButton(onClick = {
                    locationError = null
                    if (error == "denied") context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}")))
                }) { Text(if (error == "denied") "Settings" else "OK") }
            },
            dismissButton = if (error == "denied") ({ TextButton(onClick = { locationError = null }) { Text("Cancel") } }) else null)
    }
}

@Composable
internal fun MapSurface(
    data: MapData, terrain: MapTerrain, tracks: List<Track>, places: List<Place>, dark: Boolean,
    modifier: Modifier = Modifier, rider: RiderContext = emptyRider, fleet: Fleet = emptyFleet,
    location: Geo? = null, pin: Art? = null, focused: Track? = null, insets: MapInsets, glass: MapGlass? = null, move: CameraMove? = null,
    opening: Long = 0L, onSkipOpening: (() -> Unit)? = null, onPoint: ((Art) -> Unit)? = null,
    onSelect: (String?) -> Unit = {},
) {
    val stop = remember(rider, focused) { rider.riderStop(focused) }
    val quiet = if (focused == null) rider.quiet else emptySet()
    val layout by produceState<TrackLayout?>(null, tracks, quiet, focused?.id) {
        value = withContext(Dispatchers.Default) { TrackLayout(data, tracks, quiet, focused?.id) }
    }
    val artwork by produceState<MapArtwork?>(null, layout, places, stop, dark) {
        val plan = layout ?: return@produceState
        value = withContext(Dispatchers.Default) { MapArtwork(data, terrain, plan, places, stop, dark) }
    }
    val point = remember(location, pin) { pin ?: location?.let(data.projection::point) }
    val focusPoint = remember(rider.origin) { rider.origin?.let(data.projection::point) }
    val visibleArtwork = artwork
    val framedMove = move?.takeIf {
        visibleArtwork != null && visibleArtwork.layout.tracks === tracks &&
            visibleArtwork.layout.focused == focused?.id && visibleArtwork.riderStop == stop
    }
    AndroidView(factory = ::TransitMapView, modifier = modifier.fillMaxSize(), update = {
        it.show(visibleArtwork, fleet, rider, point, focusPoint, insets, glass, framedMove, opening, onSkipOpening, onPoint, onSelect)
    })
}

@Composable
private fun Dashboard(
    data: MapData, terrain: MapTerrain, tracks: List<Track>, places: List<Place>, rider: RiderContext,
    fleet: Fleet, realtime: TransitState, dark: Boolean, preview: Preview, demo: Boolean, now: Long,
    focused: Track?, location: Geo?, move: CameraMove?, opening: Long, locating: Boolean, seenTip: Boolean,
    onLocate: () -> Unit, onCloseTip: () -> Unit, onSelect: (String?, Boolean) -> Unit,
    onEditLines: () -> Unit, onEditPlaces: () -> Unit,
) {
    val density = LocalDensity.current
    val colors = LocalTransitColors.current
    val top = with(density) { WindowInsets.statusBars.getTop(this).toDp() }
    val bottom = with(density) { WindowInsets.navigationBars.getBottom(this).toDp() }
    var panel by rememberSaveable { mutableIntStateOf(when (preview.panel) { "nearby", "medium" -> 1; "large" -> 2; else -> 0 }) }
    var dialog by remember { mutableStateOf<String?>(null) }
    BackHandler(panel > 0 || focused != null) {
        if (focused != null) onSelect(null, false) else panel = 0
    }
    BoxWithConstraints(Modifier.fillMaxSize().background(colors.backdrop)) {
        val landscape = maxWidth > 600.dp && maxWidth > maxHeight * 1.3f
        val leading = if (landscape) 294.dp else 0.dp
        val resting = (117.dp + bottom).coerceAtMost(maxHeight * 0.43f)
        val expanded = if (landscape) maxHeight - top - bottom - 18.dp else maxHeight * 0.52f
        val full = maxHeight - top - 8.dp
        val sheetHeight by animateDpAsState(when (panel) { 0 -> resting; 1 -> expanded; else -> full },
            animationSpec = tween(420), label = "Nearby height")
        val reserved = if (landscape) 0.dp else if (panel == 0) resting else expanded
        val mapTop = top + if (focused != null) 48.dp else 3.dp
        MapSurface(data, terrain, tracks, places, dark, rider = rider, fleet = fleet, location = location, focused = focused,
            insets = MapInsets(mapTop.value, reserved.value, leading.value),
            glass = if (panel < 2) MapGlass(sheetHeight.value, if (landscape) 282f else null) else null,
            move = move, opening = opening,
            onSelect = { id -> onSelect(if (id == focused?.id) null else id, false) })
        StatusShade(Modifier.fillMaxWidth().align(Alignment.TopCenter))
        if (focused != null) {
            Row(Modifier.align(Alignment.TopCenter).padding(top = top + 7.dp, start = leading, end = 9.dp)
                .clip(CircleShape).background(colors.glass).border(0.7.dp, colors.rim, CircleShape)
                .padding(start = 7.dp, end = 5.dp, top = 3.dp, bottom = 3.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Badge(focused.line.label, focused.color)
                if (focused.line.title != focused.line.label) Text(focused.line.title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                    color = colors.text, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                RoundButton("close", "Show All Lines", size = 36.dp) { onSelect(null, false) }
            }
        } else if (!seenTip) {
            Row(Modifier.align(Alignment.TopCenter).padding(start = leading + 14.dp, end = 14.dp, top = top + if (demo) 38.dp else 7.dp)
                .clip(glassShape).background(colors.glass).border(0.65.dp, colors.rim, glassShape)
                .padding(12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Glyph("info", colors.accent, Modifier.size(24.dp))
                Column(Modifier.weight(1f)) {
                    Text("Focus on a Line", fontWeight = FontWeight.Bold, color = colors.text, fontSize = 14.sp)
                    Text("Tap a line on the map or in Nearby to see when it’s coming.", color = colors.secondary, fontSize = 13.sp)
                }
                RoundButton("close", "Close", size = 35.dp, action = onCloseTip)
            }
        }
        if (demo) {
            Text("Demo", Modifier.align(Alignment.TopStart).padding(top = top + 11.dp, start = leading + 13.dp)
                .clip(CircleShape).background(colors.glass).padding(horizontal = 8.dp, vertical = 4.dp),
                color = colors.secondary, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
        }
        if (!demo && credits511(tracks.services()) && (panel == 0 || landscape)) {
            DataCredit(Modifier.align(Alignment.BottomStart).padding(start = leading + 17.dp,
                bottom = if (landscape) bottom + 13.dp else sheetHeight + 10.dp))
        }
        if (panel < 2 || landscape) RoundButton(if (location != null) "location" else "locationOutline",
            "Current Location", Modifier.align(Alignment.BottomEnd).padding(end = 17.dp,
                bottom = if (landscape) bottom + 13.dp else sheetHeight + 10.dp), action = onLocate)
        NearbyPanel(tracks, rider, fleet, realtime, now, focused?.id, location == null && rider.origin != null,
            panel = panel, height = sheetHeight, landscape = landscape, bottom = bottom, locating = locating,
            modifier = Modifier.align(if (landscape) Alignment.BottomStart else Alignment.BottomCenter),
            onPanel = { panel = if (landscape) it.coerceAtMost(1) else it },
            onSelect = { track ->
                if (panel == 2) panel = 1
                onSelect(if (track.id == focused?.id) null else track.id, true)
            },
            onLocate = onLocate, onEditLines = onEditLines, onEditPlaces = onEditPlaces,
            onDialog = { dialog = it })
    }
    val context = LocalContext.current
    dialog?.let {
        val details = if (it == "Transit Data") dataStatus(realtime, tracks.services(), now, detailed = true)
            else remember { context.assets.open("Notices.txt").bufferedReader().use { file -> file.readText() } }
        AlertDialog(onDismissRequest = { dialog = null }, title = { Text(it) },
            text = { Text(details, Modifier.verticalScroll(rememberScrollState())) },
            confirmButton = { TextButton(onClick = { dialog = null }) { Text("OK") } })
    }
}

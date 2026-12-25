package com.local.transitsf

import android.content.Context
import android.content.Intent
import android.location.Address
import android.location.Geocoder
import android.os.Build
import android.provider.ContactsContract.CommonDataKinds.StructuredPostal
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.util.Locale
import java.util.UUID
import kotlin.coroutines.resume

@Composable
internal fun SetupPage(
    icon: String, title: String, explanation: String, privacy: String, onBack: () -> Unit,
    content: @Composable () -> Unit = {}, actions: @Composable () -> Unit,
) {
    val colors = LocalTransitColors.current
    Column(Modifier.fillMaxSize().background(colors.backdrop).statusBarsPadding().navigationBarsPadding()) {
        RoundButton("back", "Back", Modifier.padding(start = 16.dp, top = 10.dp), action = onBack)
        Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState())
            .padding(start = 23.dp, end = 23.dp, top = 43.dp, bottom = 20.dp)) {
            Glyph(icon, colors.accent, Modifier.size(63.dp))
            Spacer(Modifier.height(13.dp))
            Text(title, Modifier.semantics { heading() }, color = colors.text,
                fontWeight = FontWeight.Bold, fontSize = 33.sp, lineHeight = 39.sp)
            Spacer(Modifier.height(12.dp))
            Text(explanation, color = colors.secondary, fontSize = 17.sp, lineHeight = 23.sp)
            Spacer(Modifier.height(41.dp))
            content()
        }
        Column(Modifier.fillMaxWidth().padding(start = 27.dp, end = 27.dp, bottom = 15.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
            Row(Modifier.padding(bottom = 4.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(11.dp)) {
                Glyph("info", colors.accent, Modifier.size(24.dp))
                Text(privacy, color = colors.secondary, fontSize = 12.sp, lineHeight = 16.sp)
            }
            actions()
        }
    }
}

private data class PlaceDraft(val kind: String, val existing: Place? = null, val contactName: String = "", val address: String = "")
private data class AddressResult(val title: String, val address: String, val geo: Geo)

@Composable
internal fun PlacesPage(
    data: MapData, terrain: MapTerrain, dark: Boolean, places: List<Place>, origin: Geo?, demo: Boolean, setup: Boolean,
    onBack: () -> Unit, onChange: (List<Place>) -> Unit, onDone: () -> Unit,
) {
    val colors = LocalTransitColors.current
    val context = LocalContext.current
    var draft by remember { mutableStateOf<PlaceDraft?>(null) }
    var contactsError by remember { mutableStateOf(false) }
    val contacts = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val uri = result.data?.data ?: return@rememberLauncherForActivityResult
        val fields = arrayOf(StructuredPostal.DISPLAY_NAME, StructuredPostal.FORMATTED_ADDRESS)
        val contact = runCatching {
            context.contentResolver.query(uri, fields, null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0).orEmpty() to cursor.getString(1).orEmpty() else null
            }
        }.getOrNull()
        if (contact != null) draft = PlaceDraft("other", contactName = contact.first, address = contact.second)
        else contactsError = true
    }
    val editor = draft
    BackHandler { if (editor != null) draft = null else onBack() }
    if (editor != null) {
        EditPlace(data, terrain, dark, editor, origin, demo, onBack = { draft = null }, onSave = { place ->
            val previous = editor.existing
            val changed = places.filterNot { it.id == place.id || place.kind != "other" && it.kind == place.kind }
            onChange(if (previous == null || place.kind != "other") changed + place else places.map { if (it.id == previous.id) place else it })
            draft = null
        }, onRemove = editor.existing?.let { existing ->
            { onChange(places.filterNot { it.id == existing.id }); draft = null }
        })
        return
    }

    @Composable
    fun rows() {
        val home = places.firstOrNull { it.kind == "home" }
        val work = places.firstOrNull { it.kind == "work" }
        val other = places.filter { it.kind == "other" }
        Column(Modifier.fillMaxWidth().clip(glassShape).background(colors.card)) {
            PlaceRow("Home", "home", home?.address, if (home == null) "Add" else "Edit") { draft = PlaceDraft("home", home) }
            Hairline(start = 57.dp, end = 19.dp)
            PlaceRow("Work", "work", work?.address, if (work == null) "Add" else "Edit") { draft = PlaceDraft("work", work) }
            Hairline(start = 57.dp, end = 19.dp)
            for (place in other) {
                PlaceRow(place.name, place.icon, place.address, "Edit") { draft = PlaceDraft("other", place) }
                Hairline(start = 57.dp, end = 19.dp)
            }
            PlaceRow("Add Place", "plus", accentTitle = true) { draft = PlaceDraft("other") }
            Hairline(start = 57.dp, end = 19.dp)
            PlaceRow("Add from Contacts…", "contact", accentTitle = true) {
                if (demo) draft = PlaceDraft("other")
                else runCatching { contacts.launch(Intent(Intent.ACTION_PICK, StructuredPostal.CONTENT_URI)) }
                    .onFailure { contactsError = true }
            }
        }
    }
    val privacy = "Addresses use your device’s address search. Your places are stored only on your phone."
    if (setup) {
        SetupPage("pin", "Add Places", "See home, work, and the places you visit most on your map.", privacy,
            onBack = onBack, content = { rows() }, actions = {
                PillButton("Continue", Modifier.fillMaxWidth(), primary = true, enabled = places.isNotEmpty(), action = onDone)
                PillButton("Set Up Later", Modifier.fillMaxWidth(), action = onDone)
            })
    } else {
        Column(Modifier.fillMaxSize().background(colors.backdrop).statusBarsPadding().navigationBarsPadding()) {
            EditorHeader("Edit Places", onBack = onBack, onSave = onDone, saveLabel = "Done")
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 17.dp, vertical = 17.dp)) {
                rows()
                Text(privacy, Modifier.padding(horizontal = 14.dp, vertical = 16.dp), color = colors.secondary,
                    fontSize = 13.sp, lineHeight = 18.sp)
            }
        }
    }
    if (contactsError) AlertDialog(onDismissRequest = { contactsError = false }, title = { Text("Address Not Available") },
        text = { Text("Choose a contact with a street address, or search for a place.") },
        confirmButton = { TextButton(onClick = { contactsError = false }) { Text("OK") } })
}

@Composable
private fun PlaceRow(
    title: String, icon: String, subtitle: String? = null, actionName: String? = null,
    accentTitle: Boolean = false, onClick: () -> Unit,
) {
    val colors = LocalTransitColors.current
    Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick)
        .heightIn(min = 52.dp).padding(horizontal = 17.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(15.dp)) {
        Glyph(icon, colors.accent, Modifier.size(25.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = if (accentTitle) colors.accentButton else colors.text, fontSize = 16.sp)
            if (!subtitle.isNullOrBlank()) Text(subtitle, color = colors.secondary, fontSize = 13.sp,
                maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        if (actionName != null) Text(actionName, color = colors.accentButton, fontSize = 15.sp)
    }
}

@Composable
private fun EditPlace(
    data: MapData, terrain: MapTerrain, dark: Boolean, draft: PlaceDraft, origin: Geo?, demo: Boolean,
    onBack: () -> Unit, onSave: (Place) -> Unit, onRemove: (() -> Unit)?,
) {
    val context = LocalContext.current
    val colors = LocalTransitColors.current
    val focus = LocalFocusManager.current
    val fixed = when (draft.kind) { "home" -> "Home"; "work" -> "Work"; else -> null }
    var title by rememberSaveable { mutableStateOf(fixed ?: draft.existing?.name ?: draft.contactName) }
    var query by rememberSaveable { mutableStateOf(draft.existing?.address ?: draft.address) }
    var icon by rememberSaveable { mutableStateOf(draft.existing?.icon ?: if (fixed == null) "pin" else draft.kind) }
    var selected by remember { mutableStateOf(draft.existing?.let { AddressResult(it.name, it.address, it.geo) }) }
    var choosingPin by rememberSaveable { mutableStateOf(false) }
    var pin by remember { mutableStateOf<Art?>(null) }
    var deleting by remember { mutableStateOf(false) }
    var found by remember { mutableStateOf(emptyList<AddressResult>()) }
    var searching by remember { mutableStateOf(false) }
    fun back() { if (choosingPin) choosingPin = false else onBack() }
    BackHandler { back() }
    LaunchedEffect(query, selected, choosingPin) {
        if (query.trim().length < 2 || selected != null || choosingPin) {
            found = emptyList()
            searching = false
            return@LaunchedEffect
        }
        found = emptyList()
        searching = true
        delay(400)
        val nearby = withContext(Dispatchers.Default) { bundledMatches(data, query, origin) }
        found = nearby
        if (!demo) {
            val geocoded = withTimeoutOrNull(4_000L) { deviceAddresses(context, query) }.orEmpty()
            found = (geocoded + nearby).distinctBy { it.address.lowercase() }.take(8)
        }
        searching = false
    }
    fun choose(address: AddressResult) {
        selected = address
        query = address.address
        if (title.isBlank()) title = address.title
        focus.clearFocus()
    }
    if (choosingPin) {
        Box(Modifier.fillMaxSize().background(colors.backdrop)) {
            MapSurface(data, terrain, emptyList(), emptyList(), dark, pin = pin, insets = MapInsets(62f, 78f), onPoint = { pin = it })
            StatusShade(Modifier.fillMaxWidth().align(Alignment.TopCenter))
            Column(Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 9.dp)) {
                Box(Modifier.fillMaxWidth().clip(glassShape).background(colors.glass)) {
                    EditorHeader("Set Map Pin", onBack = ::back, onSave = {
                        val point = pin ?: return@EditorHeader
                        val geo = data.projection.coordinate(point)
                        if (inSanFrancisco(geo)) {
                            choose(AddressResult("Map Pin", "Map Pin", geo))
                            choosingPin = false
                        }
                    }, enabled = pin?.let { inSanFrancisco(data.projection.coordinate(it)) } == true)
                }
            }
            Text("Tap the map to place a pin.", Modifier.align(Alignment.BottomCenter).navigationBarsPadding()
                .padding(16.dp).clip(CircleShape).background(colors.glass).padding(horizontal = 14.dp, vertical = 9.dp),
                color = colors.text, fontSize = 14.sp)
        }
        return
    }
    Column(Modifier.fillMaxSize().background(colors.backdrop).statusBarsPadding().navigationBarsPadding().imePadding()) {
        EditorHeader(if (fixed != null) (if (draft.existing == null) "Add $fixed" else "Edit $fixed")
            else if (draft.existing == null) "Add Place" else "Edit Place",
            onBack = ::back, enabled = selected != null && title.isNotBlank(), onSave = {
                val address = selected ?: return@EditorHeader
                onSave(Place(draft.existing?.id ?: UUID.randomUUID().toString(), title.trim(), draft.kind, address.address, address.geo, icon))
            })
        if (fixed == null) OutlinedTextField(title, { title = it }, Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 6.dp),
            label = { Text("Name") }, singleLine = true, shape = glassShape,
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words))
        SearchField(query, "Search Address", { query = it; selected = null },
            Modifier.padding(horizontal = 18.dp, vertical = 9.dp), onSearch = { focus.clearFocus() })
        LazyColumn(Modifier.weight(1f).fillMaxWidth(), contentPadding = PaddingValues(horizontal = 18.dp, vertical = 4.dp)) {
            if (selected == null) {
                if (searching) item { Text("Searching…", Modifier.padding(14.dp), color = colors.secondary, fontSize = 14.sp) }
                if (query.length > 2 && !searching && found.isEmpty()) item {
                    Text("No Addresses Found", Modifier.padding(14.dp), color = colors.secondary, fontSize = 14.sp)
                }
                items(found, key = { it.address }) { address ->
                    val index = found.indexOf(address)
                    Box(Modifier.clip(rowShape(index, found.size)).background(colors.card)) {
                        PlaceRow(address.title, "pin", address.address.takeIf { it != address.title }) { choose(address) }
                    }
                    if (index != found.lastIndex) Hairline(start = 57.dp, end = 19.dp)
                }
            } else item {
                Text("Address Selected", Modifier.padding(horizontal = 13.dp, vertical = 8.dp), color = colors.secondary, fontSize = 13.sp)
            }
            if (fixed == null && selected != null) item {
                Header("Icon")
                Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(vertical = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    for ((symbol, label) in placeIcons) {
                        val active = symbol == icon
                        Box(Modifier.size(43.dp).clip(CircleShape).background(if (active) colors.accentButton else colors.group)
                            .clickable(role = Role.RadioButton) { icon = symbol }
                            .semantics { this.selected = active; contentDescription = label }, contentAlignment = Alignment.Center) {
                            Glyph(symbol, if (active) Color.White else colors.secondary, Modifier.size(22.dp))
                        }
                    }
                }
            }
            item {
                Spacer(Modifier.height(13.dp))
                PillButton("Choose on Map", Modifier.fillMaxWidth(), icon = "pin") {
                    focus.clearFocus()
                    pin = selected?.geo?.let(data.projection::point)
                    choosingPin = true
                }
            }
            if (onRemove != null) item {
                Spacer(Modifier.height(14.dp))
                TextButton(onClick = { deleting = true }, modifier = Modifier.fillMaxWidth()) {
                    Text("Remove Place", color = colors.accentButton)
                }
            }
        }
    }
    if (deleting) AlertDialog(onDismissRequest = { deleting = false }, title = { Text("Remove ${fixed ?: "Place"}?") },
        confirmButton = { TextButton(onClick = { deleting = false; onRemove?.invoke() }) { Text("Remove") } },
        dismissButton = { TextButton(onClick = { deleting = false }) { Text("Cancel") } })
}

@Composable
private fun EditorHeader(title: String, onBack: () -> Unit, onSave: () -> Unit, enabled: Boolean = true, saveLabel: String = "Save") {
    val colors = LocalTransitColors.current
    Box(Modifier.fillMaxWidth().heightIn(min = 59.dp).padding(horizontal = 13.dp, vertical = 5.dp)) {
        RoundButton("back", "Back", Modifier.align(Alignment.CenterStart), size = 43.dp, action = onBack)
        Text(title, Modifier.align(Alignment.Center).padding(horizontal = 49.dp).semantics { heading() }, color = colors.text,
            fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        RoundButton("check", saveLabel, Modifier.align(Alignment.CenterEnd), size = 43.dp,
            primary = true, enabled = enabled, action = onSave)
    }
}

private fun bundledMatches(data: MapData, rawQuery: String, origin: Geo?): List<AddressResult> {
    val needle = stationKey(rawQuery)
    if (needle.length < 2) return emptyList()
    val matches = data.tracks.asSequence().flatMap { it.directions.asSequence() }.flatMap { it.stops.asSequence() }
        .filter { inSanFrancisco(it.location) }.map { stop -> AddressResult(stopName(stop.name), stopName(stop.name), stop.location) }
    val landmarks = data.landmarks.asSequence().filter { it.spots.isNotEmpty() }.map {
        AddressResult(it.name.replace('\n', ' '), it.name.replace('\n', ' '), data.projection.coordinate(it.spots.first()))
    }
    val examples = sequenceOf(
        AddressResult("Ferry Building", "1 Ferry Building, San Francisco", Geo(37.7955, -122.3937)),
        AddressResult("One Market", "1 Market St, San Francisco", Geo(37.7938, -122.3952)),
        AddressResult("City Hall", "1 Dr Carlton B Goodlett Pl, San Francisco", Geo(37.7792, -122.4193)),
        AddressResult("Oracle Park", "24 Willie Mays Plaza, San Francisco", Geo(37.7786, -122.3893)),
    )
    return (examples + matches + landmarks).filter {
        stationKey(it.title).contains(needle) || stationKey(it.address).contains(needle)
    }.distinctBy { stationKey(it.title) }.sortedWith(compareBy(
        { !stationKey(it.title).startsWith(needle) }, { origin?.metres(it.geo) ?: 0.0 }, { it.title }
    )).take(7).toList()
}

private suspend fun deviceAddresses(context: Context, query: String): List<AddressResult> {
    if (!Geocoder.isPresent()) return emptyList()
    val geocoder = Geocoder(context, Locale.US)
    val search = streetAddress(query) + if ("san francisco" in query.lowercase()) "" else ", San Francisco, CA"
    val addresses = if (Build.VERSION.SDK_INT >= 33) suspendCancellableCoroutine { continuation ->
        runCatching {
            geocoder.getFromLocationName(search, 6, 37.695, -122.525, 37.84, -122.355, object : Geocoder.GeocodeListener {
                override fun onGeocode(addresses: MutableList<Address>) { if (continuation.isActive) continuation.resume(addresses) }
                override fun onError(errorMessage: String?) { if (continuation.isActive) continuation.resume(emptyList()) }
            })
        }.onFailure { if (continuation.isActive) continuation.resume(emptyList()) }
    } else withContext(Dispatchers.IO) {
        @Suppress("DEPRECATION")
        runCatching { geocoder.getFromLocationName(search, 6, 37.695, -122.525, 37.84, -122.355).orEmpty() }.getOrDefault(emptyList())
    }
    return addresses.mapNotNull { address ->
        if (!address.hasLatitude() || !address.hasLongitude()) return@mapNotNull null
        val geo = Geo(address.latitude, address.longitude)
        if (!inSanFrancisco(geo)) return@mapNotNull null
        val street = listOfNotNull(address.subThoroughfare, address.thoroughfare).joinToString(" ")
        val title = street.ifBlank { address.featureName ?: return@mapNotNull null }
        AddressResult(title, address.getAddressLine(0) ?: title, geo)
    }
}

private val apartment = Regex("""(?i)[, ]+(?:(?:apt|apartment|unit|suite|ste|floor|fl)\b\.? *#?\w+|# *\w+|san francisco\b).*$""")
private fun streetAddress(value: String) = value.trim().replace(apartment, "")

private val placeIcons = listOf("pin" to "Pin", "heart" to "Heart", "star" to "Star", "food" to "Food", "coffee" to "Coffee",
    "gym" to "Gym", "school" to "School", "friends" to "Friends", "shopping" to "Shopping", "health" to "Health")

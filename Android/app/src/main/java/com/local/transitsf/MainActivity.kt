package com.local.transitsf

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.core.view.WindowCompat
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        if (Build.VERSION.SDK_INT >= 29) window.isNavigationBarContrastEnforced = false
        val preview = Preview(intent)
        setContent {
            val dark = preview.dark ?: isSystemInDarkTheme()
            LaunchedEffect(dark) {
                WindowCompat.getInsetsController(window, window.decorView).apply {
                    isAppearanceLightStatusBars = !dark
                    isAppearanceLightNavigationBars = !dark
                }
            }
            TransitTheme(dark) {
                val loaded by produceState<Result<MapData>?>(null) {
                    value = withContext(Dispatchers.IO) { runCatching { MapData.load(this@MainActivity) } }
                }
                val prefs = remember { Preferences(this@MainActivity, preview.demo) }
                val data = loaded?.getOrNull()
                if (data != null) TransitApp(data, prefs, preview, dark)
                else LoadingMap(loaded?.isFailure == true)
            }
        }
    }
}

internal class Preview(intent: Intent) {
    val demo = intent.getBooleanExtra("demo", false)
    val screen = if (demo) intent.getStringExtra("screen") else null
    val dark = if (!demo) null else when (intent.getStringExtra("theme")) { "dark" -> true; "light" -> false; else -> null }
    val lines = intent.getStringExtra("lines")?.split(',')?.map { it.trim().uppercase() }?.filter(String::isNotEmpty)?.toSet()
        ?: setOf("22", "24", "F", "J", "K", "L", "M", "N", "BART", "CT")
    val animated = demo && intent.getBooleanExtra("animate_demo", false)
    val opening = demo && intent.getBooleanExtra("opening", false)
    val selected = if (demo) intent.getStringExtra("focus")?.uppercase() else null
    val panel = if (demo) intent.getStringExtra("sheet") else null
    val origin = if (!demo || intent.getStringExtra("location") == "city") null else {
        val chosen = intent.getStringExtra("location")?.split(',')?.mapNotNull(String::toDoubleOrNull)
        if (chosen?.size == 2) Geo(chosen[0], chosen[1]) else Geo(37.76518, -122.41975)
    }
}

internal class Preferences(context: Context, private val demo: Boolean) {
    private val store by lazy { context.applicationContext.getSharedPreferences("transit_sf", Context.MODE_PRIVATE) }
    val welcomed get() = !demo && store.getBoolean("welcomed", false)
    val seenTip get() = !demo && store.getBoolean("seen_tip", false)
    val selection get() = if (demo) emptySet() else store.getStringSet("lines", emptySet()).orEmpty().toSet()
    val places: List<Place> get() = if (demo) emptyList() else runCatching {
        JSONArray(store.getString("places", "[]")).objects().map {
            Place(it.getString("id"), it.getString("name"), it.getString("kind"), it.getString("address"),
                Geo(it.getDouble("lat"), it.getDouble("lon")), it.optString("icon", it.getString("kind")))
        }
    }.getOrDefault(emptyList())

    fun select(lines: Set<String>) { if (!demo) store.edit().putStringSet("lines", lines).apply() }
    fun finishWelcome() { if (!demo) store.edit().putBoolean("welcomed", true).apply() }
    fun markTip() { if (!demo) store.edit().putBoolean("seen_tip", true).apply() }
    fun savePlaces(places: List<Place>) {
        if (demo) return
        val list = JSONArray()
        for (place in places) list.put(JSONObject().apply {
            put("id", place.id); put("name", place.name); put("kind", place.kind); put("address", place.address)
            put("lat", place.geo.lat); put("lon", place.geo.lon); put("icon", place.icon)
        })
        store.edit().putString("places", list.toString()).apply()
    }
}

internal class DeviceLocation(private val context: Context, private val result: (Geo?) -> Unit) : LocationListener {
    private val manager = context.getSystemService(LocationManager::class.java)
    private var last: Location? = null
    val permitted get() = listOf(Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.ACCESS_FINE_LOCATION).any {
        context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
    }

    @Suppress("MissingPermission")
    fun start() {
        if (!permitted) return
        if (manager == null) return
        val providers = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
        for (provider in providers) {
            runCatching {
                manager.getLastKnownLocation(provider)?.takeIf { System.currentTimeMillis() - it.time in 0L..300_000L }
                    ?.let(::onLocationChanged)
                if (manager.isProviderEnabled(provider)) manager.requestLocationUpdates(provider, 5_000L, 12f, this)
            }
        }
    }

    fun stop() { manager?.removeUpdates(this) }

    override fun onLocationChanged(location: Location) {
        val current = last
        if (current != null && location.time < current.time) return
        if (current != null && location.accuracy > current.accuracy * 2f && location.time - current.time < 25_000L) return
        last = location
        val geo = Geo(location.latitude, location.longitude)
        result(geo.takeIf(::inSanFrancisco))
    }
}

internal fun inSanFrancisco(geo: Geo) = geo.lat in 37.695..37.84 && geo.lon in -122.525..-122.355

package com.local.transitsf

import android.content.Context
import com.local.transitsf.data.TransitLine
import com.local.transitsf.data.TransitPattern
import com.local.transitsf.data.TransitStop
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot

internal data class Art(val x: Float, val y: Float) {
    operator fun plus(other: Art) = Art(x + other.x, y + other.y)
    operator fun minus(other: Art) = Art(x - other.x, y - other.y)
    operator fun times(amount: Float) = Art(x * amount, y * amount)
    fun distance(other: Art) = hypot(x - other.x, y - other.y)
    fun dot(other: Art) = x * other.x + y * other.y
    fun at(other: Art, fraction: Float) = this + (other - this) * fraction
}

internal data class Geo(val lat: Double, val lon: Double) {
    fun metres(other: Geo) = hypot((other.lon - lon) * cos(lat * PI / 180), other.lat - lat) * 111_195
}

internal class Polyline(val points: List<Art>) {
    val distances = FloatArray(points.size)
    val length: Float get() = distances.last()

    init {
        require(points.size >= 2)
        for (index in 1 until points.size) {
            distances[index] = distances[index - 1] + points[index - 1].distance(points[index])
        }
    }

    fun at(distance: Float): Art {
        val value = distance.coerceIn(0f, length)
        val index = distances.binarySearch(value)
        if (index >= 0) return points[index]
        val next = -index - 1
        return points[next - 1].at(points[next], (value - distances[next - 1]) / (distances[next] - distances[next - 1]))
    }

    fun angle(distance: Float, forward: Boolean): Float {
        val delta = (at(distance + 6f) - at(distance - 6f)) * if (forward) 1f else -1f
        return atan2(delta.y, delta.x)
    }

    data class Match(val distance: Float, val error: Float, val score: Float)

    fun match(point: Art, heading: Art? = null, previous: Float? = null): Match {
        var best = Match(0f, Float.POSITIVE_INFINITY, Float.POSITIVE_INFINITY)
        for (index in 1 until points.size) {
            val start = points[index - 1]
            val delta = points[index] - start
            val length = distances[index] - distances[index - 1]
            if (length <= 0f) continue
            val distance = ((point - start).dot(delta) / length).coerceIn(0f, length)
            val error = point.distance(start + delta * (distance / length))
            val offset = distances[index - 1] + distance
            val directionCost = heading?.let { 48f * (1f - it.dot(delta) / length) } ?: 0f
            val jumpCost = previous?.let { ((kotlin.math.abs(it - offset) - 450f) * 0.25f).coerceIn(0f, 140f) } ?: 0f
            val score = error + directionCost + jumpCost
            if (score < best.score) best = Match(offset, error, score)
        }
        return best
    }
}

internal data class LineInfo(val id: String, val name: String, val mode: String, val destinations: List<String>) {
    val label get() = when (mode) { "bart" -> "BART"; "train" -> "Caltrain"; else -> id }
    val title get() = if (mode == "bart") "BART" else name
    val inboundPattern get() = if (mode in setOf("bart", "train") || id == "T") 0 else 1
}

internal data class Choice(val lines: List<LineInfo>) {
    val line = lines.first()
    val ids = lines.mapTo(linkedSetOf()) { it.id }
    val key = ids.joinToString("+")
    val badge = if (line.mode == "bus" && lines.size > 1) "${line.id}·R" else line.label
    val title = when (line.mode) {
        "bart" -> "Peninsula ↔ East Bay"
        "train" -> "San Francisco ↔ Peninsula"
        else -> line.name + if (lines.size == 2) " + Rapid" else ""
    }
    fun selected(picked: Set<String>) = if (line.mode == "bart") ids.any { it in picked } else picked.containsAll(ids)
    fun toggle(picked: Set<String>) = if (selected(picked)) picked - ids else picked + ids
    fun matches(query: String) = query.isBlank() || (listOf(badge, title) + lines.flatMap {
        listOf(it.id, it.name, it.mode) + it.destinations
    }).any { it.contains(query.trim(), ignoreCase = true) }
}

internal data class MapStop(val name: String, val point: Art, val kind: String)
internal data class PathStop(val id: String, val name: String, val location: Geo, val metres: Float, val artwork: Float)
internal data class Street(val name: String, val points: List<Art>, val major: Boolean)
internal data class Landmark(val name: String, val spots: List<Art>, val icon: String = "", val color: Int = 0)
internal data class SubwaySection(val points: List<Art>, val routes: List<String>)
internal data class Place(val id: String, val name: String, val kind: String, val address: String, val geo: Geo, val icon: String = kind)
internal data class RiderStop(val name: String, val point: Art)

internal class Direction(
    val pattern: Int,
    val destination: String,
    val shortName: String,
    val path: Polyline,
    private val anchors: List<Art>,
    val stops: List<PathStop>,
) {
    val forward = anchors.last().y > anchors.first().y
    val range = anchors.first().x..anchors.last().x
    private val widths = anchors.zipWithNext { a, b -> b.x - a.x }
    private val secants = anchors.zipWithNext { a, b -> (b.y - a.y) / (b.x - a.x) }
    private val slopes = anchors.indices.map { index ->
        when (index) {
            0 -> secants.first()
            anchors.lastIndex -> secants.last()
            else -> {
                val left = secants[index - 1]
                val right = secants[index]
                val a = 2 * widths[index] + widths[index - 1]
                val b = widths[index] + 2 * widths[index - 1]
                if (left * right <= 0f) 0f else (a + b) / (a / left + b / right)
            }
        }
    }

    fun artwork(metres: Float): Float {
        if (metres <= anchors.first().x) return anchors.first().y
        if (metres >= anchors.last().x) return anchors.last().y
        var low = 0
        var high = anchors.lastIndex
        while (high - low > 1) {
            val mid = (low + high) / 2
            if (anchors[mid].x <= metres) low = mid else high = mid
        }
        val start = anchors[low]
        val width = widths[low]
        val t = (metres - start.x) / width
        val rise = anchors[high].y - start.y
        val m0 = slopes[low] * width
        val m1 = slopes[high] * width
        return start.y + t * (m0 + t * (3f * rise - 2f * m0 - m1 + t * (m0 + m1 - 2f * rise)))
    }
}

internal data class Track(
    val line: LineInfo,
    val color: Int,
    val path: Polyline,
    val stops: List<MapStop>,
    val region: Geo,
    val eastScale: Double,
    val directions: List<Direction>,
) {
    val id get() = line.id
    fun regionPoint(geo: Geo) = Art(((geo.lon - region.lon) * eastScale).toFloat(), ((geo.lat - region.lat) * 111_195).toFloat())
    fun closestStops(origin: Geo, boarding: Boolean): List<Pair<Direction, PathStop>> = directions.mapNotNull { direction ->
        val stops = if (boarding && line.mode !in listOf("bart", "train")) direction.stops.dropLast(1) else direction.stops
        stops.minByOrNull { origin.metres(it.location) }?.let { direction to it }
    }
}

internal class MapData(network: JSONArray, document: JSONObject) {
    val lines = network.objects().map { line ->
        LineInfo(line.getString("id"), line.getString("name"), line.getString("mode"),
            line.getJSONArray("patterns").objects().map { it.getString("destination") })
    }
    val metadata = network.objects().map { line ->
        TransitLine(line.getString("id"), line.getString("mode"), line.getJSONArray("patterns").objects().map { pattern ->
            TransitPattern(pattern.getJSONArray("stops").objects().map { stop ->
                TransitStop(stop.getString("id"), stop.getDouble("lat"), stop.getDouble("lon"))
            })
        })
    }
    private val byId = lines.associateBy { it.id }
    val tracks = document.getJSONArray("tracks").objects().map(::track)
    private val soloRapid = document.getJSONArray("solo14R").objects().single().let(::track)
    private val bart = tracks.single { it.line.mode == "bart" }
    val shores = document.paths("shores")
    val parks = document.paths("parks")
    val regionalParks = document.paths("regionalParks")
    val seam = document.getJSONArray("seam").points()
    val lakes = document.paths("lakes")
    val ridges = document.paths("ridges")
    val streets = document.getJSONArray("streets").objects().map {
        Street(it.getString("name"), it.getJSONArray("points").points(), it.getBoolean("major"))
    }
    val neighborhoods = document.getJSONArray("neighborhoods").objects().map {
        Landmark(it.getString("name"), it.getJSONArray("spots").points(), it.getString("icon"), it.getInt("color"))
    }
    val landmarks = document.landmarks("landmarks")
    val regionalLandmarks = document.landmarks("regionalLandmarks")
    val regionalNames = document.landmarks("regionalNames")
    val subway = document.getJSONArray("subway").objects().map {
        SubwaySection(it.getJSONArray("points").points(), it.getJSONArray("routes").strings())
    }
    val subwayStart = document.getJSONArray("subwayStart").art()
    val subwayDepartures = document.getJSONArray("subwayDepartures").objects().map {
        it.getString("id") to it.getJSONArray("point").art()
    }
    val marketBuses = document.getDouble("marketBuses").toFloat()
    val projection = Projection(document.getJSONObject("projection"))
    val choices = buildList {
        val buses = lines.filter { it.mode == "bus" }
        val consumed = mutableSetOf<String>()
        for (line in buses) {
            if (line.id in consumed) continue
            val counterpart = if (line.id.endsWith("R")) line.id.dropLast(1) else line.id + "R"
            val pair = (listOf(line) + buses.filter { it.id == counterpart }).sortedBy { it.id.endsWith("R") }
            add(Choice(pair))
            consumed += pair.map { it.id }
        }
        addAll(lines.filter { it.mode != "bus" && it.mode != "bart" }.map { Choice(listOf(it)) })
        add(Choice(lines.filter { it.mode == "bart" }))
    }.sortedWith(compareBy({ it.badge.takeWhile(Char::isDigit).toIntOrNull() ?: Int.MAX_VALUE }, { it.badge }))

    init {
        require(document.getInt("version") == 1)
        require(tracks.size == lines.count { it.mode != "bart" } + 1)
    }

    fun shown(ids: Set<String>): List<Track> {
        val includesBart = ids.any { it == "BART" || byId[it]?.mode == "bart" }
        return tracks.mapNotNull { track ->
            when {
                track === bart -> track.takeIf { includesBart }
                track.id !in ids -> null
                track.id == "14R" && "14" !in ids -> soloRapid
                else -> track
            }
        }
    }

    fun color(line: LineInfo) = if (line.mode == "bart") bart.color else tracks.first { it.id == line.id }.color

    private fun track(json: JSONObject): Track {
        val motion = json.getJSONObject("motion")
        val origin = motion.getJSONArray("region")
        val directions = motion.getJSONArray("directions").objects().map { direction ->
            Direction(direction.getInt("pattern"), direction.getString("destination"), direction.getString("short"),
                Polyline(direction.getJSONArray("path").points()), direction.getJSONArray("anchors").points(),
                direction.getJSONArray("stops").objects().map {
                    PathStop(it.getString("id"), it.getString("name"), Geo(it.getDouble("lat"), it.getDouble("lon")),
                        it.getDouble("meters").toFloat(), it.getDouble("artwork").toFloat())
                }
            )
        }
        return Track(byId.getValue(json.getString("id")), json.getInt("color") or 0xFF000000.toInt(),
            Polyline(json.getJSONArray("points").points()), json.getJSONArray("stops").objects().map {
                MapStop(it.getString("name"), it.getJSONArray("point").art(), it.getString("kind"))
            }, Geo(origin.getDouble(0), origin.getDouble(1)), origin.getDouble(2), directions)
    }

    companion object {
        fun load(context: Context): MapData {
            fun asset(name: String) = context.assets.open(name).bufferedReader().use { it.readText() }
            return MapData(JSONArray(asset("network.json")), JSONObject(asset("schematic.json")))
        }
    }
}

internal class Projection(json: JSONObject) {
    private val longitude = json.getJSONArray("longitude").pairs()
    private val latitude = json.getJSONArray("latitude").pairs()
    private val references = json.getJSONArray("references").arrays().map { array -> List(4) { array.getDouble(it) } }

    fun point(geo: Geo): Art {
        var x = 0.0
        var y = 0.0
        var total = 1.0
        for ((lat, lon, dx, dy) in references) {
            val east = (geo.lon - lon) * 0.79
            val north = geo.lat - lat
            val distance = east * east + north * north
            if (distance >= 0.0004) continue
            val influence = 1 - distance / 0.0004
            val weight = influence * influence / (distance + 0.0000008) * 0.00013
            x += weight * dx
            y += weight * dy
            total += weight
        }
        return Art((interpolate(geo.lon, longitude) + x / total).toFloat(),
            (interpolate(geo.lat, latitude) + y / total).toFloat())
    }

    fun coordinate(point: Art): Geo {
        var geo = Geo(37.77, -122.44)
        repeat(14) {
            val current = point(geo)
            val error = point - current
            if (current.distance(point) < 0.08f) return geo
            val east = point(geo.copy(lon = geo.lon + 0.0001)) - current
            val north = point(geo.copy(lat = geo.lat + 0.0001)) - current
            val determinant = east.x * north.y - east.y * north.x
            if (kotlin.math.abs(determinant) < 0.0001f) return geo
            val lon = ((error.x * north.y - error.y * north.x) / determinant).coerceIn(-200f, 200f)
            val lat = ((east.x * error.y - east.y * error.x) / determinant).coerceIn(-200f, 200f)
            geo = Geo(geo.lat + lat * 0.0001, geo.lon + lon * 0.0001)
        }
        return geo
    }

    private fun interpolate(value: Double, grid: List<Pair<Double, Double>>): Double {
        val upper = (1 until grid.size).firstOrNull { value <= grid[it].first } ?: grid.lastIndex
        val (low, start) = grid[upper - 1]
        val (high, end) = grid[upper]
        return start + (value - low) * (end - start) / (high - low)
    }
}

internal fun stopName(name: String): String {
    var value = name.removePrefix("Metro ")
    for (suffix in listOf("/Downtown", "/Inbound", "/Outbound", "/Mezzanine Level",
        " Northbound", " Southbound", " Caltrain", " Station")) value = value.removeSuffix(suffix)
    value = value.replace("Right Of Way/", "").replace(" Street / ", " St ")
    val corner = value.split(" & ")
    return if (corner.size == 2) corner.joinToString(" & ") {
        it.removeSuffix(" St").removeSuffix(" Ave").removeSuffix(" Blvd")
    } else value
}

internal fun stationKey(value: String) = value.lowercase().filter(Char::isLetterOrDigit)
internal fun JSONArray.objects() = List(length()) { getJSONObject(it) }
internal fun JSONArray.arrays() = List(length()) { getJSONArray(it) }
private fun JSONArray.strings() = List(length()) { getString(it) }
private fun JSONArray.art() = Art(getDouble(0).toFloat(), getDouble(1).toFloat())
private fun JSONArray.points() = arrays().map { it.art() }
private fun JSONArray.pairs() = arrays().map { it.getDouble(0) to it.getDouble(1) }
private fun JSONObject.paths(key: String) = getJSONArray(key).arrays().map { it.points() }
private fun JSONObject.landmarks(key: String) = getJSONArray(key).objects().map {
    Landmark(it.getString("name"), listOf(it.getJSONArray("point").art()), it.getString("icon"))
}

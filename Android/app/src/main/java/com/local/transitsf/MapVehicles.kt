package com.local.transitsf

import com.local.transitsf.data.Service
import com.local.transitsf.data.TrainRun
import com.local.transitsf.data.TransitState
import com.local.transitsf.data.VehicleObservation
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin

internal val metroIds = setOf("J", "K", "L", "M", "N")
internal const val WALKING_METRES = 536.0
private const val DEMO_DENSITY = 4
/** Demo times read as a bus would take to cover the distance, not as long as the animation does. */
private const val DEMO_SECONDS_PER_UNIT = 6f

internal fun demoArtworkSpeed(id: String) = 0.75f + abs(id.hashCode() % 11) * 0.04f

internal data class Boarding(val direction: Direction, val stop: PathStop, val away: Double)
internal data class NearbyRoute(val track: Track, val inbound: Boarding?, val outbound: Boarding?) {
    val closest get() = listOfNotNull(inbound, outbound).minByOrNull { it.away }
    val name get() = closest?.let { stopName(it.stop.name) } ?: track.line.title
}
internal data class NearbyRow(val routes: List<NearbyRoute>, val name: String, val away: Double) {
    val id get() = routes.joinToString("+") { it.track.id }
}

internal class RiderContext(tracks: List<Track>, val origin: Geo?) {
    val passes = if (origin == null) emptyMap() else tracks.associate { track ->
        track.id to track.closestStops(origin, boarding = false).map { (direction, stop) ->
            Boarding(direction, stop, origin.metres(stop.location))
        }
    }
    val near = passes.filterValues { boardings -> boardings.any { it.away <= WALKING_METRES } }.keys
    val quiet = if (near.isEmpty()) emptySet() else tracks.map { it.id }.toSet() - near
    private val boardings = if (origin == null) emptyList() else tracks.map { track ->
        val stops = track.closestStops(origin, boarding = true)
        fun nearest(pattern: Int) = stops.firstOrNull { it.first.pattern == pattern }?.let {
            Boarding(it.first, it.second, origin.metres(it.second.location))
        }
        NearbyRoute(track, nearest(track.line.inboundPattern), nearest(1 - track.line.inboundPattern))
    }
    val rows: List<NearbyRow> = buildList {
        val groups = boardings.groupBy {
            if (it.track.id in metroIds && it.inbound != null) "stop:${it.inbound.stop.id}" else "line:${it.track.id}"
        }
        val rows = groups.values.map { group ->
            val closest = group.minBy { it.closest?.away ?: Double.POSITIVE_INFINITY }
            NearbyRow(group.sortedBy { it.track.id }, closest.name, closest.closest?.away ?: Double.POSITIVE_INFINITY)
        }.sortedWith(compareBy({ it.away }, { it.id }))
        var start = 0
        while (start < rows.size) {
            var end = start + 1
            while (end < rows.size && rows[end].away - rows[start].away <= 400) end++
            addAll(rows.subList(start, end).sortedWith(compareBy({ it.id.takeWhile(Char::isDigit).toIntOrNull() ?: Int.MAX_VALUE }, { it.id })))
            start = end
        }
    }

    fun riderStop(track: Track?): RiderStop? {
        if (track == null) return null
        val boarding = passes[track.id]?.minByOrNull { it.away } ?: return null
        val point = track.path.at(boarding.stop.artwork)
        val near = track.stops.minByOrNull { it.point.distance(point) }?.point
        val reach = if (track.line.mode in setOf("bart", "train")) 40f else 6f
        return RiderStop(stopName(boarding.stop.name), near?.takeIf { it.distance(point) < reach } ?: point)
    }
}

internal data class VehicleMarker(
    val id: String, val track: Track, val point: Art, val angle: Float,
    val destination: String, val minutes: Int?, val next: Boolean,
)

internal class Fleet(
    val tracks: List<Track> = emptyList(),
    val state: TransitState = TransitState(),
    val demo: Boolean = false,
    private val demoAnimated: Boolean = false,
    private val demoStarted: Long = 0,
    previous: Fleet? = null,
) {
    private data class MuniFix(
        val track: Track, val direction: Direction, val observation: VehicleObservation,
        val metres: Float, val speed: Float, val limit: Float, val previousMetres: Float?, val received: Long,
    )
    private data class RailFix(val track: Track, val direction: Direction, val run: TrainRun, val calls: List<Call>, val updated: Long)
    private data class Call(val time: TrainRun.Call, val metres: Float?)
    private data class Moving(
        val id: String, val track: Track, val direction: Direction?, val metres: Float, val artwork: Float,
        val destination: String, val spare: Boolean = false, val arrival: (Boarding) -> Long?,
    )
    private data class Next(val vehicle: Moving, val pass: Boarding, val score: Float)
    private val byId = tracks.associateBy { it.id }
    private val received = System.currentTimeMillis()
    private val muni: Map<String, MuniFix> = if (demo) emptyMap() else state.observations.mapNotNull { vehicle ->
        val track = byId[vehicle.line] ?: byId[if (vehicle.line.endsWith("R")) vehicle.line.dropLast(1) else vehicle.line + "R"]
            ?: return@mapNotNull null
        val id = "${vehicle.line}:${vehicle.id}"
        val old = previous?.muni?.get(id)?.takeIf { it.track === track }
        if (old != null && old.observation == vehicle) return@mapNotNull id to old
        val point = track.regionPoint(Geo(vehicle.lat, vehicle.lon))
        val heading = vehicle.bearing?.takeIf { it in 0.0..360.0 }?.let {
            val radians = it * PI / 180
            Art(sin(radians).toFloat(), cos(radians).toFloat())
        }
        val listed = track.directions.firstOrNull { it.pattern == vehicle.directionIndex }
        val options = listed?.let(::listOf) ?: track.directions
        val destination = stationKey(vehicle.destination)
        val candidates = options.mapNotNull { direction ->
            val match = direction.path.match(point, heading, old?.takeIf { it.direction === direction }?.metres)
            if (match.error > 175f || match.distance !in (direction.range.start - 60f)..(direction.range.endInclusive + 60f)) null
            else {
                val name = stationKey(direction.shortName)
                val similar = destination.isNotEmpty() && name.isNotEmpty() && (name in destination || destination in name)
                Triple(direction, match, match.score - if (similar) 60f else 0f)
            }
        }
        val (direction, match) = candidates.minByOrNull { it.third } ?: return@mapNotNull null
        val metres = match.distance.coerceIn(direction.range)
        val prior = old?.takeIf { it.direction === direction && vehicle.timestamp > it.observation.timestamp }
        val age = prior?.let { (vehicle.timestamp - it.observation.timestamp) / 1000f } ?: 0f
        val next = direction.stops.firstOrNull { it.metres > metres + 2f && observationArrival(vehicle, it) != null }
        val nextTime = next?.let { observationArrival(vehicle, it) }
        val observedSpeed = if (prior != null && age in 2f..150f) (metres - prior.metres) / age else null
        val predictedSpeed = if (next != null && nextTime != null && nextTime > vehicle.timestamp + 2000L)
            (next.metres - metres) / ((nextTime - vehicle.timestamp) / 1000f) else null
        val speed = (observedSpeed ?: predictedSpeed ?: 0f).coerceIn(0f, 30f)
        val limit = next?.metres ?: direction.stops.firstOrNull { it.metres > metres + 10f }?.metres ?: direction.range.endInclusive
        val from = prior?.let { muniPosition(it, received) }?.takeIf { abs(it - metres) < 270f }
        id to MuniFix(track, direction, vehicle, metres, speed, limit, from, received)
    }.toMap()
    private val rails = state.runs.mapNotNull { run ->
        val service = if (run.line == "BART") Service.BART else Service.CALTRAIN
        val updated = state.updates[service] ?: return@mapNotNull null
        val track = tracks.firstOrNull { it.line.mode == if (service == Service.BART) "bart" else "train" } ?: return@mapNotNull null
        val direction = track.directions.firstOrNull { it.pattern == run.directionIndex } ?: return@mapNotNull null
        val lookup = direction.stops.associateBy { railStation(it.id) }
        RailFix(track, direction, run, run.calls.map { Call(it, lookup[it.station]?.metres) }, updated)
    }
    fun animatesAt(now: Long) = (demo && demoAnimated && tracks.isNotEmpty()) ||
        muni.values.any { now - it.observation.timestamp in -15_000L..120_000L } ||
        rails.any { now - it.updated in -15_000L..420_000L }

    fun markers(rider: RiderContext, focus: String?, now: Long): List<VehicleMarker> {
        val vehicles = if (demo) demoVehicles(now) else liveVehicles(now)
        val next = HashMap<String, Next>()
        val markers = mutableListOf<VehicleMarker>()
        for (vehicle in vehicles) {
            val track = vehicle.track
            if (focus != null && focus != track.id) continue
            val passes = rider.passes[track.id]
            if (rider.origin == null || (rider.near.isEmpty() && focus == null)) {
                if (!vehicle.spare) markers += marker(vehicle, false, null)
                continue
            }
            val direction = vehicle.direction ?: continue
            val pass = passes?.firstOrNull { it.direction.pattern == direction.pattern } ?: continue
            if (focus == null && pass.away > WALKING_METRES) continue
            val gap = if (demo) (pass.stop.artwork - vehicle.artwork) * if (direction.forward) 1f else -1f
                else pass.stop.metres - vehicle.metres
            // Demo gaps are in map units, each many metres.
            val margin = if (demo) 1f else 15f
            if (focus == null && gap < -margin) continue
            val shared = focus == null && track.id in metroIds && direction.pattern == track.line.inboundPattern
            val slot = if (shared) "platform:${pass.stop.id}" else "${track.id}:${direction.pattern}"
            val score = if (gap >= -margin) gap else 1_000_000f - gap
            if (score < (next[slot]?.score ?: Float.POSITIVE_INFINITY)) next[slot] = Next(vehicle, pass, score)
        }
        for ((_, choice) in next.toSortedMap()) {
            val time = if (choice.score >= 1_000_000f || focus == null) null else {
                choice.vehicle.arrival(choice.pass)?.takeIf { it >= now - 30_000L }?.let { ((it - now) / 60000L).toInt().coerceAtLeast(0) }
                    ?: if (demo) (choice.score.coerceAtLeast(0f) * DEMO_SECONDS_PER_UNIT / 60f).toInt() else null
            }
            markers += marker(choice.vehicle, true, time)
        }
        return markers
    }

    /** Demo departures come from the same visible vehicles as the map, never from a live request. */
    fun departures(route: NearbyRoute, inbound: Boolean, now: Long): List<Arrival> {
        if (!demo) return state.departures(route, inbound, now)
        val boarding = (if (inbound) route.inbound else route.outbound) ?: return emptyList()
        return demoVehicles(now).asSequence().filter {
            it.track === route.track && it.direction?.pattern == boarding.direction.pattern
        }.mapNotNull { vehicle ->
            val gap = (boarding.stop.artwork - vehicle.artwork) * if (boarding.direction.forward) 1f else -1f
            if (gap < -1f) null else Arrival(
                now + (gap.coerceAtLeast(0f) * DEMO_SECONDS_PER_UNIT * 1000).toLong(),
                route.track.line.shortDestination(inbound),
            )
        }.sortedBy { it.time }.take(4).toList()
    }

    private fun marker(vehicle: Moving, next: Boolean, minutes: Int?): VehicleMarker {
        val direction = vehicle.direction
        val track = vehicle.track
        val inbound = direction?.pattern == track.line.inboundPattern
        val short = if (track.line.mode == "bart" || track.line.mode == "train") {
            stopName(vehicle.destination).ifBlank { track.line.shortDestination(inbound) }
        } else track.line.shortDestination(inbound)
        return VehicleMarker(vehicle.id, track, track.path.at(vehicle.artwork),
            track.path.angle(vehicle.artwork, direction?.forward != false), short, minutes, next)
    }

    private fun demoVehicles(now: Long): List<Moving> = tracks.flatMapIndexed { index, track ->
        val length = track.path.length
        val slots = if (length > 300f) 4 else 3
        val stagger = (index * 0.618f) % 1f
        val elapsed = if (demoAnimated) (now - demoStarted) / 1000f else 0f
        val leg = length / demoArtworkSpeed(track.id)
        // With a rider, only the next one shows, so spares between these keep one on its way.
        List(slots * DEMO_DENSITY) { slot ->
            val phase = (0.34f + 2 * (slot + stagger) / (slots * DEMO_DENSITY) + (elapsed / leg) % 2f) % 2f
            val forward = phase < 1f
            val artwork = (if (forward) phase else 2f - phase) * length
            val direction = track.directions.firstOrNull { it.forward == forward }
            Moving("demo:${track.id}:$slot", track, direction, 0f, artwork, direction?.destination.orEmpty(), spare = slot % DEMO_DENSITY != 0) { null }
        }
    }

    private fun liveVehicles(now: Long): List<Moving> = buildList {
        for ((id, fix) in muni) {
            if (now - fix.observation.timestamp !in -15_000L..120_000L) continue
            val metres = muniPosition(fix, now)
            add(Moving(id, fix.track, fix.direction, metres, fix.direction.artwork(metres), fix.observation.destination) {
                observationArrival(fix.observation, it.stop)
            })
        }
        for (fix in rails) {
            if (now - fix.updated !in -15_000L..420_000L) continue
            val metres = railPosition(fix, now) ?: continue
            add(Moving("${fix.run.line}:${fix.run.id}", fix.track, fix.direction, metres, fix.direction.artwork(metres), fix.run.destination) { pass ->
                fix.run.calls.firstOrNull { it.station == railStation(pass.stop.id) }?.departure
            })
        }
    }

    private fun muniPosition(fix: MuniFix, now: Long): Float {
        val age = ((now - fix.observation.timestamp) / 1000f).coerceIn(0f, 70f)
        val goal = (fix.metres + age * fix.speed).coerceAtMost(fix.limit)
        val start = fix.previousMetres ?: return goal
        val t = ((now - fix.received) / 1600f).coerceIn(0f, 1f)
        return start + (goal - start) * t * t * (3f - 2f * t)
    }

    private fun railPosition(fix: RailFix, now: Long): Float? {
        val stops = fix.direction.stops
        if (stops.isEmpty()) return null
        val index = fix.calls.indexOfFirst { it.time.departure > now }
        val previous = if (index < 0) fix.calls.lastOrNull() else fix.calls.getOrNull(index - 1)
        val next = fix.calls.getOrNull(index)
        val from = previous?.metres
        val target = next?.metres
        val first = stops.first().metres
        val last = stops.last().metres
        val position = if (next != null && target != null) {
            val wait = (next.time.arrival - now) / 1000f
            if (wait <= 0f) target
            else if (previous != null && from != null) {
                val total = (next.time.arrival - previous.time.departure).coerceAtLeast(1L) / 1000f
                val t = (1f - wait / total).coerceIn(0f, 1f)
                from + (target - from) * (t + t * t * (3f - 2f * t)) / 2f
            } else {
                val floor = stops.lastOrNull { it.metres < target - 1f }?.metres
                if (floor == null) {
                    if (wait <= if (previous == null) 120f else 15f) first else return null
                } else {
                    val estimate = target - wait * 15f
                    if (estimate < floor - 900f) return null
                    estimate.coerceAtLeast(floor)
                }
            }
        } else if (previous != null && from != null) {
            val end = stops.firstOrNull { it.metres > from + 1f }?.metres ?: last
            val travelled = from + (now - previous.time.departure) / 1000f * 15f
            if (travelled > end + 225f) return null
            travelled.coerceAtMost(end)
        } else return null
        return position.coerceIn(first, last)
    }
}

internal data class Arrival(val time: Long, val destination: String)

internal fun TransitState.departures(route: NearbyRoute, inbound: Boolean, now: Long): List<Arrival> {
    if (demo) return emptyList()
    val pass = (if (inbound) route.inbound else route.outbound) ?: return emptyList()
    val line = route.track.line
    return if (line.mode in setOf("bart", "train")) {
        val service = if (line.mode == "bart") Service.BART else Service.CALTRAIN
        val updated = updates[service] ?: return emptyList()
        if (now - updated !in -15_000L..420_000L) return emptyList()
        runs.filter { it.line == if (service == Service.BART) "BART" else "CT" }
            .filter { it.directionIndex == pass.direction.pattern }
            .mapNotNull { run ->
                run.calls.firstOrNull { it.station == railStation(pass.stop.id) && it.departure > now }
                    ?.let { Arrival(it.departure, stopName(run.destination)) }
            }.sortedBy { it.time }.take(4)
    } else {
        val shared = route.track.directions.any { it !== pass.direction && it.stops.any { stop -> stop.id == pass.stop.id } }
        observations.filter {
            it.line == line.id && now - it.timestamp in -30_000L..180_000L &&
                (it.directionIndex?.let { index -> index == pass.direction.pattern } ?: !shared)
        }.mapNotNull { vehicle ->
            observationArrival(vehicle, pass.stop)?.takeIf { it > now }?.let { Arrival(it, line.shortDestination(inbound)) }
        }.sortedBy { it.time }.distinct().take(4)
    }
}

private fun observationArrival(vehicle: VehicleObservation, stop: PathStop): Long? {
    val id = stop.id
    val code = id.toIntOrNull()?.takeIf { it >= 0 }?.let { (it + 10_000).toString() }
    return vehicle.predictions[id] ?: code?.let { vehicle.predictions[it] } ?: vehicle.estimates[id]
}

private fun railStation(id: String) = if ('-' in id) id.substringBefore('-') else id.dropLast(1)

internal fun LineInfo.shortDestination(inbound: Boolean): String {
    val names = destinationNames[if (mode == "bart") "BART" else id]
    if (names != null) return if (inbound) names.first else names.second
    val pattern = if (inbound) inboundPattern else 1 - inboundPattern
    return destinations.getOrNull(pattern)?.let { if ("Transit Center" in it) "Downtown" else stopName(it) }
        ?: if (inbound) "Inbound" else "Outbound"
}

private val destinationNames = mapOf(
    "BART" to ("East Bay" to "Daly City"), "CT" to ("San Francisco" to "Peninsula"),
    "J" to ("Downtown" to "Balboa Park"), "K" to ("Downtown" to "Balboa Park"), "L" to ("Downtown" to "SF Zoo"),
    "M" to ("Downtown" to "Balboa Park"), "N" to ("Caltrain" to "Ocean Beach"), "T" to ("Chinatown" to "Sunnydale"),
    "F" to ("Wharf" to "Castro"), "PH" to ("Market St" to "Wharf"), "PM" to ("Market St" to "Wharf"), "CA" to ("Downtown" to "Van Ness"),
    "1" to ("Downtown" to "33rd Ave"), "2" to ("Downtown" to "Presidio Ave"), "5" to ("Downtown" to "Ocean Beach"),
    "5R" to ("Downtown" to "Ocean Beach"), "7" to ("Downtown" to "Ocean Beach"), "8" to ("Wharf" to "City College"),
    "9" to ("Downtown" to "Sunnydale"), "9R" to ("Downtown" to "Sunnydale"), "14" to ("Downtown" to "Daly City"),
    "14R" to ("Downtown" to "Daly City"), "19" to ("Wharf" to "Hunters Point"), "22" to ("Marina" to "Mission Bay"),
    "24" to ("Pac Heights" to "Bayview"), "28" to ("Wharf" to "Daly City"), "29" to ("Presidio" to "Bayview"),
    "30" to ("Caltrain" to "Crissy Field"), "31" to ("Downtown" to "Ocean Beach"), "33" to ("Richmond" to "Potrero"),
    "38" to ("Downtown" to "32nd Ave"), "38R" to ("Downtown" to "Ocean Beach"), "43" to ("Marina" to "Excelsior"),
    "44" to ("Richmond" to "Bayview"), "45" to ("Caltrain" to "Presidio"), "48" to ("Dogpatch" to "Ocean Beach"),
    "49" to ("Wharf" to "City College"), "LOWL" to ("Wharf" to "SF Zoo"), "NOWL" to ("Caltrain" to "Ocean Beach"),
)

internal fun List<Track>.services(): Set<Service> = mapTo(linkedSetOf()) {
    when (it.line.mode) { "bart" -> Service.BART; "train" -> Service.CALTRAIN; else -> Service.MUNI }
}

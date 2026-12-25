package com.local.transitsf.data

import kotlin.math.cos
import kotlin.math.hypot

/** Learned median travel time for each ordered pair of adjacent stops. */
internal class TravelTimes {
    private data class Leg(val from: String, val to: String)
    private val seconds = mutableMapOf<Leg, Double>()

    fun fill(observations: List<VehicleObservation>, lines: List<TransitLine>): List<VehicleObservation> {
        val byId = lines.associateBy { it.id }
        val samples = mutableMapOf<Leg, MutableList<Double>>()
        for (vehicle in observations) {
            val direction = vehicle.directionIndex ?: continue
            val pattern = byId[vehicle.line]?.patterns?.getOrNull(direction) ?: continue
            pattern.stops.zipWithNext().forEach { (a, b) ->
                val start = arrival(vehicle.predictions, a.id) ?: return@forEach
                val end = arrival(vehicle.predictions, b.id) ?: return@forEach
                val duration = (end - start) / 1000.0
                if (duration in 0.0..<1800.0) samples.getOrPut(Leg(a.id, b.id)) { mutableListOf() }.add(duration)
            }
        }
        samples.forEach { (leg, values) -> seconds[leg] = values.sorted()[values.size / 2] }

        return observations.map { vehicle ->
            if (vehicle.predictions.isNotEmpty()) return@map vehicle
            val direction = vehicle.directionIndex ?: return@map vehicle
            val line = byId[vehicle.line] ?: return@map vehicle
            val pattern = line.patterns.getOrNull(direction) ?: return@map vehicle
            val stops = pattern.stops
            if (stops.size < 2) return@map vehicle
            val pace = pace(line, pattern, observations)
            fun distance(index: Int) = metres(vehicle.lat, vehicle.lon, stops[index].lat, stops[index].lon)
            fun leg(index: Int): Double = seconds[Leg(stops[index - 1].id, stops[index].id)]
                ?: metres(stops[index - 1].lat, stops[index - 1].lon, stops[index].lat, stops[index].lon) / pace
            var next = stops.indices.minBy { distance(it) }
            if (next + 1 < stops.size &&
                distance(next + 1) < metres(stops[next].lat, stops[next].lon, stops[next + 1].lat, stops[next + 1].lon)) next++
            var elapsed = distance(next) / pace
            if (next > 0) elapsed = leg(next) * distance(next) / maxOf(1.0, distance(next) + distance(next - 1))
            val estimates = mutableMapOf<String, Long>()
            for (index in next until stops.size) {
                if (index > next) elapsed += leg(index)
                estimates[stops[index].id] = vehicle.timestamp + (elapsed * 1000).toLong()
            }
            vehicle.copy(estimates = estimates)
        }
    }

    private fun pace(line: TransitLine, pattern: TransitPattern, observations: List<VehicleObservation>): Double {
        val samples = observations.filter { it.line == line.id && it.directionIndex == line.patterns.indexOf(pattern) }
            .mapNotNull { v ->
                val known = pattern.stops.mapIndexedNotNull { index, stop ->
                    arrival(v.predictions, stop.id)?.let { index to it }
                }
                if (known.size < 2 || known.first().first >= known.last().first) null else {
                    val seconds = (known.last().second - known.first().second) / 1000.0
                    if (seconds < 120) null else pattern.stops.subList(known.first().first, known.last().first + 1)
                        .zipWithNext().sumOf { metres(it.first.lat, it.first.lon, it.second.lat, it.second.lon) } / seconds
                }
            }.sorted()
        return if (samples.isEmpty()) if (line.mode == "metro") 6.0 else 3.5
        else samples[samples.size / 2].coerceIn(1.5, 15.0)
    }

    private fun arrival(times: Map<String, Long>, id: String): Long? {
        val numeric = id.toIntOrNull()
        return if (numeric != null && numeric in 0 until 10_000) times[(numeric + 10_000).toString()] ?: times[id]
        else times[id]
    }

    private fun metres(lat: Double, lon: Double, otherLat: Double, otherLon: Double): Double =
        hypot((otherLon - lon) * 111_320 * cos(Math.toRadians(lat)), (otherLat - lat) * 111_320)
}

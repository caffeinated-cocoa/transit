package com.local.transitsf

import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.min
import kotlin.math.round

internal data class Stripe(val points: List<Art>, val width: Float)
internal data class Ribbon(
    val stripes: MutableList<Stripe> = mutableListOf(),
    val casing: MutableList<Stripe> = mutableListOf(),
    val trunk: MutableList<Stripe> = mutableListOf(),
    val trunkCasing: MutableList<Stripe> = mutableListOf(),
)

internal data class StationMark(
    val name: String,
    val members: List<Pair<Track, MapStop>>,
    val start: Art,
    val end: Art,
    val named: Boolean,
) {
    val center get() = start.at(end, 0.5f)
    val shared get() = members.any { it.first.id != members.first().first.id }
    val local get() = members.all { it.second.kind == "local" }
    val terminal get() = members.any { it.second.kind == "terminal" }
    val transfer get() = members.any { it.second.kind == "transfer" }
    val minor get() = local || (!terminal && !transfer && members.all { it.first.line.mode == "bus" })
}

internal class TrackLayout(
    data: MapData,
    val tracks: List<Track>,
    val quiet: Set<String>,
    val focused: String?,
) {
    private val ids = tracks.mapTo(HashSet()) { it.id }
    val subway = data.subway.mapNotNull { section ->
        val members = section.routes.filter { it in ids }
        section.copy(routes = members).takeIf { members.size > 1 }
    }
    val branches = tracks.associate { track ->
        val path = track.path.points
        val covered = subway.filter { track.id in it.routes }
            .flatMap { listOf(it.points.first(), it.points.last()) }
            .map(path::indexOf).filter { it >= 0 }
        track.id to if (covered.isEmpty()) listOf(path) else buildList {
            val first = covered.min()
            val last = covered.max()
            if (first > 0) add(path.subList(0, first + 1))
            if (last < path.lastIndex) add(path.subList(last, path.size))
        }
    }
    val ribbons = if (focused == null) ribbons(tracks, branches, quiet, data.marketBuses) else emptyMap()
    val stations = stationMarks(if (focused == null) tracks.filter { it.id !in quiet } else tracks.filter { it.id == focused })
    private val stationNames = stations.mapTo(HashSet()) { it.name }
    val quietStations = if (focused != null) emptyList() else stationMarks(tracks.filter { it.id in quiet })
        .filter { it.terminal || it.transfer }.map { it.copy(named = it.named && it.name !in stationNames) }
}

private fun stationMarks(tracks: List<Track>): List<StationMark> {
    val groups = tracks.flatMap { track -> track.stops.map { track to it } }.groupBy { stationKey(it.second.name) }
    return groups.values.flatMap { group ->
        val name = group.first().second.name
        val surface = if (name == "Castro") emptyList() else group.filter { it.first.id == "F" }
        val remaining = (group - surface.toSet()).toMutableList()
        val marks = surface.map { StationMark(name, listOf(it), it.second.point, it.second.point, false) }.toMutableList()
        val directions = listOf(Art(0.7071068f, 0.7071068f), Art(1f, 0f), Art(0f, 1f))
        while (remaining.isNotEmpty()) {
            var bestSize = 0
            var bestStart = remaining.first().second.point
            var bestEnd = bestStart
            for (direction in directions) {
                val normal = Art(-direction.y, direction.x)
                for ((_, stop) in remaining) {
                    val start = stop.point
                    val row = remaining.map { it.second.point - start }.filter {
                        abs(it.dot(normal)) < 2f && it.dot(direction) in 0f..40f
                    }
                    if (row.size <= bestSize) continue
                    bestSize = row.size
                    bestStart = start
                    bestEnd = start + direction * row.maxOf { it.dot(direction) }
                }
            }
            val delta = bestEnd - bestStart
            val lengthSquared = delta.dot(delta)
            val covered = remaining.filter { (_, stop) ->
                val fraction = if (lengthSquared == 0f) 0f else ((stop.point - bestStart).dot(delta) / lengthSquared).coerceIn(0f, 1f)
                stop.point.distance(bestStart.at(bestEnd, fraction)) < 5f
            }
            marks += StationMark(name, covered, bestStart, bestEnd, false)
            remaining.removeAll(covered.toSet())
        }
        val main = marks.indices.maxByOrNull { marks[it].members.size }
        marks.mapIndexed { index, mark -> mark.copy(named = index == main) }
    }
}

private data class Sample(val point: Art, val direction: Art)
private data class Passage(val track: Int, val sample: Sample)
private data class Cell(val x: Int, val y: Int) {
    constructor(point: Art) : this(floor(point.x / 3f).toInt(), floor(point.y / 3f).toInt())
}

private fun sample(points: List<Art>): List<Sample> = buildList {
    var travelled = 0f
    var next = 0f
    for (index in 1 until points.size) {
        val start = points[index - 1]
        val delta = points[index] - start
        val length = start.distance(points[index])
        if (length == 0f) continue
        val direction = delta * (1f / length)
        while (travelled + length >= next) {
            add(Sample(start + direction * (next - travelled), direction))
            next += 2f
        }
        travelled += length
    }
    lastOrNull()?.let { add(Sample(points.last(), it.direction)) }
}

private fun ribbons(tracks: List<Track>, branches: Map<String, List<List<Art>>>, quiet: Set<String>, market: Float): Map<String, Ribbon> {
    val pieces = tracks.indices.flatMap { index -> branches.getValue(tracks[index].id).map { index to sample(it) } }
    val ranked = tracks.indices.sortedBy { (if (tracks[it].id in quiet) 2 else 0) + if (tracks[it].line.mode == "bus") 1 else 0 }
    val cells = HashMap<Cell, MutableList<Passage>>()
    for ((index, list) in pieces) for (sample in list) cells.getOrPut(Cell(sample.point), ::mutableListOf).add(Passage(index, sample))
    val families = tracks.map { track ->
        if (track.line.mode == "bus") track.id.takeWhile(Char::isDigit).ifEmpty { track.id } else track.id
    }
    val result = mutableMapOf<String, Ribbon>()
    val sharing = mutableSetOf<String>()
    for ((index, list) in pieces) {
        if (list.size < 2) continue
        val place = FloatArray(list.size)
        val width = FloatArray(list.size)
        val clear = FloatArray(list.size)
        val leading = FloatArray(list.size)
        val merged = BooleanArray(list.size)
        for ((step, here) in list.withIndex()) {
            val cell = Cell(here.point)
            val found = hashMapOf(index to 1f)
            for (x in cell.x - 1..cell.x + 1) for (y in cell.y - 1..cell.y + 1) {
                for (passage in cells[Cell(x, y)].orEmpty()) {
                    if (passage.track in found) continue
                    val other = passage.sample
                    val along = here.direction.dot(other.direction)
                    val gap = other.point - here.point
                    if (abs(along) > 0.98f && abs(gap.x * here.direction.y - gap.y * here.direction.x) < 0.5f) {
                        found[passage.track] = if (along > 0f) 1f else -1f
                    }
                }
            }
            val everyone = found.keys.sorted()
            val family = everyone.filter { families[it] == families[index] }
            val lines = everyone.distinctBy { families[it] }
            val count = lines.size
            val lane = lines.indexOfFirst { families[it] == families[index] }
            val onMarket = count > 1 && abs(here.point.x + here.point.y - market) < 0.5f
            val total = when { count == 1 -> 4.4f; onMarket -> 6.5f; else -> min(3.2f * count, 9.6f) }
            merged[step] = onMarket
            width[step] = if (onMarket) 4.4f else total / count
            place[step] = if (onMarket) 0f else (lane - (count - 1) / 2f) * total / count * found.getValue(lines.first())
            clear[step] = if (count == 1 && ranked.first { it in family } == index) 1f else 0f
            if (everyone.size > 1) sharing += tracks[index].id
            if (count > 1 && ranked.first { it in found } == index) leading[step] = total + 2f
        }
        val open = FloatArray(list.size) { step ->
            ((step - 6).coerceAtLeast(0)..(step + 6).coerceAtMost(list.lastIndex)).minOf { clear[it] }
        }
        val lane = eased(place, 5)
        val stripeWidth = eased(width, 5)
        val casing = eased(open, 3)
        val points = list.map { it.point }
        val moved = list.mapIndexed { step, item -> item.point + Art(-item.direction.y, item.direction.x) * lane[step] }
        val line = result.getOrPut(tracks[index].id, ::Ribbon)
        line.casing += runs(points, FloatArray(list.size) { if (merged[it]) 0f else leading[it] })
        line.trunkCasing += runs(points, FloatArray(list.size) { if (merged[it]) leading[it] else 0f })
        line.casing += runs(moved, FloatArray(list.size) { if (casing[it] > 0.05f) stripeWidth[it] + 2f * casing[it] else 0f })
        line.stripes += runs(moved, FloatArray(list.size) { if (merged[it]) 0f else stripeWidth[it] })
        line.trunk += runs(points, FloatArray(list.size) { if (merged[it] && leading[it] > 0f) 6.5f else 0f })
    }
    return result.filterKeys { it in sharing }
}

private fun eased(values: FloatArray, reach: Int): FloatArray {
    var result = values
    repeat(2) {
        result = FloatArray(result.size) { index ->
            val radius = minOf(reach, index, result.lastIndex - index)
            (index - radius..index + radius).sumOf { result[it].toDouble() }.toFloat() / (2 * radius + 1)
        }
    }
    return result
}

private fun runs(points: List<Art>, widths: FloatArray): List<Stripe> = buildList {
    val steps = widths.map { round(it * 8f) / 8f }
    var start = 0
    while (start < points.lastIndex) {
        var end = start + 1
        while (end < points.lastIndex && steps[end] == steps[start]) end++
        if (steps[start] > 0f) add(Stripe(points.subList(start, end + 1), steps[start]))
        start = end
    }
}

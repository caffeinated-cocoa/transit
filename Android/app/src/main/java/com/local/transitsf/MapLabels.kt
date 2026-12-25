package com.local.transitsf

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import kotlin.math.PI
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

internal data class MapMark(val bounds: RectF, val route: String? = null, val draw: (Canvas, Paint, Float) -> Unit)

internal class MapLabels(
    private val data: MapData,
    private val layout: TrackLayout,
    private val places: List<Place>,
    private val riderStop: RiderStop?,
    private val ink: MapInk,
    private val scale: Float,
) {
    private val unit = scale.coerceAtLeast(0.08f).pow(-0.66f).coerceIn(0.54f, 1.3f)
    private val detail = when { scale >= 2f -> 2; scale >= 0.9f -> 1; else -> 0 }
    private val obstacles = Obstacles()
    private val marks = ArrayList<MapMark>()
    private val measurer = Paint(Paint.ANTI_ALIAS_FLAG)
    private val compass = listOf(Art(0f, -1f), Art(0f, 1f), Art(1f, 0f), Art(-1f, 0f),
        Art(1f, -1f), Art(-1f, 1f), Art(1f, 1f), Art(-1f, -1f))

    fun build(): List<MapMark> {
        for (track in layout.tracks) {
            if (layout.focused != null && track.id != layout.focused) continue
            val points = track.path.points
            for ((a, b) in points.zipWithNext()) {
                val size = ceil(a.distance(b) / 4f).toInt().coerceAtLeast(1)
                for (part in 0 until size) {
                    val from = a.at(b, part.toFloat() / size)
                    val to = a.at(b, (part + 1f) / size)
                    obstacles.add(RectF(minOf(from.x, to.x) - 2.4f, minOf(from.y, to.y) - 2.4f,
                        maxOf(from.x, to.x) + 2.4f, maxOf(from.y, to.y) + 2.4f))
                }
            }
        }
        for (station in layout.stations + layout.quietStations) {
            if (station.minor && detail < 2 && layout.focused == null) continue
            val footprint = RectF(minOf(station.start.x, station.end.x), minOf(station.start.y, station.end.y),
                maxOf(station.start.x, station.end.x), maxOf(station.start.y, station.end.y))
            footprint.inset(-4f, -4f)
            obstacles.add(footprint)
        }
        for (place in places) place(place)
        riderStop?.let { stop ->
            obstacles.add(box(stop.point, 16f, 16f))
            caption(stop.name, listOf(stop.point), 11.5f, mapBold, ink.land, pill = ink.type,
                reach = 8f, gaps = listOf(4f, 10f, 18f, 28f, 36f))
        }

        val quietStations = layout.quietStations.toSet()
        val stations = (layout.stations + layout.quietStations).filter {
            it.named && (riderStop == null || riderStop.point.distance(it.center) >= 5f) && when {
                it in quietStations -> it.terminal || detail == 2
                layout.focused != null -> detail >= 1 || it.terminal || it.transfer
                detail == 2 -> true
                detail == 1 -> it.terminal || it.transfer || (it.shared && !it.local)
                else -> it.terminal || it.name in anchorStations
            }
        }
        val sorted = stations.sortedByDescending {
            when { it in quietStations -> 1; it.terminal -> 5; it.shared -> 4; it.transfer -> 3; it.local -> 0; else -> 2 }
        }
        val named = mutableSetOf<String>()
        fun addStation(station: StationMark) {
            val major = station.terminal || station.transfer || station.shared
            val alts = (layout.stations + layout.quietStations).filter { !it.named && it.name == station.name }.map { it.center }
            val directions = if (station.name.endsWith("& Mission"))
                listOf(compass[4], compass[6], compass[2], compass[0], compass[1], compass[3], compass[7], compass[5])
            else compass
            val lines = station.members.map { it.first.id }.distinct()
            if (caption(mapStopName(station.name, lines.singleOrNull()), listOf(station.center) + alts, 10f,
                    if (major) mapBold else mapMedium, if (major) ink.type else ink.minor,
                    opacity = if (station in quietStations) 0.58f else 1f,
                    reach = 3.7f, directions = directions,
                    gaps = when {
                        station.terminal -> listOf(4.5f, 6f, 9f, 13f, 18f, 24f, 32f, 40f)
                        major -> listOf(3f, 6f, 9f, 13f, 18f, 25f)
                        else -> listOf(3f, 6f)
                    })) named += stationKey(station.name)
        }
        sorted.filter { it.terminal }.forEach(::addStation)
        for (track in layout.tracks.sortedBy { it.id in layout.quiet }) {
            if (layout.focused == null || layout.focused == track.id) badges(track)
        }
        sorted.filterNot { it.terminal }.forEach(::addStation)
        if (layout.focused == null) {
            val emblems = ArrayList<Art>()
            for (area in data.neighborhoods) {
                if (detail == 0 && area.name !in anchorDistricts) continue
                if (stationKey(area.name) in named) continue
                if (detail == 0) smallRegion(area, ink.geographic) else landmark(area, emblems, district = true)
            }
            for (area in data.regionalNames) smallRegion(area, ink.geographic)
            smallRegion(Landmark("SAN FRANCISCO BAY", listOf(Art(540f, 50f))), ink.maritime)
            for (landmark in data.regionalLandmarks) landmark(landmark, emblems)
            if (detail > 0) for (landmark in data.landmarks) {
                val key = stationKey(landmark.name)
                if (key !in named && landmark(landmark, emblems)) named += key
            }
        }
        if (detail == 2) for (street in data.streets.filter { it.name.isNotBlank() }) {
            val path = Polyline(street.points)
            if (path.length < 40f) continue
            caption(street.name, listOf(path.at(path.length * 0.52f), path.at(path.length * 0.2f)), 7f, mapMedium,
                ink.streetName, gaps = listOf(2f), directions = compass.take(2))
        }
        return marks
    }

    private fun badges(track: Track) {
        val trackColor = ink.route(track)
        val id = track.line.label
        val label = if (track.line.mode == "train") "Caltrain" else id
        val path = track.path
        val sections = layout.branches.getValue(track.id).filter { it.size > 1 }.map(::Polyline)
        val branches = if (layout.focused != null || sections.isEmpty()) listOf(path) else sections
        val ends = listOf(path.points.first(), path.points.last())
        val used = mutableSetOf<Art>()
        for (end in ends) {
            val options = branches.flatMap { part ->
                (0..min(15, (part.length / 7f).toInt())).flatMap { step ->
                    val along = min(part.length, 6f + step * 7f)
                    listOf(part.at(along), part.at(part.length - along))
                }
            }.distinct().filter { point -> used.none { it.distance(point) < 45f } }
                .sortedBy { it.distance(end) }
            val placed = caption(label, options, 10.4f, mapBold, ink.legible(trackColor), pill = trackColor,
                opacity = if (track.id in layout.quiet) 0.58f else 1f, route = track.id,
                reach = 2f, gaps = listOf(2f, 4f, 7f, 11f, 18f))
            if (placed) marks.last().bounds.let { used += Art(it.centerX(), it.centerY()) }
        }
    }

    private fun smallRegion(area: Landmark, color: Int) {
        caption(area.name, area.spots, 6.2f, mapBold, color, tracking = true,
            gaps = listOf(0f, 4f), directions = listOf(Art(0f, 0f)) + compass)
    }

    private fun landmark(area: Landmark, nearby: MutableList<Art>, district: Boolean = false): Boolean {
        for (point in area.spots) {
            if (nearby.any { it.distance(point) < 46f * unit }) continue
            val iconArea = box(point, 15f * unit, 14f * unit)
            if (obstacles.intersects(iconArea)) continue
            val labelPoint = if (area.icon.isEmpty()) point else point + Art(0f, 8f * unit)
            val placed = caption(area.name, listOf(labelPoint), if (district) 6.6f else 7.9f, mapBold,
                ink.geographic, tracking = district, gaps = listOf(0f, 3f),
                directions = listOf(Art(0f, 1f), Art(1f, 0f), Art(-1f, 0f)))
            if (!placed) continue
            nearby += point
            if (area.icon.isNotEmpty()) {
                obstacles.add(iconArea)
                val color = if (area.color != 0) rgb(area.color) else if (area.icon in waterIcons) ink.maritime else mix(ink.parkEdge, ink.geographic, 0.72f)
                marks += MapMark(iconArea) { canvas, paint, alpha -> drawMapIcon(canvas, paint, point, unit, area.icon, color, alpha * 0.86f) }
            }
            return true
        }
        return false
    }

    private fun place(place: Place) {
        val point = data.projection.point(place.geo)
        val named = place.kind !in listOf("home", "work")
        val center = point + Art(0f, if (named) 0f else -25f * unit)
        val side = if (named) 17f * unit else 24f * unit
        val square = box(center, side, side)
        val full = RectF(square).apply { union(box(point, 8f * unit, 8f * unit)) }
        obstacles.add(full)
        marks += MapMark(full) { canvas, paint, alpha ->
            paint.ink(ink.sign, alpha, 1.4f * unit)
            canvas.drawLine(point.x, point.y, center.x, center.y, paint)
            paint.ink(ink.sign, alpha)
            canvas.drawCircle(point.x, point.y, 3.5f * unit, paint)
            canvas.drawRoundRect(square, 4f * unit, 4f * unit, paint)
            drawMapIcon(canvas, paint, center, 0.9f * unit, place.icon, Color.WHITE, alpha)
        }
        if (named) caption(place.name, listOf(point), 10.5f, mapBold, ink.type, pill = ink.land, reach = side / 2f, gaps = listOf(3f, 7f, 12f))
    }

    private fun caption(
        title: String, spots: List<Art>, textSize: Float, font: Typeface, color: Int,
        pill: Int? = null, opacity: Float = 1f, route: String? = null, reach: Float = 0f,
        gaps: List<Float>, directions: List<Art> = compass, tracking: Boolean = false,
    ): Boolean {
        val full = title.split('\n')
        val compact = when {
            " & " in title -> title.replaceFirst(" & ", " &\n").split('\n')
            ' ' in title && full.size == 1 -> title.replaceRange(title.lastIndexOf(' '), title.lastIndexOf(' ') + 1, "\n").split('\n')
            else -> full
        }
        val size = textSize * unit
        measurer.textSize = size
        measurer.typeface = font
        for (lines in listOf(full, compact).distinct()) {
            val spacing = if (tracking) size * 0.12f else 0f
            val width = lines.maxOf { measurer.measureText(it) + spacing * (it.length - 1).coerceAtLeast(0) } +
                if (pill == null) 0f else 8f * unit
            val height = (size * 1.05f) * lines.size + if (pill == null) 0f else 4.5f * unit
            for (spot in spots) for (gap in gaps) for (direction in directions) {
                val center = Art(spot.x + direction.x * (width / 2f + reach + gap * unit),
                    spot.y + direction.y * (height / 2f + reach + gap * unit))
                val box = box(center, width, height)
                val reserved = RectF(box).apply { inset(-unit, -unit) }
                if (obstacles.intersects(reserved)) continue
                obstacles.add(reserved)
                marks += MapMark(box, route) { canvas, paint, alpha ->
                    if (pill != null) {
                        paint.ink(pill, alpha * opacity)
                        canvas.drawRoundRect(box, 2.5f * unit, 2.5f * unit, paint)
                    }
                    paint.ink(color, alpha * opacity)
                    paint.textSize = size
                    paint.typeface = font
                    val baseline = center.y - (paint.ascent() + paint.descent()) / 2f - (lines.size - 1) * size * 0.525f
                    for ((index, line) in lines.withIndex()) {
                        val y = baseline + index * size * 1.05f
                        if (!tracking) {
                            paint.textAlign = Paint.Align.CENTER
                            canvas.drawText(line, center.x, y, paint)
                        } else {
                            paint.textAlign = Paint.Align.LEFT
                            var x = center.x - (paint.measureText(line) + spacing * (line.length - 1)) / 2f
                            for (letter in line) {
                                val character = letter.toString()
                                canvas.drawText(character, x, y, paint)
                                x += paint.measureText(character) + spacing
                            }
                        }
                    }
                }
                return true
            }
        }
        return false
    }

    companion object {
        private fun mapStopName(value: String, line: String?): String {
            if (value == "16th & Mission") return "16th St Mission"
            if (value == "24th & Mission") return "24th St Mission"
            val name = stopName(value)
            val parts = name.split(" & ")
            val own = line?.let(ownStreets::get).orEmpty()
            if (parts.size == 2) {
                if (parts[0] in own && parts[1] != "San Jose") return parts[1]
                if (parts[1] in own) return parts[0]
            }
            return name
        }

        private val ownStreets = mapOf(
            "14" to listOf("Mission"), "14R" to listOf("Mission"), "22" to listOf("Fillmore"),
            "24" to listOf("Divisadero", "Castro"), "49" to listOf("Van Ness", "Mission", "Ocean"),
            "J" to listOf("Church"), "K" to listOf("Ocean"), "L" to listOf("Taraval"), "N" to listOf("Judah"),
        )
        private val anchorDistricts = setOf("RICHMOND", "SUNSET", "MISSION", "SOMA")
        private val anchorStations = setOf("Embarcadero", "Powell", "Castro", "16th & Mission", "Balboa Park", "West Portal",
            "Ocean Beach", "SF Zoo", "Fisherman’s Wharf", "Marina", "Daly City", "4th & King", "Millbrae")
        private val waterIcons = setOf("airplane", "sailboat.fill", "surfboard.fill", "water.waves", "ferry.fill", "wind", "beach.umbrella.fill")
    }
}

private class Obstacles {
    private val cells = HashMap<Long, MutableList<RectF>>()
    fun add(rect: RectF) = eachCell(rect) { cell ->
        cells.getOrPut(cell, ::mutableListOf).add(rect)
        false
    }
    fun intersects(rect: RectF) = eachCell(rect) { cell -> cells[cell]?.any { RectF.intersects(it, rect) } == true }
    private inline fun eachCell(rect: RectF, visit: (Long) -> Boolean): Boolean {
        val left = floor(rect.left / 16f).toInt()
        val right = floor(rect.right / 16f).toInt()
        val top = floor(rect.top / 16f).toInt()
        val bottom = floor(rect.bottom / 16f).toInt()
        for (x in left..right) for (y in top..bottom) {
            if (visit((x.toLong() shl 32) xor (y.toLong() and 0xFFFFFFFFL))) return true
        }
        return false
    }
}

internal fun box(center: Art, width: Float, height: Float) =
    RectF(center.x - width / 2f, center.y - height / 2f, center.x + width / 2f, center.y + height / 2f)

/** Original native drawings, in a 16-point square; icon identifiers are semantic hints from the source map. */
internal fun drawMapIcon(canvas: Canvas, paint: Paint, center: Art, unit: Float, name: String, color: Int, opacity: Float = 1f) {
    canvas.save()
    canvas.translate(center.x, center.y)
    canvas.scale(unit, unit)
    paint.ink(color, opacity)
    fun poly(vararg points: Float, closed: Boolean = true) {
        val path = Path().apply {
            moveTo(points[0], points[1])
            for (i in 2 until points.size step 2) lineTo(points[i], points[i + 1])
            if (closed) close()
        }
        canvas.drawPath(path, paint)
    }
    fun flag(vararg colors: Int) {
        val height = 9.2f / colors.size
        for ((index, stripe) in colors.withIndex()) {
            paint.ink(rgb(stripe), opacity)
            canvas.drawRect(-6f, -5.5f + index * height, 6f, -5.5f + (index + 1f) * height, paint)
        }
        paint.ink(color, opacity, 1.3f)
        canvas.drawLine(-6.5f, -6f, -6.5f, 6.5f, paint)
    }
    when {
        name == "home" -> {
            poly(-7f, -1f, 0f, -7f, 7f, -1f, 5f, -1f, 5f, 6f, 1.5f, 6f, 1.5f, 1f, -1.5f, 1f, -1.5f, 6f, -5f, 6f, -5f, -1f)
        }
        name == "work" -> {
            paint.ink(color, opacity, 1f)
            canvas.drawRoundRect(-2.6f, -5.5f, 2.6f, 0f, 1f, 1f, paint)
            paint.ink(color, opacity)
            canvas.drawRoundRect(-7f, -3f, 7f, 6f, 1.4f, 1.4f, paint)
        }
        name == "heart" -> {
            val heart = Path().apply {
                moveTo(0f, 6.5f)
                cubicTo(-1.5f, 4.7f, -7f, 1.3f, -7f, -2.5f)
                cubicTo(-7f, -6.3f, -2.5f, -7f, 0f, -3.7f)
                cubicTo(2.5f, -7f, 7f, -6.3f, 7f, -2.5f)
                cubicTo(7f, 1.3f, 1.5f, 4.7f, 0f, 6.5f)
                close()
            }
            canvas.drawPath(heart, paint)
        }
        name == "star" -> {
            val vertices = FloatArray(20) { index ->
                val angle = index / 2 * PI / 5 - PI / 2
                val radius = if ((index / 2) % 2 == 0) 7f else 3.1f
                radius * (if (index % 2 == 0) cos(angle) else sin(angle)).toFloat()
            }
            poly(*vertices)
        }
        name == "health" -> {
            canvas.drawRoundRect(-2.1f, -7f, 2.1f, 7f, 0.8f, 0.8f, paint)
            canvas.drawRoundRect(-7f, -2.1f, 7f, 2.1f, 0.8f, 0.8f, paint)
        }
        name == "coffee" -> {
            paint.ink(color, opacity, 1.3f)
            canvas.drawOval(1f, -3.6f, 7f, 2.1f, paint)
            paint.ink(color, opacity)
            canvas.drawRoundRect(-5.4f, -5.1f, 3.7f, 3.5f, 2f, 2f, paint)
            canvas.drawRoundRect(-7f, 4.5f, 6f, 6f, 0.8f, 0.8f, paint)
        }
        name == "school" || name.contains("graduationcap") -> {
            poly(-7f, -1.7f, 0f, -5.7f, 7f, -1.7f, 0f, 2.3f)
            poly(-4.7f, 1.8f, 0f, 4.1f, 4.7f, 1.8f, 4.7f, 4.1f, 0f, 6.5f, -4.7f, 4.1f)
        }
        name == "gym" -> {
            canvas.drawRoundRect(-7f, -4.9f, -3.3f, 4.9f, 0.8f, 0.8f, paint)
            canvas.drawRoundRect(3.3f, -4.9f, 7f, 4.9f, 0.8f, 0.8f, paint)
            canvas.drawRect(-4f, -1.4f, 4f, 1.4f, paint)
        }
        name == "food" -> {
            for (x in listOf(-5.5f, -3.5f, -1.5f)) canvas.drawRect(x, -6f, x + 1.1f, -1f, paint)
            canvas.drawRoundRect(-5.5f, -2.6f, -0.4f, 0f, 1.2f, 1.2f, paint)
            canvas.drawRoundRect(-3.7f, -1f, -2.1f, 6f, 0.8f, 0.8f, paint)
            poly(4.5f, -6f, 4.5f, 6f, 2.8f, 6f, 2.8f, 1f, 1.5f, 0.2f, 2.1f, -3.5f)
        }
        name == "friends" -> {
            for (x in listOf(-3.9f, 3.9f)) {
                canvas.drawCircle(x, -3.4f, 2.4f, paint)
                canvas.drawRoundRect(x - 3.2f, 0f, x + 3.2f, 5.8f, 2f, 2f, paint)
            }
        }
        name == "shopping" -> {
            poly(-6f, -3.2f, 6.8f, -3.2f, 5.2f, 2.6f, -4f, 2.6f)
            paint.ink(color, opacity, 1f)
            poly(-7.5f, -5.3f, -6f, -5.3f, -3.7f, 3.7f, 5.7f, 3.7f, closed = false)
            paint.ink(color, opacity)
            canvas.drawCircle(-2.8f, 5.7f, 1.15f, paint)
            canvas.drawCircle(4.4f, 5.7f, 1.15f, paint)
        }
        name == "rainbow" -> flag(0xD9685F, 0xE39B55, 0xE5C95C, 0x72A968, 0x5C8FC4, 0x8B73B5)
        name == "transgender" -> flag(0x7CC4EA, 0xF0A9BC, 0xF7F6F3, 0xF0A9BC, 0x7CC4EA)
        name == "leather" -> flag(0x26272B, 0x3D5BA9, 0x26272B, 0x3D5BA9, 0xF4F4F2, 0x3D5BA9, 0x26272B, 0x3D5BA9, 0x26272B)
        name == "airplane" -> poly(0f, -7f, 1.4f, -4f, 1.4f, -1.5f, 7f, 2.2f, 7f, 3.9f, 1.3f, 1.9f, 1.2f, 5f,
            3f, 6.3f, 3f, 7f, 0f, 6.5f, -3f, 7f, -3f, 6.3f, -1.2f, 5f, -1.3f, 1.9f, -7f, 3.9f, -7f, 2.2f, -1.4f, -1.5f, -1.4f, -4f)
        name.contains("sailboat") -> {
            poly(0f, -7f, 0f, 2f, -5.5f, 2f)
            poly(1.2f, -5f, 5f, 2f, 1.2f, 2f)
            poly(-7f, 3f, 7f, 3f, 4f, 6f, -4f, 6f)
        }
        name.contains("mountain") -> poly(-7f, 5f, -2f, -5.5f, 1f, 0f, 3.5f, -3.8f, 7f, 5f)
        name in setOf("building.columns.fill", "cityHall", "pagoda", "onionDome") -> {
            poly(-7f, -1f, 0f, -6.5f, 7f, -1f)
            for (i in -2..2) canvas.drawRect(i * 2.3f - 0.65f, 0.2f, i * 2.3f + 0.65f, 4.5f, paint)
            canvas.drawRect(-6.5f, 4.8f, 6.5f, 6f, paint)
        }
        name in setOf("sutroTower", "antenna.radiowaves.left.and.right") -> {
            paint.ink(rgb(0xC4533D), opacity, 1.1f)
            for (leg in -1..1) poly(leg * 4.4f, 7f, leg * 2f, -0.5f, leg * 3.2f, -3.4f, leg * 3.2f, -7.4f, closed = false)
            for (y in listOf(3.6f, -0.5f, -3.4f)) canvas.drawLine(-3.3f, y, 3.3f, y, paint)
        }
        name == "lantern" -> {
            paint.ink(rgb(0xCC4937), opacity)
            canvas.drawOval(-5.4f, -4.2f, 5.4f, 4.2f, paint)
            paint.ink(rgb(0xD9A441), opacity, 0.9f)
            canvas.drawOval(-2.3f, -4.2f, 2.3f, 4.2f, paint)
            canvas.drawLine(0f, -6.5f, 0f, 6.5f, paint)
        }
        name == "papelPicado" -> {
            for ((index, fill) in listOf(0xD9578A, 0xE8A13C, 0x3FA796).withIndex()) {
                val x = (index - 1f) * 4.6f
                paint.ink(rgb(fill), opacity)
                poly(x - 2f, -2.7f, x + 2f, -2.7f, x + 2f, 3.5f, x, 2.2f, x - 2f, 3.5f)
            }
            paint.ink(color, opacity, 0.8f)
            canvas.drawLine(-7.5f, -4.7f, 7.5f, -4.7f, paint)
        }
        name == "peace" -> {
            paint.ink(color, opacity, 1.3f)
            canvas.drawCircle(0f, 0f, 5.8f, paint)
            poly(-4f, 4f, 0f, 0f, 4f, 4f, closed = false)
            canvas.drawLine(0f, -5.8f, 0f, 5.8f, paint)
        }
        name == "gem" -> {
            paint.ink(rgb(0x6FB0D8), opacity)
            poly(-6.7f, -1.8f, -3.7f, -5f, 3.7f, -5f, 6.7f, -1.8f, 0f, 6.5f)
        }
        name.contains("tree") || name.contains("leaf") -> {
            poly(0f, -7f, 5f, 1f, 3.5f, 1f, 6.3f, 4f, 1.1f, 4f, 1.1f, 6.5f, -1.1f, 6.5f, -1.1f, 4f, -6.3f, 4f, -3.5f, 1f, -5f, 1f)
        }
        name.contains("paw") -> {
            canvas.drawOval(-3.7f, -0.5f, 3.7f, 5.7f, paint)
            for ((x, y) in listOf(-4.6f to -1.9f, -1.8f to -4.7f, 1.8f to -4.7f, 4.6f to -1.9f)) canvas.drawCircle(x, y, 1.55f, paint)
        }
        name.contains("wave") || name == "wind" -> {
            paint.ink(color, opacity, 1.3f)
            for (y in listOf(-3f, 0f, 3f)) poly(-6f, y, -3f, y - 1.4f, 0f, y, 3f, y + 1.4f, 6f, y, closed = false)
        }
        name.contains("sun") -> {
            canvas.drawCircle(0f, 0f, 3.7f, paint)
            paint.ink(color, opacity, 1.4f)
            for (i in 0 until 8) {
                canvas.drawLine(0f, -5.3f, 0f, -7.1f, paint)
                canvas.rotate(45f)
            }
        }
        else -> {
            canvas.drawCircle(0f, -1.5f, 4.6f, paint)
            poly(-3.4f, 1f, 3.4f, 1f, 0f, 6.6f)
        }
    }
    canvas.restore()
}

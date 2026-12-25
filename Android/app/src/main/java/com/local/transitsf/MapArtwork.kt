package com.local.transitsf

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import kotlin.math.atan2
import kotlin.math.ln
import kotlin.math.pow
import kotlin.math.round

internal fun rgb(hex: Int) = hex or (0xFF shl 24)
internal fun mix(a: Int, b: Int, fraction: Float): Int {
    fun channel(x: Int, y: Int) = (x + (y - x) * fraction).toInt()
    return Color.rgb(channel(Color.red(a), Color.red(b)), channel(Color.green(a), Color.green(b)), channel(Color.blue(a), Color.blue(b)))
}

internal class MapInk(val dark: Boolean) {
    private fun tone(light: Int, dim: Int) = rgb(if (dark) dim else light)
    val water = tone(0xBCE4F4, 0x17324A)
    val land = tone(0xF7F4EC, 0x26292D)
    val shore = tone(0xA5D6EA, 0x2C4B63)
    val park = tone(0xD5EDC5, 0x263E31)
    val parkEdge = tone(0xC6E4B4, 0x304A3B)
    val street = tone(0xFFFFFF, 0x393E44)
    val streetName = tone(0x8B8B8F, 0x8E959C)
    val geographic = tone(0x77787C, 0x9DA3A9)
    val maritime = tone(0x4A90B8, 0x7FAFD0)
    val stop = tone(0xFFFFFF, 0xF0F2F4)
    val rim = tone(0x2B2D31, 0x1B1D20)
    val type = tone(0x2B2D31, 0xF2F3F5)
    val minor = tone(0x55585E, 0xC5CACF)
    val sign = tone(0xBC7468, 0xC98073)
    val trunk = tone(0x596D76, 0x9BAEB4)
    fun route(track: Track) = if (dark) mix(track.color, Color.WHITE, 0.23f) else track.color
    fun legible(color: Int) = if (Color.luminance(color) > 0.177) rgb(0x111C20) else Color.WHITE
}

internal class Shape(points: List<Art>, closed: Boolean = false) {
    val bounds = RectF(points.minOf { it.x }, points.minOf { it.y }, points.maxOf { it.x }, points.maxOf { it.y }).apply {
        inset(-9f, -9f)
    }
    val path = Path().apply {
        moveTo(points.first().x, points.first().y)
        for (point in points.drop(1)) lineTo(point.x, point.y)
        if (closed) close()
    }
    fun touches(visible: RectF) = RectF.intersects(bounds, visible)
}

internal class MapTerrain(data: MapData) {
    val shores = data.shores.map { Shape(it, true) }
    val parks = data.parks.map { Shape(it, true) }
    val regionalParks = data.regionalParks.map { Shape(it, true) }
    val ridges = data.ridges.map(::Shape)
    val lakes = data.lakes.map { Shape(it, true) }
    val seam = Shape(data.seam)
    val streets = data.streets.map { it.major to Shape(it.points) }
    val goldenGate = Bridge(Art(172f, 100f), Art(112f, 42f), listOf(0.28f, 0.72f), emptyList(), 22f)
    val bay = Bridge(Art(570f, 238f), Art(652f, 158f), listOf(0.1f, 0.28f, 0.8f), listOf(0.38f, 0.6f), 14f)
}

internal class MapArtwork(
    private val data: MapData,
    private val terrain: MapTerrain,
    val layout: TrackLayout,
    private val places: List<Place>,
    val riderStop: RiderStop?,
    dark: Boolean,
) {
    val ink = MapInk(dark)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
    }
    private val branches = layout.branches.mapValues { (_, paths) -> paths.map(::Shape) }
    private val subway = layout.subway.map { it to Shape(it.points) }
    private val focused = layout.tracks.firstOrNull { it.id == layout.focused }
    private val focusShape = focused?.let { Shape(it.path.points) }
    private val bands = layout.ribbons.mapValues { (_, ribbon) ->
        fun paths(stripes: List<Stripe>) = stripes.map { Shape(it.points) to it.width }
        Band(paths(ribbon.stripes), paths(ribbon.casing), paths(ribbon.trunk), paths(ribbon.trunkCasing))
    }
    private val routeOrder = layout.tracks.sortedBy { it.line.mode == "bus" }
    private val subwayShader = subwayShader()
    private val labels = mutableMapOf<Float, List<MapMark>>()

    private data class Band(
        val stripes: List<Pair<Shape, Float>>, val casing: List<Pair<Shape, Float>>,
        val trunk: List<Pair<Shape, Float>>, val trunkCasing: List<Pair<Shape, Float>>,
    )

    fun marks(scale: Float): List<MapMark> {
        val stepped = 1.3f.pow(round(ln(scale.coerceAtLeast(0.05f)) / ln(1.3f)))
        return labels.getOrPut(stepped) {
            MapLabels(data, layout, places, riderStop, ink, stepped).build()
        }
    }

    fun draw(canvas: Canvas, visible: RectF, scale: Float, opening: Float) {
        canvas.drawColor(ink.water)
        val terrainAlpha = (opening / 0.24f).coerceIn(0f, 1f)
        val parkAlpha = ((opening - 0.12f) / 0.20f).coerceIn(0f, 1f)
        val streetAlpha = ((opening - 0.23f) / 0.22f).coerceIn(0f, 1f)
        val networkAlpha = ((opening - 0.32f) / 0.38f).coerceIn(0f, 1f)
        val labelsAlpha = ((opening - 0.62f) / 0.27f).coerceIn(0f, 1f)
        val fine = ((scale - 1.7f) / 0.4f).coerceIn(0f, 1f)
        for (shape in terrain.shores) if (shape.touches(visible)) {
            fill(canvas, shape.path, ink.land, terrainAlpha)
            stroke(canvas, shape.path, ink.shore, 1.1f, terrainAlpha)
        }
        if (terrain.seam.touches(visible)) stroke(canvas, terrain.seam.path, ink.land, 4f, terrainAlpha)
        for (shape in terrain.regionalParks) if (shape.touches(visible)) {
            stroke(canvas, shape.path, ink.parkEdge, 3f, parkAlpha)
            fill(canvas, shape.path, ink.park, parkAlpha)
        }
        for (shape in terrain.ridges) if (shape.touches(visible)) stroke(canvas, shape.path, ink.parkEdge, 9f, parkAlpha)
        for (shape in terrain.parks) if (shape.touches(visible)) stroke(canvas, shape.path, ink.parkEdge, 3f, parkAlpha)
        for (shape in terrain.parks) if (shape.touches(visible)) {
            fill(canvas, shape.path, ink.park, parkAlpha)
            stroke(canvas, shape.path, ink.park, 1.6f, parkAlpha)
        }
        for (shape in terrain.lakes) if (shape.touches(visible)) {
            fill(canvas, shape.path, ink.water, parkAlpha)
            stroke(canvas, shape.path, ink.shore, 1.1f, parkAlpha)
        }
        for ((major, shape) in terrain.streets) if (shape.touches(visible) && (major || fine > 0f)) {
            stroke(canvas, shape.path, ink.street, if (major) 3f else 2f, streetAlpha * if (major) 1f else fine)
        }
        if (networkAlpha > 0f) {
            drawRoutes(canvas, visible, networkAlpha)
            val bridgeOpacity = (if (focused == null) 1f else 0.4f) * networkAlpha
            terrain.goldenGate.draw(canvas, visible, paint, if (ink.dark) 0xD9603F else 0xCB4A30, 0x9A3421, 0xE2694D, bridgeOpacity)
            terrain.bay.draw(canvas, visible, paint, if (ink.dark) 0x8797A0 else 0x94A3AA, 0x6E7E86, 0xB9C5CA, bridgeOpacity)
            if (visible.contains(442f, 41f)) {
                paint.ink(ink.geographic, bridgeOpacity)
                canvas.drawRoundRect(434f, 39f, 446f, 44.5f, 1.5f, 1.5f, paint)
                canvas.drawCircle(450f, 31f, 2.1f, paint)
                paint.ink(ink.geographic, bridgeOpacity, 2.4f)
                canvas.drawLine(450f, 43f, 450f, 31f, paint)
            }
            for (station in layout.stations) {
                if (riderStop?.point?.distance(station.center)?.let { it < 5f } == true) continue
                val alpha = if (focused != null || !station.minor) 1f else fine
                if (alpha > 0f) drawStation(canvas, station, visible, alpha * networkAlpha)
            }
            for (station in layout.quietStations) if (station.terminal || fine > 0f) drawStation(canvas, station, visible, 0.52f * networkAlpha)
            if (riderStop != null && focused != null) {
                dot(canvas, riderStop.point, 7.75f, ink.land, networkAlpha)
                dot(canvas, riderStop.point, 6.5f, ink.route(focused), networkAlpha)
                dot(canvas, riderStop.point, 3.4f, ink.stop, networkAlpha)
            }
        }
        if (labelsAlpha > 0f) for (mark in marks(scale)) {
            if (RectF.intersects(mark.bounds, visible)) mark.draw(canvas, paint, labelsAlpha)
        }
    }

    private fun drawRoutes(canvas: Canvas, visible: RectF, alpha: Float) {
        val focusAlpha = (if (focused == null) 1f else 0.17f) * alpha
        for ((section, shape) in subway) if (shape.touches(visible)) {
            val quiet = section.routes.all { it in layout.quiet }
            if (!quiet) stroke(canvas, shape.path, ink.land, 9f, focusAlpha)
            paint.ink(ink.trunk, focusAlpha * if (quiet) 0.42f else 1f, if (quiet) 3.4f else 6.5f)
            paint.shader = subwayShader
            canvas.drawPath(shape.path, paint)
            paint.shader = null
        }
        fun drawBand(parts: List<Pair<Shape, Float>>, color: Int, opacity: Float, scale: Float = 1f) {
            for ((shape, width) in parts) if (shape.touches(visible)) stroke(canvas, shape.path, color, width * scale, opacity)
        }
        val near = routeOrder.filter { it.id !in layout.quiet }
        for (track in routeOrder) if (track.id in layout.quiet) {
            val band = bands[track.id]
            if (band != null) {
                drawBand(band.trunk, ink.trunk, focusAlpha * 0.42f, 0.75f)
                drawBand(band.stripes, ink.route(track), focusAlpha * 0.42f, 0.8f)
            } else for (shape in branches.getValue(track.id)) if (shape.touches(visible)) {
                stroke(canvas, shape.path, ink.route(track), 3.4f, focusAlpha * 0.42f)
            }
        }
        for (track in near) bands[track.id]?.let { drawBand(it.trunkCasing, ink.land, focusAlpha) }
        for (track in near) bands[track.id]?.let { drawBand(it.trunk, ink.trunk, focusAlpha) }
        for (track in near) {
            if (track === focused) continue
            val band = bands[track.id]
            if (band != null) {
                drawBand(band.casing, ink.land, focusAlpha)
                drawBand(band.stripes, ink.route(track), focusAlpha)
            } else for (shape in branches.getValue(track.id)) if (shape.touches(visible)) {
                stroke(canvas, shape.path, ink.land, 6.4f, focusAlpha)
                stroke(canvas, shape.path, ink.route(track), 4.4f, focusAlpha)
            }
        }
        if (focused != null && focusShape != null && focusShape.touches(visible)) {
            stroke(canvas, focusShape.path, ink.land, 6.4f, alpha)
            stroke(canvas, focusShape.path, ink.route(focused), 4.4f, alpha)
        }
    }

    private fun drawStation(canvas: Canvas, station: StationMark, visible: RectF, alpha: Float) {
        val center = station.center
        if (center.x !in visible.left - 25f..visible.right + 25f || center.y !in visible.top - 25f..visible.bottom + 25f) return
        if (station.shared && station.local) {
            for ((_, stop) in station.members) dot(canvas, stop.point, 1.35f, ink.stop, alpha)
        } else if (station.shared) {
            val length = station.start.distance(station.end)
            val reach = length.coerceAtLeast(4.4f) / 2f + 3.1f
            val d = station.end - station.start
            canvas.save()
            canvas.translate(center.x, center.y)
            canvas.rotate(atan2(d.y, d.x) * 57.29578f)
            paint.ink(ink.stop, alpha)
            canvas.drawRoundRect(-reach, -2.9f, reach, 2.9f, 2.9f, 2.9f, paint)
            paint.ink(ink.rim, alpha, 1.25f)
            canvas.drawRoundRect(-reach, -2.9f, reach, 2.9f, 2.9f, 2.9f, paint)
            canvas.restore()
        } else {
            val large = station.terminal || (station.transfer && station.named)
            val radius = if (large) 3.4f else if (station.local) 1.525f else 1.9f
            dot(canvas, center, radius, ink.stop, alpha)
            if (large) {
                paint.ink(ink.rim, alpha, 1.15f)
                canvas.drawCircle(center.x, center.y, radius, paint)
            }
        }
    }

    private fun subwayShader(): Shader? {
        val start = data.subwayStart
        val end = data.subwayDepartures.last().second
        fun color(id: String): Int? = layout.tracks.firstOrNull { it.id == id }?.let(ink::route)
        val stops = data.subwayDepartures.mapNotNull { (id, point) ->
            color(id)?.let { Triple(id, start.distance(point) / start.distance(end), it) }
        }.toMutableList()
        if (stops.isEmpty()) return null
        stops.add(0, Triple("start", 0f, color("K") ?: stops.first().third))
        if (color("L") != null && color("M") != null) {
            stops.add(stops.lastIndex, Triple("", (stops[stops.lastIndex - 1].second + 1f) / 2f, rgb(0x3F7FD0)))
        }
        val j = stops.indexOfFirst { it.first == "J" }
        if (j > 0) {
            val place = stops[j].second
            if (j + 1 < stops.size) stops.add(j + 1, Triple("", place + (stops[j + 1].second - place) * 0.4f, rgb(0xE0607A)))
            stops.add(j, Triple("", (stops[j - 1].second + place) / 2f, rgb(0xC9549A)))
        }
        return LinearGradient(start.x, start.y, end.x, end.y, stops.map { it.third }.toIntArray(),
            stops.map { it.second }.toFloatArray(), Shader.TileMode.CLAMP)
    }

    private fun fill(canvas: Canvas, path: Path, color: Int, alpha: Float) {
        paint.ink(color, alpha)
        canvas.drawPath(path, paint)
    }

    private fun stroke(canvas: Canvas, path: Path, color: Int, width: Float, alpha: Float) {
        paint.ink(color, alpha, width)
        canvas.drawPath(path, paint)
    }

    private fun dot(canvas: Canvas, point: Art, radius: Float, color: Int, alpha: Float) {
        paint.ink(color, alpha)
        canvas.drawCircle(point.x, point.y, radius, paint)
    }
}

internal fun Paint.ink(color: Int, opacity: Float = 1f, width: Float = 0f) {
    this.color = color
    alpha = (Color.alpha(color) * opacity).toInt().coerceIn(0, 255)
    style = if (width == 0f) Paint.Style.FILL else Paint.Style.STROKE
    strokeWidth = width
}

internal class Bridge(private val start: Art, end: Art, private val towers: List<Float>, islands: List<Float>, private val height: Float) {
    private val delta = end - start
    private val length = start.distance(end)
    private val normal = Art(delta.y / length * 2.3f, -delta.x / length * 2.3f).let { if (it.y > 0) it * -1f else it }
    private val posts = (listOf(0f, 1f) + towers + islands).sorted()
    private fun side(time: Float, sign: Float, up: Float = 0f) = start + delta * time + normal * sign + Art(0f, -up)
    private fun rise(time: Float): Float {
        val next = posts.indexOfFirst { it >= time }.coerceAtLeast(1)
        val a = posts[next - 1]
        val b = posts[next]
        val u = (time - a) / (b - a)
        val from = if (a in towers) height else 0f
        val to = if (b in towers) height else 0f
        val middle = when { from + to == 0f -> 0f; from == to -> -height * 0.75f; else -> height * 0.32f }
        return (1f - u) * (1f - u) * from + 2f * u * (1f - u) * middle + u * u * to
    }
    private fun road(drop: Float) = Shape(listOf(side(0f, 1f, -drop), side(1f, 1f, -drop), side(1f, -1f, -drop), side(0f, -1f, -drop)), true)
    private val road = road(0f)
    private val edge = road(1.8f)
    private val shadow = road(4f)
    private val span = (posts + (1 until 40).map { it / 40f }).sorted()
    private val farCable = Shape(span.map { side(it, 1f, rise(it)) })
    private val nearCable = Shape(span.map { side(it, -1f, rise(it)) })
    private val farTowers = towers.map { Shape(listOf(side(it, 1f, -6f), side(it, 1f, height))) }
    private val nearTowers = towers.map { Shape(listOf(side(it, -1f, -6f), side(it, -1f, height))) }
    private val braces = towers.flatMap { post -> listOf(1f, 0.62f).map { level ->
        Shape(listOf(side(post, 1f, height * level - 0.6f), side(post, -1f, height * level - 0.6f)))
    } }
    private val hangers = Path().apply {
        for (step in 1 until (length / 4f).toInt()) {
            val t = step * 4f / length
            val foot = side(t, -1f)
            val top = side(t, -1f, rise(t))
            moveTo(foot.x, foot.y)
            lineTo(top.x, top.y)
        }
    }

    fun draw(canvas: Canvas, visible: RectF, paint: Paint, face: Int, shade: Int, light: Int, alpha: Float) {
        if (!road.touches(visible) && !nearCable.touches(visible)) return
        fun draw(path: Path, color: Int, width: Float = 0f, opacity: Float = 1f) {
            paint.ink(rgb(color), alpha * opacity, width)
            canvas.drawPath(path, paint)
        }
        draw(shadow.path, 0, opacity = 0.07f)
        for (tower in farTowers) draw(tower.path, shade, 1.7f)
        draw(farCable.path, shade, 0.7f)
        draw(edge.path, shade)
        draw(road.path, light)
        for (brace in braces) draw(brace.path, shade, 1.5f)
        for (tower in nearTowers) draw(tower.path, face, 1.7f)
        draw(hangers, face, 0.35f, 0.55f)
        draw(nearCable.path, face, 0.9f)
    }
}

internal val mapMedium: Typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
internal val mapBold: Typeface = Typeface.create("sans-serif", Typeface.BOLD)

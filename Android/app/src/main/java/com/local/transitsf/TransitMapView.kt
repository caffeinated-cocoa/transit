package com.local.transitsf

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.os.Bundle
import android.os.SystemClock
import android.view.GestureDetector
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.View
import android.view.accessibility.AccessibilityManager
import android.view.accessibility.AccessibilityNodeInfo
import android.view.animation.PathInterpolator
import android.widget.OverScroller
import kotlin.math.abs
import kotlin.math.ln
import kotlin.math.min
import kotlin.math.roundToInt

internal enum class CameraTarget { CITY, LINE, RIDER, NETWORK }
internal data class CameraMove(val serial: Int, val target: CameraTarget)
internal data class MapInsets(val top: Float, val bottom: Float, val left: Float = 0f, val right: Float = 0f)
internal data class MapGlass(val height: Float, val width: Float? = null)

internal class TransitMapView(context: Context) : View(context) {
    private val density = resources.displayMetrics.density
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val fling = OverScroller(context)
    private val accessibility = context.getSystemService(AccessibilityManager::class.java)
    private var snapshot: Bitmap? = null
    private var outgoing: Bitmap? = null
    private val outgoingPaint = Paint(Paint.FILTER_BITMAP_FLAG)
    private var transitionStart = 0L
    private var art: MapArtwork? = null
    private var fleet = Fleet()
    private var rider = RiderContext(emptyList(), null)
    private var location: Art? = null
    private var focusPoint: Art? = null
    private var edge = MapInsets(0f, 0f)
    private var glass: MapGlass? = null
    private var appliedMove: CameraMove? = null
    private var move: CameraMove? = null
    private var animation: ValueAnimator? = null
    private var openingStart = 0L
    private var openingDuration = 0L
    private var openingRequested = 0L
    private var presented = false
    private var dirty = true
    private var scale = 1f
    private var translation = Art(0f, 0f)
    private var pinch = false
    private var pointer = -1
    private var onSelect: (String?) -> Unit = {}
    private var onPoint: ((Art) -> Unit)? = null
    private var onSkipOpening: (() -> Unit)? = null
    private val gesture = GestureDetector(context, object : GestureDetector.SimpleOnGestureListener() {
        override fun onDown(event: MotionEvent): Boolean {
            animation?.cancel()
            fling.forceFinished(true)
            return true
        }
        override fun onSingleTapConfirmed(event: MotionEvent): Boolean {
            val skip = onSkipOpening
            if (skip != null) {
                skip()
                return true
            }
            performClick()
            val point = toArtwork(Art(event.x, event.y))
            onPoint?.let { it(point); return true }
            val artwork = art ?: return true
            val badge = artwork.marks(scale / density).firstOrNull { it.route != null && it.bounds.contains(point.x, point.y) }
            val near = badge?.route ?: artwork.layout.tracks.map { it to it.path.match(point).error }
                .minByOrNull { it.second }?.takeIf { it.second * scale < 15f * density }?.first?.id
            if (near != null) performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
            onSelect(near)
            return true
        }
        override fun onDoubleTap(event: MotionEvent): Boolean {
            val screen = Art(event.x, event.y)
            val point = toArtwork(screen)
            val zoom = constrainZoom(scale * 2f)
            val mid = openCenter()
            go(point - (screen - mid) * (1f / zoom), zoom, true)
            return true
        }
        override fun onScroll(first: MotionEvent?, event: MotionEvent, dx: Float, dy: Float): Boolean {
            if (pinch || zoomDetector.isInProgress) return false
            translation = constrained(translation - Art(dx, dy), scale)
            changed()
            return true
        }
        override fun onFling(first: MotionEvent?, event: MotionEvent, vx: Float, vy: Float): Boolean {
            if (pinch) return false
            fling.fling(translation.x.roundToInt(), translation.y.roundToInt(), vx.roundToInt(), vy.roundToInt(),
                (width - WORLD_RIGHT * scale).toInt(), (-WORLD_LEFT * scale).toInt(),
                (height - WORLD_BOTTOM * scale).toInt(), (-WORLD_TOP * scale).toInt())
            postInvalidateOnAnimation()
            return true
        }
    })
    private val zoomDetector = ScaleGestureDetector(context, object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
        override fun onScaleBegin(detector: ScaleGestureDetector): Boolean {
            pinch = true
            animation?.cancel()
            fling.forceFinished(true)
            return true
        }
        override fun onScale(detector: ScaleGestureDetector): Boolean {
            val pivot = Art(detector.focusX, detector.focusY)
            val point = toArtwork(pivot)
            scale = constrainZoom(scale * detector.scaleFactor)
            translation = constrained(pivot - point * scale, scale)
            changed()
            return true
        }
        override fun onScaleEnd(detector: ScaleGestureDetector) {
            val whole = fitCity()
            val center = toArtwork(openCenter())
            if (abs(ln(scale / whole)) < 0.16f && center.distance(CITY) < 220f) go(CITY, whole, true)
        }
    }).apply { isQuickScaleEnabled = false }

    init {
        isClickable = true
        isFocusable = true
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_YES
    }

    fun show(
        artwork: MapArtwork?, fleet: Fleet, rider: RiderContext, location: Art?, focusPoint: Art?,
        insets: MapInsets, glass: MapGlass?, move: CameraMove?, opening: Long,
        onSkipOpening: (() -> Unit)?, onPoint: ((Art) -> Unit)?, onSelect: (String?) -> Unit,
    ) {
        // Preserve the previous map while Compose prepares a new layout off-thread.
        val next = artwork ?: art
        val changed = art !== next
        if (changed && presented && pointer < 0 && snapshot != null && openingDuration == 0L && !reduceMotion()) {
            outgoing?.recycle()
            outgoing = snapshot?.copy(Bitmap.Config.ARGB_8888, false)
            transitionStart = SystemClock.uptimeMillis()
        }
        art = next
        this.fleet = fleet
        this.rider = rider
        this.location = location
        this.focusPoint = focusPoint
        edge = insets
        this.glass = glass
        this.move = move
        this.onSelect = onSelect
        this.onPoint = onPoint
        this.onSkipOpening = onSkipOpening
        // The map may take longer to draw than the launch takes to stop asking for an opening.
        if (!presented) openingRequested = maxOf(openingRequested, opening)
        val description = if (artwork?.layout?.focused != null) {
            val label = artwork.layout.tracks.first { it.id == artwork.layout.focused }.line.label
            "Transit map, $label" + (artwork.riderStop?.let { ", ${it.name}" } ?: "")
        } else "Transit map"
        if (contentDescription != description) contentDescription = description
        if (!presented && width > 0 && artwork != null) present()
        if (changed) dirty = true
        applyMove()
        invalidate()
    }

    override fun performClick(): Boolean {
        super.performClick()
        return true
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (onSkipOpening == null) openingDuration = 0L
        if (event.actionMasked == MotionEvent.ACTION_DOWN) {
            pointer = event.getPointerId(0)
            pinch = false
            dirty = true
            parent.requestDisallowInterceptTouchEvent(true)
        }
        zoomDetector.onTouchEvent(event)
        if (!pinch || event.actionMasked == MotionEvent.ACTION_UP) gesture.onTouchEvent(event)
        if (event.actionMasked == MotionEvent.ACTION_UP || event.actionMasked == MotionEvent.ACTION_CANCEL) {
            parent.requestDisallowInterceptTouchEvent(false)
            pointer = -1
        }
        return true
    }

    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        info.addAction(AccessibilityNodeInfo.AccessibilityAction(ZOOM_IN, "Zoom in"))
        info.addAction(AccessibilityNodeInfo.AccessibilityAction(ZOOM_OUT, "Zoom out"))
        info.addAction(AccessibilityNodeInfo.AccessibilityAction(SHOW_CITY, "Show city"))
        if (onSkipOpening != null) info.addAction(AccessibilityNodeInfo.AccessibilityAction(CONTINUE, "Choose Lines"))
    }

    override fun performAccessibilityAction(action: Int, arguments: Bundle?): Boolean = when (action) {
        ZOOM_IN, ZOOM_OUT -> {
            go(toArtwork(openCenter()), scale * if (action == ZOOM_IN) 1.6f else 0.625f, true)
            true
        }
        SHOW_CITY -> {
            go(CITY, fitCity(), true)
            true
        }
        CONTINUE -> {
            onSkipOpening?.invoke()
            true
        }
        else -> super.performAccessibilityAction(action, arguments)
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        snapshot = null
        outgoing?.recycle()
        outgoing = null
        if (w == 0 || h == 0) return
        if (oldw <= 0 || oldh <= 0) {
            go(CITY, fitCity(), false)
        } else {
            translation = constrained(translation + Art((w - oldw) / 2f, (h - oldh) / 2f), scale)
        }
        changed()
    }

    override fun onDetachedFromWindow() {
        removeCallbacks(finishIntroduction)
        animation?.cancel()
        fling.forceFinished(true)
        outgoing?.recycle()
        outgoing = null
        super.onDetachedFromWindow()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        if (fling.computeScrollOffset()) {
            translation = Art(fling.currX.toFloat(), fling.currY.toFloat())
            dirty = true
            postInvalidateOnAnimation()
        }
        val artwork = art
        if (artwork == null || width == 0 || height == 0) {
            if (onSkipOpening == null) canvas.drawColor(artwork?.ink?.water ?: rgb(0xBCE4F4))
            return
        }
        // An AndroidView can be measured after its first update.
        if (!presented) { present(); applyMove() }
        val fraction = if (openingDuration <= 0L) 1f else ((SystemClock.uptimeMillis() - openingStart) / openingDuration.toFloat()).coerceIn(0f, 1f)
        val pace = if (onSkipOpening != null) Pace.first else Pace.usual
        val time = fraction * pace.total
        if (onSkipOpening != null && openingDuration > 0L) {
            // Starts with the whole city, then moves in as the details arrive.
            val t = ((time - 1.5f) / 1.9f).coerceIn(0f, 1f)
            val near = t * t * (3f - 2f * t)
            scale = min(width / 640f, height / 760f) * (1f + 0.6f * near)
            translation = Art(width / 2f, height / 2f) - Art(312f + 78f * near, 372f - 12f * near) * scale
        }
        val visible = RectF(-translation.x / scale, -translation.y / scale,
            (width - translation.x) / scale, (height - translation.y) / scale)
        if (fraction < 1f) {
            canvas.save()
            canvas.translate(translation.x, translation.y)
            canvas.scale(scale, scale)
            // Names keep one size throughout, so that none of them jumps as the camera moves.
            val labels = if (onSkipOpening != null) min(width / 640f, height / 760f) * 1.6f else scale
            artwork.assemble(canvas, visible, labels / density, pace, time)
            canvas.restore()
            dirty = true
            postInvalidateOnAnimation()
        } else if (pointer >= 0) {
            drawArtwork(canvas, artwork, visible)
            dirty = true
        } else {
            val image = snapshot ?: Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { snapshot = it }
            // Later changes to the map cross-fade, which they don't while it is opening.
            if (onSkipOpening == null) openingDuration = 0L
            if (dirty) {
                drawArtwork(Canvas(image), artwork, visible)
                dirty = false
            }
            canvas.drawBitmap(image, 0f, 0f, null)
        }
        outgoing?.let { previous ->
            val progress = ((SystemClock.uptimeMillis() - transitionStart) / 260f).coerceIn(0f, 1f)
            if (progress >= 1f) {
                previous.recycle()
                outgoing = null
            } else {
                outgoingPaint.alpha = ((1f - progress) * 255).roundToInt()
                canvas.drawBitmap(previous, 0f, 0f, outgoingPaint)
                postInvalidateOnAnimation()
            }
        }
        if (fraction >= 0.75f && onSkipOpening == null) {
            drawVehicles(canvas, artwork)
            location?.let { drawLocation(canvas, toScreen(it), artwork.ink) }
        }
        if (fleet.animatesAt(System.currentTimeMillis()) && isShown && hasWindowFocus()) postInvalidateDelayed(33)
    }

    override fun onWindowFocusChanged(hasWindowFocus: Boolean) {
        super.onWindowFocusChanged(hasWindowFocus)
        if (hasWindowFocus) invalidate()
    }

    private fun drawArtwork(canvas: Canvas, artwork: MapArtwork, visible: RectF) {
        canvas.save()
        canvas.translate(translation.x, translation.y)
        canvas.scale(scale, scale)
        artwork.draw(canvas, visible, scale / density)
        canvas.restore()
    }

    private fun drawVehicles(canvas: Canvas, artwork: MapArtwork) {
        val selected = artwork.layout.focused
        val markers = fleet.markers(rider, selected, System.currentTimeMillis())
        if (markers.isEmpty()) return
        canvas.save()
        canvas.scale(density, density)
        val screen = RectF(edge.left + 5f, edge.top + 6f, width / density - edge.right - 5f, height / density - edge.bottom - 5f)
        val ink = artwork.ink
        val focused = markers.filter { selected != null && it.next }
        val positions = markers.associate { it.id to toScreen(it.point) * (1f / density) }
        val occupied = ArrayList<RectF>()
        location?.let { occupied += box(toScreen(it) * (1f / density), 30f, 30f) }
        artwork.riderStop?.let { occupied += box(toScreen(it.point) * (1f / density), 18f, 18f) }
        for (marker in focused) occupied += box(positions.getValue(marker.id), 32f, 32f)
        for (marker in markers) {
            val point = positions.getValue(marker.id)
            if (point.x !in -40f..width / density + 40f || point.y !in -40f..height / density + 40f) continue
            val large = selected != null && marker.next
            val color = ink.route(marker.track)
            val body = mix(color, if (ink.dark) Color.WHITE else Color.BLACK, if (ink.dark) 0.23f else 0.10f)
            canvas.save()
            canvas.translate(point.x, point.y)
            canvas.rotate(marker.angle * 57.29578f)
            if (large) {
                paint.ink(body)
                canvas.drawPath(drop, paint)
                paint.ink(if (ink.dark) rgb(0x13161A) else Color.WHITE, 1f, 1.9f)
                canvas.drawPath(drop, paint)
            } else {
                val size = (0.45f + (scale / density - 0.7f) * 0.9f).coerceIn(0.45f, 1f)
                paint.ink(body)
                canvas.drawCircle(0f, 0f, 9.8f * size, paint)
                paint.ink(if (ink.dark) rgb(0x15181C) else Color.WHITE, 1f, 1.4f * size)
                canvas.drawCircle(0f, 0f, 9.8f * size, paint)
                if (size >= 0.65f) {
                    canvas.scale(size, size)
                    paint.ink(ink.legible(body))
                    canvas.drawPath(arrow, paint)
                }
            }
            canvas.restore()
            if (large) {
                vehicleIcon(canvas, point, ink.legible(body), body, marker.track.line.mode)
                if (screen.contains(point.x, point.y)) {
                    val title = marker.destination
                    val eta = marker.minutes?.let { if (it < 1) "<1 min" else "$it min" }
                    val footprint = bubble(canvas, point, title, eta, color, ink, screen, occupied, artwork)
                    if (footprint != null) occupied += footprint
                }
            }
        }
        canvas.restore()
    }

    private fun bubble(
        canvas: Canvas, origin: Art, destination: String, eta: String?, routeColor: Int, ink: MapInk,
        screen: RectF, occupied: List<RectF>, artwork: MapArtwork,
    ): RectF? {
        if (destination.isEmpty() && eta == null) return null
        paint.textSize = 13f
        paint.typeface = mapMedium
        val title = if (destination.length > 24) destination.take(23) + "…" else destination
        val titleWidth = paint.measureText(title)
        paint.typeface = mapBold
        val timeWidth = eta?.let { paint.measureText(it) + 7f } ?: 0f
        val width = 22f + titleWidth + timeWidth
        val sides = listOf(Art(0f, -35f), Art(0f, 35f), Art(width / 2f + 21f, 0f), Art(-width / 2f - 21f, 0f),
            Art(0f, -61f), Art(0f, 61f))
        val visibleNames = artwork.marks(scale / density)
        val sorted = sides.mapIndexed { index, delta ->
            val rect = box(origin + delta, width, 29f)
            val a = toArtwork(Art(rect.left * density, rect.top * density))
            val b = toArtwork(Art(rect.right * density, rect.bottom * density))
            val worldRect = RectF(a.x, a.y, b.x, b.y)
            val clashes = occupied.count { RectF.intersects(it, rect) } * 5 + visibleNames.count { RectF.intersects(it.bounds, worldRect) }
            rect to (clashes + if (index > 3) 2 else 0)
        }.filter { screen.contains(it.first) }
        val rect = sorted.minByOrNull { it.second }?.first ?: return null
        val pill = mix(if (ink.dark) ink.water else Color.WHITE, routeColor, if (ink.dark) 0.43f else 0.19f)
        paint.ink(pill, 0.98f)
        canvas.drawRoundRect(rect, 15f, 15f, paint)
        paint.ink(mix(pill, routeColor, 0.3f), 0.85f, 0.75f)
        canvas.drawRoundRect(rect, 15f, 15f, paint)
        paint.ink(ink.type)
        paint.textAlign = Paint.Align.LEFT
        paint.typeface = mapMedium
        val baseline = rect.centerY() - (paint.ascent() + paint.descent()) / 2f
        canvas.drawText(title, rect.left + 11f, baseline, paint)
        if (eta != null) {
            paint.typeface = mapBold
            canvas.drawText(eta, rect.left + 11f + titleWidth + 7f, baseline, paint)
        }
        return rect
    }

    private fun vehicleIcon(canvas: Canvas, point: Art, color: Int, body: Int, mode: String) {
        canvas.save()
        canvas.translate(point.x, point.y)
        paint.ink(color)
        canvas.drawRoundRect(-4.7f, -5.6f, 4.7f, 4.5f, 1.7f, 1.7f, paint)
        canvas.drawRoundRect(-3.9f, 2.4f, -2.1f, 6f, 0.5f, 0.5f, paint)
        canvas.drawRoundRect(2.1f, 2.4f, 3.9f, 6f, 0.5f, 0.5f, paint)
        paint.ink(body)
        canvas.drawRoundRect(-3.6f, -4.3f, 3.6f, 0.2f, 0.8f, 0.8f, paint)
        canvas.drawCircle(-2.6f, 2.3f, 0.85f, paint)
        canvas.drawCircle(2.6f, 2.3f, 0.85f, paint)
        if (mode != "bus") {
            paint.ink(color, 1f, 0.9f)
            canvas.drawLine(-2.3f, -7f, 2.3f, -7f, paint)
        }
        canvas.restore()
    }

    private fun drawLocation(canvas: Canvas, point: Art, ink: MapInk) {
        val color = rgb(0x0487EF)
        paint.ink(color, 0.20f)
        canvas.drawCircle(point.x, point.y, 20f * density, paint)
        paint.ink(color, 0.38f)
        canvas.drawCircle(point.x, point.y, 13f * density, paint)
        paint.ink(ink.stop)
        canvas.drawCircle(point.x, point.y, 8.5f * density, paint)
        paint.ink(color)
        canvas.drawCircle(point.x, point.y, 5.9f * density, paint)
    }

    private fun applyMove() {
        val request = move ?: return
        val artwork = art ?: return
        if (request == appliedMove || !presented || width == 0) return
        appliedMove = request
        val open = openSize()
        when (request.target) {
            CameraTarget.CITY -> go(CITY, fitCity(), true)
            CameraTarget.RIDER -> focusPoint?.let { go(it, 2.4f * density, true) }
            CameraTarget.NETWORK -> {
                val points = artwork.layout.tracks.flatMap { it.path.points }.filter(::inCity)
                if (points.isEmpty()) return go(CITY, fitCity(), true)
                val box = enclosing(points).apply { inset(-28f, -28f) }
                go(Art(box.centerX(), box.centerY()), min(min(open.x / box.width(), open.y / box.height()), 1.3f * density), true)
            }
            CameraTarget.LINE -> {
                val track = artwork.layout.tracks.firstOrNull { it.id == artwork.layout.focused } ?: return
                val stop = artwork.riderStop
                val points = if (stop != null) listOf(stop.point + Art(-80f, 0f), stop.point + Art(80f, 0f)) else listOf(track.path.points.first())
                var box = enclosing(points)
                val extras = if (stop == null) track.path.points.filter(::inCity) else listOfNotNull(focusPoint) +
                    fleet.markers(rider, track.id, System.currentTimeMillis()).map { it.point }
                fun fit(area: RectF) = min(open.x / (area.width() + 110f), open.y / (area.height() + 110f))
                for (point in extras) {
                    val wider = RectF(min(box.left, point.x), min(box.top, point.y), maxOf(box.right, point.x), maxOf(box.bottom, point.y))
                    if (fit(wider) >= 0.85f * density) box = wider
                }
                go(Art(box.centerX(), box.centerY()), fit(box).coerceIn(0.85f * density, 1.6f * density), true)
            }
        }
    }

    private fun go(point: Art, zoom: Float, animate: Boolean) {
        if (width == 0 || height == 0) return
        val target = constrainZoom(zoom)
        val offset = constrained(openCenter() - point * target, target)
        animation?.cancel()
        fling.forceFinished(true)
        if (!animate || reduceMotion()) {
            scale = target
            translation = offset
            changed()
            return
        }
        openingDuration = 0
        val from = translation
        val current = scale
        animation = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 580L
            interpolator = PathInterpolator(0.22f, 0f, 0.18f, 1f)
            addUpdateListener {
                val t = it.animatedValue as Float
                scale = current + (target - current) * t
                translation = from.at(offset, t)
                changed()
            }
            start()
        }
    }

    private fun changed() { dirty = true; invalidate() }
    private fun present() {
        openingDuration = if (reduceMotion()) 0 else openingRequested
        presented = true
        go(CITY, fitCity(), false)
        // Placing the names takes a moment, which shouldn't come out of the animation.
        if (openingDuration > 0L) art?.marks(if (onSkipOpening != null) min(width / 640f, height / 760f) * 1.6f / density else scale / density)
        openingStart = SystemClock.uptimeMillis()
        // The introduction moves on a moment after it has been seen whole.
        if (onSkipOpening != null) postDelayed(finishIntroduction, openingDuration + 500)
    }
    private val finishIntroduction = Runnable { onSkipOpening?.invoke() }
    private fun reduceMotion() = !ValueAnimator.areAnimatorsEnabled() || accessibility?.isTouchExplorationEnabled == true
    private fun openSize() = Art((width - (edge.left + edge.right) * density).coerceAtLeast(1f),
        (height - (edge.top + edge.bottom) * density).coerceAtLeast(1f))
    private fun openCenter() = openSize() * 0.5f + Art(edge.left * density, edge.top * density)
    private fun fitCity() = openSize().let { min(it.x / 604f, it.y / 660f) }
    private fun constrainZoom(value: Float) = value.coerceIn(maxOf(width / 2200f, height / 2600f, fitCity() * 0.5f), 5f * density)
    private fun constrained(value: Art, zoom: Float) = Art(
        value.x.coerceIn(width - WORLD_RIGHT * zoom, -WORLD_LEFT * zoom),
        value.y.coerceIn(height - WORLD_BOTTOM * zoom, -WORLD_TOP * zoom))
    private fun toScreen(point: Art) = point * scale + translation
    private fun toArtwork(point: Art) = (point - translation) * (1f / scale)
    private fun inCity(point: Art) = point.x in 18f..622f && point.y in 56f..716f
    private fun enclosing(points: List<Art>) = RectF(points.minOf { it.x }, points.minOf { it.y }, points.maxOf { it.x }, points.maxOf { it.y })

    companion object {
        private val CITY = Art(320f, 386f)
        private const val WORLD_LEFT = -700f
        private const val WORLD_RIGHT = 1500f
        private const val WORLD_TOP = -900f
        private const val WORLD_BOTTOM = 1700f
        private const val ZOOM_IN = 0x01020001
        private const val ZOOM_OUT = 0x01020002
        private const val SHOW_CITY = 0x01020003
        private const val CONTINUE = 0x01020004
        private val drop = Path().apply {
            moveTo(19f, 0f)
            lineTo(10.3f, 8.7f)
            arcTo(-13.5f, -13.5f, 13.5f, 13.5f, 40f, 280f, false)
            close()
        }
        private val arrow = Path().apply {
            moveTo(6.7f, 0f); lineTo(-4.6f, 5.2f); lineTo(-2.1f, 0f); lineTo(-4.6f, -5.2f); close()
        }
    }
}

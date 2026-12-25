package com.local.transitsf.data

import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedInputStream
import java.net.HttpURLConnection
import java.net.URL
import java.time.Instant

internal object Feeds {
    fun load511(key: String, path: String, agency: String, reserve: () -> Unit = {}): ByteArray {
        if (key.isBlank()) throw FeedException(FeedException.Reason.MISSING_KEY)
        reserve()
        val url = URL("https://api.511.org/transit/$path?api_key=${encode(key.trim())}&agency=$agency" +
            if (path == "VehicleMonitoring") "&format=json" else "")
        return request(url, setOf(200))
    }

    fun decodeVehicles(data: ByteArray): List<VehicleObservation> {
        val root = try { JSONObject(data.toString(Charsets.UTF_8)) } catch (_: Exception) {
            throw FeedException(FeedException.Reason.INVALID_PAYLOAD)
        }
        val service = root.obj("Siri")?.obj("ServiceDelivery")
            ?: throw FeedException(FeedException.Reason.INVALID_PAYLOAD)
        if (failed(service)) throw FeedException(FeedException.Reason.INVALID_RESPONSE)
        val deliveryValue = service.opt("VehicleMonitoringDelivery")
        if (deliveryValue !is JSONObject && deliveryValue !is JSONArray) {
            throw FeedException(FeedException.Reason.INVALID_PAYLOAD)
        }
        val responseTime = service.time("ResponseTimestamp")
        val result = mutableListOf<VehicleObservation>()
        for (delivery in objects(deliveryValue)) {
            if (failed(delivery)) throw FeedException(FeedException.Reason.INVALID_RESPONSE)
            val deliveryTime = delivery.time("ResponseTimestamp") ?: responseTime
            for (activity in objects(delivery.opt("VehicleActivity"))) {
                observation(activity, deliveryTime)?.let(result::add)
            }
        }
        return result
    }

    private fun observation(activity: JSONObject, deliveryTime: Long?): VehicleObservation? {
        val journey = activity.obj("MonitoredVehicleJourney") ?: return null
        val id = journey.text("VehicleRef") ?: activity.text("VehicleMonitoringRef") ?: return null
        val line = journey.text("LineRef") ?: journey.text("PublishedLineName") ?: return null
        val location = journey.obj("VehicleLocation") ?: return null
        val lat = location.number("Latitude")?.takeIf { it in -90.0..90.0 } ?: return null
        val lon = location.number("Longitude")?.takeIf { it in -180.0..180.0 } ?: return null
        val time = activity.time("RecordedAtTime") ?: deliveryTime ?: return null
        val bearing = journey.number("Bearing")?.takeIf { it in 0.0..360.0 }
        val direction = when (journey.text("DirectionRef")?.uppercase()) {
            "IB" -> 1
            "OB" -> 0
            "N" -> if (line == "T") 0 else null
            "S" -> if (line == "T") 1 else null
            else -> null
        }
        val calls = mutableListOf<JSONObject>()
        journey.opt("MonitoredCall")?.let { calls += objects(it) }
        for (container in objects(journey.opt("OnwardCalls"))) {
            val nested = container.opt("OnwardCall")
            if (nested == null) calls += container else calls += objects(nested)
        }
        val predictions = mutableMapOf<String, Long>()
        for (call in calls) {
            val stop = call.text("StopPointRef") ?: continue
            val arrival = call.time("ExpectedDepartureTime") ?: call.time("ExpectedArrivalTime") ?: continue
            predictions[stop] = minOf(predictions[stop] ?: arrival, arrival)
        }
        val trip = journey.obj("FramedVehicleJourneyRef")?.text("DatedVehicleJourneyRef")
        return VehicleObservation(id, line, lat, lon, journey.text("DestinationName").orEmpty(),
            bearing, time, predictions, direction, trip)
    }

    fun decodeBart(data: ByteArray, now: Long? = null): List<TrainRun> {
        val feed = Wire(data)
        var header: ByteArray? = null
        val runs = mutableListOf<TrainRun>()
        while (true) {
            val tag = feed.tag() ?: break
            when {
                tag.field == 1 && tag.wire == 2 -> header = feed.chunk()
                tag.field == 2 && tag.wire == 2 -> parseBartEntity(feed.chunk())?.let(runs::add)
                else -> feed.skip(tag.wire)
            }
        }
        val raw = header ?: throw FeedException(FeedException.Reason.INVALID_PAYLOAD)
        if (now != null) validateBartHeader(raw, now)
        return runs
    }

    private fun validateBartHeader(bytes: ByteArray, now: Long) {
        val reader = Wire(bytes)
        var version = ""
        var stamp: Long? = null
        while (true) {
            val tag = reader.tag() ?: break
            when {
                tag.field == 1 && tag.wire == 2 -> version = reader.chunk().toString(Charsets.UTF_8)
                tag.field == 3 && tag.wire == 0 -> stamp = reader.varint()
                else -> reader.skip(tag.wire)
            }
        }
        val time = stamp?.times(1000) ?: 0
        if (version.isBlank() || time <= 0 || now - time > 120_000 || now - time < -30_000) {
            throw FeedException(FeedException.Reason.INVALID_PAYLOAD)
        }
    }

    private data class BartStop(val id: String, val arrival: Long, val departure: Long) {
        val station get() = id.substringBefore('-')
        val platform get() = id.substringAfter('-', "")
    }

    private fun parseBartEntity(bytes: ByteArray): TrainRun? {
        val entity = Wire(bytes)
        var entityId = ""
        var tripBytes: ByteArray? = null
        while (true) {
            val tag = entity.tag() ?: break
            when {
                tag.field == 1 && tag.wire == 2 -> entityId = entity.chunk().toString(Charsets.UTF_8)
                tag.field == 3 && tag.wire == 2 -> tripBytes = entity.chunk()
                else -> entity.skip(tag.wire)
            }
        }
        val trip = tripBytes ?: return null
        val reader = Wire(trip)
        var tripId = ""
        val stops = mutableListOf<BartStop>()
        while (true) {
            val tag = reader.tag() ?: break
            when {
                tag.field == 1 && tag.wire == 2 -> {
                    val descriptor = Wire(reader.chunk())
                    while (true) {
                        val inner = descriptor.tag() ?: break
                        if (inner.field == 1 && inner.wire == 2) tripId = descriptor.chunk().toString(Charsets.UTF_8)
                        else descriptor.skip(inner.wire)
                    }
                }
                tag.field == 2 && tag.wire == 2 -> parseBartStop(reader.chunk())?.let(stops::add)
                else -> reader.skip(tag.wire)
            }
        }
        val drawn = setOf("W40", "Y10", "W30", "W20", "W10", "M90", "M80", "M70", "M60", "M50", "M40", "M30", "M20", "M16", "M10")
        val onMap = stops.filter { it.station in drawn }
        if (onMap.isEmpty()) return null
        val first = onMap.first()
        val last = onMap.last()
        val direction = if (first.station != last.station) {
            if (drawn.indexOf(first.station) < drawn.indexOf(last.station)) 0 else 1
        } else when {
            first.station == "Y10" || first.station == "W40" -> 1
            first.platform == "2" -> 0
            first.platform == "1" -> 1
            else -> return null
        }
        val destination = mapOf("C80" to "Antioch", "E20" to "Antioch", "C70" to "Pittsburg/Bay Point",
            "R50" to "Richmond", "L20" to "Dublin/Pleasanton", "S40" to "Berryessa",
            "M80" to "Daly City", "W30" to "SFO/Millbrae", "Y10" to "Millbrae")[stops.last().station].orEmpty()
        return TrainRun(tripId.ifEmpty { entityId }, "BART", direction, destination,
            stops.map { TrainRun.Call(it.station, it.arrival, it.departure) })
    }

    private fun parseBartStop(bytes: ByteArray): BartStop? {
        val reader = Wire(bytes)
        var id = ""
        var arrival: Long? = null
        var departure: Long? = null
        while (true) {
            val tag = reader.tag() ?: break
            when {
                tag.field == 2 && tag.wire == 2 -> arrival = event(reader.chunk())
                tag.field == 3 && tag.wire == 2 -> departure = event(reader.chunk())
                tag.field == 4 && tag.wire == 2 -> id = reader.chunk().toString(Charsets.UTF_8)
                else -> reader.skip(tag.wire)
            }
        }
        val first = arrival ?: departure ?: return null
        val last = departure ?: arrival ?: return null
        return if (id.isEmpty()) null else BartStop(id, first, last)
    }

    private fun event(bytes: ByteArray): Long? {
        val event = Wire(bytes)
        var time: Long? = null
        while (true) {
            val tag = event.tag() ?: break
            if (tag.field == 2 && tag.wire == 0) time = event.varint() * 1000
            else event.skip(tag.wire)
        }
        return time
    }

    fun request(url: URL, accepted: Set<Int>): ByteArray {
        val connection = try { url.openConnection() as HttpURLConnection } catch (_: Exception) {
            throw FeedException(FeedException.Reason.TRANSPORT)
        }
        try {
            connection.connectTimeout = 15_000
            connection.readTimeout = 20_000
            connection.instanceFollowRedirects = false
            val status = connection.responseCode
            if (status !in accepted) throw FeedException(
                if (status == 429) FeedException.Reason.RATE_LIMITED else FeedException.Reason.HTTP)
            return BufferedInputStream(connection.inputStream).use { it.readBytes() }
        } catch (e: FeedException) {
            throw e
        } catch (_: Exception) {
            throw FeedException(FeedException.Reason.TRANSPORT)
        } finally {
            connection.disconnect()
        }
    }

    private fun encode(value: String) = java.net.URLEncoder.encode(value, "UTF-8").replace("+", "%20")
    private fun objects(value: Any?): List<JSONObject> = when (value) {
        is JSONObject -> listOf(value)
        is JSONArray -> (0 until value.length()).mapNotNull { value.optJSONObject(it) }
        else -> emptyList()
    }
    private fun JSONObject.obj(key: String) = optJSONObject(key)
    private fun JSONObject.text(key: String): String? {
        val value = opt(key)
        val raw = if (value is JSONObject) value.opt("value") ?: value.opt("#text") else value
        if (raw == null || raw == JSONObject.NULL || raw is Boolean) return null
        return raw.toString().trim().takeIf { it.isNotEmpty() }
    }
    private fun JSONObject.number(key: String) = text(key)?.toDoubleOrNull()?.takeIf(Double::isFinite)
    private fun JSONObject.time(key: String): Long? = text(key)?.let {
        try { Instant.parse(it).toEpochMilli() } catch (_: Exception) { null }
    }
    private fun failed(obj: JSONObject): Boolean =
        obj.opt("Status")?.toString().equals("false", ignoreCase = true) ||
            (obj.has("ErrorCondition") && obj.opt("ErrorCondition") != JSONObject.NULL)
}

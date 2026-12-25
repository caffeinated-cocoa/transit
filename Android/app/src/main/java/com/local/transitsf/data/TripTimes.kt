package com.local.transitsf.data

internal data class TripTimes(val trips: Map<String, Map<String, Long>>, val timestamp: Long) {
    fun fill(vehicles: List<VehicleObservation>, now: Long): List<VehicleObservation> {
        if (kotlin.math.abs(now - timestamp) > FRESHNESS) return vehicles
        return vehicles.map { v ->
            if (v.predictions.isNotEmpty()) v else v.trip?.let(trips::get)
                ?.let { v.copy(predictions = it) } ?: v
        }
    }

    companion object {
        const val FRESHNESS = 300_000L

        fun decode(bytes: ByteArray): TripTimes {
            val feed = Wire(bytes)
            val trips = mutableMapOf<String, Map<String, Long>>()
            var stamp: Long? = null
            while (true) {
                val tag = feed.tag() ?: break
                when {
                    tag.field == 1 && tag.wire == 2 -> {
                        val header = Wire(feed.chunk())
                        while (true) {
                            val inner = header.tag() ?: break
                            if (inner.field == 3 && inner.wire == 0) stamp = header.varint()
                            else header.skip(inner.wire)
                        }
                    }
                    tag.field == 2 && tag.wire == 2 -> {
                        val entity = Wire(feed.chunk())
                        var deleted = false
                        var tripUpdate: ByteArray? = null
                        while (true) {
                            val inner = entity.tag() ?: break
                            when {
                                inner.field == 2 && inner.wire == 0 -> deleted = entity.varint() != 0L
                                inner.field == 3 && inner.wire == 2 -> tripUpdate = entity.chunk()
                                else -> entity.skip(inner.wire)
                            }
                        }
                        if (!deleted) tripUpdate?.let(::parseTrip)?.let { (id, times) -> trips[id] = times }
                    }
                    else -> feed.skip(tag.wire)
                }
            }
            val time = stamp?.takeIf { it > 0 } ?: throw FeedException(FeedException.Reason.INVALID_PAYLOAD)
            return TripTimes(trips, time * 1000)
        }

        private fun parseTrip(bytes: ByteArray): Pair<String, Map<String, Long>>? {
            val update = Wire(bytes)
            var id = ""
            var relationship = 0L
            val times = mutableMapOf<String, Long>()
            while (true) {
                val tag = update.tag() ?: break
                when {
                    tag.field == 1 && tag.wire == 2 -> {
                        val trip = Wire(update.chunk())
                        while (true) {
                            val inner = trip.tag() ?: break
                            when {
                                inner.field == 1 && inner.wire == 2 -> id = trip.chunk().toString(Charsets.UTF_8)
                                inner.field == 4 && inner.wire == 0 -> relationship = trip.varint()
                                else -> trip.skip(inner.wire)
                            }
                        }
                    }
                    tag.field == 2 && tag.wire == 2 -> parseCall(update.chunk())?.let { (stop, time) ->
                        times[stop] = minOf(times[stop] ?: time, time)
                    }
                    else -> update.skip(tag.wire)
                }
            }
            // CANCELED=3 and DELETED=7 must not seed apparent live times.
            return if (relationship == 3L || relationship == 7L || id.isEmpty() || times.isEmpty()) null
            else id to times
        }

        private fun parseCall(bytes: ByteArray): Pair<String, Long>? {
            val call = Wire(bytes)
            var stop = ""
            var arrival: Long? = null
            var departure: Long? = null
            var skipped = false
            while (true) {
                val tag = call.tag() ?: break
                when {
                    tag.field == 2 && tag.wire == 2 -> arrival = event(call.chunk())
                    tag.field == 3 && tag.wire == 2 -> departure = event(call.chunk())
                    tag.field == 4 && tag.wire == 2 -> stop = call.chunk().toString(Charsets.UTF_8)
                    tag.field == 5 && tag.wire == 0 -> skipped = call.varint() != 0L
                    else -> call.skip(tag.wire)
                }
            }
            val time = departure ?: arrival
            return if (!skipped && stop.isNotEmpty() && time != null) stop to time else null
        }

        private fun event(bytes: ByteArray): Long? {
            val event = Wire(bytes)
            var result: Long? = null
            while (true) {
                val tag = event.tag() ?: break
                if (tag.field == 2 && tag.wire == 0) result = event.varint().takeIf { it > 0 }?.times(1000)
                else event.skip(tag.wire)
            }
            return result
        }
    }
}

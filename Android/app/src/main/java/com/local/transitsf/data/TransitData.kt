package com.local.transitsf.data

/** All times are Unix epoch milliseconds. */
data class VehicleObservation(
    val id: String,
    val line: String,
    val lat: Double,
    val lon: Double,
    val destination: String,
    val bearing: Double?,
    val timestamp: Long,
    val predictions: Map<String, Long>,
    val directionIndex: Int?,
    val trip: String?,
    val estimates: Map<String, Long> = emptyMap(),
)

data class TrainRun(
    val id: String,
    /** "BART" or "CT". */
    val line: String,
    val directionIndex: Int,
    val destination: String,
    val calls: List<Call>,
) {
    data class Call(val station: String, val arrival: Long, val departure: Long)

    companion object {
        fun caltrain(vehicle: VehicleObservation): TrainRun? {
            val times = vehicle.predictions.entries.sortedBy { it.value }
            val side = times.firstOrNull()?.key?.lastOrNull()
            if (side != '1' && side != '2') return null
            var destination = vehicle.destination
            listOf(" Northbound", " Southbound", " Station", " Caltrain").forEach {
                if (destination.endsWith(it)) destination = destination.dropLast(it.length)
            }
            return TrainRun(vehicle.id, "CT", if (side == '1') 0 else 1, destination,
                times.map { Call(it.key.dropLast(1), it.value, it.value) })
        }
    }
}

enum class Service { MUNI, BART, CALTRAIN }
enum class FeedFailure { UNAVAILABLE, RATE_LIMITED }
enum class AgencyStatus { FRESH, STALE, UNAVAILABLE }

data class TransitState(
    val observations: List<VehicleObservation> = emptyList(),
    val runs: List<TrainRun> = emptyList(),
    val updates: Map<Service, Long> = emptyMap(),
    val failures: Map<Service, FeedFailure> = emptyMap(),
    val demo: Boolean = false,
) {
    fun status(service: Service, now: Long): AgencyStatus {
        if (demo) return AgencyStatus.UNAVAILABLE
        val updated = updates[service] ?: return AgencyStatus.UNAVAILABLE
        val limit = if (service == Service.MUNI) 120_000L else 420_000L
        return if (service in failures || now - updated > limit || now < updated - 15_000L)
            AgencyStatus.STALE else AgencyStatus.FRESH
    }
}

/** Minimal immutable network metadata consumed by segment-time estimation. */
data class TransitStop(val id: String, val lat: Double, val lon: Double)
data class TransitPattern(val stops: List<TransitStop>)
data class TransitLine(val id: String, val mode: String, val patterns: List<TransitPattern>)

interface BudgetStorage {
    /** Read/write request timestamps (epoch milliseconds) shared by SF and CT feeds. */
    fun read(): List<Long>
    fun write(times: List<Long>)
}

class FeedException(val reason: Reason) : Exception() {
    enum class Reason { MISSING_KEY, RATE_LIMITED, STORAGE, TRANSPORT, HTTP, INVALID_RESPONSE, INVALID_PAYLOAD }
}

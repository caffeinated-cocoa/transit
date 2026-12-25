package com.local.transitsf.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class FeedLogicTest {
    @Test fun malformedSiriIsRejectedRatherThanTurnedIntoEmptyService() {
        try {
            Feeds.decodeVehicles("""{"Siri":{"ServiceDelivery":{}}}""".toByteArray())
            throw AssertionError("missing required payload should fail")
        } catch (e: FeedException) {
            assertEquals(FeedException.Reason.INVALID_PAYLOAD, e.reason)
        }
    }

    @Test fun siriAcceptsSingletonAndArrayEntriesAndUsesDirectionAndTimes() {
        val body = """
            {"Siri":{"ServiceDelivery":{"ResponseTimestamp":"2026-12-25T12:00:00Z",
            "VehicleMonitoringDelivery":{"VehicleActivity":{
              "RecordedAtTime":"2026-12-25T11:59:59Z",
              "MonitoredVehicleJourney":{"VehicleRef":"veh","LineRef":"T","DirectionRef":"N",
                "DestinationName":"Downtown","VehicleLocation":{"Latitude":"37.7","Longitude":"-122.4"},
                "MonitoredCall":{"StopPointRef":"10001","ExpectedArrivalTime":"2026-12-25T12:01:00Z"},
                "OnwardCalls":{"OnwardCall":[{"StopPointRef":"10002","ExpectedDepartureTime":"2026-12-25T12:02:00Z"}]}}
            }}}}}
        """.trimIndent()
        val vehicle = Feeds.decodeVehicles(body.toByteArray()).single()
        assertEquals(0, vehicle.directionIndex)
        assertEquals(2, vehicle.predictions.size)
        assertEquals("veh", vehicle.id)
    }

    @Test fun tripUpdatesRejectMalformedAndFillOnlyWithoutNewerPredictions() {
        val trip = TripTimes.decode(feedHeader(1_798_210_000L))
        val tripId = "dated-trip"
        val updateBytes = entity(tripId, listOf(
            call("10001", 1_798_210_060L, 1_798_210_070L, skipped = false),
            call("10002", 1_798_210_100L, 1_798_210_110L, skipped = true),
        ))
        val decoded = TripTimes.decode(feedHeader(1_798_210_000L, updateBytes))
        assertEquals(mapOf("10001" to 1_798_210_070_000L), decoded.trips[tripId])
        val noTimes = VehicleObservation("v", "J", 37.0, -122.0, "", null,
            1_798_210_000_000L, emptyMap(), 0, tripId)
        val ownTimes = noTimes.copy(predictions = mapOf("10001" to 9L))
        assertEquals(1, decoded.fill(listOf(noTimes), 1_798_210_000_000L).single().predictions.size)
        assertEquals(mapOf("10001" to 9L), decoded.fill(listOf(ownTimes), 1_798_210_000_000L).single().predictions)
        assertTrue(decoded.fill(listOf(noTimes), 1_798_300_000_000L).single().predictions.isEmpty())
        val canceled = TripTimes.decode(feedHeader(1_798_210_000L,
            entity("canceled", listOf(call("10001", 1_798_210_060L, 1_798_210_070L, false)), relationship = 3),
            deletedEntity("deleted")))
        assertTrue(canceled.trips.isEmpty())
        try {
            TripTimes.decode(byteArrayOf(0x0a, 0x7f))
            throw AssertionError("truncated protobuf should fail")
        } catch (e: FeedException) {
            assertEquals(FeedException.Reason.INVALID_PAYLOAD, e.reason)
        }
    }

    @Test fun estimatesLearnPerSegmentAndApplyStopCodeAlias() {
        val base = 1_798_210_000_000L
        val line = TransitLine("7", "bus", listOf(TransitPattern(listOf(
            TransitStop("12", 37.0, -122.0), TransitStop("13", 37.001, -122.0),
            TransitStop("14", 37.003, -122.0),
        ))))
        val learned = VehicleObservation("known", "7", 37.0, -122.0, "", null, base,
            mapOf("10012" to base + 30_000, "10013" to base + 90_000, "10014" to base + 210_000), 0, null)
        val missing = learned.copy(id = "missing", lat = 37.0008, predictions = emptyMap())
        val result = TravelTimes().fill(listOf(learned, missing), listOf(line)).last()
        assertTrue(result.estimates.containsKey("13"))
        assertTrue(result.estimates.getValue("14") > result.estimates.getValue("13"))
        assertFalse(result.estimates.containsKey("10014"))
    }

    @Test fun savingThresholdPreservesSharedBudgetAndTwoMinuteConservationWindow() {
        assertFalse(TransitRepository.shouldSave(59, 0, caltrain = false))
        assertTrue(TransitRepository.shouldSave(2, 1_200_000, caltrain = true))
        assertTrue(TransitRepository.shouldSave(1, 60_000, caltrain = false))
    }

    @Test fun stateDistinguishesFreshStaleAndUnavailableWithoutInventingData() {
        val now = 10_000_000L
        assertEquals(AgencyStatus.UNAVAILABLE, TransitState().status(Service.MUNI, now))
        val fresh = TransitState(updates = mapOf(Service.MUNI to now))
        assertEquals(AgencyStatus.FRESH, fresh.status(Service.MUNI, now))
        assertEquals(AgencyStatus.STALE, fresh.status(Service.MUNI, now + 121_000))
        assertTrue(fresh.observations.isEmpty())
    }

    @Test fun schedulerUsesSavingCadenceAndPreservesAttemptSpacingAcrossResume() {
        val now = 10_000_000L
        val storage = TestBudget((1..59).map { now - 3_000_000L + it })
        val schedulers = mutableListOf<TestScheduler>()
        var clock = now
        val repo = TransitRepository("key", false, emptyList(), storage, {},
            { clock }, { TestScheduler().also(schedulers::add) }, EmptyFeed)

        repo.start(setOf(Service.MUNI))
        assertEquals(0L, schedulers[0].pending.single().first)
        schedulers[0].runNext()
        assertEquals(100_000L, schedulers[0].pending.single().first)
        repo.stop()

        clock += 5_000
        repo.start(setOf(Service.MUNI))
        assertEquals(95_000L, schedulers[1].pending.single().first)
        repo.stop()
    }

    @Test fun stopDuringPositionFetchPreventsTripRequestAndOldGenerationPublish() {
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val tripCalls = AtomicInteger()
        val callbackCalls = AtomicInteger()
        val blocking = object : FeedSource {
            override fun vehicles(key: String, agency: String, reserve: () -> Unit): List<VehicleObservation> {
                reserve()
                entered.countDown()
                check(release.await(2, TimeUnit.SECONDS))
                return emptyList()
            }
            override fun tripTimes(key: String, reserve: () -> Unit): TripTimes {
                tripCalls.incrementAndGet()
                reserve()
                return TripTimes(emptyMap(), 0)
            }
            override fun bart(now: Long) = emptyList<TrainRun>()
        }
        val scheduler = TestScheduler()
        val repo = TransitRepository("key", false, emptyList(), TestBudget(emptyList()),
            { callbackCalls.incrementAndGet() }, { 1_000_000L }, { scheduler }, blocking)
        repo.start(setOf(Service.MUNI))
        val oldTask = scheduler.pending.single().second
        val worker = Thread(oldTask)
        worker.start()
        assertTrue(entered.await(2, TimeUnit.SECONDS))
        repo.stop()
        release.countDown()
        worker.join(2_000)
        assertEquals(0, tripCalls.get())
        assertEquals(0, callbackCalls.get())

        // A task retained by a scheduler despite shutdown cannot enter the new run.
        repo.start(setOf(Service.MUNI))
        oldTask()
        assertEquals(0, tripCalls.get())
        repo.stop()
    }

    private fun feedHeader(stamp: Long, vararg entities: ByteArray): ByteArray =
        field(1, fieldVar(3, stamp)) + entities.fold(byteArrayOf()) { acc, entity ->
            acc + field(2, entity)
        }

    private fun entity(id: String, calls: List<ByteArray>, relationship: Long = 0): ByteArray =
        field(3, field(1, field(1, id) + fieldVar(4, relationship)) +
            calls.fold(byteArrayOf()) { acc, call -> acc + field(2, call) })

    private fun deletedEntity(id: String): ByteArray = field(1, id) + fieldVar(2, 1)

    private fun call(stop: String, arrival: Long, departure: Long, skipped: Boolean): ByteArray =
        field(2, fieldVar(2, arrival)) + field(3, fieldVar(2, departure)) +
            field(4, stop) + if (skipped) fieldVar(5, 1) else byteArrayOf()

    private fun field(number: Int, body: String): ByteArray =
        field(number, body.toByteArray(Charsets.UTF_8))

    private fun field(number: Int, body: ByteArray): ByteArray =
        varint((number shl 3 or 2).toLong()) + varint(body.size.toLong()) + body

    private fun fieldVar(number: Int, value: Long): ByteArray =
        varint((number shl 3).toLong()) + varint(value)

    private fun varint(value: Long): ByteArray {
        var n = value
        val result = ArrayList<Byte>()
        while (n ushr 7 != 0L) {
            result += ((n and 0x7f) or 0x80).toByte()
            n = n ushr 7
        }
        result += n.toByte()
        return result.toByteArray()
    }

    private class TestBudget(initial: List<Long>) : BudgetStorage {
        private val values = initial.toMutableList()
        override fun read() = values.toList()
        override fun write(times: List<Long>) {
            values.clear()
            values.addAll(times)
        }
    }

    private class TestScheduler : PollScheduler {
        val pending = mutableListOf<Pair<Long, () -> Unit>>()
        override fun schedule(delayMillis: Long, task: () -> Unit) { pending += delayMillis to task }
        override fun shutdown() {}
        fun runNext() { pending.removeAt(0).second() }
    }

    private object EmptyFeed : FeedSource {
        override fun vehicles(key: String, agency: String, reserve: () -> Unit): List<VehicleObservation> {
            reserve()
            return emptyList()
        }
        override fun tripTimes(key: String, reserve: () -> Unit): TripTimes {
            reserve()
            return TripTimes(emptyMap(), 0)
        }
        override fun bart(now: Long) = emptyList<TrainRun>()
    }
}

package com.local.transitsf

import com.local.transitsf.data.TransitState
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class SchematicTest {
    private val data by lazy {
        val resources = File("../../Transit/Resources")
        MapData(JSONArray(File(resources, "network.json").readText()),
            JSONObject(File("src/main/assets/schematic.json").readText()))
    }

    @Test
    fun preservesEveryLineAndSwiftVariant() {
        assertEquals(68, data.lines.size)
        assertEquals(65, data.tracks.size)
        assertEquals(data.lines.map { it.id }.toSet(), data.choices.flatMap { it.ids }.toSet())
        assertEquals(1, data.shown(setOf("BART", "B-Y", "B-B")).size)
        for (track in data.tracks) {
            assertTrue("No artwork for ${track.id}", track.path.length > 25f)
            assertTrue("No stops for ${track.id}", track.stops.size > 1)
            assertTrue("${track.id} terminals are off the artwork", track.stops.first().point.distance(track.path.points.first()) < 0.01f)
            for (direction in track.directions) for (stop in direction.stops) {
                assertEquals("${track.id} ${stop.id}", stop.artwork, direction.artwork(stop.metres), 0.04f)
            }
        }
        val rapidWithLocal = data.shown(setOf("14", "14R")).first { it.id == "14R" }
        val rapidAlone = data.shown(setOf("14R")).single()
        assertEquals(rapidWithLocal.path.points, rapidAlone.path.points)
        assertNotEquals(rapidWithLocal.stops, rapidAlone.stops)
        assertTrue(rapidAlone.stops.size > rapidWithLocal.stops.size)
    }

    @Test
    fun metroSharedSectionsAndStationBarsKeepTheirAlignment() {
        val tracks = data.shown(setOf("22", "24", "F", "J", "K", "L", "M", "N", "BART"))
        val layout = TrackLayout(data, tracks, emptySet(), null)
        assertTrue(layout.subway.isNotEmpty())
        assertTrue(layout.subway.all { it.routes.size >= 2 })
        assertTrue(layout.branches.getValue("N").size > 1)
        assertTrue(layout.stations.any { it.shared && it.start.distance(it.end) > 8 })
        assertTrue(layout.stations.all { it.start.distance(it.end) <= 40.001f })
        val allBus = data.shown(data.lines.filter { it.mode == "bus" }.map { it.id }.toSet())
        val ribbons = TrackLayout(data, allBus, emptySet(), null).ribbons
        assertTrue(ribbons.values.any { it.trunk.isNotEmpty() })
        assertTrue(ribbons.values.any { it.stripes.isNotEmpty() })
    }

    @Test
    fun localMapProjectionRoundTripsAndDemoNeverSubstitutesForLive() {
        val mission = Geo(37.76518, -122.41975)
        val point = data.projection.point(mission)
        assertTrue(data.projection.coordinate(point).metres(mission) < 5.0)
        val tracks = data.shown(setOf("22", "24", "F", "J", "K", "L", "M", "N", "BART"))
        val rider = RiderContext(tracks, mission)
        assertTrue("22" in rider.near)
        assertFalse(rider.rows.isEmpty())
        assertTrue(Fleet(tracks, TransitState()).markers(rider, "22", 0L).isEmpty())
        val demo = Fleet(tracks, demo = true)
        val focused = demo.markers(rider, "22", 0L)
        assertTrue(focused.size in 1..2)
        assertTrue(focused.all { it.track.id == "22" && it.next })
        assertEquals(focused, demo.markers(rider, "22", 500_000L))
        val route = rider.rows.flatMap { it.routes }.first { it.track.id == "22" }
        assertTrue(demo.departures(route, true, 0L).isNotEmpty() ||
            demo.departures(route, false, 0L).isNotEmpty())
        assertTrue("An unavailable live feed has no invented times",
            Fleet(tracks, TransitState()).departures(route, true, 0L).isEmpty())
    }

    @Test
    fun demoVehiclesMoveAtRiderSpeedRatherThanCrossingTheMapInSeconds() {
        val tracks = data.shown(setOf("22", "24", "J"))
        val fleet = Fleet(tracks, demo = true, demoAnimated = true, demoStarted = 1_000L)
        val rider = RiderContext(tracks, null)
        val first = fleet.markers(rider, null, 2_000L).associateBy { it.id }
        val second = fleet.markers(rider, null, 3_000L).associateBy { it.id }
        assertEquals(first.keys, second.keys)
        assertTrue(first.isNotEmpty())
        for ((id, vehicle) in first) {
            assertTrue("$id moved too far in one second",
                vehicle.point.distance(second.getValue(id).point) <= 1.16f)
        }
        assertTrue(tracks.all { demoArtworkSpeed(it.id) in 0.75f..1.15f })
    }
}

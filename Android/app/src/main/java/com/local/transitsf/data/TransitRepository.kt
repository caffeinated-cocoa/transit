package com.local.transitsf.data

import org.json.JSONArray
import java.io.File
import java.net.URL
import java.util.concurrent.CancellationException
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit

/** Persist the shared rolling 511 request budget in the app's private files directory. */
class FileBudgetStorage(private val file: File) : BudgetStorage {
    @Synchronized override fun read(): List<Long> = try {
        val json = JSONArray(file.readText())
        (0 until json.length()).map { json.getLong(it) }
    } catch (_: java.io.FileNotFoundException) {
        emptyList()
    } catch (_: Exception) {
        throw FeedException(FeedException.Reason.STORAGE)
    }

    @Synchronized override fun write(times: List<Long>) {
        try {
            file.parentFile?.mkdirs()
            val json = JSONArray()
            times.forEach(json::put)
            val temp = File(file.parentFile, file.name + ".tmp")
            temp.writeText(json.toString())
            if (!temp.renameTo(file)) {
                temp.copyTo(file, overwrite = true)
                temp.delete()
            }
        } catch (_: Exception) {
            throw FeedException(FeedException.Reason.STORAGE)
        }
    }
}

internal interface PollScheduler {
    fun schedule(delayMillis: Long, task: () -> Unit)
    fun shutdown()
}

internal class ExecutorPollScheduler(threadCount: Int) : PollScheduler {
    private val executor: ScheduledExecutorService =
        Executors.newScheduledThreadPool(threadCount.coerceAtLeast(1)) { runnable ->
            Thread(runnable, "transit-feed").apply { isDaemon = true }
        }
    override fun schedule(delayMillis: Long, task: () -> Unit) {
        executor.schedule(task, delayMillis, TimeUnit.MILLISECONDS)
    }
    override fun shutdown() { executor.shutdownNow() }
}

internal interface FeedSource {
    fun vehicles(key: String, agency: String, reserve: () -> Unit): List<VehicleObservation>
    fun tripTimes(key: String, reserve: () -> Unit): TripTimes
    fun bart(now: Long): List<TrainRun>
}

internal object LiveFeedSource : FeedSource {
    override fun vehicles(key: String, agency: String, reserve: () -> Unit) =
        Feeds.decodeVehicles(Feeds.load511(key, "VehicleMonitoring", agency, reserve))
    override fun tripTimes(key: String, reserve: () -> Unit) =
        TripTimes.decode(Feeds.load511(key, "tripupdates", "SF", reserve))
    override fun bart(now: Long) = Feeds.decodeBart(
        Feeds.request(URL("https://api.bart.gov/gtfsrt/tripupdate.aspx"), setOf(200)), now)
}

/** Foreground polling only. Demo mode never opens a connection. */
class TransitRepository internal constructor(
    private val key: String,
    private val demo: Boolean,
    private val lines: List<TransitLine>,
    private val storage: BudgetStorage,
    private val onState: (TransitState) -> Unit,
    private val clock: () -> Long,
    private val schedulerFactory: (Int) -> PollScheduler,
    private val feed: FeedSource,
) {
    constructor(
        key: String,
        demo: Boolean,
        lines: List<TransitLine>,
        storage: BudgetStorage,
        onState: (TransitState) -> Unit,
    ) : this(key, demo, lines, storage, onState, System::currentTimeMillis,
        ::ExecutorPollScheduler, LiveFeedSource)

    private val lock = Any()
    private var scheduler: PollScheduler? = null
    private var generation = 0L
    /** Retained across stop/start, just like iOS attempts. */
    private val attempts = mutableMapOf<Service, Long>()
    private val estimates = TravelTimes()
    private var tripTimes: TripTimes? = null
    private var state = TransitState(demo = demo)
    private var saving = false

    fun snapshot(): TransitState = synchronized(lock) { state }

    /** Starts selected services immediately and keeps them current until [stop]. */
    fun start(services: Set<Service>) {
        synchronized(lock) {
            if (demo || services.isEmpty() || scheduler != null) return
            generation += 1
            val run = generation
            scheduler = schedulerFactory(services.size)
            services.forEach { service -> schedule(service, services, run) }
        }
    }

    fun stop() {
        synchronized(lock) {
            generation += 1
            scheduler?.shutdown()
            scheduler = null
        }
    }

    private fun schedule(service: Service, services: Set<Service>, run: Long) {
        val activeScheduler = scheduler ?: return
        if (generation != run) return
        val last = attempts[service]
        val interval = intervalMillis(service, saving)
        val delay = nextDelayMillis(last, interval, clock())
        activeScheduler.schedule(delay) { attempt(service, services, run) }
    }

    private fun attempt(service: Service, services: Set<Service>, run: Long) {
        synchronized(lock) {
            if (generation != run || scheduler == null) return
            attempts[service] = clock()
        }
        try {
            refresh(service, services, run)
        } finally {
            synchronized(lock) {
                if (generation == run && scheduler != null) schedule(service, services, run)
            }
        }
    }

    private fun ensureActive(run: Long) {
        synchronized(lock) {
            if (generation != run || scheduler == null || Thread.currentThread().isInterrupted) {
                throw CancellationException("Foreground polling stopped")
            }
        }
    }

    private fun refresh(service: Service, services: Set<Service>, run: Long) {
        try {
            when (service) {
                Service.MUNI -> {
                    val allowance = allowance(clock())
                    synchronized(lock) {
                        saving = shouldSave(allowance.first, allowance.second, Service.CALTRAIN in services)
                    }
                    var vehicles = feed.vehicles(key, "SF") {
                        reserveForRun(run)
                    }
                    ensureActive(run)
                    if (!synchronized(lock) { saving }) {
                        try {
                            val fresh = feed.tripTimes(key) {
                                reserveForRun(run)
                            }
                            ensureActive(run)
                            synchronized(lock) { tripTimes = fresh }
                        } catch (e: CancellationException) {
                            throw e
                        } catch (_: Exception) {
                            // Positions remain valid; last fresh trip updates can still fill holes.
                        }
                    }
                    ensureActive(run)
                    val times = synchronized(lock) { tripTimes }
                    if (times != null) vehicles = times.fill(vehicles, clock())
                    vehicles = synchronized(lock) { estimates.fill(vehicles, lines) }
                    publish(service, run) { it.copy(observations = vehicles) }
                }
                Service.CALTRAIN -> {
                    val vehicles = feed.vehicles(key, "CT") {
                        reserveForRun(run)
                    }
                    ensureActive(run)
                    val runs = vehicles.mapNotNull { TrainRun.caltrain(it) }
                    publish(service, run) { it.copy(runs = (it.runs.filterNot { r -> r.line == "CT" } + runs)) }
                }
                Service.BART -> {
                    ensureActive(run)
                    val runs = feed.bart(clock())
                    ensureActive(run)
                    publish(service, run) { it.copy(runs = (it.runs.filterNot { r -> r.line == "BART" } + runs)) }
                }
            }
        } catch (_: CancellationException) {
            return
        } catch (e: Exception) {
            val reason = (e as? FeedException)?.reason
            val failure = if (reason == FeedException.Reason.RATE_LIMITED) FeedFailure.RATE_LIMITED
                else FeedFailure.UNAVAILABLE
            publishFailure(service, run, failure)
        }
    }

    private fun publish(service: Service, run: Long, change: (TransitState) -> TransitState) {
        synchronized(lock) {
            if (generation != run || scheduler == null) return
            val updated = change(state)
            state = updated.copy(
                updates = updated.updates + (service to clock()),
                failures = updated.failures - service,
            )
            onState(state)
        }
    }

    private fun publishFailure(service: Service, run: Long, failure: FeedFailure) {
        synchronized(lock) {
            if (generation != run || scheduler == null) return
            state = state.copy(failures = state.failures + (service to failure))
            onState(state)
        }
    }

    @Synchronized private fun allowance(now: Long): Pair<Int, Long> {
        try {
            val recent = storage.read().filter { it > now - HOUR }
            val left = (LIMIT - recent.size).coerceAtLeast(0)
            val wait = recent.minOrNull()?.let { (it + HOUR - now).coerceAtLeast(0) } ?: 0
            return left to wait
        } catch (_: Exception) {
            return 0 to HOUR
        }
    }

    private fun reserveForRun(run: Long) {
        synchronized(lock) {
            if (generation != run || scheduler == null || Thread.currentThread().isInterrupted) {
                throw CancellationException("Foreground polling stopped")
            }
            reserve(clock())
        }
    }

    @Synchronized private fun reserve(now: Long) {
        try {
            val recent = storage.read().filter { it > now - HOUR }.toMutableList()
            if (recent.size >= LIMIT) throw FeedException(FeedException.Reason.RATE_LIMITED)
            recent += now
            storage.write(recent)
        } catch (e: FeedException) {
            throw e
        } catch (_: Exception) {
            throw FeedException(FeedException.Reason.STORAGE)
        }
    }

    companion object {
        private const val HOUR = 3_600_000L
        private const val LIMIT = 60

        internal fun intervalMillis(service: Service, saving: Boolean): Long = when (service) {
            Service.MUNI -> if (saving) 100_000L else 61_000L
            Service.BART -> 30_000L
            Service.CALTRAIN -> 301_000L
        }

        internal fun nextDelayMillis(lastAttempt: Long?, interval: Long, now: Long): Long =
            lastAttempt?.let { (it + interval - now).coerceAtLeast(0) } ?: 0

        /** Reserve every outbound SF/CT call before it is attempted, including failed calls. */
        internal fun shouldSave(left: Int, waitMillis: Long, caltrain: Boolean): Boolean {
            val wait = minOf(waitMillis, 1_200_000L).toDouble() / 1000.0
            return left - 2 < wait / 100.0 + if (caltrain) wait / 301.0 else 0.0
        }
    }
}

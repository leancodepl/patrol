package pl.leancode.patrol

import android.app.Instrumentation
import pl.leancode.patrol.contracts.Contracts
import java.io.File
import java.io.IOException

private const val TAG = "DeviceFarmCoverage"

/** Android calls [AppCoverageCollector] needs, faked in unit tests. */
internal interface CoverageDevice {
    fun decodeBase64(text: String): ByteArray
    fun encodeBase64(bytes: ByteArray): String
    fun newRunId(): String
    fun appendViaShell(path: String, bytes: ByteArray)
    fun info(message: String)
    fun error(message: String, cause: Throwable?)
}

internal class AndroidCoverageDevice(private val instrumentation: Instrumentation) : CoverageDevice {
    override fun decodeBase64(text: String): ByteArray =
        android.util.Base64.decode(text, android.util.Base64.DEFAULT)

    override fun encodeBase64(bytes: ByteArray): String =
        android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP)

    override fun newRunId(): String = DeviceFarmCoverage.newRunId()

    override fun appendViaShell(path: String, bytes: ByteArray) =
        DeviceFarmCoverage.appendViaShell(instrumentation, path, bytes)

    override fun info(message: String) = Logger.i(message)

    override fun error(message: String, cause: Throwable?) = Logger.e(message, cause)
}

/** Asks the app process for its coverage; the client changes after every phase. */
internal fun interface AppCoverageSource {
    @Throws(Exception::class)
    fun collect(): Contracts.CollectCoverageResponse
}

/**
 * :patrolTest layout: collects the app process's coverage over the app service
 * and appends it to the coverage file as one run, directly or via the shell.
 */
internal class AppCoverageCollector(
    private val device: CoverageDevice,
    private val canShellAppend: Boolean,
    private val coverageFile: () -> File
) {
    /** Whether runs go through the shell user (clearPackageData, or a failed direct write). */
    var shellAppend = false
        private set

    // The app process last written directly, where its run starts and whether it had Dart LCOV.
    private var processId: String? = null
    private var runStart = -1L
    private var runHadDart = false

    fun switchToShellAppend(reason: String) {
        shellAppend = true
        device.info("$TAG: $reason")
    }

    /** Never throws, so coverage can't change a test's result. */
    fun collect(source: AppCoverageSource) {
        try {
            collectOrThrow(source)
        } catch (t: Throwable) {
            device.error("$TAG: collecting from the app failed ${t.message}", t)
        }
    }

    private fun collectOrThrow(source: AppCoverageSource) {
        val coverage = source.collect()
        val jacoco = coverage.jacocoExecutionData
        if (jacoco == null) {
            // Without a JaCoCo dump the file has no header and is unreadable.
            device.error(
                "$TAG: the app returned no JaCoCo data, no coverage collected. " +
                    "Set `enableAndroidTestCoverage true` (AGP 8+) or " +
                    "`testCoverageEnabled true` (AGP 7) on the app's debug " +
                    "build type, and build the app with a patrol_cli that " +
                    "matches this patrol version.",
                null
            )
            return
        }
        val jacocoBytes = device.decodeBase64(jacoco)
        val dartLcov = coverage.dartLcov
        val hasDart = !dartLcov.isNullOrEmpty()
        val file = coverageFile()
        if (!shellAppend) {
            // Coverage is cumulative per app process: when the same one
            // answers again, its new run replaces the earlier one.
            val replace = replacesEarlierRun(coverage.processId == processId && runStart >= 0, runHadDart, hasDart)
            // Direct runs are marked, so `patrol coverage pull` can tell them from shell ones.
            val run = buildCoverageRun(
                jacocoBytes,
                dartLcov,
                DIRECT_RUN_ID_PREFIX + device.newRunId(),
                device::encodeBase64
            )
            try {
                val before = if (file.exists()) file.length() else 0L
                runStart = appendCoverageRun(file, run, if (replace) runStart else null)
                device.info(
                    "$TAG: wrote ${run.size} bytes to ${file.absolutePath} at $runStart " +
                        "($before -> ${file.length()})"
                )
                processId = coverage.processId
                runHadDart = hasDart
                return
            } catch (e: IOException) {
                if (!canShellAppend) throw e
                switchToShellAppend("direct write failed (${e.message}), appending via shell")
            }
        }
        val run = buildCoverageRun(jacocoBytes, dartLcov, device.newRunId(), device::encodeBase64)
        device.appendViaShell(file.absolutePath, run)
    }
}

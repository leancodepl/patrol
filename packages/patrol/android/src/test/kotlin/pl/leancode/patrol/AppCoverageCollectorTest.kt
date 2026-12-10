package pl.leancode.patrol

import pl.leancode.patrol.contracts.Contracts
import java.io.File
import java.nio.file.Files
import java.util.Base64
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

private class FakeDevice : CoverageDevice {
    private var runs = 0
    val shellAppends = mutableListOf<Pair<String, ByteArray>>()
    val errors = mutableListOf<String>()
    var shellFails = false

    override fun decodeBase64(text: String): ByteArray = Base64.getDecoder().decode(text)
    override fun encodeBase64(bytes: ByteArray): String = Base64.getEncoder().encodeToString(bytes)
    override fun newRunId(): String = "r${++runs}"
    override fun appendViaShell(path: String, bytes: ByteArray) {
        check(!shellFails) { "shell append failed" }
        shellAppends += path to bytes
    }
    override fun info(message: String) {}
    override fun error(message: String, cause: Throwable?) {
        errors += message
    }
}

class AppCoverageCollectorTest {
    private val device = FakeDevice()
    private val dir = Files.createTempDirectory("patrol-app-coverage").toFile().also { it.deleteOnExit() }
    private var file = File(dir, "reports/coverage.ec")

    private fun collector(canShellAppend: Boolean = false) =
        AppCoverageCollector(device, canShellAppend) { file }

    private fun response(processId: String, jacoco: String?, dartLcov: String? = null) = AppCoverageSource {
        Contracts.CollectCoverageResponse(
            processId = processId,
            dartLcov = dartLcov,
            jacocoExecutionData = jacoco?.let { Base64.getEncoder().encodeToString(it.toByteArray()) }
        )
    }

    // Dart chunks are binary, so read the file byte for byte.
    private fun text(bytes: ByteArray) = String(bytes, Charsets.ISO_8859_1)

    // A regular file where the coverage file's directory should be makes direct writes fail.
    private fun blockDirectWrites() {
        file = File(File(dir, "blocked").apply { writeText("") }, "coverage.ec")
    }

    @Test
    fun `replaces the run of an app process that answers again`() {
        val collector = collector()

        collector.collect(response("1", "A"))
        collector.collect(response("2", "B1"))
        collector.collect(response("2", "B2"))

        assertEquals("AB2", file.readText())
    }

    @Test
    fun `appends a run for every other app process`() {
        val collector = collector()

        collector.collect(response("1", "A"))
        collector.collect(response("2", "B"))
        collector.collect(response("1", "A"))

        assertEquals("ABA", file.readText())
    }

    @Test
    fun `writes nothing when the app returns no JaCoCo data`() {
        collector().collect(response("1", null, "SF:a\nend_of_record\n"))

        assertFalse(file.exists())
        assertTrue(device.shellAppends.isEmpty())
        assertTrue(device.errors.single().contains("no JaCoCo data"))
    }

    @Test
    fun `keeps a run with Dart LCOV when the next one has none`() {
        val collector = collector()
        val lcov = "SF:a\nend_of_record\n"

        collector.collect(response("1", "J1", lcov))
        collector.collect(response("1", "J2"))
        collector.collect(response("1", "J3", lcov))

        val written = text(file.readBytes())
        val dartOf = { run: Int -> written.indexOf("${DART_COVERAGE_ID_PREFIX}${DIRECT_RUN_ID_PREFIX}r$run:") }
        assertTrue(written.startsWith("J1"))
        assertFalse(written.contains("J2"))
        // J1's Dart LCOV survives, and J3 with its own comes after it.
        assertTrue(dartOf(1) > 0)
        assertTrue(written.indexOf("J3") > dartOf(1))
        assertTrue(dartOf(3) > written.indexOf("J3"))
    }

    @Test
    fun `marks direct runs with the direct run id prefix`() {
        collector().collect(response("1", "A", "SF:a\nend_of_record\n"))

        assertTrue(text(file.readBytes()).contains("${DART_COVERAGE_ID_PREFIX}${DIRECT_RUN_ID_PREFIX}r1:"))
    }

    @Test
    fun `switches to the shell when a direct write fails and it can`() {
        val collector = collector(canShellAppend = true)
        blockDirectWrites()

        collector.collect(response("1", "A", "SF:a\nend_of_record\n"))

        assertTrue(collector.shellAppend)
        val (path, run) = device.shellAppends.single()
        assertEquals(file.absolutePath, path)
        assertTrue(text(run).contains("${DART_COVERAGE_ID_PREFIX}r2:"))

        file = File(dir, "reports/coverage.ec")
        collector.collect(response("1", "B"))

        assertFalse(file.exists())
        assertEquals(2, device.shellAppends.size)
    }

    @Test
    fun `logs and retries directly when a direct write fails and the shell can't`() {
        val collector = collector(canShellAppend = false)
        blockDirectWrites()

        collector.collect(response("1", "A"))

        assertFalse(collector.shellAppend)
        assertTrue(device.shellAppends.isEmpty())
        assertEquals(1, device.errors.size)

        file = File(dir, "reports/coverage.ec")
        collector.collect(response("1", "B"))

        assertEquals("B", file.readText())
    }

    @Test
    fun `never writes directly once switched to the shell`() {
        val collector = collector(canShellAppend = true)
        collector.switchToShellAppend("clearPackageData=true")

        collector.collect(response("1", "A"))

        assertFalse(file.exists())
        assertEquals("A", text(device.shellAppends.single().second))
    }

    @Test
    fun `never throws when the app can't be asked`() {
        collector().collect { throw IllegalStateException("app service gone") }

        assertTrue(device.errors.single().contains("app service gone"))
    }

    @Test
    fun `never throws when the shell append fails`() {
        val collector = collector(canShellAppend = true)
        collector.switchToShellAppend("clearPackageData=true")
        device.shellFails = true

        collector.collect(response("1", "A"))

        assertTrue(device.errors.single().contains("shell append failed"))
    }
}

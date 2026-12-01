package pl.leancode.patrol

import kotlin.test.Test
import kotlin.test.assertEquals

class MergeLcovTest {
    @Test
    fun `keeps the highest hit count per line across sources`() {
        val a = "SF:package:app/a.dart\nDA:1,1\nDA:2,0\nLF:2\nLH:1\nend_of_record\n"
        val b = "SF:package:app/a.dart\nDA:1,5\nDA:2,3\nLF:2\nLH:2\nend_of_record\n"

        val merged = mergeLcov(listOf(a, b))

        assertEquals(
            "SF:package:app/a.dart\nDA:1,5\nDA:2,3\nLF:2\nLH:2\nend_of_record\n",
            merged
        )
    }

    @Test
    fun `unions files and lines from different sources`() {
        val a = "SF:package:app/a.dart\nDA:1,1\nLF:1\nLH:1\nend_of_record\n"
        val b = "SF:package:app/b.dart\nDA:7,0\nLF:1\nLH:0\nend_of_record\n"

        val merged = mergeLcov(listOf(a, b))

        assertEquals(
            "SF:package:app/a.dart\nDA:1,1\nLF:1\nLH:1\nend_of_record\n" +
                "SF:package:app/b.dart\nDA:7,0\nLF:1\nLH:0\nend_of_record\n",
            merged
        )
    }

    @Test
    fun `merging N identical snapshots stays the size of one`() {
        val snapshot = "SF:package:app/a.dart\nDA:1,1\nDA:2,1\nLF:2\nLH:2\nend_of_record\n"

        val merged = mergeLcov(List(50) { snapshot })

        assertEquals(snapshot, merged)
    }

    @Test
    fun `sorts lines numerically, not lexicographically`() {
        val source = "SF:package:app/a.dart\nDA:10,1\nDA:2,1\nDA:1,1\nend_of_record\n"

        val merged = mergeLcov(listOf(source))

        assertEquals(
            "SF:package:app/a.dart\nDA:1,1\nDA:2,1\nDA:10,1\nLF:3\nLH:3\nend_of_record\n",
            merged
        )
    }

    @Test
    fun `ignores TN lines and malformed DA entries`() {
        val source = "TN:some test\nSF:package:app/a.dart\nDA:1,1\nDA:bogus\nDA:2\nend_of_record\n"

        val merged = mergeLcov(listOf(source))

        assertEquals(
            "SF:package:app/a.dart\nDA:1,1\nLF:1\nLH:1\nend_of_record\n",
            merged
        )
    }

    @Test
    fun `drops DA lines that appear outside a record`() {
        val source = "DA:1,1\nSF:package:app/a.dart\nDA:2,1\nend_of_record\nDA:3,1\n"

        val merged = mergeLcov(listOf(source))

        assertEquals(
            "SF:package:app/a.dart\nDA:2,1\nLF:1\nLH:1\nend_of_record\n",
            merged
        )
    }

    @Test
    fun `returns empty output for no sources`() {
        assertEquals("", mergeLcov(emptyList()))
    }
}

class WriteDartCoverageChunksTest {
    private fun encode(bytes: ByteArray) = java.util.Base64.getEncoder().encodeToString(bytes)

    /** Reads back the session-info ids written by [writeDartCoverageChunks]. */
    private fun writtenIds(lcov: String, runId: String?): List<String> {
        val bytes = java.io.ByteArrayOutputStream()
        val count = java.io.DataOutputStream(bytes).use {
            writeDartCoverageChunks(it, lcov, runId, ::encode)
        }
        val input = java.io.DataInputStream(bytes.toByteArray().inputStream())
        val ids = ArrayList<String>()
        while (input.available() > 0) {
            assertEquals(0x10, input.readByte().toInt())
            ids += input.readUTF()
            input.readLong()
            input.readLong()
        }
        assertEquals(count, ids.size)
        return ids
    }

    private fun decoded(ids: List<String>) = ids.joinToString("") {
        String(java.util.Base64.getDecoder().decode(it.substringAfterLast(':')))
    }

    @Test
    fun `tags every chunk with the run id, sequence and total`() {
        val lcov = "SF:package:app/a.dart\nDA:1,1\nend_of_record\n"

        val ids = writtenIds(lcov, "run-1")

        assertEquals(1, ids.size)
        assertEquals("PATROL_DART_COV:run-1:1:1:", ids.single().substringBeforeLast(':') + ":")
        assertEquals(lcov, decoded(ids))
    }

    @Test
    fun `omits the run id when there is none`() {
        val ids = writtenIds("SF:a\nend_of_record\n", null)

        assertEquals("PATROL_DART_COV:1:1:", ids.single().substringBeforeLast(':') + ":")
    }

    @Test
    fun `splits a payload too big for one JaCoCo string`() {
        val lcov = "DA:1,1\n".repeat(20_000) // 140 000 bytes

        val ids = writtenIds(lcov, "run")

        assertEquals(3, ids.size)
        assertEquals(
            listOf("PATROL_DART_COV:run:1:3", "PATROL_DART_COV:run:2:3", "PATROL_DART_COV:run:3:3"),
            ids.map { it.substringBeforeLast(':') }
        )
        assertEquals(lcov, decoded(ids))
    }

    @Test
    fun `writes nothing for empty coverage`() {
        assertEquals(emptyList(), writtenIds("", "run"))
    }

    @Test
    fun `rejects a run id the host could not split`() {
        kotlin.test.assertFailsWith<IllegalArgumentException> { writtenIds("SF:a\n", "a:b") }
    }
}

class AppendCoverageRunTest {
    private fun tempFile(): java.io.File {
        val dir = java.nio.file.Files.createTempDirectory("patrol-coverage").toFile()
        dir.deleteOnExit()
        return java.io.File(dir, "reports/coverage.ec")
    }

    @Test
    fun `creates the file and its directory on the first run`() {
        val file = tempFile()

        val start = appendCoverageRun(file, "one".toByteArray(), null)

        assertEquals(0L, start)
        assertEquals("one", file.readText())
    }

    @Test
    fun `appends a run of another app process`() {
        val file = tempFile()
        appendCoverageRun(file, "one".toByteArray(), null)

        val start = appendCoverageRun(file, "two".toByteArray(), null)

        assertEquals(3L, start)
        assertEquals("onetwo", file.readText())
    }

    @Test
    fun `replaces the earlier run of the same app process`() {
        val file = tempFile()
        appendCoverageRun(file, "one".toByteArray(), null)
        val start = appendCoverageRun(file, "two".toByteArray(), null)

        val replaced = appendCoverageRun(file, "two-bigger".toByteArray(), start)

        assertEquals(3L, replaced)
        assertEquals("onetwo-bigger", file.readText())
        assertEquals(false, java.io.File(file.path + ".patrol-staging").exists())
    }

    @Test
    fun `replaces a run that starts the file`() {
        val file = tempFile()
        val start = appendCoverageRun(file, "one".toByteArray(), null)

        appendCoverageRun(file, "one-bigger".toByteArray(), start)

        assertEquals("one-bigger", file.readText())
    }

    @Test
    fun `appends when the offset to replace from is not in the file`() {
        val file = tempFile()
        appendCoverageRun(file, "one".toByteArray(), null)

        val start = appendCoverageRun(file, "two".toByteArray(), 99)

        assertEquals(3L, start)
        assertEquals("onetwo", file.readText())
    }
}

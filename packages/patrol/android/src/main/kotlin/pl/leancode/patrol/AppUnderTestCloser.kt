package pl.leancode.patrol

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry
import androidx.test.runner.lifecycle.Stage
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Closes the app under test before the instrumentation process ends.
 *
 * If the process dies while an activity is still open, the system has to clean its task up on its
 * own. On Android 14, with the orchestrator's `clearPackageData`, that clean-up times out after
 * about a second and kills the app's process. By then it can be the process of the next test.
 */
internal object AppUnderTestCloser {
    private const val POLL_INTERVAL_MS = 20L

    /** Must not be called on the main thread. Never throws, and returns after [timeoutMs] at the latest. */
    @JvmStatic
    fun close(context: Context, timeoutMs: Long) {
        val start = SystemClock.uptimeMillis()
        val deadline = start + timeoutMs
        try {
            while (true) {
                val remaining = deadline - SystemClock.uptimeMillis()
                if (remaining <= 0) {
                    Logger.e("Activities still open after $timeoutMs ms, finishing anyway")
                    return
                }
                if (finishOpenActivities(remaining) == 0 && !hasTasks(context)) {
                    Logger.i("Closed the app under test in ${SystemClock.uptimeMillis() - start} ms")
                    return
                }
                Thread.sleep(POLL_INTERVAL_MS)
            }
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
        } catch (e: Exception) {
            Logger.e("Failed to close the app under test", e)
        }
    }

    /** Returns how many activities aren't destroyed yet, or null if the main thread didn't answer in time. */
    private fun finishOpenActivities(timeoutMs: Long): Int? {
        var open: Int? = null
        val done = CountDownLatch(1)
        Handler(Looper.getMainLooper()).post {
            try {
                val activities = openActivities()
                activities.filterNot { it.isFinishing }.forEach {
                    if (it.isTaskRoot) it.finishAndRemoveTask() else it.finish()
                }
                open = activities.size
            } catch (e: Exception) {
                Logger.e("Failed to finish activities", e)
            } finally {
                done.countDown()
            }
        }
        return if (done.await(timeoutMs, TimeUnit.MILLISECONDS)) open else null
    }

    private fun openActivities(): Set<Activity> {
        val monitor = ActivityLifecycleMonitorRegistry.getInstance()
        return Stage.values()
            .filter { it != Stage.DESTROYED }
            .flatMap { monitor.getActivitiesInStage(it) }
            .toSet()
    }

    private fun hasTasks(context: Context): Boolean {
        val manager = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        return manager.appTasks.isNotEmpty()
    }
}

package pl.leancode.patrol

import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import org.http4k.core.Method
import org.http4k.core.Request
import kotlin.concurrent.thread

class PatrolPlugin : FlutterPlugin, MethodCallHandler {
    private lateinit var channel: MethodChannel

    override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(flutterPluginBinding.binaryMessenger, "pl.leancode.patrol/main")
        channel.setMethodCallHandler(this)
        current = channel
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        // POC droidsim: Dart reads of the socket response fail there, so serve requests in-process.
        val handler = PatrolServer.handler
        if (call.method != "request" || handler == null) {
            result.notImplemented()
            return
        }
        val path = call.argument<String>("path")!!
        val body = call.argument<String>("body") ?: ""
        thread {
            val response = handler(Request(Method.POST, path).body(body))
            Handler(Looper.getMainLooper()).post {
                result.success(mapOf("status" to response.status.code, "body" to response.bodyString()))
            }
        }
    }

    companion object {
        // POC droidsim: lets the instrumentation call the Dart app service without a socket.
        @Volatile var current: MethodChannel? = null
        val isDroidsim: Boolean get() = android.os.Build.HARDWARE == "droidsim"

        fun callAppService(path: String, body: String?): String {
            val latch = java.util.concurrent.CountDownLatch(1)
            var out: String? = null
            var err: String? = null
            Handler(Looper.getMainLooper()).post {
                current!!.invokeMethod(
                    "appService",
                    mapOf("path" to path, "body" to body),
                    object : Result {
                        override fun success(result: Any?) {
                            out = result as String?
                            latch.countDown()
                        }

                        override fun error(code: String, message: String?, details: Any?) {
                            err = "$code: $message"
                            latch.countDown()
                        }

                        override fun notImplemented() {
                            err = "appService not implemented on the Dart side"
                            latch.countDown()
                        }
                    }
                )
            }
            latch.await()
            return out ?: throw IllegalStateException("Dart app service call $path failed: $err")
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }
}

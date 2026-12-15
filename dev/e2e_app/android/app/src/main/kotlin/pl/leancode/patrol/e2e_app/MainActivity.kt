package pl.leancode.patrol.e2e_app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // POC droidsim: release builds leave dev_dependencies plugins unregistered.
        runCatching {
            val plugin = Class.forName("pl.leancode.patrol.PatrolPlugin")
                .getDeclaredConstructor().newInstance() as FlutterPlugin
            if (!flutterEngine.plugins.has(plugin.javaClass)) flutterEngine.plugins.add(plugin)
        }
    }
}

package pl.leancode.patrol

import android.os.ConditionVariable
import org.http4k.core.ContentType
import org.http4k.core.HttpHandler
import org.http4k.filter.ServerFilters
import org.http4k.routing.RoutingHttpHandler
import org.http4k.routing.routes
import org.http4k.server.Http4kServer
import org.http4k.server.KtorCIO
import org.http4k.server.asServer

class PatrolServer {
    private val defaultPort = 8081

    private var server: Http4kServer? = null
    private var automatorServer: AutomatorServer? = null

    val port: Int
        get() {
            val portStr = BuildConfig.PATROL_TEST_PORT
            if (portStr == null) {
                Logger.i("PATROL_TEST_PORT is null, falling back to default ($defaultPort)")
                return defaultPort
            }
            return portStr.toIntOrNull() ?: run {
                Logger.i("PATROL_TEST_PORT is not a valid integer, falling back to default ($defaultPort)")
                defaultPort
            }
        }

    fun start() {
        Logger.i("Starting server...")

        val automator = AutomatorServer(Automator.instance)
        automatorServer = automator

        // Discover optional extension packages and mount their routes on the same server.
        val extensions = PatrolServerExtensions.discover()
        extensions.forEach { Logger.i("Loaded Patrol server extension: ${it.name}") }

        val extensionRoutes = extensions.map { it.routes() }
        val allRoutes = ArrayList<RoutingHttpHandler>(1 + extensionRoutes.size)
        allRoutes.add(automator.router)
        allRoutes.addAll(extensionRoutes)

        val app = routes(*(allRoutes.toTypedArray()))
            .withFilter(catcher)
            .withFilter(printer)
            .withFilter(ServerFilters.SetContentType(ContentType.TEXT_PLAIN))
        handler = app
        if (PatrolPlugin.isDroidsim) {
            // POC droidsim: ports are host ports there, binding one would block parallel instances.
            Logger.i("droidsim detected, serving requests over the plugin channel only")
            return
        }
        server = app
            .asServer(KtorCIO(port))
            .start()

        Logger.i("Created and started PatrolServer, port: $port")

        Runtime.getRuntime().addShutdownHook(
            Thread {
                Logger.i("Stopping server...")
                server?.close()
                Logger.i("Server stopped")
            }
        )
    }

    companion object {
        val appReady: ConditionVariable = ConditionVariable()

        // POC droidsim: lets PatrolPlugin call the routes without a socket.
        @Volatile var handler: HttpHandler? = null
    }
}

typealias DartTestResults = Map<String, String>

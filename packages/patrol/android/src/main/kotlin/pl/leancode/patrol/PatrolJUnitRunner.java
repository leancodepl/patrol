// Terminology note:
// "Run a test" is used interchangeably with "execute a test".
// "Run a Dart test" is used interchangeably with "request execution of a Dart test" and "execute a Dart test".
// "ATO" is short for "Android Test Orchestrator".

package pl.leancode.patrol;

import static org.junit.Assume.*;

import android.app.Instrumentation;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.os.SystemClock;
import androidx.test.platform.app.InstrumentationRegistry;
import androidx.test.runner.AndroidJUnitRunner;
import androidx.test.uiautomator.UiDevice;

import pl.leancode.patrol.contracts.Contracts;
import pl.leancode.patrol.contracts.PatrolAppServiceClientException;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

import static pl.leancode.patrol.contracts.Contracts.DartGroupEntry;
import static pl.leancode.patrol.contracts.Contracts.RunDartTestResponse;

/**
 * <p>
 * A customized AndroidJUnitRunner that enables Patrol on Android.
 * </p>
 */
public class PatrolJUnitRunner extends AndroidJUnitRunner {
    private static final String TARGET_APP_ID_ARGUMENT = "patrolAppId";
    private static final String TARGET_APP_ID_METADATA = "pl.leancode.patrol.APP_ID";
    private static final String CLEAR_APP_DATA_ARGUMENT = "patrolClearAppData";
    private static final String CLEAR_APP_DATA_METADATA = "pl.leancode.patrol.CLEAR_APP_DATA";
    /** Set by `patrol develop` so waitForPatrolAppService never times out. */
    private static final String DEVELOP_ARGUMENT = "patrolDevelop";
    private static final long APP_READY_TIMEOUT_MS = 180_000;
    private static final long APP_READY_POLL_MS = 5_000;

    public PatrolAppServiceClient patrolAppServiceClient;
    private Map<String, Boolean> dartTestCaseSkipMap = new HashMap<>();
    private String coverageFilePath;
    private boolean coverageEnabled;
    // Holds the shell-append mode (clearPackageData) and the :patrolTest collection.
    private AppCoverageCollector appCoverage;
    private boolean generatedSetUpDone = false;

    /** Simple name of the class written by build-time test discovery (`patrol build android --emit-test-manifest`). */
    private static final String GENERATED_TESTS_CLASS = "PatrolGeneratedTests";

    /**
     * How long the runner waits for a new engine before an attached phase starts in the old one.
     * An activity can be destroyed a moment after the action that replaced it returned. A later
     * restart still works: the runner then runs the attached phase again in the new engine.
     */
    private static final long ATTACH_SETTLE_MILLIS = 2000;

    /**
     * How long the runner waits for a new engine after the connection to the old one broke while
     * the app process is still running.
     */
    private static final long ENGINE_RESTART_AFTER_DISCONNECT_MILLIS = 10000;

    /**
     * How long an answer from the previous Flutter engine can still arrive after a new engine
     * reported its readiness.
     */
    private static final long ANSWER_AFTER_RESTART_MILLIS = 1000;

    private String targetAppId;
    private boolean clearAppData;

    /** The {@link PatrolEngines#getGeneration()} of the engine the runner talks to. */
    private int engineGeneration;

    private final ExecutorService phaseExecutor = Executors.newCachedThreadPool(runnable -> {
        Thread thread = new Thread(runnable, "patrol-dart-phase");
        thread.setDaemon(true);
        return thread;
    });

    @Override
    protected boolean shouldWaitForActivitiesToComplete() {
        return false;
    }

    @Override
    public void onCreate(Bundle arguments) {
        // Capture coverage configuration before AGP wires up its own dump-on-
        // finish flow. We then disable AGP's auto-dump because AGP performs it
        // during finish() — by which time the process is being torn down and
        // we have no reliable window to append Dart-side coverage blocks.
        // Instead we drive the dump ourselves from runDartTest() while the
        // process is fully alive (see writeMergedCoverage).
        coverageFilePath = arguments.getString("coverageFile");
        coverageEnabled = "true".equalsIgnoreCase(arguments.getString("coverage"));
        if (coverageEnabled) {
            Logger.INSTANCE.i(
                "DeviceFarmCoverage: taking over JaCoCo dump → " + coverageFilePath
            );
            arguments.putString("coverage", "false");
            appCoverage = new AppCoverageCollector(
                new AndroidCoverageDevice(this), canShellAppendCoverage(), this::resolveCoverageFile);
            if (isSelfInstrumenting()) {
                // The app is another process: its coverage is asked for over
                // the app service instead (see collectAppCoverage).
                Logger.INSTANCE.i("DeviceFarmCoverage: collecting from the app process after each phase");
            } else {
                DeviceFarmCoverage.INSTANCE.exportDartCoverageDir(getTargetContext());
            }
            // Best-effort: the orchestrator forwards its own args to us, but a
            // farm may strip this one. `patrol coverage pull` checks too.
            if ("true".equalsIgnoreCase(arguments.getString("clearPackageData"))) {
                if (canShellAppendCoverage()) {
                    appCoverage.switchToShellAppend("clearPackageData=true, appending each test via shell");
                } else {
                    Logger.INSTANCE.e(
                        "DeviceFarmCoverage: clearPackageData=true needs Android 12+ (API 31) "
                            + "and a shared-storage coverageFile — pm clear revokes this "
                            + "app's access to the coverage file, so only the first test "
                            + "will be reported."
                    );
                }
            }
        }

        targetAppId = arguments.getString(TARGET_APP_ID_ARGUMENT);
        final String clearAppDataArgument = arguments.getString(CLEAR_APP_DATA_ARGUMENT);

        // Register the listener that records each test's JUnit name for screenshots.
        String listeners = arguments.getString("listener");
        String patrolListener = PatrolTestNameListener.class.getName();
        arguments.putString(
                "listener",
                listeners == null || listeners.isEmpty()
                        ? patrolListener
                        : listeners + "," + patrolListener
        );

        super.onCreate(arguments);

        if (targetAppId == null || targetAppId.isEmpty()) {
            targetAppId = readInstrumentationMetadata(TARGET_APP_ID_METADATA);
        }
        if (clearAppDataArgument == null) {
            clearAppData = Boolean.parseBoolean(
                    readInstrumentationMetadata(CLEAR_APP_DATA_METADATA)
            );
        } else {
            clearAppData = Boolean.parseBoolean(clearAppDataArgument);
        }

        if (!clearAppData
                && isSelfInstrumenting()
                && "true".equalsIgnoreCase(arguments.getString("clearPackageData"))) {
            clearAppData = true;
            Logger.INSTANCE.i(
                    "PatrolJUnitRunner: clearPackageData=true mapped to app data clear"
            );
        }

        boolean isInitialRun = Boolean.parseBoolean(arguments.getString("listTestsForOrchestrator"));
        Logger.INSTANCE.i("--------------------------------");
        Logger.INSTANCE.i("PatrolJUnitRunner.onCreate() " + (isInitialRun ? "(initial run)" : ""));
    }

    @Override
    public void finish(int resultCode, Bundle results) {
        if (patrolAppServiceClient != null) {
            try {
                patrolAppServiceClient.close();
            } catch (Exception e) {
                Logger.INSTANCE.e("Failed to close PatrolAppServiceClient", e);
            }
        }
        super.finish(resultCode, results);
    }

    /**
     * The farm's `coverageFile` (shared storage) when given — that's the
     * only place its coverage API picks the file up from. With
     * `clearPackageData:true` the app can't write there after the first test
     * (EACCES), so that mode goes through {@link #appendCoverageViaShell}.
     */
    private File resolveCoverageFile() {
        if (coverageFilePath != null && !coverageFilePath.isEmpty()) {
            return new File(coverageFilePath);
        }
        // getFilesDir() is available on all supported API levels (unlike
        // getDataDir(), API 24+) and matches the <filesDir>/patrol_coverage
        // location the Dart side and DeviceFarmCoverage use.
        return new File(getTargetContext().getFilesDir(), "coverage.ec");
    }

    /**
     * Dumps JaCoCo coverage data (collected by the runtime agent) into
     * `coverageFilePath`, then appends patrol's Dart-side LCOV blocks. Called
     * after each Dart test from runDartTest() — at that point the process is
     * fully alive and we have unbounded time, unlike the AGP-driven dump
     * inside `finish()` which races against process teardown.
     *
     * If the JaCoCo runtime classes are absent (e.g. testCoverageEnabled=false
     * on the app under test), this method is a silent no-op.
     */
    private void writeMergedCoverage() {
        if (!coverageEnabled) return;
        File covFile = resolveCoverageFile();
        if (covFile == null) return;

        try {
            // org.jacoco.agent.rt.RT is added by AGP when testCoverageEnabled=true.
            Class<?> rtClass = Class.forName("org.jacoco.agent.rt.RT");
            Object agent = rtClass.getMethod("getAgent").invoke(null);
            byte[] data = (byte[]) agent.getClass()
                .getMethod("getExecutionData", boolean.class)
                .invoke(agent, false);

            if (appCoverage.getShellAppend()) {
                appendCoverageViaShell(covFile, data, agent);
                return;
            }

            File parent = covFile.getParentFile();
            if (parent != null && !parent.exists()) {
                parent.mkdirs();
            }

            // Assemble the whole file (JaCoCo dump + Dart blocks) in a staging
            // file next to the destination, then swap it in with a single
            // rename. Writing straight into covFile leaves it holding JaCoCo
            // and zero Dart blocks for the entire duration of the append; a
            // process killed in that window - e.g. by a farm's session
            // timeout - hands the farm a Dart-less .ec, losing every earlier
            // test's Dart coverage.
            File staging = new File(covFile.getAbsolutePath() + ".patrol-staging");
            try (FileOutputStream fos = new FileOutputStream(staging, /* append= */ false)) {
                fos.write(data);
                fos.flush();
                fos.getFD().sync();
            }
            Logger.INSTANCE.i("DeviceFarmCoverage: staged " + data.length + " JaCoCo bytes in " + staging.getAbsolutePath());

            DeviceFarmCoverage.INSTANCE.appendDartCoverage(getTargetContext(), staging, null);

            if (!staging.renameTo(covFile)) {
                // A same-directory rename is atomic on the filesystems Android
                // uses here. If it is refused anyway, fall back to a copy so
                // the run still produces coverage.
                Logger.INSTANCE.e("DeviceFarmCoverage: rename to " + covFile.getAbsolutePath() + " failed, copying instead", null);
                copyFile(staging, covFile);
                staging.delete();
            }
            Logger.INSTANCE.i("DeviceFarmCoverage: merged file now " + covFile.length() + " bytes");
        } catch (ClassNotFoundException e) {
            // coverage=true was requested but the JaCoCo runtime is missing: the
            // app under test wasn't instrumented. Warn loudly — a silent skip
            // means no coverage leaves the device and the misconfig is invisible.
            Logger.INSTANCE.e(
                "DeviceFarmCoverage: JaCoCo runtime absent, no coverage collected. "
                    + "Set `enableAndroidTestCoverage true` (AGP 8+) or "
                    + "`testCoverageEnabled true` (AGP 7) on the app's debug "
                    + "build type.",
                e
            );
        } catch (Throwable t) {
            Logger.INSTANCE.e("DeviceFarmCoverage: writeMergedCoverage failed " + t.getMessage(), t);
        }
    }

    /**
     * The Dart coverage of a Flutter engine goes away with the engine, so when the app restarts
     * its engine, the part of the test that ran in the old one is missing from the report. The
     * test itself still runs.
     */
    private void warnCoverageLostWithEngine(String tag) {
        if (!coverageEnabled) return;
        Logger.INSTANCE.w(tag + "The app restarted its Flutter engine, so the Dart coverage of the "
                + "previous engine is missing from the coverage report");
    }

    /**
     * :patrolTest layout: asks the app process for its coverage and appends it
     * as one run. Never throws, so coverage can't change a test's result.
     */
    private void collectAppCoverage() {
        if (!coverageEnabled) return;
        appCoverage.collect(() -> patrolAppServiceClient.collectCoverage());
    }

    /** The shell user can write a shared-storage coverageFile, not app-internal storage. */
    private boolean canShellAppendCoverage() {
        return coverageFilePath != null && !coverageFilePath.isEmpty()
            && !coverageFilePath.startsWith("/data/")
            && DeviceFarmCoverage.INSTANCE.canAppendViaShell();
    }

    /**
     * Appends this process's coverage (JaCoCo `data` plus its Dart LCOV) to
     * `covFile` as the shell user. JaCoCo reads concatenated dumps, so every
     * test under `clearPackageData` adds its own block. JaCoCo probes and Dart
     * LCOV are cleared only after the append is confirmed, so a failure doesn't
     * lose them.
     */
    private void appendCoverageViaShell(File covFile, byte[] data, Object agent) throws Exception {
        File staging = new File(getTargetContext().getCacheDir(), "coverage.patrol-staging");
        try (FileOutputStream fos = new FileOutputStream(staging, /* append= */ false)) {
            fos.write(data);
        }
        DeviceFarmCoverage.INSTANCE.appendDartCoverage(
            getTargetContext(), staging, DeviceFarmCoverage.INSTANCE.newRunId());
        byte[] bytes = new byte[(int) staging.length()];
        try (FileInputStream in = new FileInputStream(staging)) {
            int off = 0;
            while (off < bytes.length) {
                int read = in.read(bytes, off, bytes.length - off);
                if (read < 0) break;
                off += read;
            }
        }
        DeviceFarmCoverage.INSTANCE.appendViaShell(this, covFile.getAbsolutePath(), bytes);
        staging.delete();
        // Hand over only new probes and LCOV on the next append in this process.
        agent.getClass().getMethod("reset").invoke(agent);
        DeviceFarmCoverage.INSTANCE.clearDartCoverage(getTargetContext());
    }

    private static void copyFile(File from, File to) throws IOException {
        try (FileInputStream in = new FileInputStream(from);
             FileOutputStream out = new FileOutputStream(to, /* append= */ false)) {
            byte[] buf = new byte[8192];
            int read;
            while ((read = in.read(buf)) > 0) {
                out.write(buf, 0, read);
            }
            out.flush();
            out.getFD().sync();
        }
    }

    /**
     * Starts Patrol and launches the supplied activity in the instrumentation target.
     */
    public void setUp(Class<?> activityClass) {
        if (isSupersededByGeneratedTests()) {
            Logger.INSTANCE.i("PatrolJUnitRunner.setUp(): standing down, " + GENERATED_TESTS_CLASS + " runs these tests");
            return;
        }

        Instrumentation instrumentation = InstrumentationRegistry.getInstrumentation();
        setUp(
                instrumentation.getTargetContext().getPackageName(),
                activityClass.getCanonicalName()
        );
    }

    /**
     * Starts Patrol and launches the configured app under test.
     */
    public void setUp() {
        if (isSupersededByGeneratedTests()) {
            Logger.INSTANCE.i("PatrolJUnitRunner.setUp(): standing down, " + GENERATED_TESTS_CLASS + " runs these tests");
            return;
        }

        setUp(requireTargetAppId(), null);
    }

    /**
     * <p>
     * Sets up and awaits the app for the test classes generated by build-time test discovery
     * ({@code patrol build --emit-test-manifest}).
     * </p>
     *
     * <p>
     * Equivalent to {@link #setUp(Class)} followed by {@link #waitForPatrolAppService()}, except it
     * never stands down: the generated classes hold the tests themselves, so nothing supersedes
     * them. Keeping them on their own entry point is what lets the stand-down check stay a plain
     * "is there a generated class next to the host" question. Only the first call launches the app;
     * the calls from the remaining generated classes in the process are no-ops.
     * </p>
     */
    public void setUpGenerated(Class<?> activityClass) {
        if (!beginGeneratedSetUp()) {
            return;
        }

        Instrumentation instrumentation = InstrumentationRegistry.getInstrumentation();
        setUp(
                instrumentation.getTargetContext().getPackageName(),
                activityClass.getCanonicalName()
        );
        awaitPatrolAppService();
    }

    /**
     * <p>
     * {@link #setUpGenerated(Class)} for the self-instrumenting {@code :patrolTest} layout, where
     * the app under test is a different package and its ID comes from the test APK's metadata
     * instead of an activity class.
     * </p>
     */
    public void setUpGenerated() {
        if (!beginGeneratedSetUp()) {
            return;
        }

        setUp(requireTargetAppId(), null);
        awaitPatrolAppService();
    }

    /**
     * Whether this is the call that should launch the app for the generated test classes.
     */
    private boolean beginGeneratedSetUp() {
        // Each generated class calls setUpGenerated from @BeforeClass, and without the ATO
        // they all share one instrumentation process. The server binds a fixed
        // port, so launch once and reuse it (same as the iOS static runner).
        if (generatedSetUpDone) {
            return false;
        }
        generatedSetUpDone = true;
        return true;
    }

    private String requireTargetAppId() {
        if (targetAppId == null || targetAppId.isEmpty()) {
            throw new IllegalStateException(
                    "Missing the app under test's application ID. Apply "
                            + "patrol_test.gradle from :patrolTest so it can bake "
                            + TARGET_APP_ID_METADATA
                            + " into the test APK, or pass instrumentation argument '"
                            + TARGET_APP_ID_ARGUMENT
                            + "'."
            );
        }
        return targetAppId;
    }

    public void setUp(String appId) {
        setUp(appId, null);
    }

    public void setUp(String appId, String activityClassName) {
        Logger.INSTANCE.i(
                "PatrolJUnitRunner.setUp(): appId = " + appId
                        + ", activityClassName = " + activityClassName
        );
        targetAppId = appId;

        if (clearAppData) {
            clearAppData(appId);
        } else if (isSelfInstrumenting()) {
            // Orchestrator starts a new tester process per JUnit case. A launcher
            // intent only foregrounds an already-running app, whose Dart explorer
            // will not signal ready again. Stop it so this process gets a fresh one.
            forceStopApp(appId);
        }

        PatrolServer patrolServer = new PatrolServer();
        patrolServer.start();

        launchApp(appId, activityClassName);
        patrolAppServiceClient = createAppServiceClient();
    }

    private void launchApp(String appId, String activityClassName) {
        Instrumentation instrumentation = InstrumentationRegistry.getInstrumentation();

        // Launcher intents support activities declared through aliases.
        Intent intent = instrumentation.getContext().getPackageManager()
                .getLaunchIntentForPackage(appId);

        if (intent == null && activityClassName != null) {
            intent = new Intent(Intent.ACTION_MAIN);
            intent.setClassName(appId, activityClassName);
        }

        if (intent == null) {
            throw new IllegalStateException("No launch intent found for " + appId);
        }

        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        instrumentation.getContext().startActivity(intent);
    }

    public PatrolAppServiceClient createAppServiceClient() {
        return new PatrolAppServiceClient();
    }

    /**
     * <p>
     * Whether the instrumentation targets its own package, i.e. the runner runs in a
     * separate process from the app under test.
     * </p>
     */
    private boolean isSelfInstrumenting() {
        return getContext().getPackageName().equals(getTargetContext().getPackageName());
    }

    /**
     * Reads a value embedded in the test APK at assemble time.
     */
    private String readInstrumentationMetadata(String name) {
        try {
            android.content.pm.ApplicationInfo info =
                    getContext()
                            .getPackageManager()
                            .getApplicationInfo(
                                    getContext().getPackageName(),
                                    android.content.pm.PackageManager.GET_META_DATA
                            );
            if (info.metaData == null) {
                return null;
            }
            Object value = info.metaData.get(name);
            return value == null ? null : String.valueOf(value);
        } catch (android.content.pm.PackageManager.NameNotFoundException e) {
            return null;
        }
    }

    /**
     * <p>
     * Wipes the app's data (shared preferences, databases, files, granted runtime
     * permissions) so the next Dart test starts from a clean install-like state.
     * </p>
     *
     * <p>
     * This is only possible when the runner lives outside the app process. Clearing
     * the package that hosts the instrumentation would kill the test run itself.
     * </p>
     */
    private void clearAppData(String appId) {
        if (!appId.matches("[A-Za-z0-9._]+")) {
            throw new IllegalArgumentException("Invalid Android package name: " + appId);
        }

        if (!isSelfInstrumenting()) {
            throw new IllegalStateException(
                    "Clearing app data requires the Patrol test module, because clearing "
                            + appId + " would also kill the instrumentation hosted in it."
            );
        }

        Logger.INSTANCE.i("PatrolJUnitRunner: clearing app data of " + appId);

        final String output;
        try {
            output = UiDevice.getInstance(this).executeShellCommand("pm clear " + appId);
        } catch (IOException e) {
            throw new RuntimeException("Failed to clear app data of " + appId, e);
        }

        // A missing or not-yet-installed package reports "Failed"; treat that as fatal
        // rather than silently running without isolation.
        if (output == null || !output.contains("Success")) {
            throw new IllegalStateException(
                    "Failed to clear app data of " + appId + ": " + output
            );
        }
    }

    /**
     * Stops the app under test without wiping its data. Safe only when the runner
     * is not hosted in that app.
     */
    private void forceStopApp(String appId) {
        if (!appId.matches("[A-Za-z0-9._]+")) {
            throw new IllegalArgumentException("Invalid Android package name: " + appId);
        }

        Logger.INSTANCE.i("PatrolJUnitRunner: force-stopping " + appId);

        try {
            UiDevice.getInstance(this).executeShellCommand("am force-stop " + appId);
        } catch (IOException e) {
            throw new RuntimeException("Failed to force-stop " + appId, e);
        }
    }

    /**
     * Uninstalls the app under test and installs the same APKs again. Safe only when the runner
     * is not hosted in that app.
     */
    private void reinstallApp(String appId) {
        Logger.INSTANCE.i("PatrolJUnitRunner: reinstalling " + appId);
        final UiDevice device = UiDevice.getInstance(this);
        // `--user current` keeps other users and work profiles as they are. Older `pm` lacks it.
        final String user = android.os.Build.VERSION.SDK_INT >= 24 ? "current" : null;
        new PatrolAppReinstaller(command -> {
            try {
                return device.executeShellCommand(command);
            } catch (IOException e) {
                throw new RuntimeException("Failed to run `" + command + "`", e);
            }
        }, user).reinstall(appId);
        Logger.INSTANCE.i("PatrolJUnitRunner: reinstalled " + appId);
    }

    /**
     * <p>
     * Waits until PatrolAppService, running in the Dart side of the app, reports
     * that it's ready to be asked about the list of Dart tests.
     * </p>
     *
     * <p>
     * PatrolAppService becomes ready once the special Dart test named "patrol_test_explorer" finishes running.
     * </p>
     */
    public void waitForPatrolAppService() {
        if (isSupersededByGeneratedTests()) {
            return;
        }

        awaitPatrolAppService();
    }

    private void awaitPatrolAppService() {
        final String TAG = "PatrolJUnitRunner.setUp(): ";

        Logger.INSTANCE.i(TAG + "Waiting for PatrolAppService to report its readiness...");
        final boolean develop = isDevelopSession();
        final long deadline =
                develop ? Long.MAX_VALUE : SystemClock.elapsedRealtime() + APP_READY_TIMEOUT_MS;
        while (true) {
            if (PatrolServer.Companion.getAppReady().block(APP_READY_POLL_MS)) {
                Logger.INSTANCE.i(TAG + "PatrolAppService is ready to report Dart tests");
                return;
            }
            if (targetAppId != null
                    && !targetAppId.isEmpty()
                    && !isAppProcessAlive(targetAppId)) {
                throw new IllegalStateException(
                        "App process " + targetAppId
                                + " died before PatrolAppService became ready"
                );
            }
            if (!develop && SystemClock.elapsedRealtime() >= deadline) {
                throw new IllegalStateException(
                        "PatrolAppService did not become ready within "
                                + (APP_READY_TIMEOUT_MS / 1000)
                                + "s"
                );
            }
        }
    }

    private boolean isDevelopSession() {
        final Bundle arguments = InstrumentationRegistry.getArguments();
        return arguments != null
                && "true".equalsIgnoreCase(arguments.getString(DEVELOP_ARGUMENT));
    }

    private boolean isAppProcessAlive(String appId) {
        try {
            String output = UiDevice.getInstance(this).executeShellCommand("pidof " + appId);
            return output != null && !output.trim().isEmpty();
        } catch (IOException e) {
            return true;
        }
    }

    public Object[] listDartTests() {
        final String TAG = "PatrolJUnitRunner.listDartTests(): ";

        if (isSupersededByGeneratedTests()) {
            Logger.INSTANCE.i(TAG + "Reporting no tests, " + GENERATED_TESTS_CLASS + " covers the whole Dart test suite");
            return new Object[]{};
        }

        try {
            final DartGroupEntry dartTestGroup = patrolAppServiceClient.listDartTests();
            List<DartGroupEntry> dartTestCases = ContractsExtensionsKt.listTestsFlat(dartTestGroup, "");
            List<String> dartTestCaseNamesList = new ArrayList<>();
            for (DartGroupEntry dartTestCase : dartTestCases) {
                dartTestCaseSkipMap.put(dartTestCase.getName(), dartTestCase.getSkip());
                dartTestCaseNamesList.add(dartTestCase.getName());
            }
            Object[] dartTestCaseNames = dartTestCaseNamesList.toArray();
            Logger.INSTANCE.i(TAG + "Got Dart tests: " + Arrays.toString(dartTestCaseNames));
            return dartTestCaseNames;
        } catch (PatrolAppServiceClientException e) {
            Logger.INSTANCE.e(TAG + "Failed to list Dart tests: ", e);
            throw new RuntimeException(e);
        }
    }

    /**
     * <p>
     * Whether the calling test class must contribute no tests because build-time test discovery
     * compiled its generated class into the same APK.
     * </p>
     *
     * <p>
     * The generated class and the runtime-discovery host class each run the entire Dart suite, so
     * leaving both active runs everything twice. {@code patrol test} selects the generated class
     * explicitly, but any other runner (Firebase Test Lab, saucectl, emulator.wtf, Marathon)
     * instruments the APK as built.
     * </p>
     */
    private boolean isSupersededByGeneratedTests() {
        for (StackTraceElement frame : new Throwable().getStackTrace()) {
            final String caller = frame.getClassName();
            if (caller.equals(PatrolJUnitRunner.class.getName()) || caller.equals(getClass().getName())) {
                continue;
            }
            return isSupersededByGeneratedTests(caller);
        }
        return false;
    }

    /**
     * Whether a generated test class sits next to {@code callerClassName}, which is then the host
     * class it supersedes. The generated classes drive the runner through
     * {@link #setUpGenerated(Class)} and never reach this check, so the caller here is always a
     * host candidate.
     */
    static boolean isSupersededByGeneratedTests(String callerClassName) {
        final int packageEnd = callerClassName.lastIndexOf('.');
        if (packageEnd < 0 || callerClassName.substring(packageEnd + 1).equals(GENERATED_TESTS_CLASS)) {
            return false;
        }

        try {
            Class.forName(callerClassName.substring(0, packageEnd + 1) + GENERATED_TESTS_CLASS);
            return true;
        } catch (ClassNotFoundException e) {
            return false;
        }
    }

    /**
     * Requests execution of a Dart test and waits for it to finish.
     * Throws AssertionError if the test fails.
     */
    public RunDartTestResponse runDartTest(String name) {
        // Runtime-discovery path: the skip flag was recorded by listDartTests().
        // Guard against a missing entry so a null Boolean can't NPE on unboxing.
        final Boolean skip = dartTestCaseSkipMap.get(name);
        return runDartTest(name, Boolean.TRUE.equals(skip));
    }

    /**
     * Requests execution of a Dart test and waits for it to finish.
     * Throws AssertionError if the test fails.
     *
     * <p>
     * This overload takes the [skip] flag explicitly, so it works without a
     * prior {@link #listDartTests()} call. It's used by the statically generated
     * test class produced by build-time test discovery
     * (`patrol build android --emit-test-manifest`).
     * </p>
     */
    public RunDartTestResponse runDartTest(String name, boolean skip) {
        final String TAG = "PatrolJUnitRunner.runDartTest(" + name + "): ";

        if (skip) {
            Logger.INSTANCE.i(TAG + "Test skipped");
            assumeFalse(skip);
        }

        try {
            Logger.INSTANCE.i(TAG + "Requested execution");
            engineGeneration = PatrolEngines.getGeneration();
            // The client can still point at an engine that was replaced before this test, e.g.
            // during the previous test or while the app started.
            final Integer connectedGeneration = patrolAppServiceClient.getConnectedGeneration();
            if (connectedGeneration != null && connectedGeneration != engineGeneration) {
                Logger.INSTANCE.i(TAG + "Connecting to the Flutter engine that reported last");
                closePatrolAppServiceClient();
                patrolAppServiceClient = createAppServiceClient();
            }

            // Asking for phase 0 tells the app that this runner can relaunch it for
            // the next phases. The in-app layout can't, so it asks for no phase.
            Long phaseIndex = isSelfInstrumenting() ? Long.valueOf(0L) : null;
            // Whether the current phase attaches to the running app but went to the engine that
            // ran the previous phase, because no new engine reported in time.
            boolean attachedToPreviousEngine = false;
            RunDartTestResponse response = runPhase(name, phaseIndex, false);

            while (true) {
                if (response == null) {
                    // The app replaced its Flutter engine while the phase was running.
                    final long interruptedPhase = phaseIndex == null ? 0 : phaseIndex;
                    if (attachedToPreviousEngine) {
                        // The restart that the attached phase waits for came late, so the
                        // phase did not finish in the previous engine. Run it again.
                        Logger.INSTANCE.i(TAG + "Flutter engine restarted late, running phase "
                                + interruptedPhase + " again in the new engine");
                        phaseIndex = interruptedPhase;
                    } else {
                        // The Dart side decides whether the next phase allows the restart.
                        Logger.INSTANCE.i(TAG + "Flutter engine restarted during phase "
                                + interruptedPhase);
                        phaseIndex = interruptedPhase + 1;
                    }
                    warnCoverageLostWithEngine(TAG);
                    attachedToPreviousEngine = false;
                    response = runPhase(name, phaseIndex, true);
                    continue;
                }

                if (response.getResult() != Contracts.RunDartTestResponseResult.continuation) {
                    break;
                }

                phaseIndex = response.getNextPhaseIndex();
                if (phaseIndex == null) {
                    throw new IllegalStateException(
                            "A phased Patrol test returned continuation without a next phase"
                    );
                }

                if (Boolean.TRUE.equals(response.getNextPhaseKeepsProcess())) {
                    // The next phase attaches to the running app: in a new engine if the
                    // app restarted it, in the same one otherwise.
                    final boolean engineRestarted = awaitRestartedEngine(ATTACH_SETTLE_MILLIS);
                    Logger.INSTANCE.i(
                            TAG + "Attaching phase " + phaseIndex + " to "
                                    + (engineRestarted ? "a new" : "the same") + " Flutter engine"
                    );
                    if (engineRestarted) {
                        warnCoverageLostWithEngine(TAG);
                    }
                    attachedToPreviousEngine = !engineRestarted;
                    response = runPhase(name, phaseIndex, engineRestarted);
                    continue;
                }

                if (!isSelfInstrumenting()) {
                    throw new IllegalStateException(
                            "Phased Patrol tests that relaunch the app require the "
                                    + "self-instrumenting :patrolTest Android layout"
                    );
                }

                attachedToPreviousEngine = false;
                // Collect before forceStopApp below, which ends the app's coverage.
                collectAppCoverage();
                closePatrolAppServiceClient();
                PatrolServer.Companion.getAppReady().close();
                forceStopApp(targetAppId);
                if (Boolean.TRUE.equals(response.getNextPhaseCleanInstall())) {
                    reinstallApp(targetAppId);
                }
                openApp(targetAppId, response.getNextPhaseLaunchUrl());

                awaitPatrolAppService();
                engineGeneration = PatrolEngines.getGeneration();
                patrolAppServiceClient = createAppServiceClient();
                response = runPhase(name, phaseIndex, false);
            }

            // Dump coverage NOW, while the instrumentation process is alive (not
            // in finish(), which races the teardown). In-app the Dart side wrote
            // its LCOV in tearDown(); with :patrolTest the runner asks the app.
            if (isSelfInstrumenting()) {
                collectAppCoverage();
            } else {
                writeMergedCoverage();
            }
            if (response.getResult() == Contracts.RunDartTestResponseResult.failure) {
                throw new AssertionError("Dart test failed: " + name + "\n" + response.getDetails());
            }
            // The app can skip a test the native side was told to run, for example when a
            // platform-dependent `skip:` was evaluated differently during build-time discovery.
            if (response.getResult() == Contracts.RunDartTestResponseResult.skipped) {
                Logger.INSTANCE.i(TAG + "Test skipped by the app: " + response.getDetails());
                assumeTrue(response.getDetails(), false);
            }
            Logger.INSTANCE.i(TAG + "Test execution succeeded");
            return response;
        } catch (PatrolAppServiceClientException e) {
            Logger.INSTANCE.e(TAG + e.getMessage(), e.getCause());
            throw new RuntimeException(e);
        }
    }

    /**
     * Runs one Dart phase and waits for its result.
     *
     * @return the response, or {@code null} if the app restarted its Flutter engine before the
     * phase answered. The runner is then already connected to the new engine.
     */
    private RunDartTestResponse runPhase(String name, Long phaseIndex, boolean engineRestarted)
            throws PatrolAppServiceClientException {
        final PatrolAppServiceClient client = patrolAppServiceClient;
        final FutureTask<RunDartTestResponse> call = new FutureTask<RunDartTestResponse>(
                () -> client.runDartTest(name, phaseIndex, engineRestarted)
        ) {
            @Override
            protected void done() {
                PatrolEngines.wakeUp();
            }
        };
        phaseExecutor.execute(call);

        // Wakes up when the phase answers or a new engine reports, whichever comes first.
        PatrolEngines.await(engineGeneration, Long.MAX_VALUE, call::isDone);

        try {
            if (!call.isDone()) {
                // A new engine reported, but the old one may have answered just before it went
                // away. Give that answer a moment to arrive: it wins over the restart.
                try {
                    return call.get(ANSWER_AFTER_RESTART_MILLIS, TimeUnit.MILLISECONDS);
                } catch (TimeoutException e) {
                    // cancel() fails if the answer arrived after the timeout. Use it then.
                    if (call.cancel(true)) {
                        attachToRestartedEngine();
                        return null;
                    }
                }
            }
            return call.get();
        } catch (ExecutionException e) {
            final Throwable cause = e.getCause();
            if (cause instanceof PatrolAppServiceClientException) {
                throw (PatrolAppServiceClientException) cause;
            }
            // The connection broke. If the engine restarted, the new one reports its
            // readiness a moment later. If the app process is gone, the app crashed.
            if (isAppProcessRunning()
                    && awaitRestartedEngine(ENGINE_RESTART_AFTER_DISCONNECT_MILLIS)) {
                return null;
            }
            if (cause instanceof RuntimeException) {
                throw (RuntimeException) cause;
            }
            throw new RuntimeException(cause);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new RuntimeException(e);
        }
    }

    /**
     * Waits up to {@code timeoutMillis} for the app to restart its Flutter engine, and connects
     * to the new engine if it did.
     */
    private boolean awaitRestartedEngine(long timeoutMillis) {
        PatrolEngines.await(engineGeneration, timeoutMillis, () -> false);
        return attachToRestartedEngine();
    }

    /**
     * Connects to the Flutter engine that replaced the one the runner was talking to, if any.
     */
    private boolean attachToRestartedEngine() {
        final int generation = PatrolEngines.getGeneration();
        if (generation == engineGeneration) {
            return false;
        }

        engineGeneration = generation;
        closePatrolAppServiceClient();
        patrolAppServiceClient = createAppServiceClient();
        return true;
    }

    /**
     * Whether the process of the app under test is running. Assumes it is when the runner is
     * hosted in that process, because the runner could not ask otherwise.
     */
    private boolean isAppProcessRunning() {
        if (!isSelfInstrumenting() || targetAppId == null) {
            return true;
        }
        return isAppProcessAlive(targetAppId);
    }

    private void openApp(String appId, String url) {
        if (url == null || url.isEmpty()) {
            launchApp(appId, null);
            return;
        }

        Instrumentation instrumentation = InstrumentationRegistry.getInstrumentation();
        Intent intent = new Intent(Intent.ACTION_VIEW, Uri.parse(url));
        intent.setPackage(appId);
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        instrumentation.getContext().startActivity(intent);
    }

    private void closePatrolAppServiceClient() {
        if (patrolAppServiceClient == null) {
            return;
        }
        patrolAppServiceClient.close();
        patrolAppServiceClient = null;
    }
}

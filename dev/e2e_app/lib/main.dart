import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:e2e_app/applink_screen.dart';
import 'package:e2e_app/at_finder_screen.dart';
import 'package:e2e_app/camera_screen.dart';
import 'package:e2e_app/external_app_screen.dart';
import 'package:e2e_app/file_picker_screen.dart';
import 'package:e2e_app/keys.dart';
import 'package:e2e_app/loading_screen.dart';
import 'package:e2e_app/location_screen.dart';
import 'package:e2e_app/login_flow_screen.dart';
import 'package:e2e_app/many_textfields_screen.dart';
import 'package:e2e_app/map_screen.dart';
import 'package:e2e_app/notifications_screen.dart';
import 'package:e2e_app/overflow_screen.dart';
import 'package:e2e_app/overlay_screen.dart';
import 'package:e2e_app/permissions_screen.dart';
import 'package:e2e_app/scrolling_screen.dart';
import 'package:e2e_app/webview_screen.dart';
import 'package:flutter/foundation.dart';
// package:material_ui needs Flutter 3.47+, above the supported minimum.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await setUpTimezone();

  runApp(const ExampleApp());
}

Future<void> setUpTimezone() async {
  tz_data.initializeTimeZones();
  final timezone = await FlutterTimezone.getLocalTimezone();
  try {
    tz.setLocalLocation(tz.getLocation(timezone));
    // Causing errors on patrol develop test on Linux
  } on tz.LocationNotFoundException {
    tz.setLocalLocation(tz.UTC);
  }
}

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Flutter Demo',
      darkTheme: ThemeData(
        primarySwatch: Colors.blue,
        brightness: Brightness.dark,
      ),
      theme: ThemeData(
        primarySwatch: Colors.blue,
        brightness: Brightness.light,
      ),
      home: const ExampleHomePage(title: 'Flutter Demo Home Page'),
    );
  }
}

class ExampleHomePage extends StatefulWidget {
  const ExampleHomePage({super.key, required this.title});

  final String title;

  @override
  State<ExampleHomePage> createState() => _ExampleHomePageState();
}

class _ExampleHomePageState extends State<ExampleHomePage> {
  static const _macosChannel = MethodChannel('pl.leancode.patrol.e2e/macos');

  final _appLinks = AppLinks();
  late final StreamSubscription<Uri> _linkSubscription;
  var _counter = 0;
  String? _nativeAlertResult;

  void _incrementCounter([int value = 1]) {
    final newValue = _counter + value;
    setState(() {
      _counter = newValue;
    });
  }

  void _decrementCounter([int value = 1]) {
    final newValue = _counter - value;
    setState(() {
      _counter = newValue;
    });
  }

  Future<void> _showNativeAlert() async {
    final result = await _macosChannel.invokeMethod<String>('showAlert');
    if (!mounted) {
      return;
    }
    setState(() {
      _nativeAlertResult = result;
    });
  }

  @override
  void initState() {
    super.initState();
    // Also delivers the link the app was cold-started with (for example by
    // PatrolAppLaunch.deepLink): app_links replays it to the first listener.
    _linkSubscription = _appLinks.uriLinkStream.listen((uri) {
      if (!mounted) {
        return;
      }
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (context) => ApplinkScreen(uri: uri)),
      );
    });
  }

  @override
  void dispose() {
    _linkSubscription.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: K.scaffold,
      appBar: AppBar(title: Text(widget.title)),
      body: ListView(
        padding: EdgeInsets.all(8),
        key: K.listViewKey,
        children: [
          Text('FIRST_KEY: ${const String.fromEnvironment('FIRST_KEY')}'),
          Text('SECOND_KEY: ${const String.fromEnvironment('SECOND_KEY')}'),
          Text('THIRD_KEY: ${const String.fromEnvironment('THIRD_KEY')}'),
          Text('FIFTH_KEY: ${const String.fromEnvironment('FIFTH_KEY')}'),
          Text('BOOL_DEFINED: ${const String.fromEnvironment('BOOL_DEFINED')}'),
          FutureBuilder(
            future: PackageInfo.fromPlatform(),
            builder: (context, snapshot) {
              final appVersion = switch (snapshot.data) {
                final PackageInfo info => '${info.version}+${info.buildNumber}',
                _ => '-',
              };
              return Text(key: K.appVersion, 'App version: $appVersion');
            },
          ),
          const Text('You have pushed the button this many times:'),
          Text(
            '$_counter',
            semanticsLabel: 'Counter: $_counter',
            key: K.counterText,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const TextField(
            key: K.textField,
            decoration: InputDecoration(
              border: OutlineInputBorder(),
              hintText: 'You have entered this text',
            ),
          ),
          SizedBox(height: 8),
          Container(
            key: K.box1,
            color: Theme.of(context).colorScheme.surface,
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('box 1'),
                Material(
                  color: Colors.transparent,
                  child: ListTile(
                    onTap: () => _incrementCounter(10),
                    key: K.tile1,
                    title: const Text('Add'),
                    trailing: IconButton(
                      icon: const Icon(
                        Icons.add,
                        key: K.icon1,
                        semanticLabel: 'Increment counter',
                      ),
                      onPressed: _incrementCounter,
                    ),
                  ),
                ),
                Material(
                  color: Colors.transparent,
                  child: ListTile(
                    onTap: () => _decrementCounter(10),
                    key: K.tile2,
                    title: const Text('Subtract'),
                    trailing: IconButton(
                      icon: const Icon(Icons.remove, key: K.icon2),
                      onPressed: _decrementCounter,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            key: K.box2,
            color: Theme.of(context).colorScheme.surface,
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('box 2'),
                Material(
                  color: Colors.transparent,
                  child: ListTile(
                    onTap: () => _incrementCounter(10),
                    key: K.tile1,
                    title: const Text('Add'),
                    trailing: IconButton(
                      icon: const Icon(Icons.add, key: K.icon1),
                      onPressed: _incrementCounter,
                    ),
                  ),
                ),
                Material(
                  color: Colors.transparent,
                  child: ListTile(
                    onTap: () => _decrementCounter(10),
                    key: K.tile2,
                    title: const Text('Subtract'),
                    trailing: IconButton(
                      icon: const Icon(Icons.remove, key: K.icon2),
                      onPressed: _decrementCounter,
                    ),
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const LoadingScreen(),
              ),
            ),
            child: const Text('Open loading screen'),
          ),
          TextButton(
            key: K.atFinderScreenButton,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const AtFinderScreen(),
              ),
            ),
            child: const Text('Open at() finder screen'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const LocationScreen(),
              ),
            ),
            child: const Text('Open location screen'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (context) => const MapScreen()),
            ),
            child: const Text('Open map screen'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const NotificationsScreen(),
              ),
            ),
            child: const Text('Open notifications screen'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const OverlayScreen(),
              ),
            ),
            child: const Text('Open overlay screen'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const ScrollingScreen(),
              ),
            ),
            child: const Text('Open scrolling screen'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const WebViewScreen(
                  title: 'WebView (LeanCode)',
                  url: 'https://leancode.co',
                ),
              ),
            ),
            child: const Text('Open webview (LeanCode)'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const WebViewScreen(
                  title: 'WebView (Patrol docs)',
                  url: 'https://patrol.leancode.co',
                ),
              ),
            ),
            child: const Text('Open webview (Patrol docs)'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const WebViewScreen(
                  title: 'WebView (StackOverflow)',
                  url: 'https://stackoverflow.com',
                ),
              ),
            ),
            child: const Text('Open webview (StackOverflow)'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const WebViewScreen(
                  title: 'WebView (offscreen content)',
                  asset: 'assets/offscreen_content.html',
                ),
              ),
            ),
            child: const Text('Open webview (offscreen content)'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const WebViewScreen(
                  title: 'WebView (duplicate text)',
                  asset: 'assets/duplicate_text.html',
                ),
              ),
            ),
            child: const Text('Open webview (duplicate text)'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const PermissionsScreen(),
              ),
            ),
            child: const Text('Open permissions screen'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const UsernamePage(),
              ),
            ),
            child: const Text('Open login flow screen'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const OverflowScreen(),
              ),
            ),
            child: const Text('Open overflow screen'),
          ),
          TextButton(
            key: K.cameraFeaturesButton,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const CameraScreen(),
              ),
            ),
            child: const Text('Open camera related features'),
          ),
          TextButton(
            key: K.textfieldsScreenButton,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const TextfieldsScreen(),
              ),
            ),
            child: const Text('Open many textfields screen'),
          ),
          TextButton(
            key: K.filePickerScreenButton,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const FilePickerScreen(),
              ),
            ),
            child: const Text('Open file picker screen'),
          ),
          TextButton(
            key: K.openExternalAppScreenButton,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const ExternalAppScreen(),
              ),
            ),
            child: const Text('Open external app screen'),
          ),
          if (defaultTargetPlatform == TargetPlatform.macOS) ...[
            TextButton(
              key: K.showNativeAlertButton,
              onPressed: _showNativeAlert,
              child: const Text('Show native NSAlert'),
            ),
            Text(
              key: K.nativeAlertResult,
              'Native alert result: ${_nativeAlertResult ?? '-'}',
            ),
          ],
          Text('EXAMPLE_KEY: ${const String.fromEnvironment('EXAMPLE_KEY')}'),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _incrementCounter,
        tooltip: 'Increment',
        child: const Icon(Icons.add),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import 'pages/home_page.dart';
import 'services/drive_sync.dart';
import 'services/settings.dart';
import 'services/storage.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settingsStore = SettingsStore();
  final settings = await settingsStore.load();
  final store = await LocalStore.open();
  runApp(LectureApp(settings: settings, settingsStore: settingsStore, store: store));
}

/// App-wide services handed down the tree.
class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.settings, required this.settingsStore, required this.store, required this.drive, required super.child});

  final AppSettings settings;
  final SettingsStore settingsStore;
  final LocalStore store;
  final DriveSync drive;

  static AppScope of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!;

  @override
  bool updateShouldNotify(AppScope oldWidget) => false;
}

class LectureApp extends StatelessWidget {
  LectureApp({super.key, required this.settings, required this.settingsStore, required this.store})
      : drive = DriveSync(settings, store, settingsStore);

  final AppSettings settings;
  final SettingsStore settingsStore;
  final LocalStore store;
  final DriveSync drive;

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF2F6F5E);
    return AppScope(
      settings: settings,
      settingsStore: settingsStore,
      store: store,
      drive: drive,
      child: MaterialApp(
        title: '강의 녹음·번역',
        theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true),
        darkTheme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.dark, useMaterial3: true),
        home: const HomePage(),
      ),
    );
  }
}

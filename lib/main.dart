/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT ANY
 * WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 * FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along with
 * this program. If not, see <http://www.gnu.org/licenses/>.
 *
 */
import 'dart:async';
import 'dart:io';

import 'package:bot_toast/bot_toast.dart';
import 'package:pixez/component/gallery.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/constants.dart';
import 'package:pixez/er/app_container.dart';
import 'package:pixez/er/illust_cacher.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/fluent/fluentui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pixez/page/splash/splash_page.dart';
import 'package:pixez/store/account_store.dart';
import 'package:pixez/store/book_tag_store.dart';
import 'package:pixez/store/mute_store.dart';
import 'package:pixez/store/top_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:pixez_paths/pixez_paths.dart';
import 'package:pixez/single_instance_plugin.dart';
import 'package:pixez_win32/pixez_win32.dart';
import 'package:rhttp/rhttp.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:pixez/utils/tray_manager_helper.dart';

final RouteObserver<ModalRoute<void>> routeObserver =
    RouteObserver<ModalRoute<void>>();

Future<void> _configureAndroidImageCache() async {
  try {
    final budget = await const MethodChannel('com.perol.pixez/memory')
        .invokeMethod<int>('imageCacheMiB');
    if (budget != null)
      PaintingBinding.instance.imageCache.maximumSizeBytes =
          budget * 1024 * 1024;
  } on MissingPluginException {
    // Other Flutter hosts use the default cache.
  } on PlatformException catch (error) {
    debugPrint('Image cache: $error');
  }
}

main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await Rhttp.init();
  await MmapCache.init();
  if (Platform.isAndroid) unawaited(_configureAndroidImageCache());

  if (Platform.isWindows || Platform.isLinux) {
    // sqflite ffi init
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    final dbPath = await getApplicationSupportDirectory();
    await Paths.setApplicationSupportDirectory(dbPath.path);
    if (Platform.isWindows) {
      await Win32.migrationAppData();
    }
    databaseFactory.setDatabasesPath(dbPath.path);

    // 确保只有一个实例正在运行
    // Android 和 iOS 应用本身就是单例程序，无需额外操作
    SingleInstancePlugin.initialize();
  }
  await initFluent(args);
  if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
    await TrayManagerHelper.instance.init();
  }

  runApp(
    UncontrolledProviderScope(
      container: appContainer,
      child: MyApp(arguments: args),
    ),
  );
}

class MyApp extends ConsumerStatefulWidget {
  final List<String> arguments;

  /// Optional entry route for embedded hosts and offline widget verification.
  /// Normal application startup still uses [SplashPage].
  final Widget? home;

  const MyApp({super.key, required this.arguments, this.home});
  @override
  _MyAppState createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> with WidgetsBindingObserver {
  AppLifecycleState? _appState;
  List<int>? _surfaces;

  Future<void> _readMonet() async {
    try {
      final palette = await const OptionalMethodChannel('com.perol.pixez/monet')
          .invokeListMethod<int>('surfaces');
      if (!mounted || palette == null || palette.length != 6) return;
      if (!listEquals(_surfaces, palette)) {
        setState(() => _surfaces = palette);
      }
    } on PlatformException catch (e) {
      debugPrint('Monet: $e');
    }
  }

  ColorScheme _systemScheme(ColorScheme scheme) {
    final palette = _surfaces;
    if (palette == null) return scheme;
    final offset = scheme.brightness == Brightness.light ? 0 : 3;
    return scheme.copyWith(
      surfaceContainer: Color(palette[offset]),
      surfaceContainerHigh: Color(palette[offset + 1]),
      surfaceContainerHighest: Color(palette[offset + 2]),
    );
  }

  @override
  void didChangePlatformBrightness() {
    if (Platform.isAndroid) unawaited(_readMonet());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (Platform.isIOS) {
      setState(() {
        _appState = state;
      });
    }
  }

  @override
  void dispose() {
    TrayManagerHelper.instance.dispose();
    fetcherSubscription.cancel();
    if (Platform.isIOS || Platform.isAndroid)
      WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  late StreamSubscription<String> fetcherSubscription;

  @override
  void initState() {
    fetcherSubscription = ref.read(topStoreProvider).topStream.listen((event) {
      if (event == "main") {
        setState(() {});
      }
    });
    Future.microtask(() {
      ref.read(userSettingProvider.notifier).askInit();
      ref.read(userSettingProvider.notifier).init();
      ref.read(accountStoreProvider.notifier).fetch();
      ref.read(bookTagStoreProvider.notifier).init();
      ref.read(muteStoreProvider.notifier).init();
    });

    super.initState();
    if (Platform.isIOS || Platform.isAndroid)
      WidgetsBinding.instance.addObserver(this);
    if (Platform.isAndroid) unawaited(_readMonet());
    Future.delayed(Duration.zero, () {
      SingleInstancePlugin.argsParser(widget.arguments);
    });
  }

  @override
  Widget build(BuildContext context) {
    final userSetting = ref.watch(userSettingProvider);
    return Constants.isFluent
        ? buildFluentUI(context, userSetting)
        : _buildMaterial(context, userSetting);
  }

  Widget _buildMaterial(BuildContext context, UserSettingState userSetting) {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
        statusBarColor: Colors.transparent,
      ),
    );
    final botToastBuilder = BotToastInit();
    return DynamicColorBuilder(
      builder: (ColorScheme? lightDynamic, ColorScheme? darkDynamic) {
        if (userSetting.themeInitState != 1) return const LaunchCanvas();
        ColorScheme lightColorScheme;
        ColorScheme darkColorScheme;
        if (userSetting.useDynamicColor &&
            lightDynamic != null &&
            darkDynamic != null) {
          lightColorScheme = _systemScheme(lightDynamic.harmonized());
          darkColorScheme = _systemScheme(darkDynamic.harmonized());
        } else {
          Color primary = userSetting.seedColor;
          lightColorScheme = ColorScheme.fromSeed(seedColor: primary);
          darkColorScheme = ColorScheme.fromSeed(
            seedColor: primary,
            brightness: Brightness.dark,
          );
        }
        return MaterialApp(
          navigatorObservers: [BotToastNavigatorObserver(), routeObserver],
          locale: userSetting.locale,
          home: widget.home ?? const SplashPage(),
          title: 'PixEz',
          builder: (context, child) {
            if (Platform.isIOS) child = _buildMaskBuilder(context, child);
            child = botToastBuilder(context, child);
            I18n.context = context;
            final dark = Theme.of(context).brightness == Brightness.dark;
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value:
                  (dark
                          ? SystemUiOverlayStyle.light
                          : SystemUiOverlayStyle.dark)
                      .copyWith(
                        statusBarColor: Colors.transparent,
                        systemNavigationBarColor: Colors.transparent,
                        systemNavigationBarDividerColor: Colors.transparent,
                        systemNavigationBarContrastEnforced: false,
                      ),
              child: child,
            );
          },
          themeMode: userSetting.themeMode,
          theme: Gallery.theme(lightColorScheme),
          darkTheme: Gallery.theme(
            darkColorScheme,
            amoled: userSetting.isAMOLED,
          ),
          themeAnimationDuration: Gallery.motion(context, Gallery.controls),
          themeAnimationCurve: Gallery.curve,
          localizationsDelegates: [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
        );
      },
    );
  }

  Widget? _buildMaskBuilder(BuildContext context, Widget? widget) {
    if (!ref.read(userSettingProvider).nsfwMask) return widget;
    final needShowMask = _appState == AppLifecycleState.inactive;
    return Stack(
      children: [
        widget ?? const SizedBox.shrink(),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 500),
          child: needShowMask
              ? Container(
                  key: const ValueKey('recent_screen_mask'),
                  color: Theme.of(context).canvasColor,
                  child: const Center(child: Icon(Icons.privacy_tip_outlined)),
                )
              : const SizedBox.shrink(key: ValueKey('recent_screen_unmask')),
        ),
      ],
    );
  }
}

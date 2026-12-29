// Reusable offline capture harness. Pages and themes are always production code.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/constants.dart';
import 'package:pixez/main.dart';

import 'personal_18_fixtures.dart';

const p18CaptureEnabled = bool.fromEnvironment('PIXEZ_P18_CAPTURE');
const p18OutputDirectory = String.fromEnvironment(
  'PIXEZ_P18_OUTPUT',
  defaultValue: 'tmp/p18-evidence/captures',
);

class P18Rendering {
  P18Rendering(this.tester, this.fixtures);
  final WidgetTester tester;
  final P18Fixtures fixtures;
  final boundaryKey = GlobalKey();
  ProviderContainer? _container;
  final exceptions = <String>[];
  final frameSteps = <int>[];
  final checks = <String, Object?>{};
  final _captures = <String>[];
  Size viewport = const Size(412, 892);
  double textScale = 1;
  Brightness brightness = Brightness.light;
  static final fontEvidence = <Map<String, Object>>[];

  /// Reads installed OFL Noto CJK fonts only. No install or publication/bundling.
  /// Register as Roboto (Material's family) so every CJK glyph is deterministic,
  /// including inherited reader text. The metadata explicitly records this alias.
  static Future<void> loadFonts() async {
    if (fontEvidence.isNotEmpty) return;
    const regular = String.fromEnvironment(
      'PIXEZ_P18_CJK_FONT',
      defaultValue: '/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc',
    );
    const bold = String.fromEnvironment(
      'PIXEZ_P18_CJK_BOLD_FONT',
      defaultValue: '/usr/share/fonts/noto-cjk/NotoSansCJK-Bold.ttc',
    );
    final loader = FontLoader('Roboto');
    for (final path in [regular, bold]) {
      final file = File(path);
      if (!file.existsSync()) {
        if (p18CaptureEnabled)
          throw StateError(
            'CJK font missing: $path. Supply PIXEZ_P18_CJK_FONT; never accept Ahem captures.',
          );
        continue;
      }
      final bytes = await file.readAsBytes();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
      fontEvidence.add({
        'path': path,
        'sha256': sha256.convert(bytes).toString(),
        'familyAlias': 'Roboto',
        'source': 'existing local Noto CJK (OFL); test only',
      });
    }
    await loader.load();
    // Font assets are not automatically loaded by flutter test.
    for (final entry in {
      'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
      'iconfont': 'assets/fonts/iconfont.ttf',
    }.entries) {
      ByteData data;
      try {
        data = await rootBundle.load(entry.value);
      } on FlutterError {
        if (entry.key != 'MaterialIcons') rethrow;
        final env = Platform.environment;
        final roots = [
          if (env['FLUTTER_ROOT'] case final String root when root.isNotEmpty)
            root,
          if (env['RUNNER_TEMP'] case final String temp when temp.isNotEmpty)
            '$temp/flutter',
        ];
        final fonts = roots.map(
          (root) => File(
            '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
          ),
        );
        final file = fonts.where((file) => file.existsSync()).firstOrNull;
        if (file == null) rethrow;
        data = ByteData.sublistView(await file.readAsBytes());
      }
      if (data.lengthInBytes == 0) throw StateError('Empty font: ${entry.key}');
      final font = FontLoader(entry.key)..addFont(Future.value(data));
      await font.load();
    }
  }

  /// Fixed frame advances, not pumpAndSettle: a spinner must not hang a run.
  /// Real async yields only flush image codec / SQLite IO, not animation time.
  Future<void> frames({
    int count = 24,
    Duration step = const Duration(milliseconds: 50),
  }) async {
    for (var i = 0; i < count; i++) {
      await tester.pump(step);
      frameSteps.add(step.inMicroseconds);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      _collectExceptions();
    }
  }

  /// Bound real-IO readiness without settling animations or hiding spinners.
  Future<void> waitFor(Finder finder, {int maxFrames = 120}) async {
    for (var i = 0; i < maxFrames && finder.evaluate().isEmpty; i++) {
      await frames(count: 1);
    }
    expect(
      finder,
      findsWidgets,
      reason:
          'Production content must finish loading before capture. '
          'Visible text: ${tester.widgetList<Text>(find.byType(Text)).map((w) => w.data).toList()}; '
          'requests: ${fixtures.network.calls}; exceptions: $exceptions',
    );
  }

  void _collectExceptions() {
    Object? error;
    while ((error = tester.takeException()) != null) {
      exceptions.add(error.toString());
    }
  }

  Future<void> open(
    Widget page, {
    Brightness mode = Brightness.light,
    Size size = const Size(412, 892),
    double scale = 1,
    bool amoled = false,
  }) async {
    assert(
      _container == null,
      'Use one renderer per test; dispose before reusing.',
    );
    viewport = size;
    textScale = scale;
    brightness = mode;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(Constants.isFluent, isFalse);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    tester.platformDispatcher.platformBrightnessTestValue = mode;
    _container = fixtures.container(mode, amoled: amoled);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: _container!,
        child: RepaintBoundary(
          key: boundaryKey,
          child: MyApp(arguments: const [], home: page),
        ),
      ),
    );
    _collectExceptions();
    await frames();
    expect(
      find.byType(MaterialApp),
      findsOneWidget,
      reason: 'Must render real Material app, never Linux Fluent',
    );
  }

  void expectNoOverflowOrException() {
    _collectExceptions();
    expect(
      exceptions,
      isEmpty,
      reason:
          'RenderFlex overflow and all other framework exceptions are failures',
    );
  }

  List<Map<String, int>> get decodedImages => [
    for (final widget in tester.widgetList<RawImage>(find.byType(RawImage)))
      if (widget.image case final image?
          when image.width > 1 && image.height > 1)
        {'width': image.width, 'height': image.height},
  ];

  void expectDecodedImages() {
    expect(
      decodedImages,
      isNotEmpty,
      reason: 'An image request alone does not prove the artwork decoded.',
    );
  }

  void expectTarget(Finder finder, {double minimum = 40}) {
    expect(finder.hitTestable(), findsOneWidget);
    final size = tester.getSize(finder);
    expect(size.width, greaterThanOrEqualTo(minimum));
    expect(size.height, greaterThanOrEqualTo(minimum));
    final node = tester.getSemantics(finder);
    expect(node.getSemanticsData().hasAction(ui.SemanticsAction.tap), isTrue);
  }

  /// Refuse to overwrite ANY capture. Baseline evidence remains immutable.
  Future<void> capture(
    String name, {
    required String state,
    List<String> notes = const [],
  }) async {
    fixtures.expectOffline();
    expectNoOverflowOrException();
    expect(
      find.byType(CircularProgressIndicator),
      findsNothing,
      reason: 'Do not freeze a loading state as a loaded-page baseline.',
    );
    if (!p18CaptureEnabled) return;
    expect(
      fontEvidence,
      isNotEmpty,
      reason: 'Ahem may never be used for visual acceptance',
    );
    await tester.pump();
    final boundary =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final output = Directory(p18OutputDirectory);
      await output.create(recursive: true);
      final png = File('${output.path}/$name.png');
      final metadata = File('${output.path}/$name.json');
      if (png.existsSync() || metadata.existsSync()) {
        throw StateError(
          'Capture already exists: $name. Choose a NEW PIXEZ_P18_OUTPUT directory; baseline is immutable.',
        );
      }
      final image = await boundary.toImage(pixelRatio: 1);
      try {
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!
            .buffer
            .asUint8List();
        await png.writeAsBytes(bytes, flush: true);
        final revision = await Process.run('git', ['rev-parse', 'HEAD']);
        final sourceFiles =
            [
                  ...Directory('lib').listSync(recursive: true),
                  ...Directory('test').listSync(recursive: true),
                ]
                .whereType<File>()
                .where((file) => file.path.endsWith('.dart'))
                .toList()
              ..sort((a, b) => a.path.compareTo(b.path));
        final identity = sha256
            .convert(
              utf8.encode(
                sourceFiles
                    .map(
                      (file) =>
                          '${file.path}\u0000${sha256.convert(file.readAsBytesSync())}',
                    )
                    .join('\n'),
              ),
            )
            .toString();
        await metadata.writeAsString(
          const JsonEncoder.withIndent('  ').convert({
            'name': name,
            'timestampUtc': DateTime.now().toUtc().toIso8601String(),
            'revision': revision.stdout.toString().trim(),
            'workingTreeDartSha256': identity,
            'implementation':
                'production MyApp + Android Material page; mock data only',
            'state': state,
            'viewport': {
              'width': viewport.width,
              'height': viewport.height,
              'dpr': 1,
              'paddingTop': 24,
              'paddingBottom': 24,
            },
            'brightness': brightness.name,
            'textScale': textScale,
            'locale': 'zh_CN',
            'fonts': fontEvidence,
            'frameStepsMicroseconds': frameSteps,
            'pngSha256': sha256.convert(bytes).toString(),
            'exceptions': exceptions,
            'decodedImages': decodedImages,
            'checks': checks,
            'offline': fixtures.audit,
            'notes': notes,
            'command':
                'flutter test --no-pub -r expanded --dart-define=PIXEZ_P18_CAPTURE=true --dart-define=PIXEZ_P18_OUTPUT=$p18OutputDirectory test/personal_18_render_test.dart',
          }),
          flush: true,
        );
      } finally {
        image.dispose();
      }
      _captures.add(name);
    });
  }

  /// Written only after body assertions, provider disposal and fixture cleanup
  /// all pass. A PNG without this companion is incomplete evidence.
  Future<void> recordCompletion() async {
    if (!p18CaptureEnabled) return;
    await tester.runAsync(() async {
      for (final name in _captures) {
        final file = File('$p18OutputDirectory/$name.completed.json');
        if (file.existsSync())
          throw StateError('Completion already exists: $name');
        await file.writeAsString(
          const JsonEncoder.withIndent('  ').convert({
            'name': name,
            'completedUtc': DateTime.now().toUtc().toIso8601String(),
            'assertionsPassed': true,
            'checks': checks,
            'exceptions': exceptions,
            'offlineAfterDisposal': fixtures.audit,
          }),
          flush: true,
        );
      }
    });
  }

  Future<void> dispose() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await frames(count: 2);
    _container?.dispose();
    _container = null;
    await frames(count: 2);
    tester.view.reset();
    tester.platformDispatcher.clearAllTestValues();
    debugDefaultTargetPlatformOverride = null;
  }
}

/// Single fixture scope, explicit HttpOverrides zone, clean teardown even on failure.
void p18TestWidgets(
  String description,
  Future<void> Function(WidgetTester, P18Fixtures, P18Rendering) body,
) {
  testWidgets(description, (tester) async {
    final fixtures = P18Fixtures();
    await tester.runAsync(fixtures.setUp);
    final render = P18Rendering(tester, fixtures);
    final semantics = tester.ensureSemantics();
    try {
      await HttpOverrides.runWithHttpOverrides(
        () => body(tester, fixtures, render),
        fixtures.noNetwork,
      );
    } finally {
      await render.dispose();
      semantics.dispose();
      await tester.runAsync(fixtures.dispose);
    }
    fixtures.expectOffline();
    render.expectNoOverflowOrException();
    await render.recordCompletion();
  });
}

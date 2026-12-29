import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// One lifecycle and connectivity subscription for all image tiles.
class ImageActivity extends ChangeNotifier with WidgetsBindingObserver {
  static final instance = ImageActivity._();
  ImageActivity._() {
    WidgetsBinding.instance.addObserver(this);
    if (Platform.isAndroid) {
      const EventChannel('com.perol.pixez/image-network')
          .receiveBroadcastStream()
          .listen((_) => recovered(), onError: (_) {});
    }
  }

  bool paused = false;
  // Android sends pressure warnings, not a corresponding all-clear. Each
  // warning restarts the quiet period; normal per-device budgets still apply.
  Timer? _pressureCooldown;
  Timer? _backgroundTrim;
  bool get conserve => _pressureCooldown != null;
  bool _trimmed = false;
  bool get releasePreviews => paused && _trimmed;

  @visibleForTesting
  void debugResetPressure() {
    _pressureCooldown?.cancel();
    _pressureCooldown = null;
  }

  final recovery = ValueNotifier<int>(0);
  Timer? _timer;
  bool _pendingRecovery = false;

  @visibleForTesting
  bool get debugRecoveryIdle => _timer == null && !_pendingRecovery;

  void recovered() {
    _pendingRecovery = true;
    if (paused) return;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 450), _publishRecovery);
  }

  void _publishRecovery() {
    _timer = null;
    _pendingRecovery = false;
    recovery.value++;
  }

  @override
  void didHaveMemoryPressure() {
    _pressureCooldown?.cancel();
    _pressureCooldown = Timer(const Duration(seconds: 30), () {
      _pressureCooldown = null;
      if (!paused) notifyListeners();
    });
    if (paused) {
      _backgroundTrim?.cancel();
      _backgroundTrim = null;
      _trimmed = true;
    }
    notifyListeners();
    imageCache.clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (paused) return;
      paused = true;
      _timer?.cancel();
      _timer = null;
      _trimmed = conserve;
      if (_trimmed) {
        imageCache.clear();
      } else {
        _backgroundTrim = Timer(const Duration(minutes: 1), () {
          _backgroundTrim = null;
          if (!paused || _trimmed) return;
          _trimmed = true;
          imageCache.clear();
          notifyListeners();
        });
      }
      notifyListeners();
    } else if (state == AppLifecycleState.resumed && paused) {
      _backgroundTrim?.cancel();
      _backgroundTrim = null;
      _trimmed = false;
      paused = false;
      notifyListeners();
      // Foregrounding is not a network event. Flush only a real reconnect,
      // before visible tiles spend their retry budget on a deferred attempt.
      if (_pendingRecovery) _publishRecovery();
    }
  }
}

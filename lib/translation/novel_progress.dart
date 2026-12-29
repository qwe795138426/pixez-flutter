import 'package:dio/dio.dart';

/// Local observations, never a receipt. A timeout may follow a billable send.
typedef NovelProgress = ({int done, int total, int attempts, int characters});

class NovelRequestToken extends CancelToken {
  NovelRequestToken({this.singleBatch = false});

  final bool singleBatch;
  bool paused = false;
  void Function(int characters)? onAttempt;
}

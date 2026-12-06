import 'dart:async';

import 'package:ros_tester/onboarding/first_run.dart';
import 'package:ros_tester/onboarding/first_tip.dart';

/// Runs before every test file: the first-run pages and first-visit tips stay off unless a test is about them
/// (they would cover the screens most screen tests start from).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  FirstRun.enabled = false;
  FirstTip.enabled = false;
  await testMain();
}

import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_feedback/trufi_core_feedback.dart';

const _config = FeedbackConfig(feedbackUrl: 'https://example.org/feedback');

void main() {
  test('has a menu item by default', () {
    expect(FeedbackTrufiScreen(config: _config).menuItem, isNotNull);
  });

  test('has no menu item when showInMenu is false', () {
    final screen = FeedbackTrufiScreen(config: _config, showInMenu: false);

    expect(screen.menuItem, isNull);
  });

  test('keeps its route when showInMenu is false', () {
    final screen = FeedbackTrufiScreen(config: _config, showInMenu: false);

    expect(screen.path, '/feedback');
  });
}

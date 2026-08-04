import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/api_quota_monitor.dart';
import 'package:ninety_nine_seller_mvp/services/openrouter/unified_llm_client.dart';
import 'package:ninety_nine_seller_mvp/widgets/api_status_widget.dart';

Widget _host(ApiQuotaMonitor monitor) => MaterialApp(
  home: Scaffold(body: ApiStatusWidget(quotaMonitor: monitor)),
);

Color _barColor(WidgetTester tester) {
  final bar = tester.widget<LinearProgressIndicator>(
    find.byKey(const Key('api-hp-bar')),
  );
  return (bar.valueColor as AlwaysStoppedAnimation<Color>).value;
}

void main() {
  testWidgets('shows unknown HP before the first response', (tester) async {
    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);

    await tester.pumpWidget(_host(monitor));

    expect(find.byKey(const Key('api-status-widget')), findsOneWidget);
    expect(find.text('API HP: -- / --'), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(
      find.byKey(const Key('api-hp-bar')),
    ).value, 0);
  });

  testWidgets('shows exact numbers and a green HP bar above 50%', (tester) async {
    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);

    await tester.pumpWidget(_host(monitor));
    monitor.update(
      const LlmRateLimitSnapshot(limitRequests: 200, remainingRequests: 142),
    );
    await tester.pump();

    expect(find.text('API HP: 142 / 200'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byKey(const Key('api-hp-bar')),
    );
    expect(bar.value, closeTo(142 / 200, 0.01));
    expect(_barColor(tester), Colors.green.shade600);
  });

  testWidgets('HP bar turns amber below 50% and red below 20%', (tester) async {
    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);

    await tester.pumpWidget(_host(monitor));

    monitor.update(
      const LlmRateLimitSnapshot(limitRequests: 200, remainingRequests: 90),
    );
    await tester.pump();
    expect(find.text('API HP: 90 / 200'), findsOneWidget);
    expect(_barColor(tester), Colors.amber.shade700);

    monitor.update(
      const LlmRateLimitSnapshot(limitRequests: 200, remainingRequests: 30),
    );
    await tester.pump();
    expect(find.text('API HP: 30 / 200'), findsOneWidget);
    expect(_barColor(tester), Colors.red.shade600);
  });

  testWidgets('shows the credit balance as the HP label when available', (
    tester,
  ) async {
    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);

    await tester.pumpWidget(_host(monitor));
    monitor.updateCredit(
      const LlmCreditSnapshot(remaining: 87.66, limit: 100),
    );
    await tester.pump();

    expect(find.text('API HP: \$87.66 / \$100.00'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byKey(const Key('api-hp-bar')),
    );
    expect(bar.value, closeTo(87.66 / 100, 0.01));
    expect(_barColor(tester), Colors.green.shade600);
  });

  testWidgets('shows a pause countdown while the gate is resting', (tester) async {
    final monitor = ApiQuotaMonitor();
    addTearDown(monitor.dispose);

    await tester.pumpWidget(_host(monitor));
    monitor.reportRateLimited(
      const LlmRateLimitSnapshot(remainingRequests: 0),
    );
    await tester.pump();

    expect(find.byKey(const Key('api-pause-label')), findsOneWidget);
    expect(find.textContaining('일시 정지'), findsOneWidget);

    monitor.resume();
    await tester.pump();

    expect(find.byKey(const Key('api-pause-label')), findsNothing);
  });
}

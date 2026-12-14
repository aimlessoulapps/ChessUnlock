import 'package:chessUnlock/ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('welcome screen carries the small puzzles message',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: OnboardingFlow(
        onAnswerSelected: (key, answer) async {},
        onPermissionContinue: () async {},
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Welcome to ChessUnlock'), findsOneWidget);
    expect(find.text('Small puzzles, real progress'), findsOneWidget);
  });

  testWidgets('level question must be answered before continuing',
      (tester) async {
    final answers = <String, String>{};
    await tester.pumpWidget(MaterialApp(
      home: OnboardingFlow(
        onAnswerSelected: (key, answer) async => answers[key] = answer,
        onPermissionContinue: () async {},
      ),
    ));
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    expect(find.text('How well do you play chess?'), findsOneWidget);
    for (final level in ['Beginner', 'Intermediate', 'Advanced']) {
      expect(find.text(level), findsOneWidget);
    }
    // Continue does nothing until a level is picked.
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('How well do you play chess?'), findsOneWidget);

    await tester.tap(find.text('Intermediate'));
    await tester.pumpAndSettle();
    expect(answers, {'level': 'Intermediate'});
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('How well do you play chess?'), findsNothing);
  });

  testWidgets('each onboarding page is reported once when shown',
      (tester) async {
    final viewed = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: OnboardingFlow(
        onAnswerSelected: (key, answer) async {},
        onPermissionContinue: () async {},
        onPageViewed: (index, name) => viewed.add('$index:$name'),
      ),
    ));
    await tester.pumpAndSettle();
    expect(viewed, ['0:welcome']);
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    expect(viewed, ['0:welcome', '1:level']);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('$platform four onboarding steps run permission then finish',
        (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final answers = <String, String>{};
      final viewed = <String>[];
      var permissions = 0;
      var completed = false;
      await tester.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => TextButton(
                  onPressed: () async {
                    completed = await Navigator.push<bool>(
                            context,
                            MaterialPageRoute(
                                builder: (_) => OnboardingFlow(
                                      onAnswerSelected: (key, answer) async {
                                        answers[key] = answer;
                                      },
                                      onPermissionContinue: () async {
                                        permissions++;
                                      },
                                      onPageViewed: (index, name) =>
                                          viewed.add(name),
                                    ))) ??
                        false;
                  },
                  child: const Text('Open')))));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Beginner'));
      await tester.pumpAndSettle();
      expect(answers, {'level': 'Beginner'});
      expect(find.text('Where did you hear about us?'), findsNothing);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(
          find.text(platform == TargetPlatform.iOS
              ? 'Enable Screen Time Permission'
              : 'Enable Usage Access'),
          findsOneWidget);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(permissions, 1);
      expect(find.text("You're ready."), findsOneWidget);
      await tester.tap(find.text('Choose apps'));
      await tester.pumpAndSettle();
      expect(completed, isTrue);
      expect(viewed, ['welcome', 'level', 'permission', 'ready']);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  }
}

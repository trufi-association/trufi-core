import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';
import 'package:trufi_core_ui/src/l10n/core_localizations.dart';
import 'package:trufi_core_ui/src/router/app_router.dart';

const _socialLabel = 'Social';

class _Screen extends TrufiScreen {
  _Screen(this.path, this.title, {required this.hasMenuItem});

  @override
  final String path;
  final String title;
  final bool hasMenuItem;

  @override
  String get id => title;
  @override
  bool get hasOwnAppBar => true;
  @override
  ScreenMenuItem? get menuItem =>
      hasMenuItem ? const ScreenMenuItem(icon: Icons.circle) : null;
  @override
  List<LocalizationsDelegate> get localizationsDelegates => const [];
  @override
  String getLocalizedTitle(BuildContext context) => title;
  @override
  Widget Function(BuildContext context) get builder =>
      (context) => Center(child: Text('body of $title'));
}

Future<void> _pumpDrawer(
  WidgetTester tester, {
  List<SocialMediaLink> socialMediaLinks = const [],
}) async {
  tester.view.physicalSize = const Size(800, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final appRouter = AppRouter(
    socialMediaLinks: socialMediaLinks,
    screens: [
      _Screen('/', 'Home', hasMenuItem: true),
      _Screen('/hidden', 'Hidden screen', hasMenuItem: false),
    ],
  );
  await tester.pumpWidget(
    ChangeNotifierProvider(
      create: (_) => SharedRouteNotifier(),
      child: MaterialApp.router(
        supportedLocales: CoreLocalizations.supportedLocales,
        localizationsDelegates: CoreLocalizations.localizationsDelegates,
        routerConfig: appRouter.router,
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.dragFrom(const Offset(4, 300), const Offset(300, 0));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the drawer footer shows the configured social icons', (
    tester,
  ) async {
    await _pumpDrawer(
      tester,
      socialMediaLinks: const [
        SocialMediaLink(
          url: 'https://social.example.org/trufi',
          icon: Icon(Icons.public),
          label: _socialLabel,
        ),
      ],
    );

    expect(find.byTooltip(_socialLabel), findsOneWidget);
  });

  testWidgets('the drawer footer shows no icons without social links', (
    tester,
  ) async {
    await _pumpDrawer(tester);

    expect(find.byType(Drawer), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(Drawer),
        matching: find.byType(IconButton),
      ),
      findsNothing,
    );
  });

  testWidgets('a screen without a menu item is not listed in the drawer', (
    tester,
  ) async {
    await _pumpDrawer(tester);

    expect(
      find.descendant(of: find.byType(Drawer), matching: find.text('Home')),
      findsOneWidget,
    );
    expect(find.text('Hidden screen'), findsNothing);
  });
}

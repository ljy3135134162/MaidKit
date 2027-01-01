import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:easy_localization/src/localization.dart' as ez;
import 'package:easy_localization/src/translations.dart' as ez_tr;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:maid_kit/servers/server_gpu_section.dart';
import 'package:maid_kit/servers/server_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    EasyLocalization.logger.enableBuildModes = [];
    final enMap = jsonDecode(
      File('assets/translations/en-US.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    ez.Localization.load(
      const Locale('en', 'US'),
      translations: ez_tr.Translations(enMap),
      ignorePluralRules: false,
    );
  });

  ServerStats snapshot(DateTime at, {double utilization = 42}) => ServerStats(
    collectorId: 'linux-procfs',
    updatedAt: at,
    gpus: [
      ServerGpuStats(
        index: 0,
        name: 'NVIDIA A100',
        utilizationPercent: utilization,
        memoryUsedKb: 1024 * 1024,
        memoryTotalKb: 40960 * 1024,
        temperatureC: 45,
        powerWatts: 215.7,
      ),
      const ServerGpuStats(
        index: 1,
        name: 'NVIDIA A100',
        memoryTotalKb: 40960 * 1024,
      ),
    ],
  );

  Future<void> show(WidgetTester tester, ServerStats stats) =>
      tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const [Locale('en', 'US')],
          path: 'assets/translations',
          fallbackLocale: const Locale('en', 'US'),
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 360,
                child: SingleChildScrollView(
                  child: ServerGpuSection(stats: stats),
                ),
              ),
            ),
          ),
        ),
      );

  testWidgets(
    'shows each GPU with known sensors and accumulates live samples',
    (tester) async {
      final first = DateTime(2026, 12, 31);
      await show(tester, snapshot(first));
      await tester.pumpAndSettle();
      expect(find.text('0 · NVIDIA A100'), findsOneWidget);
      expect(find.text('1 · NVIDIA A100'), findsOneWidget);
      expect(find.text('42%'), findsOneWidget);
      expect(find.text('1.0 GB / 40.0 GB'), findsOneWidget);
      expect(find.text('Temperature  45 °C'), findsOneWidget);
      expect(find.text('Power  215.7 W'), findsOneWidget);
      expect(find.text('—'), findsWidgets);

      await show(
        tester,
        snapshot(first.add(const Duration(seconds: 5)), utilization: 65),
      );
      await tester.pumpAndSettle();
      expect(find.text('65%'), findsOneWidget);
      expect(find.byType(LineChart), findsOneWidget);
    },
  );

  testWidgets('external VM history keeps GPU gaps after switching views', (
    tester,
  ) async {
    final first = DateTime(2027, 1, 1);
    final last = snapshot(
      first.add(const Duration(seconds: 30)),
      utilization: 65,
    );
    final gap = ServerStats(
      collectorId: 'pve-qga',
      updatedAt: first.add(const Duration(seconds: 15)),
    );
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en', 'US')],
        path: 'assets/translations',
        fallbackLocale: const Locale('en', 'US'),
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: SingleChildScrollView(
                child: ServerGpuSection(
                  stats: last,
                  history: [snapshot(first), gap, last],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final chart = tester.widget<LineChart>(find.byType(LineChart));
    expect(chart.data.lineBarsData, hasLength(4));
    expect(tester.takeException(), isNull);
  });
}

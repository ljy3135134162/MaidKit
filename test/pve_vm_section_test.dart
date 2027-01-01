import 'dart:convert';
import 'dart:io';
import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart' as ez;
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart' as ez_tr;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:maid_kit/servers/pve_vm_monitor.dart';
import 'package:maid_kit/servers/pve_vm_preview_cache.dart';
import 'package:maid_kit/servers/pve_vm_history.dart';
import 'package:maid_kit/servers/pve_vm_guest_reader.dart';
import 'package:maid_kit/servers/pve_vm_inspector.dart';
import 'package:maid_kit/servers/pve_vm_section.dart';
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

  testWidgets('shows PVE VM resources and passthrough GPU as guest data', (
    tester,
  ) async {
    final vm = PveVmSnapshot(
      vmid: 102,
      name: 'demo-worker',
      running: true,
      cpuPercent: 24,
      memoryBytes: 9663676416,
      maxMemoryBytes: 8589934592,
      diskReadBytes: 1024,
      diskWriteBytes: 2048,
      networkInBytes: 4096,
      networkOutBytes: 8192,
      passthroughCount: 2,
      guestAgentEnabled: true,
      gpus: const [
        ServerGpuStats(
          index: 0,
          name: 'Demo GPU X',
          utilizationPercent: 37,
          memoryUsedKb: 3072 * 1024,
          memoryTotalKb: 8192 * 1024,
          temperatureC: 55,
          powerWatts: 120.5,
        ),
      ],
      collectedAt: DateTime(2027, 1, 1),
    );
    int? selectedVmid;
    final availableVms = ValueNotifier<List<PveVmSnapshot>>([vm]);
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en', 'US')],
        path: 'assets/translations',
        fallbackLocale: const Locale('en', 'US'),
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              child: ValueListenableBuilder<List<PveVmSnapshot>>(
                valueListenable: availableVms,
                builder: (context, vms, _) => PveVmWorkspace(
                  hostOverview: const Text('Host stats'),
                  hostMain: const Text('Host tabs'),
                  vms: vms,
                  onSelectionChanged: (selected) {
                    selectedVmid = selected?.vmid;
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('demo-worker'), findsOneWidget);
    expect(find.text('Host tabs'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pve-vm-102')));
    await tester.pumpAndSettle();
    expect(selectedVmid, 102);
    expect(find.byType(PveVmDetail), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('pve-activity-gpu-102')),
      350,
      scrollable: find
          .descendant(
            of: find.byType(PveVmInspector),
            matching: find.byType(Scrollable),
          )
          .last,
    );
    await tester.pumpAndSettle();
    expect(find.text('2 PCI passthrough devices'), findsOneWidget);
    expect(find.text('0 · Demo GPU X'), findsOneWidget);
    expect(find.textContaining('120.5 W'), findsOneWidget);
    availableVms.value = [];
    await tester.pumpAndSettle();
    expect(selectedVmid, 102);
    expect(find.byType(PveVmUnavailable), findsOneWidget);
    expect(find.text('Host tabs'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, 'Host'));
    await tester.pumpAndSettle();
    expect(selectedVmid, isNull);
    expect(find.text('Host tabs'), findsOneWidget);
    expect(tester.takeException(), isNull);
    availableVms.dispose();
  });

  testWidgets('shows four trend charts with measured disk and network rates', (
    tester,
  ) async {
    final history = PveVmHistory();
    PveVmSnapshot sample(int tick) => PveVmSnapshot(
      vmid: 102,
      name: 'demo-worker',
      running: true,
      cpuPercent: 20 + tick.toDouble(),
      memoryBytes: 4294967296 + tick * 1048576,
      maxMemoryBytes: 8589934592,
      diskReadBytes: 1000 + tick * 1200,
      diskWriteBytes: 2000 + tick * 600,
      networkInBytes: 3000 + tick * 900,
      networkOutBytes: 4000 + tick * 450,
      passthroughCount: 0,
      guestAgentEnabled: false,
      gpus: const [],
      collectedAt: DateTime(2027, 1, 1).add(Duration(seconds: 15 * tick)),
    );
    for (var tick = 0; tick < 3; tick++) {
      history.record([sample(tick)]);
    }
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en', 'US')],
        path: 'assets/translations',
        fallbackLocale: const Locale('en', 'US'),
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              child: SingleChildScrollView(
                child: PveVmDetail(
                  vm: sample(2),
                  history: history.forVm(102),
                  onBack: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LineChart), findsNWidgets(4));
    expect(find.text('Disk I/O'), findsOneWidget);
    expect(find.text('Network traffic'), findsOneWidget);
    expect(find.textContaining('B/s'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'seven VM tabs show only fixed guest reads and keep GPU in Activity',
    (tester) async {
      final vm = PveVmSnapshot(
        vmid: 102,
        name: 'demo-worker',
        running: true,
        cpuPercent: 24,
        memoryBytes: 4294967296,
        maxMemoryBytes: 8589934592,
        diskReadBytes: 100,
        diskWriteBytes: 200,
        networkInBytes: 300,
        networkOutBytes: 400,
        passthroughCount: 1,
        guestAgentEnabled: true,
        gpus: const [
          ServerGpuStats(index: 0, name: 'RTX 3060', utilizationPercent: 40),
        ],
        collectedAt: DateTime(2027, 1, 1),
      );
      PveCommandResult completed(String output) => PveCommandResult(
        jsonEncode({'exited': 1, 'exitcode': 0, 'out-data': output}),
        0,
      );
      final reader = PveVmGuestReader(
        serverId: 9111,
        runCommand: (command) async {
          if (command == pveVmGuestCommand(102, PveGuestKind.processes)) {
            return completed(
              '12 nginx 2.5 0.4 4096\n13 python3 1.0 0.8 8192\n14 postgres 0.5 1.0 16384\n',
            );
          }
          if (command == pveVmGuestCommand(102, PveGuestKind.services)) {
            return completed(
              'nginx.service active running\npostgresql.service active running\ndocker.service active running\n',
            );
          }
          if (command == pveVmGuestCommand(102, PveGuestKind.docker)) {
            return completed('abc123|web-container|Up 2 hours\n');
          }
          throw StateError('Unexpected command');
        },
      );
      final history = PveVmHistory()..record([vm]);
      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const [Locale('en', 'US')],
          path: 'assets/translations',
          fallbackLocale: const Locale('en', 'US'),
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 800,
                height: 600,
                child: PveVmInspector(
                  vm: vm,
                  history: history.forVm(102),
                  reader: reader,
                  onTabChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('pve-activity-gpu-102')),
        350,
        scrollable: find
            .descendant(
              of: find.byType(PveVmInspector),
              matching: find.byType(Scrollable),
            )
            .last,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('pve-activity-gpu-102')),
        findsOneWidget,
      );

      Future<void> open(PveVmTab tab) async {
        final button = find.byKey(ValueKey('pve-tab-${tab.name}'));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('pve-activity-gpu-102')),
          findsNothing,
        );
      }

      await open(PveVmTab.processes);
      expect(find.text('nginx'), findsOneWidget);
      await open(PveVmTab.runtimes);
      expect(find.text('python3'), findsOneWidget);
      await open(PveVmTab.services);
      expect(find.text('nginx.service'), findsOneWidget);
      await open(PveVmTab.web);
      expect(find.text('nginx'), findsOneWidget);
      await open(PveVmTab.databases);
      expect(find.text('postgres'), findsOneWidget);
      await open(PveVmTab.containers);
      expect(find.text('web-container'), findsOneWidget);
      final activity = find.byKey(const ValueKey('pve-tab-activity'));
      await tester.ensureVisible(activity);
      await tester.tap(activity);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('pve-activity-gpu-102')),
        350,
        scrollable: find
            .descendant(
              of: find.byType(PveVmInspector),
              matching: find.byType(Scrollable),
            )
            .last,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('pve-activity-gpu-102')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('switching VM discards a previous in-flight process result', (
    tester,
  ) async {
    final oldStarted = Completer<void>();
    final releaseOld = Completer<void>();
    PveVmSnapshot vm(int id) => PveVmSnapshot(
      vmid: id,
      name: 'VM $id',
      running: true,
      cpuPercent: 10,
      memoryBytes: 1024,
      maxMemoryBytes: 2048,
      diskReadBytes: 1,
      diskWriteBytes: 1,
      networkInBytes: 1,
      networkOutBytes: 1,
      passthroughCount: 0,
      guestAgentEnabled: true,
      gpus: const [],
      collectedAt: DateTime(2027, 1, 1),
    );
    PveCommandResult completed(String output) => PveCommandResult(
      jsonEncode({'exited': 1, 'exitcode': 0, 'out-data': output}),
      0,
    );
    final reader = PveVmGuestReader(
      serverId: 9112,
      runCommand: (command) async {
        if (command == pveVmGuestCommand(102, PveGuestKind.processes)) {
          oldStarted.complete();
          await releaseOld.future;
          return completed('102 old-process 1.0 1.0 1024\n');
        }
        if (command == pveVmGuestCommand(103, PveGuestKind.processes)) {
          return completed('103 new-process 2.0 2.0 2048\n');
        }
        throw StateError('Unexpected command');
      },
    );
    Widget screen(PveVmSnapshot selected) => EasyLocalization(
      supportedLocales: const [Locale('en', 'US')],
      path: 'assets/translations',
      fallbackLocale: const Locale('en', 'US'),
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 600,
            child: PveVmInspector(
              vm: selected,
              history: const [],
              reader: reader,
              onTabChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(screen(vm(102)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pve-tab-processes')));
    await tester.pump();
    await oldStarted.future;
    await tester.pumpWidget(screen(vm(103)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pve-tab-processes')));
    await tester.pumpAndSettle();
    expect(find.text('new-process'), findsOneWidget);
    releaseOld.complete();
    await tester.pumpAndSettle();
    expect(find.text('old-process'), findsNothing);
    expect(find.text('new-process'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('cached cards show last-recorded status without a live target', (
    tester,
  ) async {
    PveVmSnapshot? selected;
    final cached = PveVmPreviewRecord(const [
      PveVmPreview(
        vmid: 102,
        name: 'saved-vm',
        running: true,
        cpuPercent: 35,
        memoryBytes: 4 * 1024 * 1024 * 1024,
        maxMemoryBytes: 8 * 1024 * 1024 * 1024,
        gpuPercent: 72,
      ),
    ], DateTime(2027, 1, 1, 12));
    Widget screen({
      List<PveVmSnapshot>? live,
      bool loading = false,
      bool failed = false,
    }) => EasyLocalization(
      supportedLocales: const [Locale('en', 'US')],
      path: 'assets/translations',
      fallbackLocale: const Locale('en', 'US'),
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: PveVmWorkspace(
              hostOverview: const Text('Host overview'),
              hostMain: const Text('Host tabs'),
              vms: live,
              loading: loading,
              cachedPreviews: cached,
              cachedUpdateFailed: failed,
              onSelectionChanged: (vm) => selected = vm,
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(screen(loading: true));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('pve-vm-cached-card-102')),
      findsOneWidget,
    );
    expect(find.textContaining('Last recorded'), findsOneWidget);
    expect(find.text('Reading virtual machines…'), findsOneWidget);
    expect(find.byKey(const ValueKey('pve-vm-loading')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pve-vm-cached-card-102')));
    expect(selected, isNull);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(screen(failed: true));
    await tester.pumpAndSettle();
    expect(find.textContaining('update failed'), findsOneWidget);
    await tester.pumpWidget(
      screen(
        live: [
          PveVmSnapshot(
            vmid: 103,
            name: 'new-live-vm',
            running: true,
            cpuPercent: 12,
            memoryBytes: 1024,
            maxMemoryBytes: 2048,
            diskReadBytes: 1,
            diskWriteBytes: 1,
            networkInBytes: 1,
            networkOutBytes: 1,
            passthroughCount: 0,
            guestAgentEnabled: false,
            gpus: const [],
            collectedAt: DateTime(2027, 1, 1, 12, 1),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pve-vm-cached-card-102')), findsNothing);
    expect(find.byKey(const ValueKey('pve-vm-card-103')), findsOneWidget);
  });
}

import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maid_kit/data/local/app_database.dart';
import 'package:maid_kit/servers/pve_vm_monitor.dart';
import 'package:maid_kit/servers/pve_vm_preview_cache.dart';
import 'package:maid_kit/servers/server_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          pathChannel,
          (_) async => Directory.systemTemp.path,
        );
  });
  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
  });

  const server = Server(
    id: 12,
    name: 'PVE',
    host: '192.0.2.10',
    port: 22,
    username: 'root',
    hostKeyAlgorithm: 'ssh-ed25519',
    hostKeyFingerprint: 'SHA256:synthetic',
    collectStats: true,
    collectSystemInfo: true,
    connectionType: 'ssh',
    maidCafeTerminalViaCloud: false,
  );

  PveVmSnapshot vm(DateTime at) => PveVmSnapshot(
    vmid: 102,
    name: 'synthetic-gpu-vm',
    running: true,
    cpuPercent: 25,
    memoryBytes: 4 * 1024 * 1024 * 1024,
    maxMemoryBytes: 8 * 1024 * 1024 * 1024,
    diskReadBytes: 1,
    diskWriteBytes: 1,
    networkInBytes: 1,
    networkOutBytes: 1,
    passthroughCount: 1,
    guestAgentEnabled: true,
    gpus: const [
      ServerGpuStats(index: 0, name: 'synthetic', utilizationPercent: 64),
    ],
    collectedAt: at,
  );

  test(
    'preview survives database reopen and stays scoped to vault and host key',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'maidkit-pve-cache-',
      );
      final firstPath = '${folder.path}/vault-a.sqlite';
      final secondPath = '${folder.path}/vault-b.sqlite';
      try {
        final now = DateTime(2027, 1, 1, 12);
        final firstDb = AppDatabase(filePath: firstPath);
        final first = PveVmPreviewCache(firstDb, now: () => now);
        await first.save(server, [vm(now)]);
        await firstDb.close();

        final reopenedDb = AppDatabase(filePath: firstPath);
        final reopened = PveVmPreviewCache(
          reopenedDb,
          now: () => now.add(const Duration(minutes: 2)),
        );
        final saved = await reopened.load(server);
        expect(saved, isNotNull);
        expect(saved!.previews.single.name, 'synthetic-gpu-vm');
        expect(saved.previews.single.gpuPercent, 64);
        expect(
          await reopened.load(server.copyWith(host: '192.0.2.11')),
          isNull,
        );
        expect(
          await reopened.load(
            server.copyWith(hostKeyFingerprint: const Value('SHA256:other')),
          ),
          isNull,
        );
        expect(
          await reopened.load(
            server.copyWith(hostKeyFingerprint: const Value(null)),
          ),
          isNull,
        );

        final otherDb = AppDatabase(filePath: secondPath);
        expect(
          await PveVmPreviewCache(otherDb, now: () => now).load(server),
          isNull,
        );
        await otherDb.close();
        await reopenedDb.close();
      } finally {
        await folder.delete(recursive: true);
      }
    },
  );

  test(
    'expired preview hides and clearing leaves workspace restore row intact',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'maidkit-pve-cache-',
      );
      final db = AppDatabase(filePath: '${folder.path}/vault.sqlite');
      final at = DateTime(2027, 1, 1, 12);
      try {
        final cache = PveVmPreviewCache(db, now: () => at);
        await db
            .into(db.workspaceSnapshots)
            .insertOnConflictUpdate(
              WorkspaceSnapshotsCompanion.insert(
                id: 'last',
                payload: '{}',
                updatedAt: at,
              ),
            );
        await cache.save(server, [vm(at)]);
        expect(
          await PveVmPreviewCache(
            db,
            now: () => at.add(const Duration(days: 8)),
          ).load(server),
          isNull,
        );
        await cache.clearServer(server.id);
        final last = await (db.select(
          db.workspaceSnapshots,
        )..where((table) => table.id.equals('last'))).getSingleOrNull();
        expect(last, isNotNull);
        expect(await cache.load(server), isNull);
      } finally {
        await db.close();
        await folder.delete(recursive: true);
      }
    },
  );
}

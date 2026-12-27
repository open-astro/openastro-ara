import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/stats/server_internal_state.dart';

void main() {
  test(
    '§66.7 the wire shape parses, with the nullable CPU and load figures',
    () {
      final s = ServerInternalState.fromJson({
        'captured_utc': '2026-10-13T20:00:00Z',
        'uptime_seconds': 93784.5,
        'process': {
          'working_set_bytes': 268435456,
          'managed_heap_bytes': 50 * 1024 * 1024,
          'heap_committed_bytes': 60 * 1024 * 1024,
          'gen0_collections': 120,
          'gen1_collections': 30,
          'gen2_collections': 4,
          'gc_pause_total_ms': 1234.5,
          'cpu_percent': null,
          'thread_count': 42,
          'thread_pool_busy_workers': 2,
          'thread_pool_pending_work_items': 0,
        },
        'web_sockets': {'open_connections': 2, 'max_connections': 16},
        'host': {
          'processor_count': 4,
          'load_average1_min': 0.42,
          'os_description': 'Debian GNU/Linux 13',
          'architecture': 'Arm64',
          'runtime_version': '10.0.1',
        },
      });
      expect(s.uptimeSeconds, 93784.5);
      expect(s.cpuPercent, isNull);
      expect(s.loadAverage1Min, 0.42);
      expect(s.gen2Collections, 4);
      expect(s.wsMaxConnections, 16);
      expect(
        ServerInternalState.fromJson(const {}).threadCount,
        0,
        reason: 'a sparse body never throws',
      );
    },
  );
}

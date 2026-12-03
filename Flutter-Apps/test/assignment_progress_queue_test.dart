import 'package:business_suite_mobile/core/api_client.dart';
import 'package:business_suite_mobile/core/assignment_progress_queue.dart';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'api_client_test.dart' show FakeAdapter, MemoryStore, response;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Assignment sync retries with one operation ID and preserves conflicts',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      const base = 'https://example.test/api/v1';
      const scope = '["$base",4,7]';
      final queue = AssignmentProgressQueue(scope);
      final requests = <RequestOptions>[];
      var status = 503;
      final api = ApiClient(
        baseUrl: base,
        store: MemoryStore(),
        transport: Dio()
          ..httpClientAdapter = FakeAdapter((request) async {
            requests.add(request);
            return response({'detail': 'Assignment progress changed.'}, status);
          }),
      );
      final progress = {
        'progress_percent': 35,
        'notes': 'One aisle complete.',
        'expected_progress_version': List.filled(64, 'a').join(),
      };
      await queue.enqueue(8, progress);
      await queue.sync(api);
      expect((await queue.pending(8))?['progress'], progress);

      status = 200;
      await AssignmentProgressQueue(scope).sync(api);
      expect(await queue.pending(8), isNull);
      expect(requests, hasLength(2));
      expect(requests.first.headers['X-Offline-Operation'], isNotEmpty);
      expect(
        requests.last.headers['X-Offline-Operation'],
        requests.first.headers['X-Offline-Operation'],
      );
      expect(requests.last.headers['X-Suite-Organization'], '7');
      expect(requests.last.path, '/project-management/work/tasks/8/progress');
      expect(requests.last.data, progress);

      status = 409;
      await queue.enqueue(8, progress);
      await queue.sync(api);
      expect(
        (await queue.pending(8))?['error'],
        contains('Assignment progress changed.'),
      );
      await queue.sync(api);
      expect(requests, hasLength(3));
      await queue.discardConflict(8);
      expect(await queue.pending(8), isNull);
    },
  );
}

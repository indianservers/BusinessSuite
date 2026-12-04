import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api_client.dart';
import 'models.dart';
import 'suite_read_cache.dart';

class InventoryStockReceipts {
  InventoryStockReceipts(this.scope);

  final String scope;
  static const storage = FlutterSecureStorage();
  static const endpoint = '/srm/inventory/stock-movements/offline-create';
  static const transferEndpoint =
      '/srm/inventory/stock-transfers/offline-create';

  static String endpointFor(Json payload) {
    if (payload.containsKey('from_warehouse_id')) return transferEndpoint;
    if (payload.containsKey('quantity_in')) {
      return '/srm/inventory/stock-adjustments/offline-create';
    }
    if (!payload.containsKey('movement_type')) {
      return '/srm/inventory/opening-stock/offline-create';
    }
    return endpoint;
  }

  static const warehouseStockEndpoint =
      '/srm/inventory/reports/warehouse-stock';
  static const valuationEndpoint = '/srm/inventory/reports/valuation';
  static const stockSummaryEndpoint = '/srm/inventory/reports/stock-summary';
  // The previous key stored the low-stock subset.
  static const stockSummaryCache = '$stockSummaryEndpoint:full';
  static const reorderEndpoint = '/srm/inventory/reports/reorder';

  static String reorderCache(String scope, [String branch = '']) =>
      '$scope:$branch:/srm/inventory/reports:reorder';

  static String reportCache(String scope, String path, String branch) {
    if (path == reorderEndpoint) return reorderCache(scope, branch);
    if (branch.isEmpty) {
      return '$scope:${path == stockSummaryEndpoint ? stockSummaryCache : path}';
    }
    final report = path.split('/').last;
    return '$scope:$branch:/srm/inventory/reports:$report';
  }

  static const activityReports = {
    '/srm/inventory/reports/stock-aging': 'Stock Aging',
    '/srm/inventory/reports/dead-stock': 'Dead Stock',
    '/srm/inventory/reports/fast-slow-moving': 'Fast and Slow Moving Stock',
  };
  static final Map<String, Future<void>> _operations = {};

  String get _prefix => 'stock_receipt_${Uri.encodeComponent('$scope:')}';
  String key(String branch, int product) =>
      '$_prefix${Uri.encodeComponent('$branch:$product')}';

  Future<List<({Json payload, String branch, String? error, bool queued})>>
  pending() async {
    final records = await storage.readAll();
    return [
      for (final entry in records.entries)
        if (entry.key.startsWith(_prefix))
          _pendingEntry(entry.key, entry.value),
    ];
  }

  ({Json payload, String branch, String? error, bool queued}) _pendingEntry(
    String key,
    String value,
  ) {
    final entry = jsonDecode(value) as Json;
    final identity = Uri.decodeComponent(key.substring(_prefix.length));
    return (
      payload: entry['payload'] as Json,
      branch: identity.substring(0, identity.lastIndexOf(':')),
      error: entry['error'] as String?,
      queued: entry['queuedBranch'] is String,
    );
  }

  static Future<void> serialize(
    String key,
    Future<void> Function() action,
  ) async {
    final previous = _operations[key] ?? Future<void>.value();
    final next = previous.then(
      (_) => action(),
      onError: (Object _) => action(),
    );
    _operations[key] = next;
    try {
      await next;
    } finally {
      if (identical(_operations[key], next)) _operations.remove(key);
    }
  }

  Future<void> sync(ApiClient api) async {
    if (!api.hasSession) return;
    final revision = api.sessionRevision;
    final company = (jsonDecode(scope) as List)[2];
    final receipts = await storage.readAll();
    for (final key in receipts.keys.where((key) => key.startsWith(_prefix))) {
      if (!api.hasSession || api.sessionRevision != revision) return;
      var retryLater = false;
      await serialize(key, () async {
        final raw = await storage.read(key: key);
        if (raw == null || api.sessionRevision != revision) return;
        final entry = jsonDecode(raw) as Json;
        final branch = entry['queuedBranch'];
        if (branch is! String || entry['error'] != null) return;
        final payload = entry['payload'] as Json;
        try {
          await api.request(
            'POST',
            endpointFor(payload),
            scopeHeaders: {
              'X-Suite-Organization': '$company',
              if (branch.isNotEmpty) 'X-Suite-Branch': branch,
              'X-Offline-Operation': entry['id'] as String,
            },
            data: payload,
          );
          await storage.delete(key: key);
          await invalidateLists(products: [payload['product_id'] as int]);
        } on ApiFailure catch (error) {
          if (error.status == null ||
              const {401, 429}.contains(error.status) ||
              (error.status ?? 0) >= 500) {
            retryLater = true;
            return;
          }
          await storage.write(
            key: key,
            value: jsonEncode({...entry, 'error': error.message}),
          );
        }
      });
      if (retryLater) return;
    }
  }

  Future<void> invalidateLists({Iterable<int> products = const []}) async {
    try {
      await Future.wait([
        SuiteReadCache.invalidateInventoryReports(scope),
        for (final product in products.toSet())
          SuiteReadCache.invalidateInventoryItem(scope, product),
      ]);
    } catch (_) {
      // A local cache failure cannot undo a confirmed movement.
    }
    for (final key in [
      '$scope:/srm/inventory/items',
      '$scope:$stockSummaryEndpoint',
      '$scope:$stockSummaryCache',
      '$scope:$warehouseStockEndpoint',
      '$scope:$valuationEndpoint',
      for (final path in activityReports.keys) '$scope:$path',
    ]) {
      try {
        await SuiteReadCache.invalidate(key);
      } catch (_) {
        // A local cache failure cannot undo a confirmed movement.
      }
    }
  }
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api_client.dart';
import 'inventory_offline_creates.dart';
import 'inventory_manufacturing_snapshot.dart';
import 'models.dart';
import 'suite_read_cache.dart';

class SalesOrderDrafts {
  SalesOrderDrafts(String scope, {this.invalidate})
    : _key = 'sales_order_drafts_${Uri.encodeComponent(scope)}',
      _company = '${(jsonDecode(scope) as List)[2]}',
      _scope = scope,
      _endpoint = endpoint;

  SalesOrderDrafts.purchaseOrders(String scope, {this.invalidate})
    : _key = 'purchase_order_drafts_${Uri.encodeComponent(scope)}',
      _company = '${(jsonDecode(scope) as List)[2]}',
      _scope = scope,
      _endpoint = purchaseOrdersEndpoint;

  SalesOrderDrafts.gstInvoices(String scope, {this.invalidate})
    : _key = 'gst_invoice_drafts_${Uri.encodeComponent(scope)}',
      _company = '${(jsonDecode(scope) as List)[2]}',
      _scope = scope,
      _endpoint = gstInvoicesEndpoint;

  SalesOrderDrafts.priceLists(String scope, {this.invalidate})
    : _key = 'price_list_drafts_${Uri.encodeComponent(scope)}',
      _company = '${(jsonDecode(scope) as List)[2]}',
      _scope = scope,
      _endpoint = priceListsEndpoint;

  SalesOrderDrafts.productionOrders(String scope, {this.invalidate})
    : _key = 'production_order_drafts_${Uri.encodeComponent(scope)}',
      _company = '${(jsonDecode(scope) as List)[2]}',
      _scope = scope,
      _endpoint = productionOrdersEndpoint;

  SalesOrderDrafts.boms(String scope, {this.invalidate})
    : _key = 'bom_drafts_${Uri.encodeComponent(scope)}',
      _company = '${(jsonDecode(scope) as List)[2]}',
      _scope = scope,
      _endpoint = bomsEndpoint;

  static const endpoint = '/srm/sales-orders';
  static const customersEndpoint = '/srm/business/customers';
  static const productsEndpoint = '/srm/inventory/items';
  static const _storage = FlutterSecureStorage();
  static final _running = <String, Future<void>>{};
  static final _changes = StreamController<String>.broadcast();
  final String _key, _company, _scope, _endpoint;
  bool get purchase => _endpoint == purchaseOrdersEndpoint;
  bool get gst => _endpoint == gstInvoicesEndpoint;
  static bool gstDraftNeedsCorrection(Object? status) =>
      status == 422 || status == 404;
  static const purchaseOrdersEndpoint = '/srm/procurement/purchase-orders';
  static const gstInvoicesEndpoint = '/srm/invoices';
  static const priceListsEndpoint = '/srm/pricing/price-lists';
  static const productionOrdersEndpoint = '/srm/inventory/manufacturing/orders';
  static const bomsEndpoint = '/srm/inventory/manufacturing/bom';
  static const priceListFields = [
    'price_list_code',
    'price_list_name',
    'channel',
    'customer_type',
    'currency',
    'priority',
    'effective_from',
    'effective_to',
  ];
  static const priceLineFields = {
    'sku': 'SKU',
    'min_quantity': 'Minimum quantity',
    'price': 'Price',
    'discount_percent': 'Discount percent',
    'discount_amount': 'Discount amount',
  };

  static Json priceListSnapshot(Json record) => {
    for (final key in ['id', ...priceListFields, 'active']) key: record[key],
    if (record['lines'] case final List lines)
      'lines': [
        for (final line in lines.whereType<Json>())
          {
            for (final key in [
              'item_name',
              ...priceLineFields.keys,
              'tax_inclusive',
              'active',
            ])
              key: line[key],
          },
      ],
  };
  final Future<void> Function(String)? invalidate;
  Stream<String> get changes => _changes.stream.where((scope) => scope == _key);
  static String productPickerCacheKey(String scope) =>
      '$scope:$productsEndpoint:order-branch-picker';

  Future<List<Json>> writableBranches(ApiClient api, {required bool offline}) =>
      InventoryOfflineCreates(_scope).writableBranches(api, offline: offline);

  Future<List<Json>> savedInventoryProducts(ApiClient api, String search) async {
    final revision = api.sessionRevision;
    final snapshot = await SuiteReadCache.snapshot('$_scope:$productsEndpoint');
    if (revision != api.sessionRevision) {
      throw ApiFailure('Your session ended. Sign in again.', 401);
    }
    final cutoff = DateTime.now().subtract(const Duration(days: 1));
    if (snapshot == null || snapshot.savedAt.isBefore(cutoff)) return [];
    final term = search.toLowerCase();
    return snapshot.rows.where((row) => _matchesProduct(row, term)).toList();
  }

  static bool _matchesProduct(Json row, String term) =>
      '${row['item_name']} ${row['sku'] ?? ''} ${row['barcode'] ?? ''}'
          .toLowerCase()
          .contains(term);

  Future<List<Json>> products(
    ApiClient api,
    String search, {
    required bool offline,
    String? branch,
  }) async {
    final revision = api.sessionRevision;
    final defaultKey = productPickerCacheKey(_scope);
    final key = branch == null ? defaultKey : '$defaultKey:$branch';
    if (!offline) {
      try {
        final data =
            await api.request(
                  'GET',
                  productsEndpoint,
                  query: {
                    'summary_only': true,
                    'for_sales_order': true,
                    'page': 1,
                    'per_page': 50,
                    if (search.isNotEmpty) 'search': search,
                  },
                  scopeHeaders: {
                    'X-Suite-Organization': _company,
                    'X-Suite-Branch': ?branch,
                  },
                )
                as Json;
        if (revision != api.sessionRevision) {
          throw ApiFailure('Your session ended. Sign in again.', 401);
        }
        final rows = (data['items'] as List).whereType<Json>().toList();
        if (data['order_branch_id'] case final int destination) {
          final savedAt = DateTime.now().millisecondsSinceEpoch;
          try {
            final previous = await SuiteReadCache.read(key);
            if (previous?.any((row) => row['order_branch_id'] != destination) ??
                false) {
              await SuiteReadCache.clear(key);
            }
            await SuiteReadCache.write(key, [
              for (final row in rows)
                {
                  for (final field in [
                    'id',
                    'item_name',
                    'sku',
                    'barcode',
                    'sales_rate',
                    'active',
                  ])
                    field: row[field],
                  'picker_saved_at': savedAt,
                  'order_branch_id': destination,
                },
            ], retainRecent: 200);
          } catch (_) {
            // The catalogue is still available while online.
          }
        }
        return rows;
      } on ApiFailure catch (error) {
        if (const {401, 403}.contains(error.status) &&
            revision == api.sessionRevision) {
          try {
            if (branch != null && error.status == 403) {
              await SuiteReadCache.clear(key);
            } else {
              await SuiteReadCache.clearPrefix(defaultKey);
            }
          } catch (_) {}
        }
        if (!error.connectionFailure || revision != api.sessionRevision) {
          rethrow;
        }
      }
    }
    final snapshots = await Future.wait([
      SuiteReadCache.snapshot(key),
      if (key != defaultKey) SuiteReadCache.snapshot(defaultKey),
    ]);
    if (revision != api.sessionRevision) {
      throw ApiFailure('Your session ended. Sign in again.', 401);
    }
    final term = search.toLowerCase();
    final cutoff = DateTime.now()
        .subtract(const Duration(days: 1))
        .millisecondsSinceEpoch;
    final saved = <int, (int, Json)>{};
    for (final snapshot in snapshots.nonNulls) {
      for (final row in snapshot.rows) {
        if (row['order_branch_id'] is! int ||
            (branch != null && '${row['order_branch_id']}' != branch)) {
          continue;
        }
        final timestamp =
            row['picker_saved_at'] as int? ??
            snapshot.savedAt.millisecondsSinceEpoch;
        if (row['id'] case final int id
            when timestamp >= cutoff && timestamp > (saved[id]?.$1 ?? 0)) {
          saved[id] = (timestamp, row);
        }
      }
    }
    return saved.values
        .map((entry) => entry.$2)
        .where((row) => _matchesProduct(row, term))
        .toList();
  }

  Future<Json> _read() async {
    final raw = await _storage.read(key: _key);
    return raw == null ? {} : jsonDecode(raw) as Json;
  }

  Future<List<Json>> entries() async => [
    for (final entry in (await _read()).entries)
      {...entry.value as Json, 'operation': entry.key},
  ];

  Future<List<Json>> customers(
    ApiClient api,
    String search, {
    required bool offline,
    String? branch,
  }) async {
    final cacheKey = branch == null
        ? '$_key:customers'
        : '$_key:customers:$branch';
    final revision = api.sessionRevision;
    if (!offline) {
      try {
        final data =
            await api.request(
                  'GET',
                  customersEndpoint,
                  query: {if (search.isNotEmpty) 'q': search},
                  scopeHeaders: {
                    'X-Suite-Organization': _company,
                    'X-Suite-Branch': ?branch,
                  },
                )
                as Json;
        if (revision != api.sessionRevision) {
          throw ApiFailure('Your session ended. Sign in again.', 401);
        }
        final rows = (data['items'] as List).whereType<Json>().toList();
        if (search.isEmpty) {
          try {
            await _storage.write(
              key: cacheKey,
              value: jsonEncode([
                for (final row in rows) {'id': row['id'], 'name': row['name']},
              ]),
            );
          } catch (_) {}
        }
        return rows;
      } on ApiFailure catch (error) {
        if (const {401, 403}.contains(error.status) &&
            revision == api.sessionRevision) {
          try {
            await _storage.delete(key: cacheKey);
          } catch (_) {}
        }
        if (!error.connectionFailure || revision != api.sessionRevision) {
          rethrow;
        }
      }
    }
    final raw = await _storage.read(key: cacheKey);
    if (revision != api.sessionRevision) {
      throw ApiFailure('Your session ended. Sign in again.', 401);
    }
    if (raw == null) return [];
    final term = search.toLowerCase();
    return (jsonDecode(raw) as List)
        .whereType<Json>()
        .where((row) => '${row['name']}'.toLowerCase().contains(term))
        .toList();
  }

  Future<void> _modify(Future<void> Function(Json drafts) action) async {
    final previous = _running[_key] ?? Future<void>.value();
    Future<void> update() async => action(await _read());
    final next = previous.then((_) => update(), onError: (_) => update());
    _running[_key] = next;
    try {
      await next;
    } finally {
      if (identical(_running[_key], next)) _running.remove(_key);
    }
  }

  Future<void> _write(Json drafts) async {
    await _storage.write(key: _key, value: jsonEncode(drafts));
    _changes.add(_key);
  }

  Future<void> save(
    String operation,
    Json payload, {
    String? customerName,
    String? replaceRejected,
    String? replaceUnsent,
    bool unsent = false,
    String? branch,
    Map<String, String> scopeHeaders = const {},
  }) => _modify((drafts) async {
    if (replaceUnsent != null) {
      final previous = drafts[replaceUnsent] as Json?;
      if (!gst || previous?['unsent'] != true) {
        throw StateError(
          'This draft has already been submitted or changed. Reopen the saved drafts list.',
        );
      }
      drafts.remove(replaceUnsent);
    }
    if (replaceRejected != null) {
      final previous = drafts[replaceRejected] as Json?;
      if (gst
          ? !gstDraftNeedsCorrection(previous?['status'])
          : previous?['status'] != 422) {
        throw StateError(
          'This saved order draft has changed. Reopen it first.',
        );
      }
      drafts.remove(replaceRejected);
    }
    drafts[operation] = {
      'payload': payload,
      'customer_name': ?customerName,
      'branch': ?branch,
      if (scopeHeaders.isNotEmpty) 'headers': scopeHeaders,
      if (gst && unsent) 'unsent': true,
    };
    await _write(drafts);
  });

  Future<void> discard(String operation) => _modify((drafts) async {
    drafts.remove(operation);
    await _write(drafts);
  });

  Future<Object?> submit(
    ApiClient api,
    String operation,
    Json payload, {
    String? branch,
    Map<String, String> scopeHeaders = const {},
  }) async {
    final result = await api.request(
      'POST',
      purchase
          ? '$_endpoint/drafts/offline-create'
          : gst
          ? '$_endpoint/manual'
          : _endpoint,
      data: gst ? {...payload, 'request_id': operation} : payload,
      scopeHeaders: {
        ...scopeHeaders,
        'X-Suite-Organization': _company,
        'X-Suite-Branch': ?branch,
        if (!gst) 'X-Offline-Operation': operation,
      },
    );
    if ((purchase || gst) &&
        (result is! Json ||
            result['id'] is! int ||
            result['status'] != 'draft')) {
      throw ApiFailure('Draft confirmation is unavailable.', 503);
    }
    if ((_endpoint == priceListsEndpoint ||
            _endpoint == productionOrdersEndpoint ||
            _endpoint == bomsEndpoint) &&
        (result is! Json || result['id'] is! int)) {
      throw ApiFailure('Save confirmation is unavailable.', 503);
    }
    return result;
  }

  Future<void> sync(ApiClient api, {void Function()? onUploaded}) {
    final revision = api.sessionRevision;
    return _modify((drafts) async {
      for (final operation in drafts.keys.toList()) {
        if (!api.hasSession || api.sessionRevision != revision) return;
        final draft = drafts[operation] as Json;
        if (draft['error'] != null) continue;
        if (gst && draft.remove('unsent') == true) {
          await _write(drafts);
          if (!api.hasSession || api.sessionRevision != revision) return;
        }
        try {
          final confirmed = await submit(
            api,
            operation,
            draft['payload'] as Json,
            branch: draft['branch'] as String?,
            scopeHeaders:
                (draft['headers'] as Json?)?.cast<String, String>() ?? const {},
          );
          final snapshot = confirmed is Json
              ? switch (_endpoint) {
                  priceListsEndpoint => priceListSnapshot(confirmed),
                  bomsEndpoint => InventoryManufacturingSnapshot.bom(confirmed),
                  productionOrdersEndpoint =>
                    InventoryManufacturingSnapshot.production(confirmed),
                  _ => null,
                }
              : null;
          if (snapshot != null && api.sessionRevision == revision) {
            try {
              await SuiteReadCache.write('$_scope:$_endpoint', [
                snapshot,
              ], retainRecent: 100);
            } catch (_) {
              // A failed snapshot write cannot undo a confirmed sync.
            }
          }
          drafts.remove(operation);
        } on ApiFailure catch (error) {
          if (error.connectionFailure ||
              error.status == 401 ||
              error.status == 429 ||
              (error.status ?? 500) >= 500) {
            return;
          }
          draft['error'] = error.toString();
          draft['status'] = error.status;
        }
        await _write(drafts);
        if (!drafts.containsKey(operation) && api.sessionRevision == revision) {
          try {
            await invalidate?.call(
              gst
                  ? gstCacheKey(
                      _scope,
                      _endpoint,
                      (draft['headers'] as Json?)?.cast<String, String>() ??
                          const {},
                    )!
                  : '$_scope:$_endpoint',
            );
          } catch (_) {
            // The server has already accepted the draft.
          }
          onUploaded?.call();
        }
      }
    });
  }
}

String? gstCacheKey(String? scope, String path, Map<String, String> headers) {
  if (scope == null) return null;
  final keys = headers.keys.toList()..sort();
  final context = Uri(
    queryParameters: {for (final key in keys) key: headers[key]},
  ).query;
  return '$scope:$path${context.isEmpty ? '' : ':$context'}';
}

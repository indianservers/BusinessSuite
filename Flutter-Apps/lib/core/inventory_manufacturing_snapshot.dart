import 'models.dart';

class InventoryManufacturingSnapshot {
  static const bomFields = {
    'bom_number': 'BOM',
    'bom_name': 'Name',
    'finished_product_id': 'Finished product ID',
    'output_quantity': 'Output quantity',
  };
  static const productionFields = {
    'production_number': 'Production order',
    'bom_id': 'BOM ID',
    'finished_product_id': 'Finished product ID',
    'planned_quantity': 'Planned quantity',
    'completed_quantity': 'Completed quantity',
    'total_component_cost': 'Component cost',
  };
  static const componentFields = {
    'quantity': 'Quantity',
    'scrap_percent': 'Scrap percent',
    'unit_cost': 'Unit cost',
  };

  static Json bom(Json record) => {
    for (final key in ['id', 'status', ...bomFields.keys]) key: record[key],
    'updated_at': record['updated_at'] ?? record['created_at'],
    'finished_product_name':
        (record['finished_product'] as Json?)?['item_name'] ??
        record['finished_product_name'],
    if (record['components'] case final List components)
      'components': [
        for (final component in components.whereType<Json>())
          {
            'name':
                (component['component_product'] as Json?)?['item_name'] ??
                component['name'],
            'warehouse_name':
                (component['warehouse'] as Json?)?['warehouse_name'] ??
                component['warehouse_name'],
            for (final key in ['component_product_id', ...componentFields.keys])
              key: component[key],
          },
      ],
  };

  static Json production(Json record) => {
    for (final key in ['id', 'status', ...productionFields.keys])
      key: record[key],
    'updated_at': record['updated_at'] ?? record['created_at'],
    'bom_name': (record['bom'] as Json?)?['bom_name'] ?? record['bom_name'],
    'finished_product_name':
        (record['finished_product'] as Json?)?['item_name'] ??
        record['finished_product_name'],
    'warehouse_name':
        (record['warehouse'] as Json?)?['warehouse_name'] ??
        record['warehouse_name'],
    'order_date': record['order_date'],
    'notes': record['notes'],
  };
}

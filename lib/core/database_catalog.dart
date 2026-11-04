part of 'database.dart';

Future<void> _upgradeAddressHistory(Database db) async {
  await db.execute('''CREATE TABLE customer_address_history (
    id TEXT PRIMARY KEY, customer_id TEXT NOT NULL REFERENCES customers(id),
    changed_at TEXT NOT NULL, snapshot_json TEXT NOT NULL)''');
  await db.execute('CREATE INDEX address_history_customer ON customer_address_history(customer_id,changed_at)');
}

class RegionScope {
  const RegionScope({this.countryCode,this.regionId,this.rawPath,this.direct=false});
  final String? countryCode,regionId;
  final List<String>? rawPath;
  final bool direct;
  String get key => jsonEncode([countryCode,regionId,rawPath,direct]);
}

class RegionGroup {
  RegionGroup(this.label,this.scope);
  final String label;
  final RegionScope scope;
  int customers=0,interactions=0;
}

class RegionalReport {
  RegionalReport(this.customers,this.groups);
  final List<CrmRecord> customers;
  final List<RegionGroup> groups;
  int get interactions => customers.fold(0,(sum,c)=>sum+c.integer('interaction_count'));
}

extension RegionalStatisticsDatabase on CrmDatabase {
  Future<RegionalReport> regionalStatistics(DateTime start,DateTime end,RegionScope scope) async {
    final regionRows=await connection.query('regions');
    final regions={for(final r in regionRows)r['id'] as String:CrmRecord(r)};
    final paths=<String,List<CrmRecord>>{};
    List<CrmRecord> path(String id) => paths.putIfAbsent(id,(){
      final result=<CrmRecord>[];final visited=<String>{};String? key=id;
      while(key!=null&&visited.add(key)){
        final r=regions[key];if(r==null)break;
        result.insert(0,r);key=r.values['parent_id'] as String?;
      }
      return result;
    });
    const rawFields=['province','city','district'];
    final rows=await connection.rawQuery('''SELECT c.*,COUNT(i.id) interaction_count,
      MAX(i.occurred_at) range_last_contact FROM customers c JOIN interactions i ON i.customer_id=c.id
      WHERE c.deleted_at IS NULL AND i.deleted_at IS NULL AND i.occurred_at>=? AND i.occurred_at<=?
      ${scope.countryCode==null?'':'AND c.country_code=?'}
      GROUP BY c.id ORDER BY range_last_contact DESC,c.id''',
      [utcText(start),utcText(end),if(scope.countryCode!=null)scope.countryCode]);
    final selected=<CrmRecord>[];final groups=<String,RegionGroup>{};
    for(final row in rows){
      final c=CrmRecord(row);final id=c.text('region_id');final lineage=path(id);
      if(scope.regionId!=null){
        if(scope.direct ? id!=scope.regionId : !lineage.any((r)=>r.id==scope.regionId))continue;
      }
      if(scope.rawPath!=null){
        if(scope.regionId==null && id.isNotEmpty)continue;
        var matches=true;
        for(var i=0;i<scope.rawPath!.length;i++){
          if(c.text(rawFields[i])!=scope.rawPath![i])matches=false;
        }
        if(!matches)continue;
      }
      selected.add(c);
      RegionScope? next;String label='';
      if(scope.countryCode==null){
        next=RegionScope(countryCode:c.text('country_code'));label=countryProfile(c.text('country_code')).name;
      }else if(scope.countryCode!='SG'){
        if(scope.rawPath!=null){
          final depth=scope.rawPath!.length;
          if(depth<3){
            final value=c.text(rawFields[depth]);
            next=RegionScope(countryCode:scope.countryCode,regionId:scope.regionId,
              direct:scope.direct,rawPath:[...scope.rawPath!,value]);
            label=value.isEmpty?'下级地区未填写':'$value（原文）';
          }
        }else if(!scope.direct && lineage.isNotEmpty){
          final index=scope.regionId==null?-1:lineage.indexWhere((r)=>r.id==scope.regionId);
          if(index+1<lineage.length){
            final child=lineage[index+1];label=child.text('name');
            next=RegionScope(countryCode:scope.countryCode,regionId:child.id);
          }else{
            final depth=lineage.length;
            if(depth<3){
              final value=c.text(rawFields[depth]);
              label=value.isEmpty?'本级归属 / 下级未细分':'$value（原文）';
              next=RegionScope(countryCode:scope.countryCode,regionId:scope.regionId,direct:true,
                rawPath:[for(var i=0;i<=depth;i++)c.text(rawFields[i])]);
            }else{
              label='本级归属';next=RegionScope(countryCode:scope.countryCode,regionId:scope.regionId,direct:true);
            }
          }
        }else if(!scope.direct){
          final value=c.text('province');label=value.isEmpty?'地区未填写':'$value（原文待匹配）';
          next=RegionScope(countryCode:scope.countryCode,rawPath:[value]);
        }
      }
      if(next!=null){
        final group=groups.putIfAbsent(next.key,()=>RegionGroup(label,next!));
        group.customers++;group.interactions+=c.integer('interaction_count');
      }
    }
    final ordered=groups.values.toList()..sort((a,b){final n=b.customers.compareTo(a.customers);return n==0?a.label.compareTo(b.label):n;});
    return RegionalReport(selected,ordered);
  }
}

// sqflite runs onCreate/onUpgrade in its own transaction. Never recreate v1 data.
Future<void> _upgradeCatalog(Database db) async {
  final source = jsonDecode(await rootBundle.loadString(
    'assets/regions/google_address_2026-10-30.json')) as Map<String, dynamic>;
  for (final column in [
    "party_type TEXT NOT NULL DEFAULT 'unspecified'",
    "country_code TEXT NOT NULL DEFAULT ''", "postal_code TEXT NOT NULL DEFAULT ''",
    'region_id TEXT REFERENCES regions(id)',
  ]) {
    // Create the referenced table before adding its foreign key below.
    if (!column.startsWith('region_id')) await db.execute('ALTER TABLE customers ADD COLUMN $column');
  }
  for (final column in ["email TEXT NOT NULL DEFAULT ''", "note TEXT NOT NULL DEFAULT ''",
    "phone_region TEXT NOT NULL DEFAULT ''", "extension TEXT NOT NULL DEFAULT ''"]) {
    await db.execute('ALTER TABLE contacts ADD COLUMN $column');
  }
  const common = '''created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
    deleted_at TEXT, record_version INTEGER NOT NULL DEFAULT 1''';
  await db.execute('''CREATE TABLE product_categories (
    id TEXT PRIMARY KEY, parent_id TEXT REFERENCES product_categories(id),
    name TEXT NOT NULL, name_key TEXT NOT NULL, sort_order INTEGER NOT NULL DEFAULT 0,
    enabled INTEGER NOT NULL DEFAULT 1, $common)''');
  await db.execute('''CREATE UNIQUE INDEX product_category_sibling ON product_categories(
    COALESCE(parent_id,''),name_key) WHERE deleted_at IS NULL''');
  await db.execute('''CREATE TABLE products (
    id TEXT PRIMARY KEY, code TEXT NOT NULL DEFAULT '', code_key TEXT NOT NULL DEFAULT '',
    name TEXT NOT NULL, product_type TEXT NOT NULL DEFAULT 'physical',
    product_category_id TEXT REFERENCES product_categories(id),
    business_category_id TEXT REFERENCES categories(id), specification TEXT NOT NULL DEFAULT '',
    unit TEXT NOT NULL DEFAULT '', price_text TEXT NOT NULL DEFAULT '',
    currency_code TEXT NOT NULL DEFAULT '', note TEXT NOT NULL DEFAULT '',
    enabled INTEGER NOT NULL DEFAULT 1, $common)''');
  await db.execute("CREATE UNIQUE INDEX product_code ON products(code_key) WHERE code_key<>'' AND deleted_at IS NULL");
  await db.execute('CREATE INDEX product_category ON products(product_category_id,enabled)');
  await db.execute('''CREATE TABLE regions (
    id TEXT PRIMARY KEY, country_code TEXT NOT NULL, parent_id TEXT REFERENCES regions(id),
    name TEXT NOT NULL, latin_name TEXT NOT NULL DEFAULT '', source_key TEXT NOT NULL,
    depth INTEGER NOT NULL, dataset_version TEXT NOT NULL)''');
  await db.execute('CREATE INDEX region_parent ON regions(country_code,parent_id)');
  final batch = db.batch();
  for (final item in source['regions'] as List<dynamic>) {
    final row = Map<String, Object?>.from(item as Map);
    batch.insert('regions', {...row, 'dataset_version': source['version']});
  }
  await batch.commit(noResult: true);
  await db.execute('ALTER TABLE customers ADD COLUMN region_id TEXT REFERENCES regions(id)');
  await db.execute('CREATE INDEX customer_country_region ON customers(country_code,region_id)');
  await db.execute('ALTER TABLE purchases ADD COLUMN product_id TEXT REFERENCES products(id)');
  await db.execute("ALTER TABLE purchases ADD COLUMN product_code TEXT NOT NULL DEFAULT ''");
  await db.execute("ALTER TABLE purchases ADD COLUMN currency_code TEXT NOT NULL DEFAULT ''");
  await db.execute('CREATE INDEX purchase_product ON purchases(product_id)');
}

extension CatalogDatabase on CrmDatabase {
  Future<List<CrmRecord>> customerAddressHistory(String id) async =>
    (await connection.query('customer_address_history',where:'customer_id=?',whereArgs:[id],
      orderBy:'changed_at DESC,id',limit:200)).map(CrmRecord.new).toList();

  Future<List<CrmRecord>> productCategories() async => (await connection.query(
    'product_categories', where: 'deleted_at IS NULL', orderBy: 'sort_order,name,id'))
    .map(CrmRecord.new).toList();

  Future<Set<String>> _categoryBranch(DatabaseExecutor tx, String id) async =>
    (await tx.rawQuery('''WITH RECURSIVE branch(id) AS (
      SELECT id FROM product_categories WHERE id=? UNION ALL
      SELECT c.id FROM product_categories c JOIN branch b ON c.parent_id=b.id
    ) SELECT id FROM branch''', [id])).map((r) => r['id'] as String).toSet();

  Future<void> saveProductCategory(DataRow values, {CrmRecord? existing}) async {
    final name = values['name']?.toString().trim() ?? '';
    if (name.isEmpty) throw const UserFacingError('请填写商品分类名称');
    final parent = values['parent_id'] as String?;
    await connection.transaction((tx) async {
      if (existing != null && parent != null && (await _categoryBranch(tx, existing.id)).contains(parent)) {
        throw const UserFacingError('不能将分类移到自己或其子分类下');
      }
      if (parent != null) {
        final found = await tx.query('product_categories', where: 'id=? AND deleted_at IS NULL', whereArgs: [parent]);
        if (found.isEmpty || (found.single['enabled']!=1 && existing?.values['parent_id']!=parent)) throw const UserFacingError('上级分类不存在或已停用');
      }
      final duplicate = await tx.query('product_categories',
        where: "COALESCE(parent_id,'')=? AND name_key=? AND id<>? AND deleted_at IS NULL",
        whereArgs: [parent ?? '', nameKey(name), existing?.id ?? '']);
      if (duplicate.isNotEmpty) throw const UserFacingError('同一上级下已存在同名分类');
      final fields = <String, Object?>{'name': name, 'name_key': nameKey(name), 'parent_id': parent,
        'sort_order': int.tryParse(values['sort_order']?.toString() ?? '') ?? 0,
        'enabled': values['enabled'] == 0 ? 0 : 1};
      final id = existing?.id ?? newId();
      if (existing == null) {
        await tx.insert('product_categories', {..._newRow(id), ...fields});
      } else {
        final count = await tx.update('product_categories', {...fields, 'updated_at': utcNow(),
          'record_version': existing.integer('record_version') + 1},
          where: 'id=? AND record_version=? AND deleted_at IS NULL', whereArgs: [id,existing.integer('record_version')]);
        if (count != 1) throw const UserFacingError('分类已变化，请重新打开');
      }
      await _event(tx, 'product_category_save', id, '保存商品分类');
    });
  }

  Future<PageResult> products({String query = '', String? categoryId,
    bool onlyEnabled = false, int offset = 0, int limit = 40}) async {
    final args = <Object?>[];
    final where = <String>['p.deleted_at IS NULL'];
    if (onlyEnabled) where.add('p.enabled=1');
    if (query.trim().isNotEmpty) {
      final q = '%${query.trim().replaceAll('\\', '\\\\').replaceAll('%', '\\%').replaceAll('_', '\\_')}%';
      where.add("(p.name LIKE ? ESCAPE '\\' OR p.code LIKE ? ESCAPE '\\' OR p.specification LIKE ? ESCAPE '\\')");
      args.addAll([q,q,q]);
    }
    if (categoryId != null) {
      final ids = await _categoryBranch(connection, categoryId);
      if (ids.isEmpty) return const PageResult([], false);
      where.add('p.product_category_id IN (${List.filled(ids.length, '?').join(',')})');
      args.addAll(ids);
    }
    final rows = await connection.rawQuery('''SELECT p.*,c.name category_name FROM products p
      LEFT JOIN product_categories c ON c.id=p.product_category_id
      WHERE ${where.join(' AND ')} ORDER BY p.updated_at DESC,p.id LIMIT ? OFFSET ?''', [...args,limit+1,offset]);
    return PageResult(rows.take(limit).map(CrmRecord.new).toList(),rows.length>limit);
  }

  Future<void> saveProduct(DataRow values, {CrmRecord? existing}) async {
    final name = values['name']?.toString().trim() ?? '';
    if (name.isEmpty) throw const UserFacingError('请填写商品名称');
    final price = values['price_text']?.toString().trim() ?? '';
    final currency = values['currency_code']?.toString() ?? '';
    validatePrice(price,currency);
    if (!{'physical','software','service'}.contains(values['product_type'])) throw const UserFacingError('商品类型无效');
    await connection.transaction((tx) async {
      final code = values['code']?.toString().trim() ?? '';
      if (code.isNotEmpty && (await tx.query('products', where: 'code_key=? AND id<>? AND deleted_at IS NULL',
        whereArgs: [nameKey(code),existing?.id ?? ''])).isNotEmpty) throw const UserFacingError('商品编码已存在');
      for (final entry in {'product_category_id':'product_categories','business_category_id':'categories'}.entries) {
        final id = values[entry.key];
        if (id != null) {
          final found = await tx.query(entry.value, where: 'id=? AND deleted_at IS NULL',whereArgs: [id]);
          if (found.isEmpty || (found.single['enabled'] != 1 && existing?.values[entry.key] != id)) {
            throw const UserFacingError('所选类别不存在或已停用');
          }
        }
      }
      final fields = <String,Object?>{'name':name,'code':code,'code_key':nameKey(code),
        'price_text':price,'currency_code':currency,
        for (final key in ['specification','unit','note']) key: values[key]?.toString().trim() ?? '',
        for (final key in ['product_category_id','business_category_id','product_type']) key:values[key],
        'enabled': values['enabled']==0 ? 0 : 1};
      final id = existing?.id ?? newId();
      if (existing == null) {
        await tx.insert('products', {..._newRow(id),...fields});
      } else {
        final count = await tx.update('products', {...fields,'updated_at':utcNow(),
          'record_version':existing.integer('record_version')+1},
          where:'id=? AND record_version=? AND deleted_at IS NULL',whereArgs:[id,existing.integer('record_version')]);
        if (count!=1) throw const UserFacingError('商品已变化，请重新打开');
      }
      await _event(tx,'product_save',id,'保存商品资料');
    });
  }

  Future<List<CrmRecord>> productCustomers(String id) async => (await connection.rawQuery('''
    SELECT DISTINCT c.* FROM customers c JOIN purchases p ON p.customer_id=c.id
    WHERE p.product_id=? AND p.deleted_at IS NULL AND c.deleted_at IS NULL ORDER BY c.name,c.id''',[id]))
    .map(CrmRecord.new).toList();

  Future<List<CrmRecord>> regionChildren(String country, {String? parentId, String query = ''}) async {
    final searching=query.trim().isNotEmpty;
    final q='%${query.trim().replaceAll('\\','\\\\').replaceAll('%','\\%').replaceAll('_','\\_')}%';
    return (await connection.rawQuery('''WITH RECURSIVE tree AS (
      SELECT r.*,r.name display_path FROM regions r WHERE country_code=? AND parent_id IS NULL
      UNION ALL SELECT r.*,t.display_path || ' · ' || r.name display_path FROM regions r
      JOIN tree t ON r.parent_id=t.id WHERE r.country_code=?) SELECT * FROM tree WHERE
      ${searching ? "(name LIKE ? ESCAPE '\\' OR latin_name LIKE ? ESCAPE '\\')" : 'parent_id ${parentId==null?'IS NULL':'=?'}'}
      ORDER BY depth,name ${searching?'LIMIT 200':''}''',
      [country,country,if(searching)...[q,q] else if(parentId!=null)parentId])).map(CrmRecord.new).toList();
  }

  Future<List<CrmRecord>> regionPath(String id) async => (await connection.rawQuery('''
    WITH RECURSIVE path AS (SELECT * FROM regions WHERE id=? UNION ALL
      SELECT r.* FROM regions r JOIN path p ON p.parent_id=r.id)
    SELECT * FROM path ORDER BY depth''',[id])).map(CrmRecord.new).toList();

  Future<void> checkCustomerRegion(DatabaseExecutor tx, DataRow values) async {
    final issue = customerAddressIssue(values);
    if (issue!=null) throw UserFacingError(issue);
    if (values['region_id'] != null) {
      final region = await tx.query('regions',where:'id=? AND country_code=?',
        whereArgs:[values['region_id'], values['country_code'] ?? '']);
      if(region.isEmpty) throw const UserFacingError('所选标准地区与国家/地区不符');
    }
  }
}

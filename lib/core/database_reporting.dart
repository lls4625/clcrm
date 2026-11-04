part of 'database.dart';

/// Every report and its drill-down retain the same range, filters and clock.
class ReportScope {
  const ReportScope({required this.start, required this.end, required this.now,
    this.country, this.partyType, this.category, this.regionId,
    this.province = '', this.city = '', this.district = '', this.currency, this.method, this.productCategory});
  final DateTime start, end, now;
  final String? country, partyType, category, regionId;
  final String? currency, method, productCategory;
  final String province, city, district;
  DateTime get cutoff => end.isBefore(now) ? end : now;
  String get purchaseEnd => dateLabel(DateTime(cutoff.year, cutoff.month, cutoff.day + (cutoff == now ? 1 : 0)));
  ReportScope period(DateTime from, DateTime to) => ReportScope(start: from, end: to,
    now: now, country: country, partyType: partyType, category: category,
    regionId: regionId, province: province, city: city, district: district,
    currency: currency, method: method, productCategory: productCategory);
}

class ReportQuery {
  const ReportQuery(this.kind, {this.condition = '1=1', this.args = const [],
    this.customers = false});
  final String kind, condition;
  final List<Object?> args;
  final bool customers;
  ReportQuery and(String sql, [List<Object?> values = const []]) => ReportQuery(kind,
    condition: '($condition) AND ($sql)', args: [...args, ...values], customers: customers);
  ReportQuery asCustomers() => ReportQuery(kind, condition: condition, args: args, customers: true);
  String get from => switch (kind) {
    'customers' => 'customers x JOIN customers c ON c.id=x.id',
    'changes' => 'task_changes x JOIN tasks t ON t.id=x.task_id JOIN customers c ON c.id=t.customer_id',
    'interactions' => 'interactions x JOIN customers c ON c.id=x.customer_id',
    'tasks' => 'tasks x JOIN customers c ON c.id=x.customer_id',
    'opportunities' => 'opportunities x JOIN customers c ON c.id=x.customer_id',
    'purchases' => 'purchases x JOIN customers c ON c.id=x.customer_id',
    _ => throw const UserFacingError('报表类型无效'),
  };
}

class ReportMetric {
  const ReportMetric(this.title, this.value, this.query, {this.note = '',
    this.display, this.denominator, this.denominatorQuery, this.scopeOverride});
  final String title, note;
  final int value;
  final String? display;
  final ReportQuery query;
  final int? denominator;
  final ReportQuery? denominatorQuery;
  final ReportScope? scopeOverride;
  String get label => display ?? (denominator == null ? '$value'
    : denominator == 0 ? '—' : '${(value * 100 / denominator!).toStringAsFixed(1)}%');
}

class ReportGroup {
  const ReportGroup(this.title, this.items, {this.note = '', this.trend = false, this.additive = false});
  final String title, note;
  final List<ReportMetric> items;
  final bool trend;
  final bool additive;
}

class CrmReport {
  const CrmReport(this.scope, this.metrics, this.groups, {this.priorities = const [], this.attention = const []});
  final ReportScope scope;
  final List<ReportMetric> metrics;
  final List<ReportGroup> groups;
  final List<CrmRecord> priorities;
  final List<CrmRecord> attention;
}

class _ReportReader {
  _ReportReader(this.db, this.scope);
  final DatabaseExecutor db;
  final ReportScope scope;
  (String, List<Object?>) filter(ReportQuery q) {
    final conditions = ['c.deleted_at IS NULL',
      q.kind == 'changes' ? 't.deleted_at IS NULL' : 'x.deleted_at IS NULL', q.condition];
    final args = <Object?>[...q.args];
    if (scope.country != null) { conditions.add('c.country_code=?'); args.add(scope.country); }
    if (scope.partyType != null) { conditions.add('c.party_type=?'); args.add(scope.partyType); }
    if (q.kind == 'opportunities' && scope.currency != null) { conditions.add('x.currency_code=?'); args.add(scope.currency); }
    if (q.kind == 'interactions' && scope.method != null) { conditions.add('x.method=?'); args.add(scope.method); }
    if (q.kind == 'purchases' && scope.productCategory != null) {
      conditions.add('''EXISTS(SELECT 1 FROM products p WHERE p.id=x.product_id AND p.product_category_id IN
        (WITH RECURSIVE branch(id) AS (SELECT id FROM product_categories WHERE id=? UNION ALL
         SELECT pc.id FROM product_categories pc JOIN branch b ON pc.parent_id=b.id) SELECT id FROM branch))''');
      args.add(scope.productCategory);
    }
    if (scope.category != null) {
      conditions.add('EXISTS(SELECT 1 FROM customer_categories cc WHERE cc.customer_id=c.id AND cc.category_id=?)');
      args.add(scope.category);
    }
    if (scope.regionId != null) {
      conditions.add('''c.region_id IN (WITH RECURSIVE branch(id) AS (
        SELECT id FROM regions WHERE id=? UNION ALL
        SELECT r.id FROM regions r JOIN branch b ON r.parent_id=b.id) SELECT id FROM branch)''');
      args.add(scope.regionId);
    }
    for (final e in {'province': scope.province, 'city': scope.city, 'district': scope.district}.entries) {
      if (e.value.isNotEmpty) { conditions.add('c.${e.key}=?'); args.add(e.value); }
    }
    return (conditions.join(' AND '), args);
  }
  ReportQuery period(String kind, String field, {bool dateOnly = false}) {
    if (!scope.cutoff.isAfter(scope.start)) return ReportQuery(kind, condition: '0=1');
    return ReportQuery(kind).and('x.$field>=? AND x.$field<?', dateOnly
      ? [dateLabel(scope.start), scope.purchaseEnd]
      : [utcText(scope.start), utcText(scope.cutoff)]);
  }
  Future<int> count(ReportQuery q) async {
    final (where, args) = filter(q);
    final rows = await db.rawQuery('SELECT COUNT(DISTINCT ${q.customers ? 'c.id' : 'x.id'}) n FROM ${q.from} WHERE $where', args);
    return (rows.first['n'] as num).toInt();
  }
  Future<ReportMetric> metric(String title, ReportQuery q, {String note = ''}) async =>
    ReportMetric(title, await count(q), q, note: note);
  Future<ReportMetric> ratio(String title, ReportQuery numerator, ReportQuery denominator, {String note = ''}) async =>
    ReportMetric(title, await count(numerator), numerator, denominator: await count(denominator),
      denominatorQuery: denominator, note: note);
  Future<List<CrmRecord>> records(ReportQuery q, {int offset = 0, int limit = 101, String? orderBy}) async {
    final (where, args) = filter(q);
    final customerRows = q.customers || q.kind == 'customers';
    final order = orderBy ?? (customerRows ? 'c.name_key,c.id' : switch(q.kind) {
      'tasks' => 'x.planned_at,x.id', 'interactions' => 'x.occurred_at DESC,x.id',
      'changes' => 'x.changed_at DESC,x.id', 'purchases' => 'x.purchased_on DESC,x.id',
      _ => 'x.created_at DESC,x.id',
    });
    final select = customerRows ? 'c.*' : 'x.*,c.id customer_id,c.name customer_name,c.country_code customer_country_code';
    return (await db.rawQuery('SELECT DISTINCT $select FROM ${q.from} WHERE $where ORDER BY $order LIMIT ? OFFSET ?',
      [...args, limit, offset])).map(CrmRecord.new).toList();
  }
  Future<ReportGroup> group(String title, ReportQuery q, String expression,
      {String Function(String)? label, String note = '', bool trend = false}) async {
    final (where, args) = filter(q);
    final rows = await db.rawQuery('''SELECT $expression k,
      COUNT(DISTINCT ${q.customers ? 'c.id' : 'x.id'}) n FROM ${q.from}
      WHERE $where GROUP BY $expression ORDER BY ${trend ? 'k' : 'n DESC,k'}''', args);
    return ReportGroup(title, [for (final row in rows)
      ReportMetric(label?.call(row['k']?.toString() ?? '') ?? row['k']?.toString() ?? '未填写',
        (row['n'] as num).toInt(), q.and('$expression IS ?', [row['k']]))], note: note, trend: trend, additive: !q.customers);
  }
  Future<ReportGroup> trend(String title, ReportQuery q, String field, {bool dateOnly = false}) async {
    final day = dateOnly ? 'date(x.$field)' : "date(x.$field,'localtime')";
    final days = scope.cutoff.difference(scope.start).inDays;
    final expression = days <= 45 ? day : days <= 180
      ? "date($day,'-6 days','weekday 1')" : "strftime('%Y-%m',$day)";
    final raw = await group(title, q, expression, trend: true,
      note: '${days <= 45 ? '每日' : days <= 180 ? '每周（周一开始）' : '每月'}；各期客户去重数不可直接相加。');
    final byDate = {for (final item in raw.items) item.title: item};
    final items = <ReportMetric>[];
    var cursor = DateTime(scope.start.year, scope.start.month,
      scope.start.day - (days > 45 && days <= 180 ? scope.start.weekday - 1 : 0));
    if (days > 180) cursor = DateTime(cursor.year, cursor.month);
    while (cursor.isBefore(scope.cutoff)) {
      final key = days > 180 ? dateLabel(cursor).substring(0, 7) : dateLabel(cursor);
      items.add(byDate[key] ?? ReportMetric(key, 0, q.and('$expression=?', [key])));
      cursor = days > 180 ? DateTime(cursor.year, cursor.month + 1)
        : DateTime(cursor.year, cursor.month, cursor.day + (days <= 45 ? 1 : 7));
    }
    return ReportGroup(raw.title, items, note: raw.note, trend: true, additive: !q.customers);
  }
  Future<ReportGroup> money(String title, ReportQuery q, {bool weighted = false}) async {
    final (where, args) = filter(q);
    final totals = <String, BigInt>{};
    for (var offset = 0;; offset += 500) {
      final rows = await db.rawQuery('''SELECT x.amount_minor,x.probability,x.currency_code
        FROM ${q.from} WHERE $where ORDER BY x.id LIMIT 500 OFFSET ?''', [...args, offset]);
      for (final row in rows) {
        final code = row['currency_code'] as String;
        final amount = BigInt.from(row['amount_minor'] as int);
        totals[code] = (totals[code] ?? BigInt.zero) + amount *
          BigInt.from(weighted ? row['probability'] as int : 1);
      }
      if (rows.length < 500) break;
    }
    return ReportGroup(title, [for (final code in (totals.keys.toList()..sort()))
      ReportMetric(code, await count(q.and('x.currency_code=?', [code])),
        q.and('x.currency_code=?', [code]),
        display: forecastAmount(totals[code].toString(), weighted: weighted),
        note: weighted ? '在途金额×概率，统一四舍五入；不是确定收入' : '按币种独立汇总；不是收款')]);
  }
  ReportQuery health(String rule) {
    const last = '(SELECT MAX(i.occurred_at) FROM interactions i WHERE i.customer_id=c.id AND i.deleted_at IS NULL)';
    const next = "(SELECT MIN(t.planned_at) FROM tasks t WHERE t.customer_id=c.id AND t.deleted_at IS NULL AND t.status='pending')";
    return switch(rule) {
      'never' => const ReportQuery('customers', condition: '$last IS NULL'),
      'stale' => ReportQuery('customers', condition: 'julianday(?) - julianday(COALESCE($last,c.created_at)) >= c.followup_days', args: [utcText(scope.now)]),
      'unplanned' => const ReportQuery('customers', condition: '$next IS NULL'),
      _ => ReportQuery('customers', condition: '$next < ?', args: [utcText(scope.now)]),
    };
  }
  Future<ReportGroup> healthGroup() async => ReportGroup('客户关注 · 截至现在', [
    for (final rule in ['never', 'stale', 'unplanned', 'overdue'])
      await metric(segmentLabels[rule]!, health(rule)),
  ], note: '按客户去重；不同条件可重叠，不能相加。');
}

extension CrmReporting on CrmDatabase {
  Future<CrmReport> opportunityOverview({String? customerId, String? stage,
    String query = '', String attention = 'all'}) => connection.transaction((tx) async {
    final now = DateTime.now();
    final scope = ReportScope(start: now, end: now, now: now);
    final r = _ReportReader(tx, scope);
    var q = const ReportQuery('opportunities');
    if (customerId != null) q = q.and('c.id=?', [customerId]);
    if (query.trim().isNotEmpty) q = q.and("(x.title LIKE ? ESCAPE '\\' OR c.name LIKE ? ESCAPE '\\' OR x.note LIKE ? ESCAPE '\\')", List.filled(3, _salesLike(query)));
    if (attention != 'all') q = q.and("x.stage NOT IN ('won','lost')");
    if (attention == 'overdue') q = q.and('x.expected_on<?', [dateLabel(now)]);
    final stages = await r.group('各阶段笔数', q, 'x.stage', label: (s) => dealStages[s] ?? s);
    if (stage != null) q = q.and('x.stage=?', [stage]);
    return CrmReport(scope, [await r.metric('匹配商机', q)], [stages, await r.money('当前筛选金额', q)]);
  });
  Future<List<CrmRecord>> reportRecords(ReportScope scope, ReportQuery query, {int offset = 0}) =>
    _ReportReader(connection, scope).records(query, offset: offset);

  Future<CrmReport> workbenchReport() => connection.transaction((tx) async {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day);
    final end = DateTime(now.year, now.month, now.day + 1);
    final scope = ReportScope(start: start, end: end, now: now);
    final r = _ReportReader(tx, scope);
    final pending = const ReportQuery('tasks', condition: "x.status='pending'");
    final metrics = [
      await r.metric('今日待办', pending.and('x.planned_at>=? AND x.planned_at<?', [utcText(start), utcText(end)])),
      await r.metric('逾期待办', pending.and('x.planned_at<?', [utcText(now)])),
    ];
    return CrmReport(scope, metrics, [await r.healthGroup()], priorities:
      await r.records(pending.and('x.planned_at<?', [utcText(end)]), limit: 5),
      attention: await r.records(r.health('stale'), limit: 3, orderBy: '''COALESCE(
        (SELECT MAX(i.occurred_at) FROM interactions i WHERE i.customer_id=c.id AND i.deleted_at IS NULL),c.created_at),c.id'''));
  });

  Future<CrmReport> analyticsReport(ReportScope scope, String section, {String overviewTrend = 'contacts'}) => connection.transaction((tx) async {
    final r = _ReportReader(tx, scope);
    final customers = const ReportQuery('customers');
    final fresh = r.period('customers', 'created_at');
    final contacts = r.period('interactions', 'occurred_at');
    final completed = r.period('tasks', 'completed_at').and("x.status='completed'");
    final deals = r.period('opportunities', 'created_at');
    final purchases = r.period('purchases', 'purchased_on', dateOnly: true).and("x.status='confirmed'");
    final open = const ReportQuery('opportunities', condition: "x.stage NOT IN ('won','lost')");
    final overdue = ReportQuery('tasks', condition: "x.status='pending' AND x.planned_at<?", args: [utcText(scope.now)]);
    final staleDeals = open.and('x.expected_on<?', [dateLabel(scope.now)]);
    final metrics = <ReportMetric>[];
    final groups = <ReportGroup>[];
    if (section == 'overview') {
      metrics.addAll([
        await r.metric('新增客户', fresh, note: '按本地建档时间，含导入'),
        await r.metric('联系客户', contacts.asCustomers(), note: '按实际联系时间，客户去重'),
        await r.metric('完成任务', completed, note: '按完成登记时间'),
        await r.metric('新增商机', deals, note: '按商机建档时间'),
      ]);
      groups.add(await r.trend(switch(overviewTrend) {
        'fresh' => '新增客户趋势', 'interactions' => '联系次数趋势', 'deals' => '新增商机趋势', _ => '联系客户趋势',
      }, switch(overviewTrend) {
        'fresh' => fresh, 'interactions' => contacts, 'deals' => deals, _ => contacts.asCustomers(),
      }, switch(overviewTrend) { 'fresh' || 'deals' => 'created_at', _ => 'occurred_at' }));
      final elapsed = scope.cutoff.difference(scope.start);
      if (elapsed > Duration.zero) {
        final previous = _ReportReader(tx, scope.period(scope.start.subtract(elapsed), scope.start));
        final previousMetrics = [
          await previous.metric('新增客户', previous.period('customers', 'created_at')),
          await previous.metric('联系客户', previous.period('interactions', 'occurred_at').asCustomers()),
          await previous.metric('完成任务', previous.period('tasks', 'completed_at').and("x.status='completed'")),
          await previous.metric('新增商机', previous.period('opportunities', 'created_at')),
        ];
        groups.add(ReportGroup('前一等时长期间对照', [for (var i = 0; i < previousMetrics.length; i++)
          ReportMetric(previousMetrics[i].title, previousMetrics[i].value, previousMetrics[i].query,
            scopeOverride: previous.scope, note: '本期 ${metrics[i].value}；${previousMetrics[i].value == 0
              ? metrics[i].value == 0 ? '两期均为0' : '上期为0，新增'
              : '变化 ${((metrics[i].value - previousMetrics[i].value) * 100 / previousMetrics[i].value).toStringAsFixed(1)}%'}')],
          note: '${timeLabel(previous.scope.start)} 至 ${timeLabel(previous.scope.cutoff)}；等时长对照，非完整上月。'));
      }
      groups.add(ReportGroup('当前风险 · 截至现在', [
        await r.metric('逾期任务', overdue), await r.metric('长期未联系客户', r.health('stale')),
        await r.metric('超期商机', staleDeals),
      ], note: '当前快照，不随历史期间变化。'));
    } else if (section == 'customers') {
      final denominator = customers.and('c.created_at<?', [utcText(scope.cutoff)]);
      metrics.addAll([
        await r.metric('当前客户', customers, note: '截至现在；不随期间变化'),
        await r.metric('期间新增', fresh, note: '本地建档，含导入'),
        await r.ratio('联系覆盖率', contacts.asCustomers().and('c.created_at<? AND x.occurred_at>=c.created_at', [utcText(scope.cutoff)]),
          denominator, note: '期间联系且非建档前补录 / 截止时已建档的当前可见客户'),
      ]);
      groups.add(await r.trend('新增客户趋势', fresh, 'created_at'));
      groups.add(await r.group('当前客户分层', customers, 'c.lifecycle', label: (s) => lifecycleLabels[s] ?? s));
      groups.add(await r.group('当前来源分布', customers, "COALESCE(NULLIF(trim(c.source),''),'未填写')"));
      groups.add(await r.group('当前国家/地区', customers, 'c.country_code', label: countryLabel));
      groups.add(await r.group('当前客户类型', customers, 'c.party_type', label: (s) => partyTypes[s] ?? s));
      groups.add(await r.healthGroup());
    } else if (section == 'activity') {
      metrics.addAll([
        await r.metric('实际联系次数', contacts), await r.metric('联系客户数', contacts.asCustomers()),
        ReportMetric('客均联系频次', await r.count(contacts), contacts,
          display: await r.count(contacts.asCustomers()) == 0 ? '—'
            : '${(await r.count(contacts) / await r.count(contacts.asCustomers())).toStringAsFixed(1)} 次',
          note: '联系次数 / 联系客户数'),
        await r.metric('完成任务', completed),
        await r.ratio('按时登记率', completed.and('x.completed_at<=x.planned_at'), completed,
          note: '期间完成且登记时间不晚于保存计划时间；不代表真实按时联系'),
        await r.metric('取消任务', r.period('tasks', 'canceled_at').and("x.status='canceled'")),
        await r.metric('改期次数', r.period('changes', 'changed_at')),
        await r.metric('改期任务数', const ReportQuery('tasks').and('''EXISTS(SELECT 1 FROM task_changes h
          WHERE h.task_id=x.id AND h.changed_at>=? AND h.changed_at<?)''', [utcText(scope.start), utcText(scope.cutoff)])),
        await r.metric('当前逾期任务', overdue, note: '截至现在'),
      ]);
      groups.add(await r.trend('联系次数趋势', contacts, 'occurred_at'));
      groups.add(await r.trend('完成任务趋势', completed, 'completed_at'));
      groups.add(await r.group('联系方式', contacts, 'x.method'));
      final tomorrow = DateTime(scope.now.year, scope.now.month, scope.now.day + 1);
      groups.add(await r.group('未来7天计划', const ReportQuery('tasks', condition: "x.status='pending'")
        .and('x.planned_at>=? AND x.planned_at<?', [utcText(tomorrow), utcText(DateTime(tomorrow.year, tomorrow.month, tomorrow.day + 7))]),
        "date(x.planned_at,'localtime')", trend: true, note: '从明天开始7个本地日历日；不是已完成业绩。'));
    } else if (section == 'deals') {
      final decided = deals.and("x.stage IN ('won','lost')");
      metrics.addAll([
        await r.metric('当前在途', open, note: '截至现在'), await r.metric('期间新增', deals),
        await r.metric('当前超期', staleDeals, note: '预计成交日期早于今天，仍在途'),
        await r.ratio('批次已决赢单率', deals.and("x.stage='won'"), decided,
          note: '所选期间新建商机当前赢单 / 当前已决；不是当期实际成交率'),
        await r.metric('批次仍在途', deals.and("x.stage NOT IN ('won','lost')")),
      ]);
      groups.add(await r.trend('新增商机趋势', deals, 'created_at'));
      groups.add(await r.group('当前阶段分布', const ReportQuery('opportunities'), 'x.stage', label: (s) => dealStages[s] ?? s,
        note: '当前存量分布，不是历史转化漏斗。'));
      groups.add(await r.group('新建批次当前结果', deals, 'x.stage', label: (s) => dealStages[s] ?? s));
      groups.add(await r.group('当前输单原因', const ReportQuery('opportunities', condition: "x.stage='lost'"),
        "COALESCE(NULLIF(trim(x.loss_reason),''),'未填写')", note: '自由文本原文分组；当前结果，不是期间输单事件。'));
      groups.add(await r.money('当前在途金额', open));
      groups.add(await r.money('当前在途加权预测', open, weighted: true));
    } else if (section == 'purchases') {
      final first = purchases.and('''NOT EXISTS(SELECT 1 FROM purchases p WHERE p.customer_id=c.id
        AND p.deleted_at IS NULL AND p.status='confirmed' AND p.purchased_on<x.purchased_on)''').asCustomers();
      final repeat = purchases.and('''EXISTS(SELECT 1 FROM purchases p WHERE p.customer_id=c.id
        AND p.deleted_at IS NULL AND p.status='confirmed' AND p.purchased_on<x.purchased_on)''').asCustomers();
      final multi = purchases.asCustomers().and('''(SELECT COUNT(DISTINCT p.purchased_on) FROM purchases p
        WHERE p.customer_id=c.id AND p.deleted_at IS NULL AND p.status='confirmed' AND p.purchased_on<?)>=2''', [scope.purchaseEnd]);
      metrics.addAll([
        await r.metric('已确认购买记录', purchases, note: '按购买日期，不是订单数'),
        await r.metric('购买客户', purchases.asCustomers()),
        await r.metric('首次记录购买客户', first, note: '基于现有记录，不代表真实首次成交'),
        await r.metric('再次记录购买客户', repeat, note: '存在更早购买日期；与首次客户可重叠'),
        await r.ratio('多购买日期客户占比', multi, purchases.asCustomers(), note: '截止时至少两个购买日期，不是订单级复购率'),
        await r.metric('待确认购买记录', r.period('purchases', 'purchased_on', dateOnly: true).and("x.status='pending'")),
      ]);
      groups.add(await r.trend('确认购买记录趋势', purchases, 'purchased_on', dateOnly: true));
      groups.add(await r.group('商品记录排行', purchases, "COALESCE(x.product_id,'')", label: (id) => id.isEmpty ? '未关联商品' : id,
        note: '按商品ID区分，不将同名商品合并。'));
      final productNames = await tx.rawQuery('SELECT id,name FROM products');
      final names = {for (final row in productNames) row['id'] as String: row['name'] as String};
      for (final distinct in [false, true]) {
        final raw = distinct ? await r.group('商品购买客户排行', purchases.asCustomers(), "COALESCE(x.product_id,'')") : groups.removeLast();
        groups.add(ReportGroup(raw.title, [for (final item in raw.items)
          ReportMetric(names[item.title] ?? (item.title.isEmpty ? '未关联商品' : item.title), item.value, item.query)],
          note: '按记录或客户计数，未关联商品独立保留；不是销售额排行。'));
      }
      groups.add(await r.group('购买业务类别', purchases, 'x.category_id', label: (id) => id));
      final categoryNames = {for (final row in await tx.rawQuery('SELECT id,name FROM categories')) row['id'] as String: row['name'] as String};
      final categoryGroup = groups.removeLast();
      groups.add(ReportGroup(categoryGroup.title, [for (final item in categoryGroup.items)
        ReportMetric(categoryNames[item.title] ?? item.title, item.value, item.query)]));
      groups.add(await r.group('商品当前分类', purchases,
        "COALESCE((SELECT p.product_category_id FROM products p WHERE p.id=x.product_id),'')",
        note: '按商品当前分类；历史分类变更会重算。'));
      final productCategories = {for (final row in await tx.rawQuery('SELECT id,name FROM product_categories')) row['id'] as String: row['name'] as String};
      final productGroup = groups.removeLast();
      groups.add(ReportGroup(productGroup.title, [for (final item in productGroup.items)
        ReportMetric(productCategories[item.title] ?? (item.title.isEmpty ? '未关联/未分类' : item.title), item.value, item.query)], note: productGroup.note));
    }
    final regionQuery = switch(section) {
      'activity' => contacts.asCustomers(), 'deals' => deals,
      'purchases' => purchases.asCustomers(), _ => fresh,
    };
    groups.add(await r.group('期间地区分布', regionQuery, 'c.country_code', label: countryLabel,
      note: '按客户当前归属；点击可继续下钻和查看匹配记录。'));
    groups.add(ReportGroup('资料待完善 · 当前可见记录', [
      await r.metric('国家/标准地区待完善', customers.and("c.country_code='' OR (c.country_code<>'SG' AND c.region_id IS NULL)")),
      await r.metric('来源未填写', customers.and("trim(c.source)=''")),
      await r.metric('无主要联系人', customers.and("NOT EXISTS(SELECT 1 FROM contacts p WHERE p.customer_id=c.id AND p.deleted_at IS NULL AND p.is_primary=1)")),
      await r.metric('无可用联系方式', customers.and("NOT EXISTS(SELECT 1 FROM contacts p WHERE p.customer_id=c.id AND p.deleted_at IS NULL AND (trim(p.phone)<>'' OR trim(p.email)<>'' OR trim(p.wechat)<>''))")),
      await r.metric('购买未关联商品', const ReportQuery('purchases', condition: 'x.product_id IS NULL')),
      await r.metric('购买金额未规范化', const ReportQuery('purchases'), note: '当前金额为原文，全部未纳入金额汇总'),
    ]));
    return CrmReport(scope, metrics, groups);
  });

  Future<ReportGroup> reportRegions(ReportScope scope, ReportQuery q, int depth) async {
    final r = _ReportReader(connection, scope);
    final fields = ['c.country_code', 'c.province', 'c.city', 'c.district'];
    return r.group('地区明细', q, fields[depth], label: depth == 0 ? countryLabel
      : (s) => s.isEmpty ? '归属本级 / 下级未填写' : s,
      note: '当前归属原文分组；不代表已匹配标准地区。');
  }
}

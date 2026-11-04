import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_controller.dart';
import '../core/database.dart';
import '../core/models.dart';
import '../core/countries.dart';
import '../ui/common.dart';
import '../ui/customer_identity.dart';
import '../ui/glass_bottom_navigation.dart';
import 'customer_pages.dart';
import 'editors.dart';
import 'sales_pages.dart';
import 'region_pages.dart';
import 'task_page.dart';

typedef OpenReportTasks = void Function(ReportScope scope, ReportQuery query, String title);

const reportSections = {'overview': '经营概览', 'customers': '客户', 'activity': '跟进', 'deals': '商机', 'purchases': '购买'};
const reportExplanation = '期间指标按各自事实日期取数：新增按建档，联系按实际联系，任务按完成/取消登记，购买按购买日期。\n\n'
  '当前风险、客户分层、商机阶段是截至现在的快照，不受期间影响；批次结果是所选期间新建商机的当前结果。'
  '阶段分布不是转化漏斗，预计日期不是实际成交时间。\n\n'
  '客户、来源、类别和地区按当前归属；归档客户及关联记录不纳入日常统计，修改和恢复会使过去结果重算。'
  '联系客户按客户去重，各日或各组客户数不可直接相加。\n\n'
  '多币种独立计算，不换算；购买金额与数量为原文，未核对前不汇总。购买记录数不是订单数，多购买日期不等于订单复购率。\n\n'
  '环比采用前一个等时长区间，两个区间起止均显示；上期为零不计算增长百分比。'
  '按时登记率以系统完成登记时间计算，不代表真实按时联系。\n\n'
  '历史漏斗、真实成交周期、实际赢单月份及预测准确率需要结构化历史，不在第一阶段生成。';

class StatisticsCenterPage extends StatefulWidget {
  const StatisticsCenterPage({super.key, required this.controller, this.active = true,
    this.initialSection = 'overview', this.onTasks});
  final AppController controller;
  final bool active;
  final String initialSection;
  final OpenReportTasks? onTasks;
  @override
  State<StatisticsCenterPage> createState() => StatisticsCenterPageState();
}

class StatisticsCenterPageState extends State<StatisticsCenterPage> {
  late String section = widget.initialSection;
  String period = 'month', trend = 'contacts';
  DateTime? customStart, customEnd;
  String? country, partyType, category, regionId;
  String? currency, method, productCategory;
  String regionName = '';
  List<CrmRecord> categories = [];
  List<CrmRecord> productCategories = [];
  late Future<CrmReport> report;
  Timer? timer;
  @override
  void initState() {
    super.initState(); reload(); widget.controller.addListener(onChange);
    timer = Timer.periodic(const Duration(minutes: 1), (_) { if (widget.active) reload(); });
  }
  @override
  void didUpdateWidget(covariant StatisticsCenterPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) reload();
  }
  @override
  void dispose() { timer?.cancel(); widget.controller.removeListener(onChange); super.dispose(); }
  void onChange() { if (mounted) reload(); }
  void openSection(String value) { setState(() { section = value; }); reload(); }
  bool get hasFilters => country != null || partyType != null || category != null ||
    (section == 'deals' && currency != null) || (section == 'activity' && method != null) || (section == 'purchases' && productCategory != null);
  String filterDescription(ReportScope value) => [
    if (value.country != null) countryLabel(value.country!), if (value.regionId != null) regionName,
    if (value.partyType != null) partyTypes[value.partyType] ?? value.partyType!,
    if (value.category != null) '客户类别：${categories.where((c) => c.id == value.category).map((c) => c.text('name')).join()}',
    if (value.currency != null) '币种：${value.currency}',
    if (value.method != null) '联系渠道：${value.method}（只影响联系）',
    if (value.productCategory != null) '商品分类：${productCategories.where((c) => c.id == value.productCategory).map((c) => c.text('name')).join()}（含下级）',
  ].join(' · ');
  ReportScope scope() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final start = switch(period) {
      'today' => today, 'week' => DateTime(now.year, now.month, now.day - now.weekday + 1),
      'lastMonth' => DateTime(now.year, now.month - 1),
      'quarter' => DateTime(now.year, ((now.month - 1) ~/ 3) * 3 + 1),
      'year' => DateTime(now.year), 'custom' => customStart!, _ => DateTime(now.year, now.month),
    };
    final end = period == 'lastMonth' ? DateTime(now.year, now.month)
      : period == 'custom' ? customEnd! : now;
    return ReportScope(start: start, end: end, now: now, country: country, partyType: partyType,
      category: category, regionId: regionId, currency: section == 'deals' ? currency : null,
      method: section == 'activity' ? method : null, productCategory: section == 'purchases' ? productCategory : null);
  }
  void reload() {
    if (!mounted) return;
    setState(() { report = widget.controller.db.analyticsReport(scope(), section, overviewTrend: trend); });
  }
  Future<void> choosePeriod(String value) async {
    if (value == 'custom') {
      final now = DateTime.now();
      final range = await showDateRangePicker(context: context, firstDate: DateTime(1900), lastDate: now,
        initialDateRange: customStart == null ? null : DateTimeRange(start: customStart!, end: customEnd!.subtract(const Duration(days: 1))));
      if (range == null || !mounted) return;
      customStart = range.start;
      customEnd = DateTime(range.end.year, range.end.month, range.end.day + 1);
    }
    setState(() { period = value; }); reload();
  }
  Future<void> filters() async {
    final loaded = await performAction(context, () async {
      categories = await widget.controller.db.categories();
      if (section == 'purchases') productCategories = await widget.controller.db.productCategories();
    });
    if (!loaded || !mounted) return;
    var nextCountry = country, nextType = partyType, nextCategory = category, nextRegion = regionId;
    var nextName = regionName;
    var nextCurrency = currency, nextMethod = method, nextProduct = productCategory;
    final applied = await showModalBottomSheet<bool>(context: context, isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, update) => SafeArea(child: Padding(
        padding: const EdgeInsets.all(20), child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('统计范围', style: Theme.of(ctx).textTheme.titleLarge),
          DropdownButtonFormField<String>(key: ValueKey('country:$nextCountry'), initialValue: nextCountry ?? '*', decoration: const InputDecoration(labelText: '客户当前国家/地区'),
            items: [const DropdownMenuItem(value: '*', child: Text('全部国家/地区')),
              for (final p in countryProfiles) DropdownMenuItem(value: p.code, child: Text(p.name))],
            onChanged: (v) => update(() { nextCountry = v == '*' ? null : v; nextRegion = null; nextName = ''; })),
          if (nextCountry != null && nextCountry!.isNotEmpty && nextCountry != 'SG') TextButton.icon(
            icon: const Icon(Icons.public), label: Text(nextName.isEmpty ? '选择标准地区（含下级）' : nextName), onPressed: () async {
              final path = await pickRegion(ctx, widget.controller, nextCountry!);
              if (path != null && path.isNotEmpty && ctx.mounted) update(() {
                nextRegion = path.last.id; nextName = path.map((r) => r.text('name')).join(' / ');
              });
            }),
          DropdownButtonFormField<String>(key: ValueKey('type:$nextType'), initialValue: nextType ?? '*', decoration: const InputDecoration(labelText: '客户类型'),
            items: [const DropdownMenuItem(value: '*', child: Text('全部客户类型')),
              for (final e in partyTypes.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => update(() { nextType = v == '*' ? null : v; })),
          DropdownButtonFormField<String>(key: ValueKey('category:$nextCategory'), initialValue: nextCategory ?? '*', decoration: const InputDecoration(labelText: '客户业务类别'),
            items: [const DropdownMenuItem(value: '*', child: Text('全部客户业务类别')),
              for (final c in categories) DropdownMenuItem(value: c.id, child: Text(c.text('name')))],
            onChanged: (v) => update(() { nextCategory = v == '*' ? null : v; })),
          if (section == 'deals') DropdownButtonFormField<String>(key: ValueKey('currency:$nextCurrency'), initialValue: nextCurrency ?? '*',
            decoration: const InputDecoration(labelText: '商机币种'), items: [const DropdownMenuItem(value: '*', child: Text('全部币种（独立汇总）')),
              for (final code in ['CNY','USD','EUR','JPY','KRW','HKD','MOP','SGD','CAD','MXN','GBP','AUD']) DropdownMenuItem(value: code, child: Text(code))],
            onChanged: (v) => update(() { nextCurrency = v == '*' ? null : v; })),
          if (section == 'activity') DropdownButtonFormField<String>(key: ValueKey('method:$nextMethod'), initialValue: nextMethod ?? '*',
            decoration: const InputDecoration(labelText: '联系渠道（只影响联系指标）'), items: [const DropdownMenuItem(value: '*', child: Text('全部联系渠道')),
              for (final name in contactMethods) DropdownMenuItem(value: name, child: Text(name))],
            onChanged: (v) => update(() { nextMethod = v == '*' ? null : v; })),
          if (section == 'purchases') DropdownButtonFormField<String>(key: ValueKey('product:$nextProduct'), initialValue: nextProduct ?? '*',
            decoration: const InputDecoration(labelText: '商品当前分类（含下级）'), items: [const DropdownMenuItem(value: '*', child: Text('全部商品及未关联记录')),
              for (final c in productCategories) DropdownMenuItem(value: c.id, child: Text(c.text('name')))],
            onChanged: (v) => update(() { nextProduct = v == '*' ? null : v; })),
          const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: Text('按客户当前归属过滤所有报表；购买记录业务类别和商品分类可从购买分组继续查看。')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('应用')),
          TextButton(onPressed: () { update(() { nextCountry = null; nextType = null; nextCategory = null; nextRegion = null; nextName = ''; nextCurrency = null; nextMethod = null; nextProduct = null; }); }, child: const Text('清除筛选')),
        ]))))));
    if (applied == true && mounted) {
      setState(() { country = nextCountry; partyType = nextType; category = nextCategory; regionId = nextRegion; regionName = nextName;
        currency = nextCurrency; method = nextMethod; productCategory = nextProduct; });
      reload();
    }
  }
  void drill(CrmReport data, ReportMetric metric) => openPage(context, ReportRecordsPage(
    controller: widget.controller, scope: metric.scopeOverride ?? data.scope, metric: metric, onTasks: widget.onTasks));
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('统计'), actions: [
    IconButton(tooltip: '统计口径', onPressed: () => openPage(context, const InfoPage(title: '统计口径与数据范围', body: reportExplanation)), icon: const Icon(Icons.info_outline)),
    IconButton(tooltip: '刷新统计', onPressed: reload, icon: const Icon(Icons.refresh)),
  ]), body: Column(children: [
    SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), child: Row(children: [
      for (final e in reportSections.entries) Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(
        label: Text(e.value), selected: section == e.key, onSelected: (_) => openSection(e.key))),
    ])),
    Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Row(children: [
      Expanded(child: DropdownButton<String>(isExpanded: true, value: period, items: [
        for (final e in const {'today':'今日','week':'本周','month':'本月','lastMonth':'上月','quarter':'本季度','year':'今年','custom':'自定义日期'}.entries)
          DropdownMenuItem(value: e.key, child: Text(e.value)),
      ], onChanged: (v) { if (v != null) choosePeriod(v); })),
      TextButton.icon(onPressed: filters, icon: const Icon(Icons.filter_alt_outlined), label: Text('筛选${hasFilters ? ' · 已生效' : ''}')),
    ])),
    Expanded(child: FutureBuilder<CrmReport>(future: report, builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
      if (snapshot.hasError || !snapshot.hasData) return EmptyState('统计读取失败', action: TextButton(onPressed: reload, child: const Text('重试')));
      final data = snapshot.data!;
      return RefreshIndicator(onRefresh: () async { reload(); try { await report; } catch (_) {} }, child: ListView(
        key: PageStorageKey('statistics-$section'), physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 8, 16, AppBottomNavigation.contentBottomPadding(context)), children: [
        Text('${timeLabel(data.scope.start)} 至 ${timeLabel(data.scope.cutoff)}'),
        Text('设备本地日历 · ${data.scope.now.timeZoneName} · UTC${data.scope.now.timeZoneOffset.isNegative ? '' : '+'}${data.scope.now.timeZoneOffset.inMinutes / 60}'),
        if (country != null || partyType != null || category != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text([
          if (country != null) countryLabel(country!), if (regionName.isNotEmpty) regionName,
          if (partyType != null) partyTypes[partyType] ?? partyType!,
          if (category != null) '客户类别：${categories.where((c) => c.id == category).map((c) => c.text('name')).join()}',
        ].join(' · '))),
        const SizedBox(height: 12),
        if (section == 'deals' && currency != null) Text('商机币种：$currency'),
        if (section == 'activity' && method != null) Text('联系渠道：$method；不影响任务指标'),
        if (section == 'purchases' && productCategory != null) Text('商品分类：${productCategories.where((c) => c.id == productCategory).map((c) => c.text('name')).join()}（含下级）'),
        ReportMetricCards(metrics: data.metrics, onTap: (m) => drill(data, m)),
        if (section == 'overview') DropdownButton<String>(value: trend, isExpanded: true,
          items: [for (final e in const {'contacts':'联系客户趋势','fresh':'新增客户趋势','interactions':'联系次数趋势','deals':'新增商机趋势'}.entries)
            DropdownMenuItem(value: e.key, child: Text(e.value))], onChanged: (v) { if (v != null) { trend = v; reload(); } }),
        if (section == 'deals') ListTile(leading: const Icon(Icons.trending_up), title: const Text('按预计成交月份查看销售预测'),
          subtitle: const Text('按币种独立；预计日期不是实际赢单日期'), trailing: const Icon(Icons.chevron_right),
          onTap: () => openPage(context, ForecastPage(controller: widget.controller, reportScope: data.scope))),
        if (section == 'purchases') const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('按购买日期、已确认记录计数。首次/再次及多购买日期依据客户全部已确认购买历史，并非某商品首次购买。金额和数量仍为原文，不汇总；不是订单或收款报表。')),
        for (final group in data.groups) ReportGroupCard(group: group,
          onTap: (m) => drill(data, m),
          onAll: () => openPage(context, ReportGroupPage(controller: widget.controller, scope: data.scope,
            group: group, onTasks: widget.onTasks))),
        if (section == 'overview') Section('分类报表', children: [for (final e in reportSections.entries.where((e) => e.key != 'overview'))
          ListTile(title: Text('${e.value}分析'), trailing: const Icon(Icons.chevron_right), onTap: () => openSection(e.key))]),
        TextButton.icon(icon: const Icon(Icons.copy), label: const Text('复制当前统计摘要'), onPressed: () async {
          await Clipboard.setData(ClipboardData(text: '${reportSections[section]}\n${timeLabel(data.scope.start)} 至 ${timeLabel(data.scope.cutoff)}\n'
            '设备本地时区 ${data.scope.now.timeZoneName} · 生成 ${timeLabel(data.scope.now)}\n筛选：${filterDescription(data.scope).isEmpty ? '全部' : filterDescription(data.scope)}\n'
            '${data.metrics.map((m) => '${m.title}：${m.label}${m.denominator == null ? '' : '（${m.value}/${m.denominator}）'} ${m.note}').join('\n')}\n按当前可见资料统计，金额不跨币种。'));
          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制统计摘要')));
        }),
        const Text('按当前可见资料统计，回收站资料不计入；编辑、归档和恢复后重算。历史漏斗和实际成交周期需补充历史后提供。'),
      ]));
    })),
  ]));
}

class ReportMetricCards extends StatelessWidget {
  const ReportMetricCards({super.key, required this.metrics, required this.onTap});
  final List<ReportMetric> metrics;
  final ValueChanged<ReportMetric> onTap;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
    final columns = constraints.maxWidth >= 600 ? 3 : MediaQuery.textScalerOf(context).scale(1) > 1.3 ? 1 : 2;
    final width = (constraints.maxWidth - (columns - 1) * 8) / columns;
    return Wrap(spacing: 8, runSpacing: 8, children: [for (final m in metrics)
      SizedBox(width: width, child: Card(margin: EdgeInsets.zero, child: InkWell(
        borderRadius: BorderRadius.circular(12), onTap: () => onTap(m), child: Padding(padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(m.title), const SizedBox(height: 6), Text(m.label, style: Theme.of(context).textTheme.headlineSmall),
            if (m.denominator != null) Text('${m.value} / ${m.denominator}'),
            if (m.note.isNotEmpty) Text(m.note, style: Theme.of(context).textTheme.bodySmall),
          ]))))),
    ]);
  });
}

class ReportGroupCard extends StatelessWidget {
  const ReportGroupCard({super.key, required this.group, required this.onTap, required this.onAll});
  final ReportGroup group;
  final ValueChanged<ReportMetric> onTap;
  final VoidCallback onAll;
  @override
  Widget build(BuildContext context) {
    final max = group.items.fold<int>(0, (value, item) => item.value > value ? item.value : value);
    final preview = group.trend && group.items.length > 10 ? group.items.skip(group.items.length - 10) : group.items.take(10);
    final rest = group.trend ? group.items.take(group.items.length > 10 ? group.items.length - 10 : 0) : group.items.skip(10);
    return Section(group.title, action: group.items.length > 10 ? TextButton(onPressed: onAll, child: Text('全部${group.items.length}组')) : null,
      children: [
        if (group.note.isNotEmpty) Padding(padding: const EdgeInsets.all(12), child: Text(group.note)),
        if (group.items.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('暂无对应记录')),
        if (group.trend && group.items.length > 10) const Padding(padding: EdgeInsets.all(12), child: Text('预览最近10期，完整趋势可查看全部分组。')),
        for (final m in preview) ListTile(title: Text(m.title),
          subtitle: group.trend || m.display == null ? Padding(padding: const EdgeInsets.only(top: 6), child:
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              LinearProgressIndicator(value: max == 0 ? 0 : m.value / max, minHeight: 5),
              if (m.note.isNotEmpty) Text(m.note),
            ])) : Text('${m.value} 笔 · ${m.note}'),
          trailing: Text(m.label), onTap: () => onTap(m)),
        if (group.items.length > 10) ListTile(title: Text('其余${group.items.length - 10}组 · 查看完整数据'),
          subtitle: Text(group.additive ? '其余合计 ${rest.fold<int>(0, (n, m) => n + m.value)}'
            : '客户去重数不能将不同分组直接相加'), trailing: const Icon(Icons.chevron_right), onTap: onAll),
      ]);
  }
}

class ReportGroupPage extends StatelessWidget {
  const ReportGroupPage({super.key, required this.controller, required this.scope, required this.group, this.onTasks});
  final AppController controller;
  final ReportScope scope;
  final ReportGroup group;
  final OpenReportTasks? onTasks;
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(group.title)), body: ListView.builder(
    itemCount: group.items.length + 1, itemBuilder: (context, index) => index == 0
      ? Padding(padding: const EdgeInsets.all(16), child: Text('${group.note}\n${timeLabel(scope.start)} 至 ${timeLabel(scope.cutoff)}'))
      : ListTile(title: Text(group.items[index - 1].title), trailing: Text(group.items[index - 1].label),
        onTap: () => openPage(context, ReportRecordsPage(controller: controller, scope: group.items[index - 1].scopeOverride ?? scope, metric: group.items[index - 1], onTasks: onTasks)))));
}

class ReportRecordsPage extends StatefulWidget {
  const ReportRecordsPage({super.key, required this.controller, required this.scope, required this.metric, this.onTasks});
  final AppController controller;
  final ReportScope scope;
  final ReportMetric metric;
  final OpenReportTasks? onTasks;
  @override
  State<ReportRecordsPage> createState() => _ReportRecordsPageState();
}
class _ReportRecordsPageState extends State<ReportRecordsPage> {
  bool denominator = false;
  ReportQuery get query => denominator ? widget.metric.denominatorQuery! : widget.metric.query;
  Future<void> openRecord(CrmRecord row) async {
    if (query.customers || query.kind == 'customers') {
      await openPage(context, CustomerDetailPage(controller: widget.controller, customerId: row.id));
    } else if (query.kind == 'opportunities') {
      await openPage(context, OpportunityEditor(controller: widget.controller, customerId: row.text('customer_id'), opportunity: row));
    } else if (query.kind == 'purchases') {
      await openPage(context, PurchaseEditor(controller: widget.controller, customerId: row.text('customer_id'), purchase: row));
    } else {
      await openPage(context, Scaffold(appBar: AppBar(title: Text(query.kind == 'changes' ? '改期记录' : '实际联系')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          ValueLine('客户', row.text('customer_name')),
          if (query.kind == 'interactions') ...[
            ValueLine('实际时间', displayTime(row.values['occurred_at'])), ValueLine('方式', row.text('method')), ValueLine('内容', row.text('content')),
          ] else ...[
            ValueLine('改期时间', displayTime(row.values['changed_at'])), ValueLine('原计划', displayTime(row.values['old_planned_at'])),
            ValueLine('新计划', displayTime(row.values['new_planned_at'])), ValueLine('原因', row.text('reason')),
          ],
          TextButton(onPressed: () => openPage(context, CustomerDetailPage(controller: widget.controller, customerId: row.text('customer_id'))), child: const Text('查看客户档案')),
        ])));
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(widget.metric.title)), body: Column(children: [
    Padding(padding: const EdgeInsets.all(16), child: Text('${widget.metric.label}${widget.metric.denominator == null ? '' : '（${widget.metric.value}/${widget.metric.denominator}）'}\n'
      '${widget.metric.note}\n${timeLabel(widget.scope.start)} 至 ${timeLabel(widget.scope.cutoff)}\n按生成时的范围及筛选匹配；记录变动后返回刷新统计。')),
    if (widget.metric.denominatorQuery != null) SegmentedButton<bool>(segments: const [
      ButtonSegment(value: false, label: Text('分子明细')), ButtonSegment(value: true, label: Text('分母明细')),
    ], selected: {denominator}, onSelectionChanged: (v) => setState(() => denominator = v.first)),
    Wrap(children: [
      TextButton.icon(onPressed: () => openPage(context, ReportRegionsPage(controller: widget.controller, scope: widget.scope,
        query: query, onTasks: widget.onTasks)), icon: const Icon(Icons.public), label: const Text('按地区细分')),
      if (query.kind == 'tasks' && !query.customers) TextButton.icon(onPressed: () {
        final callback = widget.onTasks;
        if (callback != null) {
          Navigator.of(context).popUntil((route) => route.isFirst);
          callback(widget.scope, query, widget.metric.title);
        } else {
          openPage(context, TasksPage(controller: widget.controller, reportScope: widget.scope, reportQuery: query));
        }
      }, icon: const Icon(Icons.task_alt), label: const Text('在工作台处理匹配任务')),
    ]),
    Expanded(child: SalesRecords(key: ValueKey(denominator), controller: widget.controller,
      load: (offset) => widget.controller.db.reportRecords(widget.scope, query, offset: offset),
      builder: (row) => Card(child: ListTile(
        title: query.customers || query.kind == 'customers' ? CustomerIdentity(customer: row)
          : Text(row.text('title', row.text('item_name', row.text('customer_name')))),
        subtitle: Text(query.customers || query.kind == 'customers' ? customerLocality(row)
          : '${row.text('customer_name')}\n${switch(query.kind) {
            'interactions' => '${displayTime(row.values['occurred_at'])} · ${row.text('method')}',
            'tasks' => '${displayTime(row.values['planned_at'])} · ${taskStates[row.text('status')] ?? ''}',
            'changes' => '${displayTime(row.values['changed_at'])} · ${row.text('reason')}',
            'purchases' => '${row.text('purchased_on')} · ${purchaseStates[row.text('status')] ?? ''}',
            _ => '${dealStages[row.text('stage')] ?? ''} · ${row.text('currency_code')} ${salesAmount(row.integer('amount_minor'))}',
          }}'), trailing: const Icon(Icons.chevron_right),
        onTap: query.kind == 'tasks' && !query.customers ? () => openPage(context,
          CustomerDetailPage(controller: widget.controller, customerId: row.text('customer_id'))) : () => openRecord(row))))),
  ]));
}

class ReportRegionsPage extends StatefulWidget {
  const ReportRegionsPage({super.key, required this.controller, required this.scope, required this.query,
    this.depth = 0, this.path = '', this.onTasks});
  final AppController controller;
  final ReportScope scope;
  final ReportQuery query;
  final int depth;
  final String path;
  final OpenReportTasks? onTasks;
  @override
  State<ReportRegionsPage> createState() => _ReportRegionsPageState();
}
class _ReportRegionsPageState extends State<ReportRegionsPage> {
  late Future<ReportGroup> report;
  @override
  void initState() { super.initState(); report = load(); widget.controller.addListener(refresh); }
  Future<ReportGroup> load() => widget.controller.db.reportRegions(widget.scope, widget.query, widget.depth);
  void refresh() { if (mounted) setState(() => report = load()); }
  @override
  void dispose() { widget.controller.removeListener(refresh); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(widget.path.isEmpty ? '地区分析' : widget.path)),
    body: FutureBuilder<ReportGroup>(future: report, builder: (context, snapshot) {
      if (snapshot.hasError) return EmptyState('地区统计读取失败', action: TextButton(onPressed: refresh, child: const Text('重试')));
      if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
      return ListView(children: [
        const Padding(padding: EdgeInsets.all(16), child: Text('按客户当前归属原文逐层分析；下级未填写或无需下级时可直接查看记录。')),
        for (final item in snapshot.data!.items) ListTile(title: Text(item.title), subtitle: Text('${item.value}'),
          onTap: () => openPage(context, ReportRecordsPage(controller: widget.controller, scope: widget.scope, metric: item, onTasks: widget.onTasks)),
          trailing: widget.depth >= 3 ? null : TextButton(onPressed: () => openPage(context, ReportRegionsPage(
            controller: widget.controller, scope: widget.scope, query: item.query, depth: widget.depth + 1,
            path: item.title, onTasks: widget.onTasks)), child: const Text('下级'))),
        if (snapshot.data!.items.isEmpty) const EmptyState('该范围暂无记录'),
      ]);
    }));
}

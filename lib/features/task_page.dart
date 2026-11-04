import 'dart:async';

import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/models.dart';
import '../core/database.dart';
import '../ui/common.dart';
import '../ui/customer_identity.dart';
import '../ui/glass_bottom_navigation.dart';
import 'customer_pages.dart';
import 'editors.dart';
import 'sales_pages.dart';

class TasksPage extends StatefulWidget {
  const TasksPage({super.key, required this.controller, this.embedded = false,
    this.initialFilter = 'today', this.reportScope, this.reportQuery, this.active = true});
  final AppController controller;
  final bool embedded;
  final String initialFilter;
  final ReportScope? reportScope;
  final ReportQuery? reportQuery;
  final bool active;
  @override
  State<TasksPage> createState() => _TasksPageState();
}

class _TasksPageState extends State<TasksPage> {
  late String filter = widget.initialFilter;
  final search = TextEditingController();
  Timer? debounce;
  Timer? clock;
  bool more = false;
  List<CrmRecord> records = [];
  bool loading = true;
  String? error;
  int request = 0;
  @override
  void initState() {
    super.initState(); widget.controller.addListener(load); load();
    clock = Timer.periodic(const Duration(minutes: 1), (_) { if (widget.active) load(); });
  }
  @override
  void didUpdateWidget(covariant TasksPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reportQuery != widget.reportQuery || oldWidget.initialFilter != widget.initialFilter) {
      filter = widget.initialFilter; search.clear(); load();
    } else if (widget.active && !oldWidget.active) {
      load();
    }
  }
  @override
  void dispose() { clock?.cancel(); debounce?.cancel(); search.dispose(); request++; widget.controller.removeListener(load); super.dispose(); }
  Future<void> load({bool append = false}) async {
    final current = ++request;
    if (mounted) setState(() { loading = true; error = null; });
    try {
      final list = widget.reportQuery != null
        ? await widget.controller.db.reportRecords(widget.reportScope!, widget.reportQuery!, offset: append ? records.length : 0)
        : await widget.controller.db.tasks(state: filter == 'completed' ? 'completed' : filter == 'canceled' ? 'canceled' : 'pending', window: filter, query: search.text, offset: append ? records.length : 0, limit: 101);
      if (mounted && current == request) setState(() { records = [if (append) ...records, ...list.take(100)]; more = list.length > 100; loading = false; });
    } catch (_) { if (mounted && current == request) setState(() { loading = false; error = '待办读取失败'; }); }
  }
  @override
  Widget build(BuildContext context) {
    final list = records;
    final body = Column(children: [
      Row(children: [Expanded(child: Text(widget.reportQuery == null ? '全部任务' : '统计匹配任务')),
        TextButton.icon(onPressed: () => createTask(context, widget.controller), icon: const Icon(Icons.add), label: const Text('安排跟进')),
        IconButton(tooltip: '刷新任务', onPressed: load, icon: const Icon(Icons.refresh))]),
      if (widget.reportQuery == null) ...[
      Padding(padding: const EdgeInsets.all(16), child: TextField(controller: search,
        decoration: const InputDecoration(labelText: '任务、客户或联系人', prefixIcon: Icon(Icons.search)),
        onChanged: (_) { debounce?.cancel(); debounce = Timer(const Duration(milliseconds: 250), () => load()); })),
      SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [for (final entry in {'today':'今日','overdue':'逾期','future':'未来7天',
          'all':'全部待办','completed':'已完成','canceled':'已取消'}.entries)
          Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text(entry.value),
            selected: filter == entry.key, onSelected: (_) { setState(() => filter = entry.key); load(); }))])),
      if (filter == 'future') const Text('从明天开始的7个本地日历日'),
      ],
      if (loading) const LinearProgressIndicator(),
      Expanded(child: error != null ? EmptyState(error!, action: TextButton(onPressed: load, child: const Text('重试')))
        : RefreshIndicator(onRefresh: load, child: ListView(
          padding: EdgeInsets.fromLTRB(16, 16, 16, AppBottomNavigation.contentBottomPadding(context)),
          physics: const AlwaysScrollableScrollPhysics(), children: [
            if (list.isEmpty) EmptyState(loading ? '正在读取' : '暂无对应跟进任务',
              icon: Icons.event_available_outlined),
            for (var index = 0; index < list.length; index++) ...[
            if (index == 0 || taskDateGroup(list[index]) != taskDateGroup(list[index - 1]))
              Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text(taskDateGroup(list[index]), style: Theme.of(context).textTheme.titleSmall)),
            taskTile(list[index]),
            ],
            if (more) TextButton(onPressed: loading ? null : () => load(append: true), child: const Text('加载更多任务')),
          ]))),
    ]);
    return widget.embedded ? body : Scaffold(appBar: AppBar(title: const Text('跟进任务')), body: body);
  }
  Widget taskTile(CrmRecord task) => Card(child: ListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              leading: Icon(task.text('status') == 'completed' ? Icons.check_circle_outline : Icons.event_note_outlined),
              title: Text(task.text('title')), subtitle: Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text(task.text('customer_name')),CustomerCountryBadge(code:task.text('customer_country_code')),
                if(task.text('contact_name').isNotEmpty)Text('联系人：${task.text('contact_name')}'),
                Text(displayTime(task.values['planned_at'])),
              ]),
              onTap: () => openPage(context, CustomerDetailPage(controller: widget.controller, customerId: task.text('customer_id'))),
              trailing: task.text('status') == 'pending' ? Row(mainAxisSize: MainAxisSize.min, children: [
                TextButton(onPressed: () => taskAction(task, 'complete'), child: const Text('完成')),
                PopupMenuButton<String>(tooltip: '任务操作',
                onSelected: (action) => taskAction(task, action), itemBuilder: (_) => const [
                  PopupMenuItem(value: 'reschedule', child: Text('调整时间')),
                  PopupMenuItem(value: 'cancel', child: Text('取消任务')),
                  PopupMenuItem(value: 'history', child: Text('查看改期历史')),
                ])]) : TextButton(onPressed: () => taskAction(task, 'history'), child: Text('${taskStates[task.text('status')] ?? ''} · 历史'))));
  Future<void> taskAction(CrmRecord task, String action) async {
    if (action == 'history') {
      await openPage(context, TaskHistoryPage(controller: widget.controller, task: task));
    } else if (action == 'complete') {
      await openPage(context, InteractionEditor(controller: widget.controller,
        customerId: task.text('customer_id'), task: task));
    } else if (action == 'reschedule') {
      final date = await selectDateTime(context, initial: DateTime.parse(task.text('planned_at')).toLocal());
      if (date == null || !mounted) return;
      final reason = await salesTextDialog(context, '调整跟进时间', '改期原因（必填）');
      if (reason == null || !mounted) return;
      if (await performAction(context, () => widget.controller.db.rescheduleTask(task, date, reason)) && mounted) widget.controller.changed();
    } else if (action == 'cancel') {
      if (!await confirmAction(context, '取消跟进？', '任务将保留为已取消，不会生成实际联系记录。', confirm: '取消任务') || !mounted) return;
      if (await performAction(context, () => widget.controller.db.cancelTask(task)) && mounted) widget.controller.changed();
    }
  }
}

String taskDateGroup(CrmRecord task) {
  if (task.text('status') != 'pending') return taskStates[task.text('status')] ?? '处理历史';
  final date = DateTime.tryParse(task.text('planned_at'))?.toLocal();
  if (date == null) return '时间待完善';
  final now = DateTime.now();
  if (date.isBefore(now)) return '逾期';
  return dateLabel(date) == dateLabel(now) ? '今日待处理' : dateLabel(date);
}

Future<void> createTask(BuildContext context, AppController controller) async {
  final id = await Navigator.of(context).push<String>(MaterialPageRoute(
    builder: (_) => SalesCustomerPicker(controller: controller)));
  if (id != null && context.mounted) await openPage(context, TaskEditor(controller: controller, customerId: id));
}

class TaskHistoryPage extends StatelessWidget {
  const TaskHistoryPage({super.key, required this.controller, required this.task});
  final AppController controller;
  final CrmRecord task;
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('任务改期历史')),
    body: SalesRecords(controller: controller,
      load: (offset) => controller.db.taskChanges(task.id, offset: offset),
      header: Padding(padding: const EdgeInsets.only(bottom: 16), child: Text(task.text('title'))),
      builder: (h) => Card(child: Column(children: [
        ValueLine('变更时间', displayTime(h.values['changed_at'])),
        ValueLine('原计划', displayTime(h.values['old_planned_at'])),
        ValueLine('新计划', displayTime(h.values['new_planned_at'])),
        ValueLine('改期原因', h.text('reason').isEmpty ? '历史记录未填写' : h.text('reason')),
      ]))));
}

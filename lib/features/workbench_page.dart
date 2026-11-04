import 'dart:async';

import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/database.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass_bottom_navigation.dart';
import 'customer_pages.dart';
import 'editors.dart';
import 'product_pages.dart';
import 'sales_pages.dart';
import 'statistics_center.dart';
import 'task_page.dart';

const _green = Color(0xff247763);
const _deepGreen = Color(0xff1d5f50);
const _sage = Color(0xffe8f1eb);
const _amber = Color(0xffc18043);

class WorkbenchPage extends StatefulWidget {
  const WorkbenchPage({
    super.key,
    required this.controller,
    required this.onStatistics,
    this.active = true,
  });
  final AppController controller;
  final ValueChanged<String> onStatistics;
  final bool active;

  @override
  State<WorkbenchPage> createState() => WorkbenchPageState();
}

class WorkbenchPageState extends State<WorkbenchPage> {
  bool tasks = false;
  String filter = 'today', reportTitle = '';
  ReportScope? reportScope;
  ReportQuery? reportQuery;
  late Future<CrmReport> report;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    reload();
    widget.controller.addListener(reload);
    timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (widget.active) reload();
    });
  }

  @override
  void didUpdateWidget(covariant WorkbenchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) reload();
  }

  @override
  void dispose() {
    timer?.cancel();
    widget.controller.removeListener(reload);
    super.dispose();
  }

  void reload() {
    if (mounted)
      setState(() => report = widget.controller.db.workbenchReport());
  }

  void openTasks({
    String window = 'all',
    ReportScope? scope,
    ReportQuery? query,
    String title = '',
  }) {
    setState(() {
      tasks = true;
      filter = window;
      reportScope = scope;
      reportQuery = query;
      reportTitle = title;
    });
  }

  Future<void> customerAction(String action) async {
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => SalesCustomerPicker(controller: widget.controller),
      ),
    );
    if (id == null || !mounted) return;
    await openPage(
      context,
      action == 'contact'
          ? InteractionEditor(controller: widget.controller, customerId: id)
          : OpportunityEditor(controller: widget.controller, customerId: id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final background = dark ? const Color(0xff101713) : const Color(0xfff5f7f4);
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        backgroundColor: background,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 16,
        title: const _Brand(),
        actions: [
          IconButton(
            tooltip: '全局搜索',
            onPressed: () => openPage(
              context,
              GlobalSearchPage(controller: widget.controller),
            ),
            icon: const Icon(Icons.search_rounded),
          ),
          IconButton(
            tooltip: '刷新工作台',
            onPressed: reload,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          _ViewSwitcher(
            tasks: tasks,
            onChanged: (value) => setState(() => tasks = value),
          ),
          if (reportQuery != null && tasks)
            _FilterBanner(
              title: reportTitle,
              scope: reportScope!,
              onBack: () => widget.onStatistics(''),
              onClear: () => setState(() {
                reportQuery = null;
                reportScope = null;
                filter = 'all';
              }),
            ),
          Expanded(
            child: IndexedStack(
              index: tasks ? 1 : 0,
              children: [
                FutureBuilder<CrmReport>(
                  future: report,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(
                        child: CircularProgressIndicator(color: _green),
                      );
                    }
                    if (snapshot.hasError || !snapshot.hasData) {
                      return EmptyState(
                        '工作台读取失败',
                        action: TextButton(
                          onPressed: reload,
                          child: const Text('重试'),
                        ),
                      );
                    }
                    return _TodayView(
                      controller: widget.controller,
                      data: snapshot.data!,
                      onReload: reload,
                      onOpenTasks: (window) => openTasks(window: window),
                      onCustomerAction: customerAction,
                      onStatistics: widget.onStatistics,
                    );
                  },
                ),
                TasksPage(
                  controller: widget.controller,
                  embedded: true,
                  active: widget.active && tasks,
                  initialFilter: filter,
                  reportScope: reportScope,
                  reportQuery: reportQuery,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand();
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _green,
          borderRadius: BorderRadius.circular(11),
        ),
        child: const Text(
          '一',
          style: TextStyle(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      const SizedBox(width: 10),
      const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '客户工作台',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          Text(
            'LOCAL CRM',
            style: TextStyle(
              color: _green,
              fontSize: 9,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.4,
            ),
          ),
        ],
      ),
    ],
  );
}

class _ViewSwitcher extends StatelessWidget {
  const _ViewSwitcher({required this.tasks, required this.onChanged});
  final bool tasks;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
    child: Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: _green.withValues(alpha: .12)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _SwitchButton(
              label: '今日工作台',
              icon: Icons.grid_view_rounded,
              selected: !tasks,
              onTap: () => onChanged(false),
            ),
          ),
          Expanded(
            child: _SwitchButton(
              label: '全部任务',
              icon: Icons.checklist_rounded,
              selected: tasks,
              onTap: () => onChanged(true),
            ),
          ),
        ],
      ),
    ),
  );
}

class _SwitchButton extends StatelessWidget {
  const _SwitchButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? _green : Colors.transparent,
    borderRadius: BorderRadius.circular(10),
    child: InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: selected ? Colors.white : null),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                color: selected ? Colors.white : null,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _FilterBanner extends StatelessWidget {
  const _FilterBanner({
    required this.title,
    required this.scope,
    required this.onBack,
    required this.onClear,
  });
  final String title;
  final ReportScope scope;
  final VoidCallback onBack, onClear;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
    padding: const EdgeInsets.all(8),
    decoration: BoxDecoration(
      color: _sage,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [
        IconButton(
          tooltip: '返回原统计页',
          onPressed: onBack,
          icon: const Icon(Icons.arrow_back_rounded, color: _green),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '统计条件：$title',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(
                '${timeLabel(scope.start)} 至 ${timeLabel(scope.cutoff)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        TextButton(onPressed: onClear, child: const Text('清除')),
      ],
    ),
  );
}

class _TodayView extends StatelessWidget {
  const _TodayView({
    required this.controller,
    required this.data,
    required this.onReload,
    required this.onOpenTasks,
    required this.onCustomerAction,
    required this.onStatistics,
  });
  final AppController controller;
  final CrmReport data;
  final VoidCallback onReload;
  final ValueChanged<String> onOpenTasks;
  final ValueChanged<String> onCustomerAction, onStatistics;

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    color: _green,
    onRefresh: () async => onReload(),
    child: ListView(
      key: const PageStorageKey('workbench-today'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        16,
        4,
        16,
        AppBottomNavigation.contentBottomPadding(context),
      ),
      children: [
        _Hero(
          date: data.scope.now,
          onAdd: () =>
              openPage(context, CustomerEditor(controller: controller)),
        ),
        const SizedBox(height: 18),
        _MetricGrid(
          metrics: data.metrics,
          onTap: (m) => onOpenTasks(m.title == '今日待办' ? 'today' : 'overdue'),
        ),
        const SizedBox(height: 22),
        _Heading(
          eyebrow: 'TODAY',
          title: '优先处理',
          action: '查看全部',
          onAction: () => onOpenTasks('all'),
        ),
        const SizedBox(height: 10),
        _PriorityPanel(controller: controller, tasks: data.priorities),
        if (data.groups.isNotEmpty) ...[
          const SizedBox(height: 22),
          _Heading(
            eyebrow: 'HEALTH',
            title: '跟进健康',
            action: '经营分析',
            onAction: () => onStatistics('overview'),
          ),
          const SizedBox(height: 10),
          _HealthPanel(
            group: data.groups.first,
            onTap: (m) => openPage(
              context,
              ReportRecordsPage(
                controller: controller,
                scope: data.scope,
                metric: m,
              ),
            ),
          ),
        ],
        const SizedBox(height: 22),
        const _Heading(eyebrow: 'CUSTOMERS', title: '优先关注客户'),
        const SizedBox(height: 10),
        _AttentionPanel(controller: controller, customers: data.attention),
        const SizedBox(height: 22),
        const _Heading(eyebrow: 'QUICK ACTIONS', title: '快捷操作'),
        const SizedBox(height: 10),
        _QuickActions(
          onNew: () =>
              openPage(context, CustomerEditor(controller: controller)),
          onContact: () => onCustomerAction('contact'),
          onTask: () => createTask(context, controller),
          onDeal: () => onCustomerAction('deal'),
        ),
        const SizedBox(height: 22),
        _Resources(
          onProducts: () =>
              openPage(context, ProductsPage(controller: controller)),
          onSegments: () =>
              openPage(context, SegmentsPage(controller: controller)),
          onStatistics: () => onStatistics('overview'),
        ),
      ],
    ),
  );
}

class _Hero extends StatelessWidget {
  const _Hero({required this.date, required this.onAdd});
  final DateTime date;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final weekday = const ['一', '二', '三', '四', '五', '六', '日'][date.weekday - 1];
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 20, 16, 20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [_deepGreen, _green],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: _green.withValues(alpha: .18),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${date.month}月${date.day}日 · 星期$weekday',
                  style: const TextStyle(
                    color: Color(0xffc7dfd3),
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  '每一位客户，\n都值得用心。',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 23,
                    height: 1.3,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  '先处理到期事项，再安排下一次跟进。',
                  style: TextStyle(color: Color(0xffc7dfd3), fontSize: 11),
                ),
              ],
            ),
          ),
          FilledButton.tonalIcon(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: _deepGreen,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
            onPressed: onAdd,
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text('新客户'),
          ),
        ],
      ),
    );
  }
}

class _MetricGrid extends StatelessWidget {
  const _MetricGrid({required this.metrics, required this.onTap});
  final List<ReportMetric> metrics;
  final ValueChanged<ReportMetric> onTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final single =
          constraints.maxWidth < 330 ||
          MediaQuery.textScalerOf(context).scale(1) > 1.3;
      final width = single
          ? constraints.maxWidth
          : (constraints.maxWidth - 10) / 2;
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final metric in metrics)
            SizedBox(
              width: width,
              child: _MetricCard(metric: metric, onTap: () => onTap(metric)),
            ),
        ],
      );
    },
  );
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.metric, required this.onTap});
  final ReportMetric metric;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final warning = metric.title.contains('逾期');
    final color = warning ? _amber : _green;
    return Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: color.withValues(alpha: .16)),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .11),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  warning ? Icons.schedule_rounded : Icons.today_rounded,
                  color: color,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      metric.title,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    Text(
                      metric.label,
                      style: TextStyle(
                        color: color,
                        fontSize: 26,
                        height: 1.1,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: color.withValues(alpha: .55),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({
    required this.eyebrow,
    required this.title,
    this.action,
    this.onAction,
  });
  final String eyebrow, title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              eyebrow,
              style: const TextStyle(
                color: _green,
                fontSize: 9,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.5,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
      if (action != null)
        TextButton(
          onPressed: onAction,
          style: TextButton.styleFrom(foregroundColor: _green),
          child: Text(action!),
        ),
    ],
  );
}

class _PriorityPanel extends StatelessWidget {
  const _PriorityPanel({required this.controller, required this.tasks});
  final AppController controller;
  final List<CrmRecord> tasks;

  @override
  Widget build(BuildContext context) => _Card(
    child: tasks.isEmpty
        ? const _Empty(
            icon: Icons.task_alt_rounded,
            title: '今天暂无待处理任务',
            message: '可以主动安排下一次客户跟进。',
          )
        : Column(
            children: [
              for (var i = 0; i < tasks.length; i++) ...[
                if (i > 0) const Divider(height: 1, indent: 68),
                _PriorityTask(
                  task: tasks[i],
                  onOpen: () => openPage(
                    context,
                    CustomerDetailPage(
                      controller: controller,
                      customerId: tasks[i].text('customer_id'),
                    ),
                  ),
                  onComplete: () => openPage(
                    context,
                    InteractionEditor(
                      controller: controller,
                      customerId: tasks[i].text('customer_id'),
                      task: tasks[i],
                    ),
                  ),
                ),
              ],
            ],
          ),
  );
}

class _PriorityTask extends StatelessWidget {
  const _PriorityTask({
    required this.task,
    required this.onOpen,
    required this.onComplete,
  });
  final CrmRecord task;
  final VoidCallback onOpen, onComplete;

  @override
  Widget build(BuildContext context) {
    final overdue = taskDateGroup(task).contains('逾期');
    final color = overdue ? _amber : _green;
    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: color.withValues(alpha: .11),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.phone_in_talk_rounded, color: color, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.text('title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${task.text('customer_name')} · ${displayTime(task.values['planned_at'])}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: onComplete,
              style: TextButton.styleFrom(foregroundColor: color),
              child: const Text('完成'),
            ),
          ],
        ),
      ),
    );
  }
}

class _HealthPanel extends StatelessWidget {
  const _HealthPanel({required this.group, required this.onTap});
  final ReportGroup group;
  final ValueChanged<ReportMetric> onTap;

  @override
  Widget build(BuildContext context) => _Card(
    padding: const EdgeInsets.all(10),
    child: group.items.isEmpty
        ? const _Empty(
            icon: Icons.favorite_outline_rounded,
            title: '暂无健康数据',
            message: '记录联系后，这里会形成跟进概览。',
          )
        : LayoutBuilder(
            builder: (context, constraints) {
              final count = group.items.length.clamp(1, 3).toInt();
              final width = (constraints.maxWidth - (count - 1) * 8) / count;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final metric in group.items.take(3))
                    SizedBox(
                      width: width,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => onTap(metric),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 12,
                          ),
                          child: Column(
                            children: [
                              Text(
                                metric.label,
                                style: const TextStyle(
                                  color: _green,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                metric.title,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
  );
}

class _AttentionPanel extends StatelessWidget {
  const _AttentionPanel({required this.controller, required this.customers});
  final AppController controller;
  final List<CrmRecord> customers;

  @override
  Widget build(BuildContext context) => _Card(
    child: customers.isEmpty
        ? const _Empty(
            icon: Icons.people_alt_outlined,
            title: '暂无长期未联系客户',
            message: '当前客户跟进节奏良好。',
          )
        : Column(
            children: [
              for (var i = 0; i < customers.length; i++) ...[
                if (i > 0) const Divider(height: 1, indent: 64),
                ListTile(
                  contentPadding: const EdgeInsets.fromLTRB(14, 5, 10, 5),
                  leading: CircleAvatar(
                    backgroundColor: _sage,
                    foregroundColor: _deepGreen,
                    child: Text(
                      customers[i].text('name').isEmpty
                          ? '客'
                          : customers[i].text('name').substring(0, 1),
                    ),
                  ),
                  title: Text(
                    customers[i].text('name'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '跟进周期 ${customers[i].integer('followup_days')} 天',
                  ),
                  onTap: () => openPage(
                    context,
                    CustomerDetailPage(
                      controller: controller,
                      customerId: customers[i].id,
                    ),
                  ),
                  trailing: TextButton(
                    onPressed: () => openPage(
                      context,
                      TaskEditor(
                        controller: controller,
                        customerId: customers[i].id,
                      ),
                    ),
                    child: const Text('安排'),
                  ),
                ),
              ],
            ],
          ),
  );
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({
    required this.onNew,
    required this.onContact,
    required this.onTask,
    required this.onDeal,
  });
  final VoidCallback onNew, onContact, onTask, onDeal;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth >= 560 ? 4 : 2;
      final width = (constraints.maxWidth - (columns - 1) * 10) / columns;
      final actions = [
        (Icons.person_add_alt_1_rounded, '新建客户', onNew),
        (Icons.note_add_outlined, '记录联系', onContact),
        (Icons.event_available_outlined, '安排跟进', onTask),
        (Icons.add_chart_rounded, '新建商机', onDeal),
      ];
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final action in actions)
            SizedBox(
              width: width,
              child: Material(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(15),
                child: InkWell(
                  borderRadius: BorderRadius.circular(15),
                  onTap: action.$3,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 16,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(15),
                      border: Border.all(color: _green.withValues(alpha: .12)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: _sage,
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(action.$1, color: _green, size: 20),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            action.$2,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _Resources extends StatelessWidget {
  const _Resources({
    required this.onProducts,
    required this.onSegments,
    required this.onStatistics,
  });
  final VoidCallback onProducts, onSegments, onStatistics;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: _sage,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: _green.withValues(alpha: .1)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '资料与分析',
          style: TextStyle(
            color: _deepGreen,
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          '从客户资料沉淀到经营判断，都在这里。',
          style: TextStyle(color: Color(0xff71866f), fontSize: 12),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _ResourceButton(
              icon: Icons.inventory_2_outlined,
              label: '商品资料',
              onTap: onProducts,
            ),
            _ResourceButton(
              icon: Icons.filter_alt_outlined,
              label: '客户分群',
              onTap: onSegments,
            ),
            _ResourceButton(
              icon: Icons.insights_outlined,
              label: '经营分析',
              onTap: onStatistics,
            ),
          ],
        ),
      ],
    ),
  );
}

class _ResourceButton extends StatelessWidget {
  const _ResourceButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: onTap,
    style: OutlinedButton.styleFrom(
      backgroundColor: Theme.of(context).colorScheme.surface,
      foregroundColor: _deepGreen,
      side: BorderSide(color: _green.withValues(alpha: .15)),
    ),
    icon: Icon(icon, size: 18),
    label: Text(label),
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.child, this.padding = EdgeInsets.zero});
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: _green.withValues(alpha: .11)),
    ),
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}

class _Empty extends StatelessWidget {
  const _Empty({
    required this.icon,
    required this.title,
    required this.message,
  });
  final IconData icon;
  final String title, message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: _sage,
            borderRadius: BorderRadius.circular(13),
          ),
          child: Icon(icon, color: _green),
        ),
        const SizedBox(width: 13),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 3),
              Text(message, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ],
    ),
  );
}

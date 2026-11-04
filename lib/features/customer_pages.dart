import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_controller.dart';
import '../core/models.dart';
import '../core/database.dart';
import '../core/countries.dart';
import '../ui/common.dart';
import '../ui/customer_identity.dart';
import '../ui/glass_bottom_navigation.dart';
import 'editors.dart';
import 'statistics_center.dart';
import 'region_pages.dart';
import 'sales_pages.dart';
import 'settings_page.dart' show ContactsDirectoryPage;

class CustomersPage extends StatefulWidget {
  const CustomersPage({super.key, required this.controller, this.onStatistics});
  final AppController controller;
  final ValueChanged<String>? onStatistics;
  @override
  State<CustomersPage> createState() => _CustomersPageState();
}
class _CustomersPageState extends State<CustomersPage> {
  bool contacts = false;
  Future<void> add() async {
    if (!contacts) { await openPage(context, CustomerEditor(controller: widget.controller)); return; }
    final id = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => SalesCustomerPicker(controller: widget.controller)));
    if (id != null && mounted) await openPage(context, ContactEditor(controller: widget.controller, customerId: id));
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('客户'), actions: [
    PopupMenuButton<String>(tooltip: '客户工具', onSelected: (value) {
      if (value == 'segments') { openPage(context, SegmentsPage(controller: widget.controller)); }
      else if (widget.onStatistics != null) { widget.onStatistics!('customers'); }
      else { openPage(context, StatisticsCenterPage(controller: widget.controller, initialSection: 'customers')); }
    }, itemBuilder: (_) => const [PopupMenuItem(value: 'segments', child: Text('客户分群与标签')),
      PopupMenuItem(value: 'statistics', child: Text('客户统计'))]),
    IconButton(tooltip: contacts ? '新增联系人' : '新建客户', onPressed: add, icon: const Icon(Icons.add)),
  ]), body: Column(children: [
    Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8), child: SegmentedButton<bool>(
      segments: const [ButtonSegment(value: false, label: Text('客户')), ButtonSegment(value: true, label: Text('联系人'))],
      selected: {contacts}, onSelectionChanged: (values) => setState(() => contacts = values.first))),
    Expanded(child: IndexedStack(index: contacts ? 1 : 0, children: [
      CustomerListPage(controller: widget.controller), ContactsDirectoryPage(controller: widget.controller, embedded: true),
    ])),
  ]));
}

class CustomerListPage extends StatefulWidget {
  const CustomerListPage({super.key, required this.controller});
  final AppController controller;
  @override
  State<CustomerListPage> createState() => _CustomerListPageState();
}
class _CustomerListPageState extends State<CustomerListPage> {
  final search = TextEditingController();
  Timer? debounce;
  List<CrmRecord> records = [];
  List<CrmRecord> categories = [];
  String? category;
  String sort = 'updated';
  String? country, partyType, regionId;
  String regionLabel = '';
  bool unresolved = false;
  bool showFilters = false;
  String province = '', city = '', district = '';
  List<String> provinces = [], cities = [], districts = [];
  bool loading = true;
  bool more = false;
  String? error;
  int request = 0;
  bool get hasFilters => search.text.trim().isNotEmpty || category != null || country != null || partyType != null || unresolved || regionId != null || province.isNotEmpty || city.isNotEmpty || district.isNotEmpty;
  void clearFilters() {
    search.clear(); debounce?.cancel(); category = null; country = null; partyType = null;
    unresolved = false; regionId = null; regionLabel = ''; province = ''; city = ''; district = ''; load();
  }
  @override
  void initState() { super.initState(); widget.controller.addListener(onChange); load(); }
  void onChange() { load(); }
  @override
  void dispose() { request++; debounce?.cancel(); widget.controller.removeListener(onChange); search.dispose(); super.dispose(); }
  Future<void> load({bool append = false}) async {
    final current = ++request;
    if (mounted) setState(() { loading = true; error = null; });
    try {
      final cats = await widget.controller.db.categories();
      final result = await widget.controller.db.customers(query: search.text,
        categoryId: category, province: province, city: city, district: district,
        countryCode:country,partyType:partyType,regionId:regionId,unresolved:unresolved,
        offset: append ? records.length : 0, sort: sort);
      final provinceList = await widget.controller.db.regionOptions('province',countryCode:country);
      final cityList = await widget.controller.db.regionOptions('city', province: province,countryCode:country);
      final districtList = await widget.controller.db.regionOptions('district', province: province, city: city,countryCode:country);
      if (!mounted || current != request) return;
      setState(() { categories = cats; records = append ? [...records, ...result.records] : result.records;
        provinces = provinceList; cities = cityList; districts = districtList;
        more = result.hasMore; loading = false; });
    } catch (_) {
      if (mounted && current == request) setState(() { loading = false; error = '客户资料加载失败，请重试'; });
    }
  }
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) => Column(children: [
    ConstrainedBox(constraints: BoxConstraints(maxHeight: constraints.maxHeight * .55),
      child: SingleChildScrollView(child: Column(children: [
    Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 8), child: TextField(controller: search,
      decoration: InputDecoration(hintText: '客户、曾用名、联系人或电话', prefixIcon: const Icon(Icons.search),
        suffixIcon: IconButton(tooltip: '清除搜索', onPressed: () { search.clear(); debounce?.cancel(); load(); }, icon: const Icon(Icons.close))),
      onChanged: (_) { debounce?.cancel(); debounce = Timer(const Duration(milliseconds: 250), () { load(); }); })),
    SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(children: [ChoiceChip(label: const Text('全部'), selected: category == null,
        onSelected: (_) { setState(() => category = null); load(); }),
        ...categories.map((c) => Padding(padding: const EdgeInsets.only(left: 8),
          child: ChoiceChip(label: Text(c.text('name')), selected: category == c.id,
            onSelected: (_) { setState(() => category = c.id); load(); }))),
      ])),
    Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Row(children: [
      Expanded(child: TextButton.icon(icon: const Icon(Icons.filter_alt_outlined),
        label: Text(showFilters ? '收起筛选' : '排序与地区筛选${country != null || partyType != null || unresolved ? ' · 已生效' : ''}'),
        onPressed: () => setState(() => showFilters = !showFilters))),
      if (country != null || partyType != null || unresolved || regionId != null) TextButton(onPressed: () {
        country = null; partyType = null; unresolved = false; regionId = null; regionLabel = ''; province = ''; city = ''; district = ''; load();
      }, child: const Text('清除')),
    ])),
    if (!showFilters && (country != null || partyType != null || unresolved)) Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text([
      if (country != null) countryLabel(country!), if (regionLabel.isNotEmpty) regionLabel,
      if (partyType != null) partyTypes[partyType] ?? partyType!, if (unresolved) '地区待完善',
      ...[province, city, district].where((s) => s.isNotEmpty),
    ].join(' · '))),
    if (showFilters) ...[
    SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(children: [
        DropdownButton<String>(value:sort,items:[for(final e in const {
          'updated':'最近修改','name':'客户名称','created':'最近建档',
          'last_contact':'最久未联系优先','next_contact':'最近待跟进优先'}.entries)
          DropdownMenuItem(value:e.key,child:Text(e.value))],onChanged:(v){if(v!=null){setState(()=>sort=v);load();}}),
        const SizedBox(width:12),
        DropdownButton<String>(value:country??'*',items:[const DropdownMenuItem(value:'*',child:Text('全部国家/地区')),
          for(final p in countryProfiles)DropdownMenuItem(value:p.code,child:Text(p.name))],onChanged:(v){
          country=v=='*'?null:v;province='';city='';district='';regionId=null;regionLabel='';load();
        }),
        const SizedBox(width:12),
        DropdownButton<String>(value:partyType??'',items:[const DropdownMenuItem(value:'',child:Text('全部客户类型')),
          for(final e in partyTypes.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],onChanged:(v){partyType=v==''?null:v;load();}),
        const SizedBox(width:12),
        FilterChip(label:const Text('地区待完善'),selected:unresolved,onSelected:(v){unresolved=v;load();}),
      ])),
    if(country!=null && country!='' && country!='SG') Padding(padding:const EdgeInsets.symmetric(horizontal:16),child:Row(children:[
      Expanded(child:TextButton.icon(icon:const Icon(Icons.public),label:Text(regionId==null?'标准地区筛选（含下级）':regionLabel),onPressed:() async {
        final path=await pickRegion(context,widget.controller,country!);
        if(path==null||path.isEmpty||!mounted)return;
        regionId=path.last.id;regionLabel=path.map((r)=>r.text('name')).join(' / ');province='';city='';district='';load();
      })),
      if(regionId!=null)IconButton(tooltip:'清除标准地区',onPressed:(){regionId=null;load();},icon:const Icon(Icons.close)),
    ])),
    if(country!=null && country!='SG') SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(children: [
        regionMenu('全部${countryProfile(country!).labels[0]}原文', province, provinces, (v) { province = v; city = ''; district = ''; load(); }),
        const SizedBox(width: 12),
        regionMenu('全部${countryProfile(country!).labels[1]}原文', city, cities, (v) { city = v; district = ''; load(); }),
        const SizedBox(width: 12),
        regionMenu('全部${countryProfile(country!).labels[2]}原文', district, districts, (v) { district = v; load(); }),
      ])),
    ],
    ]))),
    if (loading) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
    Expanded(child: error != null ? EmptyState(error!, action: TextButton(onPressed: load, child: const Text('重试')))
      : RefreshIndicator(onRefresh: load, child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(12, 12, 12, AppBottomNavigation.contentBottomPadding(context)),
        itemCount: records.isEmpty ? 1 : records.length + (more ? 1 : 0),
        itemBuilder: (context, index) {
          if (records.isEmpty) return EmptyState(loading ? '正在读取' : '暂无匹配客户',
            action: hasFilters ? TextButton(onPressed: clearFilters, child: const Text('清除搜索与筛选')) : TextButton.icon(onPressed: () => openPage(context,
              CustomerEditor(controller: widget.controller)), icon: const Icon(Icons.add), label: const Text('新建客户')));
          if (index == records.length) return TextButton(onPressed: loading ? null : () => load(append: true), child: const Text('加载更多'));
          final c = records[index];
          return Card(child: ListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            leading: CircleAvatar(child: const Icon(Icons.business_outlined)),
            title: CustomerIdentity(customer:c), subtitle: Padding(padding: const EdgeInsets.only(top: 6), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${lifecycleLabels[c.text('lifecycle')] ?? '未分层'}${c.text('tag_labels').isEmpty ? '' : ' · ${c.text('tag_labels')}'}', maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
              '${partyTypes[c.text('party_type')]} · ${customerLocality(c)}\n'
              '${c.text('primary_name').isEmpty ? '未指定主要联系人' : c.text('primary_name')}\n'
              '最近：${displayTime(c.values['last_contact'], empty: '尚未联系')}\n'
              '下次：${displayTime(c.values['next_contact'])}'),
            ])),
            trailing: const Icon(Icons.chevron_right), onTap: () => openPage(context,
              CustomerDetailPage(controller: widget.controller, customerId: c.id))));
        }))),
  ]));

  Widget regionMenu(String label, String value, List<String> options, ValueChanged<String>? changed) =>
    DropdownButton<String>(value: value, underline: const SizedBox(),
      items: [DropdownMenuItem(value: '', child: Text(label)),
        ...{...options, if (value.isNotEmpty) value}.map((s) => DropdownMenuItem(value: s, child: Text(s)))],
      onChanged: changed == null ? null : (v) { if (v != null) changed(v); });
}

class CustomerDetailPage extends StatefulWidget {
  const CustomerDetailPage({super.key, required this.controller, required this.customerId});
  final AppController controller;
  final String customerId;
  @override
  State<CustomerDetailPage> createState() => _CustomerDetailPageState();
}

class _CustomerDetailPageState extends State<CustomerDetailPage> {
  CrmRecord? customer;
  List<CrmRecord> contacts = [], purchases = [], interactions = [], tasks = [];
  List<CrmRecord> categories = [];
  List<String> tags = [];
  bool loading = true;
  String? error;
  int request = 0;
  @override
  void initState() { super.initState(); widget.controller.addListener(load); load(); }
  @override
  void dispose() { request++; widget.controller.removeListener(load); super.dispose(); }
  Future<void> load() async {
    final current = ++request;
    try {
      final c = await widget.controller.db.customer(widget.customerId);
      final people = await widget.controller.db.related('contacts', widget.customerId);
      final bought = await widget.controller.db.related('purchases', widget.customerId);
      final logs = await widget.controller.db.related('interactions', widget.customerId);
      final plans = await widget.controller.db.related('tasks', widget.customerId);
      final cats = await widget.controller.db.categories();
      final customerTags = await widget.controller.db.customerTags(widget.customerId);
      if (!mounted || current != request) return;
      setState(() { customer = c; contacts = people; purchases = bought; interactions = logs;
        tasks = plans; categories = cats; tags = customerTags; loading = false; error = null; });
    } catch (_) { if (mounted && current == request) setState(() { loading = false; error = '客户档案读取失败'; }); }
  }
  String contactName(String id) {
    for (final c in contacts) { if (c.id == id) return c.text('name').isEmpty ? c.text('phone') : c.text('name'); }
    return id.isEmpty ? '未指定联系人' : '历史联系人';
  }
  @override
  Widget build(BuildContext context) {
    final c = customer;
    return Scaffold(appBar: AppBar(title: Text(c?.text('name') ?? '客户档案'), actions: [
      if (c != null) IconButton(tooltip: '移入回收站', icon: const Icon(Icons.delete_outline), onPressed: () async {
        if (!await confirmAction(context, '移入回收站？', '“${c.text('name')}”将从客户、待办和统计中隐藏。关联资料保留，可在回收站恢复。未来提醒会撤销。', confirm: '移入回收站') || !context.mounted) return;
        await performAction(context, () async {
          await widget.controller.db.archiveCustomer(c);
          widget.controller.changed();
          await widget.controller.notifications.reconcile();
        });
      }),
      if (c != null) IconButton(tooltip: '编辑客户', onPressed: () => openPage(context,
        CustomerEditor(controller: widget.controller, customer: c)), icon: const Icon(Icons.edit_outlined)),
    ]), body: loading ? const Center(child: CircularProgressIndicator())
      : error != null ? EmptyState(error!, action: TextButton(onPressed: load, child: const Text('重试')))
      : c == null ? const EmptyState('客户不存在或已删除')
      : RefreshIndicator(onRefresh: load, child: ListView(padding: const EdgeInsets.all(16), children: [
        Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          CustomerIdentity(customer:c,nameStyle:Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height:8),Text(partyTypes[c.text('party_type')]??'类型未确认'),
          Text(customerLocality(c)),
        ]))),
        const SizedBox(height: 16),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(onPressed: () => openPage(context, InteractionEditor(controller: widget.controller,
            customerId: c.id)), icon: const Icon(Icons.note_add_outlined), label: const Text('记录联系')),
          OutlinedButton.icon(onPressed: () => openPage(context, TaskEditor(controller: widget.controller,
            customerId: c.id)), icon: const Icon(Icons.event_outlined), label: const Text('安排跟进')),
          OutlinedButton.icon(onPressed: () => openPage(context, OpportunityEditor(controller: widget.controller,
            customerId: c.id)), icon: const Icon(Icons.add_chart), label: const Text('新建商机')),
          OutlinedButton.icon(onPressed: () => openPage(context, ContactEditor(controller: widget.controller,
            customerId: c.id)), icon: const Icon(Icons.person_add_alt), label: const Text('添加联系人')),
        ]), const SizedBox(height: 16),
        Section('销售与客户经营', children: [
          ValueLine('客户分层', lifecycleLabels[c.text('lifecycle')] ?? '未分层'),
          ValueLine('客户标签', tags.isEmpty ? '未设置' : tags.join(' · ')),
          ListTile(leading: const Icon(Icons.label_outline), title: const Text('客户分层、标签与跟进周期'),
            trailing: const Icon(Icons.chevron_right), onTap: () => openPage(context,
              CustomerProfileEditor(controller: widget.controller, customer: c))),
          ListTile(leading: const Icon(Icons.view_column_outlined), title: const Text('客户商机与销售管道'),
            trailing: const Icon(Icons.chevron_right), onTap: () => openPage(context,
              OpportunitiesPage(controller: widget.controller, customerId: c.id))),
          ListTile(leading: const Icon(Icons.timeline), title: const Text('完整活动时间轴'),
            trailing: const Icon(Icons.chevron_right), onTap: () => openPage(context,
              CustomerTimelinePage(controller: widget.controller, customerId: c.id))),
        ]),
        Section('联系概览', children: [
          ValueLine('最近联系', displayTime(c.values['last_contact'], empty: '尚未联系')),
          ValueLine('下次联系', displayTime(c.values['next_contact'])),
        ]),
        Section('联系人', children: contacts.isEmpty ? [const EmptyState('暂无联系人')]
          : contacts.map((person) => ListTile(leading: Icon(person.flag('is_primary') ? Icons.star : Icons.person_outline),
            title: Text(person.text('name').isEmpty ? person.text('phone') : person.text('name')),
            subtitle: Text([person.text('phone'), person.text('extension'), person.text('position'), person.text('email'),person.text('wechat')].where((s) => s.isNotEmpty).join(' · ')),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(tooltip: '拨打电话', icon: const Icon(Icons.phone_outlined),
                onPressed: person.text('phone').isEmpty ? null : () async {
                  if (!await confirmAction(context, '拨打电话', person.text('phone'), confirm: '拨打') || !context.mounted) return;
                  await performAction(context, () async {
                    final opened = await const MethodChannel('vip.ichiki.javalee.clcrm/app_info')
                      .invokeMethod<bool>('dial', person.text('phone')) ?? false;
                    if (!opened) throw const UserFacingError('当前设备无法打开拨号功能');
                  });
                }),
              IconButton(tooltip: '复制电话号码', icon: const Icon(Icons.copy),
              onPressed: person.text('phone').isEmpty ? null : () async {
                await Clipboard.setData(ClipboardData(text: person.text('phone')));
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('电话号码已复制')));
              }),
            ]),
            onTap: () => openPage(context, ContactEditor(controller: widget.controller, customerId: c.id, contact: person)))).toList()),
        Section('购买记录', action: TextButton(onPressed: () => openPage(context,
          PurchaseEditor(controller: widget.controller, customerId: c.id)), child: const Text('添加')),
          children: purchases.isEmpty ? [const EmptyState('暂无购买记录')]
            : purchases.map((purchase) => ListTile(leading: const Icon(Icons.shopping_bag_outlined),
              title: Text(purchase.text('item_name')), subtitle: Text('${purchase.text('purchased_on')} · ${purchaseStates[purchase.text('status')] ?? ''}'),
              trailing: const Icon(Icons.chevron_right), onTap: () => openPurchase(purchase))).toList()),
        Section('联系历史', children: interactions.isEmpty ? [const EmptyState('尚未联系')]
          : interactions.map((record) => ListTile(isThreeLine: true, leading: const Icon(Icons.chat_bubble_outline),
            title: Text('${record.text('method')} · ${displayTime(record.values['occurred_at'])}'),
            subtitle: Text('${contactName(record.text('contact_id'))}\n${record.text('content')}', maxLines: 4, overflow: TextOverflow.ellipsis),
            onTap: () => openPage(context, InfoPage(title: '联系详情', body:
              '实际时间：${displayTime(record.values['occurred_at'])}\n'
              '录入时间：${displayTime(record.values['created_at'])}\n'
              '方式：${record.text('method')}\n联系人：${contactName(record.text('contact_id'))}\n\n${record.text('content')}')))).toList()),
        Section('跟进任务', children: tasks.isEmpty ? [const EmptyState('未安排跟进')]
          : tasks.map((task) => ListTile(title: Text(task.text('title')),
            subtitle: Text('${displayTime(task.values['planned_at'])} · ${taskStates[task.text('status')] ?? ''}'),
            trailing: task.text('status') == 'pending' ? const Icon(Icons.chevron_right) : null,
            onTap: task.text('status') != 'pending' ? null : () => openPage(context,
              InteractionEditor(controller: widget.controller, customerId: c.id, task: task)))).toList()),
        Section('基础资料', children: [ValueLine('客户编号', c.text('customer_no')),
          ValueLine('客户类型',partyTypes[c.text('party_type')]??'类型未确认'),
          ValueLine('国家/地区',countryProfile(c.text('country_code')).name),
          ValueLine('邮政编码',c.text('postal_code')),
          ValueLine('地区状态',customerRegionStatus(c)),
          ValueLine('简称', c.text('short_name')), ValueLine('来源', c.text('source')),
          ValueLine('详细地址', c.text('address')), ValueLine('备注', c.text('note')),
          TextButton.icon(onPressed:()=>openPage(context,CustomerAddressHistoryPage(controller:widget.controller,customerId:c.id)),
            icon:const Icon(Icons.history),label:const Text('地址变更历史'))]),
        if ([contacts.length, purchases.length, interactions.length, tasks.length].any((n) => n >= 200))
          const Padding(padding: EdgeInsets.all(12), child: Text('详情分区当前最多展示 200 条，完整数据可通过 Excel 导出。')),
      ])));
  }
  Future<void> openPurchase(CrmRecord purchase) async {
    String category = '历史类别';
    for (final item in categories) { if (item.id == purchase.text('category_id')) category = item.text('name'); }
    final details = jsonDecode(purchase.text('details_json', '{}')) as Map<String, dynamic>;
    const labels = {'software_version':'软件版本', 'modules':'模块', 'license_quantity':'授权数量',
      'license_kind':'授权方式', 'license_expires_on':'授权到期日', 'maintenance_expires_on':'维护到期日',
      'style_no':'款号', 'color':'颜色', 'size':'尺码', 'delivery_on':'约定交货日',
      'service_scope':'服务范围', 'service_start_on':'服务开始日','service_end_on':'服务到期日',
      'agreed_times':'约定次数','agreed_hours':'约定工时'};
    await openPage(context, Scaffold(appBar: AppBar(title: Text(purchase.text('item_name'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        FilledButton.icon(icon: const Icon(Icons.edit_outlined), label: const Text('编辑购买记录'), onPressed: () async {
          await openPage(context, PurchaseEditor(controller: widget.controller, customerId: widget.customerId, purchase: purchase));
          if (mounted) Navigator.of(context).pop();
        }),
        Section('购买资料', children: [ValueLine('日期', purchase.text('purchased_on')),
          ValueLine('商品编码快照',purchase.text('product_code')),ValueLine('币种',purchase.text('currency_code').isEmpty?'未确认':purchase.text('currency_code')),
          ValueLine('类别', category), ValueLine('状态', purchaseStates[purchase.text('status')] ?? ''),
          ValueLine('内容', purchase.text('content')), ValueLine('经办联系人', contactName(purchase.text('contact_id'))),
          for (final entry in {'specification':'规格型号','quantity_text':'数量','unit':'单位','amount_text':'金额原文',
            'contract_no':'合同编号','delivery_status':'交付情况','note':'备注'}.entries)
            if (purchase.text(entry.key).isNotEmpty) ValueLine(entry.value, purchase.text(entry.key)),
        ]),
        if (details.isNotEmpty) Section('补充资料', children: [for (final entry in details.entries)
          if (entry.value.toString().isNotEmpty) ValueLine(labels[entry.key] ?? entry.key,
            entry.key == 'license_kind' ? (entry.value == 'permanent' ? '永久授权' : entry.value == 'term' ? '限期授权' : '') : entry.value.toString())]),
      ])));
  }
}

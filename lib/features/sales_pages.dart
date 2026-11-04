import 'dart:convert';

import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/database.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass_bottom_navigation.dart';
import 'customer_pages.dart';
import 'editors.dart';

class SalesHubPage extends StatelessWidget {
  const SalesHubPage({super.key,required this.controller});
  final AppController controller;
  @override
  Widget build(BuildContext context) => Scaffold(appBar:AppBar(title:const Text('销售工作台')),
    body:ListView(padding:const EdgeInsets.all(16),children:[
      const Padding(padding:EdgeInsets.all(12),child:Text('从客户分群发现待跟进客户，从商机阶段观察销售进展。全部资料保存在本机。')),
      for(final item in <(IconData,String,String,Widget)>[
        (Icons.view_column_outlined,'商机与销售管道','需求、报价、洽谈、赢单和输单',OpportunitiesPage(controller:controller)),
        (Icons.trending_up,'月度销售预测','按币种查看在途、加权预测及赢单',ForecastPage(controller:controller)),
        (Icons.filter_alt_outlined,'客户分群与标签','按分层、标签和联系状态组合筛选',SegmentsPage(controller:controller)),
        (Icons.notification_important_outlined,'跟进健康工作台','长期未联系、从未联系及逾期客户',SegmentsPage(controller:controller,initialRule:'stale')),
        (Icons.search,'全局搜索','客户、联系人、商机、联系、任务和购买',GlobalSearchPage(controller:controller)),
        (Icons.people_outline,'重复资料检查','同名、同电话或同邮箱的客户',CustomerReviewPage(controller:controller)),
        (Icons.restore_from_trash_outlined,'客户回收站','保留关联资料，可随时恢复',CustomerReviewPage(controller:controller,recycle:true)),
      ]) Card(child:ListTile(leading:Icon(item.$1),title:Text(item.$2),subtitle:Text(item.$3),
        trailing:const Icon(Icons.chevron_right),onTap:()=>openPage(context,item.$4))),
    ]));
}

// Shared paging and error handling. Fetch 101, display 100, continue with an explicit offset.
class SalesRecords extends StatefulWidget {
  const SalesRecords({super.key,required this.controller,required this.load,required this.builder,
    this.header=const SizedBox.shrink()});
  final AppController controller;
  final Future<List<CrmRecord>> Function(int offset) load;
  final Widget Function(CrmRecord row) builder;
  final Widget header;
  @override
  State<SalesRecords> createState()=>_SalesRecordsState();
}
class _SalesRecordsState extends State<SalesRecords> {
  List<CrmRecord> rows=[];
  bool busy=true,more=false;
  String? error;
  int request=0;
  @override
  void initState(){super.initState();widget.controller.addListener(refresh);refresh();}
  @override
  void dispose(){request++;widget.controller.removeListener(refresh);super.dispose();}
  Future<void> refresh()=>load();
  Future<void> load({bool append=false})async{
    final token=++request;
    setState((){busy=true;error=null;});
    try{
      final result=await widget.load(append?rows.length:0);
      if(!mounted||token!=request)return;
      setState((){rows=[if(append)...rows,...result.take(100)];more=result.length>100;busy=false;});
    }catch(e){if(mounted&&token==request)setState((){busy=false;error=e is UserFacingError?e.message:'资料读取失败，请重试';});}
  }
  @override
  Widget build(BuildContext context)=>RefreshIndicator(onRefresh:refresh,child:ListView(
    physics:const AlwaysScrollableScrollPhysics(),padding:EdgeInsets.fromLTRB(16,16,16,AppBottomNavigation.contentBottomPadding(context)),children:[
      widget.header,
      if(busy)const LinearProgressIndicator(),
      if(error!=null)EmptyState(error!,action:TextButton(onPressed:refresh,child:const Text('重试'))),
      if(!busy&&error==null&&rows.isEmpty)const EmptyState('暂无对应资料'),
      ...rows.map(widget.builder),
      if(more)TextButton(onPressed:busy?null:()=>load(append:true),child:const Text('加载更多')),
    ]));
}

class OpportunitiesPage extends StatefulWidget {
  const OpportunitiesPage({super.key,required this.controller,this.customerId,this.embedded=false,this.onStatistics});
  final AppController controller;
  final String? customerId;
  final bool embedded;
  final VoidCallback? onStatistics;
  @override
  State<OpportunitiesPage> createState()=>_OpportunitiesPageState();
}
class _OpportunitiesPageState extends State<OpportunitiesPage>{
  String? stage;
  final search=TextEditingController();
  String query='',sort='date';
  int refreshToken=0;
  late String attention=widget.embedded?'open':'all';
  @override
  void initState(){super.initState();widget.controller.addListener(onChange);}
  void onChange(){if(mounted)setState((){});}
  @override
  void dispose(){widget.controller.removeListener(onChange);search.dispose();super.dispose();}
  Future<void> add()async{
    var id=widget.customerId;
    if(id==null)id=await Navigator.of(context).push<String>(MaterialPageRoute(builder:(_)=>SalesCustomerPicker(controller:widget.controller)));
    if(id!=null&&mounted)await openPage(context,OpportunityEditor(controller:widget.controller,customerId:id));
  }
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.embedded?'商机':'商机与销售管道'),actions:[
    IconButton(tooltip:'刷新商机',onPressed:()=>setState(()=>refreshToken++),icon:const Icon(Icons.refresh)),
    IconButton(tooltip:'商机分析',onPressed:widget.onStatistics??()=>openPage(context,ForecastPage(controller:widget.controller)),icon:const Icon(Icons.insights_outlined)),
    IconButton(tooltip:'新增商机',onPressed:add,icon:const Icon(Icons.add)),
  ]),body:Column(children:[
    Padding(padding:const EdgeInsets.all(12),child:TextField(controller:search,
      onSubmitted:(v)=>setState(()=>query=v.trim()),textInputAction:TextInputAction.search,
      decoration:InputDecoration(labelText:'商机、客户或备注',suffixIcon:IconButton(tooltip:'搜索',
        icon:const Icon(Icons.search),onPressed:()=>setState(()=>query=search.text.trim()))))),
    Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:Row(children:[
      Expanded(child:DropdownButton<String>(value:attention,isExpanded:true,items:[for(final e in const {
        'all':'全部商机','open':'仅在途商机','overdue':'已过预计成交日'}.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],
        onChanged:(v){if(v!=null)setState((){attention=v;if(v!='all'&&(stage=='won'||stage=='lost'))stage=null;});})),
      const SizedBox(width:12),Expanded(child:DropdownButton<String>(value:sort,isExpanded:true,items:[for(final e in const {
        'date':'成交日期优先','updated':'最近修改优先','probability':'赢单概率优先'}.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],
        onChanged:(v){if(v!=null)setState(()=>sort=v);})),
    ])),
    SingleChildScrollView(scrollDirection:Axis.horizontal,padding:const EdgeInsets.all(12),child:Row(children:[
      for(final e in {'':'全部',...dealStages}.entries)Padding(padding:const EdgeInsets.only(right:8),child:ChoiceChip(
        label:Text(e.value),selected:(stage??'')==e.key,onSelected:(_)=>setState((){stage=e.key.isEmpty?null:e.key;if(stage=='won'||stage=='lost')attention='all';}))),
    ])),
    Expanded(child:SalesRecords(key:ValueKey(jsonEncode([stage,query,attention,sort,refreshToken])),controller:widget.controller,
      load:(offset)=>widget.controller.db.opportunities(customerId:widget.customerId,stage:stage,offset:offset,query:query,attention:attention,sort:sort),
      header:FutureBuilder<CrmReport>(future:widget.controller.db.opportunityOverview(customerId:widget.customerId,stage:stage,query:query,attention:attention),
        builder:(context,snapshot){
          if(snapshot.hasError)return TextButton(onPressed:()=>setState(()=>refreshToken++),child:const Text('商机摘要读取失败，点击重试'));
          if(!snapshot.hasData)return const LinearProgressIndicator();
          final report=snapshot.data!;
          return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Text('当前筛选 · ${report.metrics.first.value}笔',style:Theme.of(context).textTheme.titleMedium),
            for(final group in report.groups) ...[
              Text(group.title),
              Wrap(spacing:8,children:[for(final item in group.items)Chip(label:Text('${item.title} ${item.label}'))]),
            ],
            const Text('金额按币种独立。阶段数量按搜索和范围统计；列表及金额再应用所选阶段。赢单不会自动生成购买或收款。'),
          ]);
        }),
      builder:(o)=>Card(child:ListTile(title:Text(o.text('title')),isThreeLine:true,
        subtitle:Text('${o.text('customer_name')} · ${dealStages[o.text('stage')]}\n${o.text('currency_code')} ${salesAmount(o.integer('amount_minor'))} · ${o.integer('probability')}% · ${o.text('expected_on')}'),
        trailing:const Icon(Icons.chevron_right),onTap:()=>openPage(context,OpportunityEditor(
          controller:widget.controller,customerId:o.text('customer_id'),opportunity:o))))),
    ),
  ]));
}

class SalesCustomerPicker extends StatefulWidget {
  const SalesCustomerPicker({super.key,required this.controller});
  final AppController controller;
  @override
  State<SalesCustomerPicker> createState()=>_SalesCustomerPickerState();
}
class _SalesCustomerPickerState extends State<SalesCustomerPicker>{
  final search=TextEditingController();
  String query='';
  @override
  void dispose(){search.dispose();super.dispose();}
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('选择所属客户')),
    body:Column(children:[Padding(padding:const EdgeInsets.all(16),child:TextField(controller:search,
      decoration:InputDecoration(labelText:'客户名称或电话',suffixIcon:IconButton(tooltip:'搜索',
        onPressed:()=>setState(()=>query=search.text.trim()),icon:const Icon(Icons.search))),
      onSubmitted:(v)=>setState(()=>query=v.trim()))),
      Expanded(child:SalesRecords(key:ValueKey(query),controller:widget.controller,
        load:(offset)async=>(await widget.controller.db.customers(query:query,offset:offset,limit:101)).records,
        builder:(c)=>ListTile(title:Text(c.text('name')),subtitle:Text(c.text('customer_no')),
          onTap:()=>Navigator.pop(context,c.id)))),
    ]));
}

class OpportunityEditor extends StatefulWidget {
  const OpportunityEditor({super.key,required this.controller,required this.customerId,this.opportunity});
  final AppController controller;
  final String customerId;
  final CrmRecord? opportunity;
  @override
  State<OpportunityEditor> createState()=>_OpportunityEditorState();
}
class _OpportunityEditorState extends State<OpportunityEditor>{
  final form=GlobalKey<FormState>();
  late final TextEditingController title,amount,probability,reason,note;
  late String stage,currency;
  DateTime? expected;
  @override
  void initState(){super.initState();final o=widget.opportunity;
    title=TextEditingController(text:o?.text('title')??'');
    amount=TextEditingController(text:o==null?'':salesAmount(o.integer('amount_minor')));
    probability=TextEditingController(text:o?.integer('probability').toString()??'20');
    reason=TextEditingController(text:o?.text('loss_reason')??'');note=TextEditingController(text:o?.text('note')??'');
    stage=o?.text('stage')??'new';currency=o?.text('currency_code')??'';
    expected=DateTime.tryParse(o?.text('expected_on')??'');
  }
  @override
  void dispose(){for(final c in [title,amount,probability,reason,note]){c.dispose();}super.dispose();}
  @override
  Widget build(BuildContext context)=>EditorScaffold(title:widget.opportunity==null?'新增商机':'编辑商机',formKey:form,
    onSave:()async{
      if(expected==null)throw const UserFacingError('请选择预计成交日期');
      await widget.controller.db.saveOpportunity(widget.customerId,{'title':title.text,'amount_text':amount.text,
        'probability':probability.text,'stage':stage,'currency_code':currency,'expected_on':dateLabel(expected!),
        'loss_reason':reason.text,'note':note.text},existing:widget.opportunity);
      widget.controller.changed();
    },children:[
      textField(title,'商机名称',isRequired:true),
      DropdownButtonFormField<String>(initialValue:stage,decoration:const InputDecoration(labelText:'销售阶段'),
        items:[for(final e in dealStages.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],
        onChanged:(v){if(v!=null)setState(()=>stage=v);}),const SizedBox(height:16),
      DropdownButtonFormField<String>(initialValue:currency,decoration:const InputDecoration(labelText:'币种'),
        items:[const DropdownMenuItem(value:'',child:Text('请选择币种')),
          for(final c in ['CNY','USD','EUR','JPY','KRW','HKD','MOP','SGD','CAD','MXN','GBP','AUD'])DropdownMenuItem(value:c,child:Text(c))],
        onChanged:(v){if(v!=null)setState(()=>currency=v);}),const SizedBox(height:16),
      textField(amount,'预计金额（最多2位小数）',isRequired:true,keyboard:const TextInputType.numberWithOptions(decimal:true)),
      if(stage!='won'&&stage!='lost')textField(probability,'赢单概率（0–100）',isRequired:true,keyboard:TextInputType.number),
      DateField(label:'预计成交日期',value:expected,dateOnly:true,onChanged:(v)=>setState(()=>expected=v)),
      if(stage=='lost')textField(reason,'输单原因',isRequired:true,lines:2),textField(note,'备注',lines:3),
      if(widget.opportunity!=null)OutlinedButton(onPressed:()=>openPage(context,CustomerDetailPage(
        controller:widget.controller,customerId:widget.customerId)),child:const Text('查看客户档案')),
    ]);
}

class ForecastPage extends StatefulWidget {
  const ForecastPage({super.key,required this.controller,this.reportScope});
  final AppController controller;
  final ReportScope? reportScope;
  @override
  State<ForecastPage> createState()=>_ForecastPageState();
}
class _ForecastPageState extends State<ForecastPage>{
  DateTime month=DateTime(DateTime.now().year,DateTime.now().month);
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('月度销售预测')),
    body:SalesRecords(key:ValueKey(dateLabel(month)),controller:widget.controller,
      load:(_)=>widget.controller.db.forecast(month,scope:widget.reportScope),header:Column(children:[
        if(widget.reportScope!=null)const Text('沿用统计页客户国家/地区、客户类型及客户业务类别筛选。'),
        Row(children:[IconButton(tooltip:'上个月',onPressed:()=>setState(()=>month=DateTime(month.year,month.month-1)),icon:const Icon(Icons.chevron_left)),
          Expanded(child:Text('${month.year}年${month.month}月',textAlign:TextAlign.center)),
          IconButton(tooltip:'下个月',onPressed:()=>setState(()=>month=DateTime(month.year,month.month+1)),icon:const Icon(Icons.chevron_right))]),
        const Padding(padding:EdgeInsets.all(12),child:Text('按预计成交日期归属月份；在途不含赢单和输单。加权预测=每笔在途金额×赢单概率，合计后四舍五入至2位小数。按币种独立统计，无汇率换算。赢单金额属于商机结果，不代表实际收款。')),
      ]),builder:(r)=>Section(r.text('currency_code'),children:[
        ValueLine('在途金额',forecastAmount(r.text('pipeline'))),
        ValueLine('加权预测',forecastAmount(r.text('weighted'),weighted:true)),
        ValueLine('赢单金额',forecastAmount(r.text('won'))),ValueLine('商机数量',r.text('deal_count')),
        for(final e in const {'pipeline':'在途','won':'赢单','lost':'输单'}.entries)
          ListTile(title:Text('${e.value}明细'),subtitle:Text('${r.text(e.key=='pipeline'?'open_count':'${e.key}_count')}笔'),
            trailing:const Icon(Icons.chevron_right),onTap:()=>openPage(context,ForecastDealsPage(
              controller:widget.controller,month:month,currency:r.text('currency_code'),bucket:e.key,scope:widget.reportScope))),
      ])));
}

class ForecastDealsPage extends StatelessWidget {
  const ForecastDealsPage({super.key,required this.controller,required this.month,required this.currency,required this.bucket,this.scope});
  final AppController controller;
  final DateTime month;
  final String currency,bucket;
  final ReportScope? scope;
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text('${month.year}年${month.month}月 $currency ${const {'pipeline':'在途','won':'赢单','lost':'输单'}[bucket]}')),
    body:SalesRecords(controller:controller,
      load:(offset)=>scope==null?controller.db.opportunities(month:month,currency:currency,bucket:bucket,offset:offset)
        :controller.db.reportRecords(scope!,ReportQuery('opportunities',condition:
          "x.expected_on>=? AND x.expected_on<? AND x.currency_code=? AND ${bucket=='pipeline'?"x.stage NOT IN ('won','lost')":'x.stage=?'}",
          args:[dateLabel(DateTime(month.year,month.month)),dateLabel(DateTime(month.year,month.month+1)),currency,if(bucket!='pipeline')bucket]),offset:offset),
      header:const Padding(padding:EdgeInsets.only(bottom:12),child:Text('与预测按相同的预计成交月份、币种及阶段取数；修改商机后汇总同步刷新。')),
      builder:(o)=>Card(child:ListTile(title:Text(o.text('title')),
        subtitle:Text('${o.text('customer_name')} · ${dealStages[o.text('stage')]}\n${salesAmount(o.integer('amount_minor'))} $currency · ${o.integer('probability')}% · ${o.text('expected_on')}'),
        trailing:const Icon(Icons.chevron_right),onTap:()=>openPage(context,OpportunityEditor(
          controller:controller,customerId:o.text('customer_id'),opportunity:o))))));
}

class CustomerProfileEditor extends StatefulWidget {
  const CustomerProfileEditor({super.key,required this.controller,required this.customer});
  final AppController controller;
  final CrmRecord customer;
  @override
  State<CustomerProfileEditor> createState()=>_CustomerProfileEditorState();
}
class _CustomerProfileEditorState extends State<CustomerProfileEditor>{
  final tags=TextEditingController(),days=TextEditingController();
  late String lifecycle;
  bool loaded=false;
  String? error;
  List<String> suggestions=[];
  @override
  void initState(){super.initState();lifecycle=widget.customer.text('lifecycle','unclassified');
    days.text=widget.customer.integer('followup_days').toString();load();}
  Future<void> load()async{
    try{
      final current=await widget.controller.db.customerTags(widget.customer.id);
      final all=await widget.controller.db.allTags();
      if(mounted)setState((){tags.text=current.join('，');suggestions=all;loaded=true;error=null;});
    }catch(_){if(mounted)setState(()=>error='标签读取失败，请重试');}
  }
  @override
  void dispose(){tags.dispose();days.dispose();super.dispose();}
  @override
  Widget build(BuildContext context){
    if(!loaded)return Scaffold(appBar:AppBar(title:const Text('客户分层与标签')),body:error==null?
      const Center(child:CircularProgressIndicator()):EmptyState(error!,action:TextButton(onPressed:load,child:const Text('重试'))));
    return EditorScaffold(title:'客户分层与标签',onSave:()async{
      final cycle=int.tryParse(days.text.trim());
      if(cycle==null)throw const UserFacingError('请输入有效的跟进周期天数');
      await widget.controller.db.saveCustomerProfile(widget.customer,lifecycle,cycle,tags.text.split(RegExp(r'[,，\n]')));
      widget.controller.changed();
    },children:[
      DropdownButtonFormField<String>(initialValue:lifecycle,decoration:const InputDecoration(labelText:'客户生命周期'),
        items:[for(final e in lifecycleLabels.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],
        onChanged:(v){if(v!=null)setState(()=>lifecycle=v);}),const SizedBox(height:16),
      textField(days,'建议跟进周期（天）',isRequired:true,keyboard:TextInputType.number),
      const Padding(padding:EdgeInsets.only(bottom:16),child:Text('超过周期未联系会进入“长期未联系”。没有联系历史时，从客户建档时间开始计算；此项不会自动创建任务或发送通知。')),
      textField(tags,'标签（用逗号分隔）',lines:2),
      if(suggestions.isNotEmpty)Wrap(spacing:8,children:[for(final tag in suggestions)ActionChip(label:Text(tag),onPressed:(){
        final current=tags.text.split(RegExp(r'[,，\n]')).map((t)=>t.trim()).where((t)=>t.isNotEmpty).toSet();
        current.add(tag);setState(()=>tags.text=current.join('，'));
      })]),
    ]);
  }
}

class SegmentsPage extends StatefulWidget {
  const SegmentsPage({super.key,required this.controller,this.initialRule='all'});
  final AppController controller;
  final String initialRule;
  @override
  State<SegmentsPage> createState()=>_SegmentsPageState();
}
class _SegmentsPageState extends State<SegmentsPage>{
  late String rule;
  String lifecycle='',tag='';
  List<CrmRecord> saved=[];
  CrmRecord? selectedSegment;
  List<String> tags=[];
  bool loaded=false;
  String? error;
  @override
  void initState(){super.initState();rule=widget.initialRule;widget.controller.addListener(load);load();}
  @override
  void dispose(){widget.controller.removeListener(load);super.dispose();}
  Future<void> load()async{
    try{final s=await widget.controller.db.savedSegments();final t=await widget.controller.db.allTags();
      if(mounted)setState((){saved=s;tags=t;loaded=true;error=null;});
    }catch(_){if(mounted)setState(()=>error='分群条件读取失败，请重试');}
  }
  Future<void> save({bool update=false})async{
    final existing=update?selectedSegment:null;
    final name=await salesTextDialog(context,existing==null?'另存当前分群':'更新分群名称与条件','分群名称',initial:existing?.text('name')??'');
    if(name==null||!mounted)return;
    await performAction(context,()async{await widget.controller.db.saveSegment(name,rule,lifecycle,tag,existing:existing);
      if(mounted)setState(()=>selectedSegment=null);widget.controller.changed();});
  }
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('客户分群与跟进健康'),actions:[
    IconButton(tooltip:'保存当前分群',onPressed:loaded?()=>save():null,icon:const Icon(Icons.bookmark_add_outlined)),
  ]),body:error!=null?EmptyState(error!,action:TextButton(onPressed:load,child:const Text('重试'))):!loaded?
    const Center(child:CircularProgressIndicator()):Column(children:[
      Padding(padding:const EdgeInsets.all(12),child:Column(children:[
        if(selectedSegment!=null)Row(children:[Expanded(child:Text('当前分群：${selectedSegment!.text('name')}')),
          TextButton(onPressed:()=>save(update:true),child:const Text('更新名称与条件')),
          IconButton(tooltip:'取消选择分群',onPressed:()=>setState(()=>selectedSegment=null),icon:const Icon(Icons.close))]),
        DropdownButtonFormField<String>(key:ValueKey('rule:$rule'),initialValue:rule,decoration:const InputDecoration(labelText:'联系状态'),
          items:[for(final e in segmentLabels.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],onChanged:(v){if(v!=null)setState(()=>rule=v);}),
        Row(children:[Expanded(child:DropdownButtonFormField<String>(key:ValueKey('life:$lifecycle'),initialValue:lifecycle,
          isExpanded:true,decoration:const InputDecoration(labelText:'客户分层'),items:[
            const DropdownMenuItem(value:'',child:Text('所有分层')),for(final e in lifecycleLabels.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],
          onChanged:(v){if(v!=null)setState(()=>lifecycle=v);})),const SizedBox(width:12),
          Expanded(child:DropdownButtonFormField<String>(key:ValueKey('tag:$tag:${tags.join(',')}'),initialValue:tag,isExpanded:true,
            decoration:const InputDecoration(labelText:'标签'),items:[const DropdownMenuItem(value:'',child:Text('所有标签')),
              for(final t in {...tags,if(tag.isNotEmpty)tag})DropdownMenuItem(value:t,child:Text(t))],onChanged:(v){if(v!=null)setState(()=>tag=v);}))]),
        if(saved.isNotEmpty)SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[for(final s in saved)
          Padding(padding:const EdgeInsets.only(right:8),child:InputChip(label:Text(s.text('name')),onPressed:()=>performAction(context,()async{
            final data=jsonDecode(s.text('rule_json')) as Map<String,dynamic>;
            setState((){selectedSegment=s;rule=data['rule'] as String;lifecycle=data['lifecycle'] as String;tag=data['tag'] as String;});
          }),onDeleted:()async{
            if(!await confirmAction(context,'移除分群？','只删除筛选条件，客户资料保留。')||!context.mounted)return;
            await performAction(context,()async{await widget.controller.db.removeSegment(s.id);
              if(mounted&&selectedSegment?.id==s.id)setState(()=>selectedSegment=null);widget.controller.changed();});
          }))])),
      ])),
      Expanded(child:SalesRecords(key:ValueKey(jsonEncode([rule,lifecycle,tag])),controller:widget.controller,
        load:(offset)=>widget.controller.db.segmentCustomers(rule:rule,lifecycle:lifecycle,tag:tag,offset:offset),
        header:const Text('长期未联系按每位客户的跟进周期计算；逾期按当前时间判断。点击客户可记录联系或安排跟进。'),
        builder:(c)=>Card(child:ListTile(title:Text(c.text('name')),subtitle:Text('${lifecycleLabels[c.text('lifecycle')]} · 周期${c.integer('followup_days')}天\n最近：${displayTime(c.values['last_contact'],empty:'从未联系')}\n下次：${displayTime(c.values['next_contact'])}'),
          isThreeLine:true,onTap:()=>openPage(context,CustomerDetailPage(controller:widget.controller,customerId:c.id)),
          trailing:IconButton(tooltip:'安排跟进',icon:const Icon(Icons.event_available_outlined),onPressed:()=>openPage(context,TaskEditor(controller:widget.controller,customerId:c.id)))))),
      ),
    ]));
}

Future<String?> salesTextDialog(BuildContext context,String title,String label,{String initial=''})async{
  final input=TextEditingController(text:initial);
  try{return await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:Text(title),
    content:TextField(controller:input,autofocus:true,decoration:InputDecoration(labelText:label)),actions:[
      TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('取消')),
      FilledButton(onPressed:()=>Navigator.pop(ctx,input.text.trim()),child:const Text('保存')),
    ]));}finally{input.dispose();}
}

class GlobalSearchPage extends StatefulWidget{
  const GlobalSearchPage({super.key,required this.controller});
  final AppController controller;
  @override
  State<GlobalSearchPage> createState()=>_GlobalSearchPageState();
}
class _GlobalSearchPageState extends State<GlobalSearchPage>{
  final input=TextEditingController();String query='',kind='';
  @override
  void dispose(){input.dispose();super.dispose();}
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('全局搜索')),
    body:Column(children:[Padding(padding:const EdgeInsets.all(16),child:TextField(controller:input,
      textInputAction:TextInputAction.search,onSubmitted:(v)=>setState(()=>query=v.trim()),
      decoration:InputDecoration(labelText:'名称、电话、邮箱、合同编号或内容',suffixIcon:IconButton(tooltip:'搜索',
        icon:const Icon(Icons.search),onPressed:()=>setState(()=>query=input.text.trim()))))),
      SingleChildScrollView(scrollDirection:Axis.horizontal,padding:const EdgeInsets.symmetric(horizontal:16),child:Row(children:[
        for(final k in ['','客户','联系人','商机','联系','任务','购买'])Padding(padding:const EdgeInsets.only(right:8),child:ChoiceChip(
          label:Text(k.isEmpty?'全部类型':k),selected:kind==k,onSelected:(_)=>setState(()=>kind=k))),
      ])),
      Expanded(child:query.isEmpty?const EmptyState('输入关键词后搜索本机业务资料'):SalesRecords(key:ValueKey(jsonEncode([query,kind])),controller:widget.controller,
        load:(offset)=>widget.controller.db.globalSearch(query,offset:offset,kind:kind),builder:(r)=>Card(child:ListTile(
          title:Text('[${r.text('kind')}] ${r.text('title')}'),subtitle:Text('${r.text('customer_name')}\n${r.text('detail')}',maxLines:4,overflow:TextOverflow.ellipsis),
          onTap:()=>openPage(context,SalesSearchResultPage(controller:widget.controller,result:r)))))),
    ]));
}

class SalesSearchResultPage extends StatelessWidget{
  const SalesSearchResultPage({super.key,required this.controller,required this.result});
  final AppController controller;
  final CrmRecord result;
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(result.text('kind'))),body:ListView(
    padding:const EdgeInsets.all(16),children:[ValueLine('客户',result.text('customer_name')),
      ValueLine('名称',result.text('title')),ValueLine('时间',displayTime(result.values['at'])),
      ValueLine('内容',result.text('detail')),
      FilledButton(onPressed:()=>openPage(context,CustomerDetailPage(controller:controller,customerId:result.text('customer_id'))),child:const Text('打开客户档案')),
    ]));
}

class CustomerTimelinePage extends StatefulWidget{
  const CustomerTimelinePage({super.key,required this.controller,required this.customerId});
  final AppController controller;final String customerId;
  @override
  State<CustomerTimelinePage> createState()=>_CustomerTimelinePageState();
}
class _CustomerTimelinePageState extends State<CustomerTimelinePage>{
  String kind='';
  DateTime? from,through;
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('客户活动时间轴')),
    body:SalesRecords(key:ValueKey(jsonEncode([kind,from?.toIso8601String(),through?.toIso8601String()])),
      controller:widget.controller,load:(offset)=>widget.controller.db.customerTimeline(widget.customerId,offset:offset,kind:kind,from:from,through:through),
      header:Column(children:[
        DropdownButtonFormField<String>(initialValue:kind,decoration:const InputDecoration(labelText:'活动类型'),
          items:[for(final k in ['','联系','购买','任务','商机','资料变更'])DropdownMenuItem(value:k,child:Text(k.isEmpty?'全部活动':k))],
          onChanged:(v){if(v!=null)setState(()=>kind=v);}),const SizedBox(height:12),
        DateField(label:'开始日期（含）',value:from,dateOnly:true,clearable:true,onChanged:(v)=>setState(()=>from=v)),
        DateField(label:'结束日期（含）',value:through,dateOnly:true,clearable:true,onChanged:(v)=>setState(()=>through=v)),
        if(kind.isNotEmpty||from!=null||through!=null)TextButton(onPressed:()=>setState((){kind='';from=null;through=null;}),child:const Text('清除活动筛选')),
        const Padding(padding:EdgeInsets.only(bottom:12),child:Text('日期按设备本地日历筛选。联系按实际时间，任务按计划时间，购买按业务日期，商机按最后修改时间排列。')),
      ]),
      builder:(r)=>Card(child:ListTile(leading:const Icon(Icons.timeline),title:Text('${r.text('kind')} · ${r.text('title')}'),
        subtitle:Text('${r.text('kind')=='购买'?r.text('at').split('T').first:displayTime(r.values['at'])}\n${taskStates[r.text('detail')]??dealStages[r.text('detail')]??r.text('detail')}',maxLines:4,overflow:TextOverflow.ellipsis),
        onTap:()=>openPage(context,InfoPage(title:r.text('title'),body:'${r.text('kind')} · ${r.text('at')}\n\n${taskStates[r.text('detail')]??dealStages[r.text('detail')]??r.text('detail')}'))))));
}

class CustomerReviewPage extends StatelessWidget{
  const CustomerReviewPage({super.key,required this.controller,this.recycle=false});
  final AppController controller;final bool recycle;
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(recycle?'客户回收站':'重复客户检查')),
    body:SalesRecords(controller:controller,load:(offset)=>recycle?controller.db.recycledCustomers(offset:offset):controller.db.duplicateCustomers(offset:offset),
      header:Padding(padding:const EdgeInsets.only(bottom:12),child:Text(recycle?
        '客户及关联资料保留，不自动清理。恢复后原任务时间和状态保持；未来任务重新参与提醒，逾期任务可在待办处理。':
        '根据同名、相同电话地区/号码/分机或邮箱发现疑似重复客户。同名或共享电话可能属于不同客户，请打开档案核对后手工整理。')),
      builder:(c)=>Card(child:ListTile(title:Text(c.text('name')),subtitle:Text(recycle?'移入时间：${displayTime(c.values['deleted_at'])}':c.text('duplicate_reason')),
        onTap:recycle?null:()=>openPage(context,CustomerDetailPage(controller:controller,customerId:c.id)),
        trailing:recycle?TextButton(child:const Text('恢复'),onPressed:()async{
          if(!await confirmAction(context,'恢复客户？','恢复“${c.text('name')}”及其关联资料，原待办继续保留。')||!context.mounted)return;
          await performAction(context,()async{
            await controller.db.restoreCustomer(c);
            controller.changed();
            await controller.notifications.reconcile();
          });
        }):const Icon(Icons.chevron_right)))));
}

import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/countries.dart';
import '../core/database.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/customer_identity.dart';
import 'customer_pages.dart';

class StatisticsPage extends StatefulWidget {
  const StatisticsPage({super.key,required this.controller,this.scope=const RegionScope(),
    this.rangeStart,this.rangeEnd,this.title='联系统计'});
  final AppController controller;
  final RegionScope scope;
  final DateTime? rangeStart,rangeEnd;
  final String title;
  @override
  State<StatisticsPage> createState()=>_StatisticsPageState();
}

class _StatisticsPageState extends State<StatisticsPage> {
  int months=1;
  late DateTime start,end;
  late Future<RegionalReport> result;
  @override
  void initState(){super.initState();refresh();widget.controller.addListener(reload);}
  @override
  void dispose(){widget.controller.removeListener(reload);super.dispose();}
  void refresh(){
    end=widget.rangeEnd??DateTime.now();start=widget.rangeStart??monthStartBoundary(end,months);
    result=widget.controller.db.regionalStatistics(start,end,widget.scope);
  }
  void reload(){if(mounted)setState(()=>result=widget.controller.db.regionalStatistics(start,end,widget.scope));}
  Future<void> drill(RegionalReport report)async{
    await openPage(context,Scaffold(appBar:AppBar(title:Text('${widget.title} · 客户名单')),
      body:ListView(padding:const EdgeInsets.all(16),children:[
        Text('${timeLabel(start)} 至 ${timeLabel(end)}'),
        if(report.customers.isEmpty)const EmptyState('该范围没有实际联系客户'),
        for(final c in report.customers)ListTile(title:CustomerIdentity(customer:c),
          subtitle:Text('${customerLocality(c)} · ${c.integer('interaction_count')} 次联系'),
          trailing:const Icon(Icons.chevron_right),onTap:()=>openPage(context,CustomerDetailPage(controller:widget.controller,customerId:c.id))),
      ])));
  }
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.title),actions:[
    IconButton(tooltip:'刷新统计',onPressed:()=>setState(refresh),icon:const Icon(Icons.refresh))]),
    body:ListView(padding:const EdgeInsets.all(16),children:[
      const Text('按客户当前归属地区 · 设备本地日历'),
      if(widget.rangeStart==null)Wrap(spacing:8,children:[for(final n in [1,2,3])ChoiceChip(label:Text('近$n个月'),
        selected:months==n,onSelected:(_)=>setState((){months=n;refresh();}))]),
      const SizedBox(height:12),Text('${timeLabel(start)} 至 ${timeLabel(end)}'),
      const SizedBox(height:16),FutureBuilder<RegionalReport>(future:result,builder:(context,snapshot){
        if(snapshot.hasError)return EmptyState('统计读取失败',action:TextButton(onPressed:reload,child:const Text('重试')));
        if(snapshot.connectionState!=ConnectionState.done || !snapshot.hasData)return const Center(child:CircularProgressIndicator());
        final report=snapshot.data!;
        return Column(children:[
          Section('本期实际联系',children:[
            ListTile(title:const Text('联系客户数'),trailing:Text('${report.customers.length}'),onTap:()=>drill(report)),
            ListTile(title:const Text('联系次数'),trailing:Text('${report.interactions}'))]),
          if(report.groups.isNotEmpty)Section(widget.scope.countryCode==null?'按国家/地区':'按下级地区',children:[
            for(final group in report.groups)ListTile(title:Text(group.label),
              subtitle:Text('${group.customers} 个客户 · ${group.interactions} 次联系'),trailing:const Icon(Icons.chevron_right),
              onTap:()=>openPage(context,StatisticsPage(controller:widget.controller,scope:group.scope,rangeStart:start,rangeEnd:end,title:group.label))),
          ]),
          if(report.customers.isEmpty)const EmptyState('暂无实际联系记录'),
          const Text('未确认国家、未匹配地区及本级归属均保留独立分组。国家下按各自可用层级下钻；新加坡无需省市区。'),
        ]);
      }),
    ]));
}

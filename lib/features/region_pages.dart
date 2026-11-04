import 'dart:convert';

import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/countries.dart';
import '../core/database.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/customer_identity.dart';

class CustomerAddressHistoryPage extends StatelessWidget {
  const CustomerAddressHistoryPage({super.key,required this.controller,required this.customerId});
  final AppController controller;
  final String customerId;
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('地址变更历史')),
    body:FutureBuilder<List<CrmRecord>>(future:controller.db.customerAddressHistory(customerId),builder:(context,snapshot){
      if(snapshot.hasError)return const EmptyState('地址历史读取失败');
      if(!snapshot.hasData)return const Center(child:CircularProgressIndicator());
      return ListView(padding:const EdgeInsets.all(16),children:[
        if(snapshot.data!.isEmpty)const EmptyState('暂无切换国家/地区前的原地址'),
        for(final r in snapshot.data!)Builder(builder:(_){
          final old=CrmRecord(Map<String,Object?>.from(jsonDecode(r.text('snapshot_json')) as Map));
          return Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            CustomerCountryBadge(code:old.text('country_code')),
            Text('保存于 ${displayTime(r.values['changed_at'])} 之前的地址'),
            Text(customerLocality(old)),ValueLine('详细地址',old.text('address')),ValueLine('邮政编码',old.text('postal_code')),
          ])));
        }),
        if(snapshot.data!.length>=200)const Text('当前展示最近200条，完整历史可通过Excel导出。'),
        const Text('需要恢复时，请进入“编辑客户 → 查看并恢复原地址历史”，确认后再保存。'),
      ]);
    }));
}

Future<String?> pickCountry(BuildContext context) => Navigator.of(context).push<String>(
  MaterialPageRoute(builder:(_)=>const CountryPickerPage()));

class CountryPickerPage extends StatefulWidget {
  const CountryPickerPage({super.key});
  @override
  State<CountryPickerPage> createState()=>_CountryPickerPageState();
}
class _CountryPickerPageState extends State<CountryPickerPage> {
  String query='';
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('选择客户所在国家/地区')),
    body:Column(children:[Padding(padding:const EdgeInsets.all(16),child:TextField(
      decoration:const InputDecoration(labelText:'搜索名称或代码',prefixIcon:Icon(Icons.search)),
      onChanged:(v)=>setState(()=>query=v.trim().toLowerCase()))),
      Expanded(child:ListView(children:[
        for(final p in countryProfiles.where((p)=>p.code.isNotEmpty&&
          ('${p.name} ${p.code}').toLowerCase().contains(query)))
          ListTile(title:Text(p.name),subtitle:Text(p.code),trailing:const Icon(Icons.chevron_right),
            onTap:()=>Navigator.pop(context,p.code)),
      ])),
    ]));
}

class CustomerCountryField extends StatelessWidget {
  const CustomerCountryField({super.key,required this.code,required this.onChanged});
  final String code;
  final Future<void> Function(String) onChanged;
  @override
  Widget build(BuildContext context)=>Padding(padding:const EdgeInsets.only(bottom:14),
    child:FormField<String>(key:ValueKey('customer-country:$code'),initialValue:code,
      validator:(v)=>v==null||v.isEmpty?'请选择客户所在国家/地区':null,
      builder:(field)=>InputDecorator(decoration:InputDecoration(labelText:'国家/地区（必选）',
        errorText:field.errorText,suffixIcon:const Icon(Icons.chevron_right)),
        child:InkWell(onTap:()async{
          final selected=await pickCountry(context);
          if(selected!=null&&context.mounted)await onChanged(selected);
        },child:Padding(padding:const EdgeInsets.symmetric(vertical:12),
          child:Text(code.isEmpty?'请选择客户所在国家/地区':countryLabel(code)))))));
}

class LocalitySelection {
  const LocalitySelection(this.regionId,this.values);
  final String? regionId;
  final Map<String,String> values;
}

Future<LocalitySelection?> editLocality(BuildContext context,AppController controller,
  String country,String? regionId,Map<String,String> values)=>Navigator.of(context).push<LocalitySelection>(
    MaterialPageRoute(builder:(_)=>LocalityEditor(controller:controller,country:country,regionId:regionId,values:values)));

class LocalityEditor extends StatefulWidget {
  const LocalityEditor({super.key,required this.controller,required this.country,required this.values,this.regionId});
  final AppController controller;
  final String country;
  final String? regionId;
  final Map<String,String> values;
  @override
  State<LocalityEditor> createState()=>_LocalityEditorState();
}
class _LocalityEditorState extends State<LocalityEditor> {
  static const keys=['province','city','district'];
  late final fields={for(final k in keys)k:TextEditingController(text:widget.values[k]??'')};
  late String? regionId=widget.regionId;
  int depth=0;
  bool loaded=false,manual=false;
  @override
  void initState(){super.initState();load();}
  Future<void> load()async{
    await performAction(context,()async{
      final path=regionId==null?<CrmRecord>[]:await widget.controller.db.regionPath(regionId!);
      if(mounted)setState((){depth=path.length;loaded=true;});
    });
  }
  @override
  void dispose(){for(final c in fields.values){c.dispose();}super.dispose();}
  String get summary=>keys.map((k)=>fields[k]!.text.trim()).where((s)=>s.isNotEmpty).join(' · ');
  Future<void> choose()async{
    final path=await pickRegion(context,widget.controller,widget.country);
    if(path==null||path.isEmpty||!mounted)return;
    setState((){
      regionId=path.last.id;depth=path.length;
      fields['province']!.text=path.first.text('name');
      fields['city']!.text=path.length>1?path[1].text('name'):'';
      fields['district']!.text=path.skip(2).map((r)=>r.text('name')).join(' / ');
    });
  }
  Widget manualField(int index){
    final locked=regionId!=null&&index<depth;
    return Padding(padding:const EdgeInsets.only(bottom:14),child:TextFormField(
      controller:fields[keys[index]],readOnly:locked,
      decoration:InputDecoration(labelText:countryProfile(widget.country).labels[index],
        helperText:locked?'已选标准地区，请通过地区选择修改':null),onChanged:(_)=>setState((){})));
  }
  @override
  Widget build(BuildContext context){
    final slots=manualRegionSlots(widget.country);
    final extra=[for(var i=0;i<3;i++)if(!slots.contains(i)&&
      (fields[keys[i]]!.text.isNotEmpty||widget.country=='US'&&i==2))i];
    return Scaffold(appBar:AppBar(title:Text('${countryLabel(widget.country)} · 所在地'),actions:[
      TextButton(onPressed:!loaded?null:()=>Navigator.pop(context,LocalitySelection(regionId,
        {for(final k in keys)k:fields[k]!.text.trim()})),child:const Text('确定')),
    ]),body:ListView(padding:const EdgeInsets.all(16),children:[
      Text('当前国家/地区：${countryLabel(widget.country)}'),const SizedBox(height:16),
      if(!loaded)TextButton(onPressed:load,child:const Text('读取所在地 / 重试')),
      if(summary.isNotEmpty)Card(child:ListTile(title:Text(summary),
        subtitle:Text(regionId==null?'手工所在地，尚未关联标准地区':'已选标准地区，下级可补充'))),
      OutlinedButton.icon(onPressed:loaded?choose:null,icon:const Icon(Icons.public),
        label:Text(widget.country=='MO'?'选择离线地理分组':'搜索或选择离线地区')),
      TextButton(onPressed:!loaded?null:()=>setState(()=>manual=!manual),
        child:Text(manual?'收起手工补充':'没有找到？补充手工所在地')),
      if(manual)...[
        const Text('只需填写适用字段；标准上级保持不变，下级可留空。'),
        const SizedBox(height:14),for(final i in slots)manualField(i),
        if(regionId!=null)TextButton(onPressed:()=>setState((){regionId=null;depth=0;}),
          child:const Text('解除标准关联并手工编辑')),
      ],
      if(extra.isNotEmpty)ExpansionTile(title:const Text('补充地区原文（选填）'),
        children:[for(final i in extra)manualField(i)]),
      const SizedBox(height:12),
      const Text('可只确认国家/地区，所在地稍后补充。地区字典按来源覆盖，详细门牌和楼宇房号请在客户表单填写。'),
    ]));
  }
}

Widget countryField(String code, ValueChanged<String> changed, {String label = '国家/地区'}) =>
  Padding(padding: const EdgeInsets.only(bottom: 14), child: DropdownButtonFormField<String>(
    key: ValueKey('$label:$code'), initialValue: code, isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: countryProfiles.map((p) => DropdownMenuItem(value: p.code, child: Text(p.name))).toList(),
    onChanged: (v) { if (v!=null) changed(v); }));

Future<List<CrmRecord>?> pickRegion(BuildContext context, AppController controller, String country) =>
  Navigator.of(context).push<List<CrmRecord>>(MaterialPageRoute(builder: (_) =>
    RegionPicker(controller: controller, country: country)));

class RegionPicker extends StatefulWidget {
  const RegionPicker({super.key, required this.controller, required this.country});
  final AppController controller;
  final String country;
  @override
  State<RegionPicker> createState() => _RegionPickerState();
}

class _RegionPickerState extends State<RegionPicker> {
  final search = TextEditingController();
  List<CrmRecord> path = [];
  late Future<List<CrmRecord>> result = widget.controller.db.regionChildren(widget.country);
  int request = 0;
  void load() => setState(() => result = widget.controller.db.regionChildren(widget.country,
    parentId: path.isEmpty ? null : path.last.id, query: search.text));
  @override
  void dispose() { request++; search.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(countryProfile(widget.country).name)),
    body: Column(children: [
      Padding(padding: const EdgeInsets.all(16), child: TextField(controller: search,
        decoration: const InputDecoration(labelText: '搜索本地名称 / Latin name（最多200项）', prefixIcon: Icon(Icons.search)),
        onChanged: (_) => load())),
      SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
        TextButton(onPressed: () { path = []; search.clear(); load(); }, child: const Text('全部地区')),
        for (var i=0;i<path.length;i++) TextButton(onPressed: () {
          path = path.take(i+1).toList(); search.clear(); load();
        }, child: Text('› ${path[i].text('name')}')),
      ])),
      if (path.isNotEmpty) Padding(padding: const EdgeInsets.all(12), child: FilledButton(
        onPressed: () => Navigator.pop(context,path), child: Text('选择 ${path.last.text('name')}（含下级）'))),
      Expanded(child: FutureBuilder<List<CrmRecord>>(future: result,builder: (context,snapshot) {
        if(snapshot.hasError) return EmptyState('地区资料读取失败',action: TextButton(onPressed:load,child:const Text('重试')));
        if(snapshot.connectionState!=ConnectionState.done || !snapshot.hasData) return const Center(child:CircularProgressIndicator());
        final rows=snapshot.data!;
        return ListView(children:[
          if(rows.isEmpty) const EmptyState('没有更多标准地区，可选择当前地区，详细地址仍可手工补充。'),
          for(final r in rows) ListTile(title:Text(r.text('name')),
            subtitle:Text([r.text('latin_name'),r.text('display_path')].where((s)=>s.isNotEmpty).join('\n')),
            isThreeLine:true,trailing:const Icon(Icons.chevron_right),onTap:() async {
              final current=++request;
              await performAction(context,() async {
                final selected=await widget.controller.db.regionPath(r.id);
                if(!mounted || current!=request) return;
                path=selected;search.clear();load();
              });
            }),
        ]);
      })),
    ]));
}

class RegionInformationPage extends StatelessWidget {
  const RegionInformationPage({super.key,required this.controller});
  final AppController controller;
  @override
  Widget build(BuildContext context) => Scaffold(appBar:AppBar(title:const Text('地区资料')),
    body:ListView(padding:const EdgeInsets.all(16),children:[
      const Text('离线地址地区资料 · 2026-10-30\nGoogle LLC，CC BY 4.0。来自 Google libaddressinput 地址元数据，经ClCrm筛选和整理，按可用范围提供地区和本地/拉丁名称。不是完整行政区划或地址真实性验证。\n\n中国大陆、日韩、港澳、新加坡及美加墨使用各自地址配置。无对应标准地区时可保存原文，之后补全；新加坡无需省市区。澳门另提供ClCrm编排的半岛、氹仔、路环、路氹地理浏览分组，不是行政层级。\n\n旧客户不自动认定国家，旧购买不自动关联商品。地区统计按客户当前归属计算。\n\n来源：https://chromium-i18n.appspot.com/ssl-address\n许可：https://creativecommons.org/licenses/by/4.0/'),
      const SizedBox(height:16),
      for(final country in countryProfiles.where((p)=>p.code.isNotEmpty)) ListTile(
        title:Text(country.name),subtitle:Text(country.labels.isEmpty ? '详细地址及邮编' : country.labels.join(' → ')),
        trailing:const Icon(Icons.chevron_right),onTap:()=>pickRegion(context,controller,country.code)),
    ]));
}

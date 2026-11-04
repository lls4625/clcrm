import 'dart:async';

import 'package:flutter/material.dart' hide DataRow;

import '../app_controller.dart';
import '../core/countries.dart';
import '../core/database.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/customer_identity.dart';
import 'customer_pages.dart';

String categoryPath(String? id,List<CrmRecord> categories) {
  final names=<String>[];
  final visited=<String>{};
  while(id!=null && visited.add(id)) {
    final found=categories.where((c)=>c.id==id);
    if(found.isEmpty) break;
    final c=found.first;names.insert(0,c.text('name'));id=c.values['parent_id'] as String?;
  }
  return names.isEmpty ? '未分类' : names.join(' / ');
}

Widget currencyField(String value,ValueChanged<String> changed) => Padding(
  padding:const EdgeInsets.only(bottom:14),child:DropdownButtonFormField<String>(
    key:ValueKey('currency:$value'),initialValue:value,isExpanded:true,
    decoration:const InputDecoration(labelText:'币种'),
    items:currencyCodes.map((c)=>DropdownMenuItem(value:c,child:Text(c.isEmpty?'币种未确认':c))).toList(),
    onChanged:(v){if(v!=null)changed(v);}));

Future<CrmRecord?> pickProduct(BuildContext context,AppController controller) =>
  Navigator.of(context).push<CrmRecord>(MaterialPageRoute(builder:(_)=>ProductsPage(controller:controller,selecting:true)));

class ProductsPage extends StatefulWidget {
  const ProductsPage({super.key,required this.controller,this.selecting=false});
  final AppController controller;
  final bool selecting;
  @override
  State<ProductsPage> createState()=>_ProductsPageState();
}
class _ProductsPageState extends State<ProductsPage> {
  final search=TextEditingController();
  Timer? debounce;
  List<CrmRecord> rows=[],categories=[];
  String? category;
  String? error;
  bool loading=true,more=false;
  int request=0;
  @override
  void initState(){super.initState();widget.controller.addListener(reload);reload();}
  void reload(){load();}
  @override
  void dispose(){request++;debounce?.cancel();search.dispose();widget.controller.removeListener(reload);super.dispose();}
  Future<void> load({bool append=false}) async {
    final current=++request;
    setState((){loading=true;error=null;});
    try {
      final cats=await widget.controller.db.productCategories();
      final data=await widget.controller.db.products(query:search.text,categoryId:category,
        onlyEnabled:widget.selecting,offset:append?rows.length:0);
      if(!mounted||current!=request)return;
      setState((){categories=cats;rows=append?[...rows,...data.records]:data.records;more=data.hasMore;loading=false;});
    }catch(_){if(mounted&&current==request)setState((){loading=false;error='商品读取失败';});}
  }
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.selecting?'选择商品':'商品资料'),actions:[
    IconButton(tooltip:'商品分类',onPressed:()=>openPage(context,ProductCategoriesPage(controller:widget.controller)),icon:const Icon(Icons.account_tree_outlined)),
    IconButton(tooltip:'新增商品',onPressed:()=>openPage(context,ProductEditor(controller:widget.controller)),icon:const Icon(Icons.add)),
  ]),body:Column(children:[
    Padding(padding:const EdgeInsets.all(16),child:TextField(controller:search,
      decoration:const InputDecoration(labelText:'名称、编码、规格',prefixIcon:Icon(Icons.search)),
      onChanged:(_){debounce?.cancel();debounce=Timer(const Duration(milliseconds:250),reload);})),
    Padding(padding:const EdgeInsets.symmetric(horizontal:16),child:DropdownButton<String>(value:category??'',isExpanded:true,
      items:[const DropdownMenuItem(value:'',child:Text('全部分类（包含下级）')),
        for(final c in categories)DropdownMenuItem(value:c.id,child:Text('${categoryPath(c.id,categories)}${c.flag('enabled')?'':' · 已停用'}',overflow:TextOverflow.ellipsis))],
      onChanged:(v){category=v==''?null:v;load();})),
    if(loading)const LinearProgressIndicator(),
    Expanded(child:error!=null?EmptyState(error!,action:TextButton(onPressed:reload,child:const Text('重试'))):ListView(children:[
      if(rows.isEmpty&&!loading)const EmptyState('暂无商品，可新增商品或继续使用购买名称原文'),
      for(final p in rows)ListTile(title:Text('${p.text('name')}${p.flag('enabled')?'':' · 已停用'}'),
        subtitle:Text([p.text('code'),categoryPath(p.values['product_category_id'] as String?,categories),
          p.text('specification'),if(p.text('price_text').isNotEmpty)'${p.text('price_text')} ${p.text('currency_code')}'].where((s)=>s.isNotEmpty).join(' · ')),
        trailing:const Icon(Icons.chevron_right),onTap:(){
          if(widget.selecting){Navigator.pop(context,p);}else{openPage(context,ProductDetailPage(controller:widget.controller,product:p));}
        }),
      if(more)TextButton(onPressed:loading?null:()=>load(append:true),child:const Text('加载更多')),
    ])),
  ]));
}

class ProductEditor extends StatefulWidget {
  const ProductEditor({super.key,required this.controller,this.product});
  final AppController controller;
  final CrmRecord? product;
  @override
  State<ProductEditor> createState()=>_ProductEditorState();
}
class _ProductEditorState extends State<ProductEditor> {
  final form=GlobalKey<FormState>();
  late final fields={for(final key in ['name','code','specification','unit','price_text','note'])key:TextEditingController(text:widget.product?.text(key)??'')};
  late String type=widget.product?.text('product_type')??'physical';
  late String currency=widget.product?.text('currency_code')??'';
  late String? category=widget.product?.values['product_category_id'] as String?;
  late String? business=widget.product?.values['business_category_id'] as String?;
  late bool enabled=widget.product?.flag('enabled')??true;
  List<CrmRecord> categories=[],businesses=[];
  bool loaded=false;
  @override
  void initState(){super.initState();load();}
  Future<void> load()async{await performAction(context,()async{
    final c=await widget.controller.db.productCategories();final b=await widget.controller.db.categories();
    if(mounted)setState((){categories=c;businesses=b;loaded=true;});
  });}
  @override
  void dispose(){for(final c in fields.values){c.dispose();}super.dispose();}
  Future<void> save()async{
    if(!loaded)throw const UserFacingError('类别尚未读取，请重试');
    final matches=await widget.controller.db.connection.query('products',where:'name=? AND id<>? AND deleted_at IS NULL',
      whereArgs:[fields['name']!.text.trim(),widget.product?.id??''],limit:1);
    if(matches.isNotEmpty){
      if(!mounted)return;
      if(!await confirmAction(context,'存在同名商品','仍保存为独立商品？',confirm:'仍然保存'))throw const UserFacingError('已取消，编辑内容已保留');
    }
    await widget.controller.db.saveProduct({for(final e in fields.entries)e.key:e.value.text.trim(),
      'product_type':type,'product_category_id':category,'business_category_id':business,
      'currency_code':currency,'enabled':enabled?1:0},existing:widget.product);
    widget.controller.changed();
  }
  @override
  Widget build(BuildContext context)=>EditorScaffold(title:widget.product==null?'新增商品':'编辑商品',formKey:form,onSave:save,children:[
    textField(fields['name']!,'商品或服务名称',isRequired:true),textField(fields['code']!,'商品编码（选填，不能重复）'),
    DropdownButtonFormField<String>(initialValue:type,decoration:const InputDecoration(labelText:'商品类型'),
      items:const[DropdownMenuItem(value:'physical',child:Text('实物')),DropdownMenuItem(value:'software',child:Text('软件')),DropdownMenuItem(value:'service',child:Text('服务'))],onChanged:(v)=>setState(()=>type=v!)),
    if(!loaded)TextButton(onPressed:load,child:const Text('读取类别 / 重试')),
    DropdownButtonFormField<String>(key:ValueKey('product-category:$loaded:$category'),initialValue:loaded?(category??''):'',isExpanded:true,
      decoration:const InputDecoration(labelText:'自定义商品分类'),items:[const DropdownMenuItem(value:'',child:Text('未分类')),
        for(final c in categories.where((c)=>c.flag('enabled')||c.id==category))DropdownMenuItem(value:c.id,child:Text(categoryPath(c.id,categories),overflow:TextOverflow.ellipsis))],
      onChanged:!loaded?null:(v)=>setState(()=>category=v==''?null:v)),
    DropdownButtonFormField<String>(key:ValueKey('product-business:$loaded:$business'),initialValue:loaded?(business??''):'',isExpanded:true,
      decoration:const InputDecoration(labelText:'默认业务类别（购买时可修改）'),items:[const DropdownMenuItem(value:'',child:Text('未指定')),
        for(final c in businesses.where((c)=>c.flag('enabled')||c.id==business))DropdownMenuItem(value:c.id,child:Text(c.text('name')))],
      onChanged:!loaded?null:(v)=>setState(()=>business=v==''?null:v)),
    const SizedBox(height:14),textField(fields['specification']!,'规格型号'),textField(fields['unit']!,'默认计量单位（如件、套、次）'),
    textField(fields['price_text']!,'参考价格（非成交金额）',keyboard:const TextInputType.numberWithOptions(decimal:true)),
    currencyField(currency,(v)=>setState(()=>currency=v)),textField(fields['note']!,'备注',lines:3),
    SwitchListTile(title:const Text('启用商品'),subtitle:const Text('停用后仍保留历史购买'),value:enabled,onChanged:(v)=>setState(()=>enabled=v)),
  ]);
}

class ProductDetailPage extends StatefulWidget {
  const ProductDetailPage({super.key,required this.controller,required this.product});
  final AppController controller;
  final CrmRecord product;
  @override
  State<ProductDetailPage> createState()=>_ProductDetailPageState();
}
class _ProductDetailPageState extends State<ProductDetailPage> {
  late CrmRecord product=widget.product;
  late Future<List<CrmRecord>> customers=widget.controller.db.productCustomers(product.id);
  Future<void> edit()async{
    await openPage(context,ProductEditor(controller:widget.controller,product:product));
    if(!mounted)return;
    await performAction(context,()async{
      final rows=await widget.controller.db.connection.query('products',where:'id=?',whereArgs:[product.id]);
      if(mounted&&rows.isNotEmpty)setState((){product=CrmRecord(rows.single);customers=widget.controller.db.productCustomers(product.id);});
    });
  }
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(product.text('name')),actions:[
    IconButton(tooltip:'编辑商品',onPressed:edit,icon:const Icon(Icons.edit_outlined)),
  ]),body:ListView(padding:const EdgeInsets.all(16),children:[
    Section('商品资料',children:[for(final e in {'code':'编码','specification':'规格','unit':'默认单位','price_text':'参考价格','currency_code':'币种','note':'备注'}.entries)ValueLine(e.value,product.text(e.key)),
      ValueLine('状态',product.flag('enabled')?'启用':'已停用')]),
    Section('相关购买客户',children:[FutureBuilder<List<CrmRecord>>(future:customers,builder:(context,snapshot){
      if(snapshot.hasError)return const EmptyState('相关客户读取失败');
      if(!snapshot.hasData)return const LinearProgressIndicator();
      if(snapshot.data!.isEmpty)return const EmptyState('暂无关联此商品的购买记录');
      return Column(children:[for(final c in snapshot.data!)ListTile(title:CustomerIdentity(customer:c),subtitle:Text(customerLocality(c)),
        onTap:()=>openPage(context,CustomerDetailPage(controller:widget.controller,customerId:c.id)))]);
    })]),
  ]));
}

class ProductCategoriesPage extends StatefulWidget {
  const ProductCategoriesPage({super.key,required this.controller});
  final AppController controller;
  @override
  State<ProductCategoriesPage> createState()=>_ProductCategoriesPageState();
}
class _ProductCategoriesPageState extends State<ProductCategoriesPage> {
  late Future<List<CrmRecord>> result=widget.controller.db.productCategories();
  Future<void> edit([CrmRecord? category])async{
    await openPage(context,ProductCategoryEditor(controller:widget.controller,category:category));
    if(mounted)setState(()=>result=widget.controller.db.productCategories());
  }
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('自定义商品分类'),actions:[
    IconButton(tooltip:'新增分类',onPressed:()=>edit(),icon:const Icon(Icons.add))]),
    body:FutureBuilder<List<CrmRecord>>(future:result,builder:(context,snapshot){
      if(snapshot.hasError)return EmptyState('分类读取失败',action:TextButton(onPressed:()=>setState(()=>result=widget.controller.db.productCategories()),child:const Text('重试')));
      if(!snapshot.hasData)return const Center(child:CircularProgressIndicator());
      final list=snapshot.data!;
      return ListView(children:[if(list.isEmpty)const EmptyState('暂无分类，点击右上角新增'),
        for(final c in list)ListTile(title:Text(categoryPath(c.id,list)),subtitle:Text('排序 ${c.integer('sort_order')} · ${c.flag('enabled')?'启用':'已停用'}'),
          trailing:const Icon(Icons.edit_outlined),onTap:()=>edit(c))]);
    }));
}

class ProductCategoryEditor extends StatefulWidget {
  const ProductCategoryEditor({super.key,required this.controller,this.category});
  final AppController controller;
  final CrmRecord? category;
  @override
  State<ProductCategoryEditor> createState()=>_ProductCategoryEditorState();
}
class _ProductCategoryEditorState extends State<ProductCategoryEditor> {
  final form=GlobalKey<FormState>();
  late final name=TextEditingController(text:widget.category?.text('name')??'');
  late final order=TextEditingController(text:widget.category?.text('sort_order')??'0');
  late String? parent=widget.category?.values['parent_id'] as String?;
  late bool enabled=widget.category?.flag('enabled')??true;
  List<CrmRecord> list=[];
  bool loaded=false;
  @override
  void initState(){super.initState();load();}
  Future<void> load()async{await performAction(context,()async{
    final rows=await widget.controller.db.productCategories();if(mounted)setState((){list=rows;loaded=true;});
  });}
  @override
  void dispose(){name.dispose();order.dispose();super.dispose();}
  @override
  Widget build(BuildContext context)=>EditorScaffold(title:widget.category==null?'新增商品分类':'编辑商品分类',formKey:form,
    onSave:()async{
      if(!loaded)throw const UserFacingError('上级分类尚未读取');
      if(int.tryParse(order.text.trim())==null)throw const UserFacingError('排序需为整数');
      await widget.controller.db.saveProductCategory({'name':name.text,'parent_id':parent,'sort_order':order.text,'enabled':enabled?1:0},existing:widget.category);
      widget.controller.changed();
    },children:[textField(name,'分类名称',isRequired:true),
      if(!loaded)TextButton(onPressed:load,child:const Text('读取上级分类 / 重试')),
      DropdownButtonFormField<String>(key:ValueKey('parent:$loaded:$parent'),initialValue:loaded?(parent??''):'',isExpanded:true,
        decoration:const InputDecoration(labelText:'上级分类'),items:[const DropdownMenuItem(value:'',child:Text('顶级分类')),
          for(final c in list.where((c)=>c.id!=widget.category?.id&&(c.flag('enabled')||c.id==parent)))DropdownMenuItem(value:c.id,child:Text(categoryPath(c.id,list),overflow:TextOverflow.ellipsis))],
        onChanged:!loaded?null:(v)=>setState(()=>parent=v==''?null:v)),
      const SizedBox(height:14),textField(order,'排序（较小靠前）',keyboard:const TextInputType.numberWithOptions(signed:true)),
      SwitchListTile(title:const Text('启用分类'),subtitle:const Text('停用不影响子分类和历史资料，需分别维护'),value:enabled,onChanged:(v)=>setState(()=>enabled=v)),
    ]);
}

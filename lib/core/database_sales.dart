part of 'database.dart';

const lifecycleLabels = {'unclassified':'未分层','lead':'潜在客户','active':'合作客户','dormant':'休眠客户','lost':'流失客户'};
const dealStages = {'new':'需求确认','proposal':'方案报价','negotiation':'商务洽谈','won':'赢单','lost':'输单'};
const segmentLabels = {'all':'全部客户','never':'从未联系','stale':'长期未联系','unplanned':'未安排跟进','overdue':'跟进逾期','open_deal':'有在途商机'};

Future<void> _upgradeSales(Database db) async {
  await db.execute("ALTER TABLE customers ADD COLUMN lifecycle TEXT NOT NULL DEFAULT 'unclassified'");
  await db.execute("ALTER TABLE customers ADD COLUMN followup_days INTEGER NOT NULL DEFAULT 30");
  await db.execute('''CREATE TABLE opportunities (
    id TEXT PRIMARY KEY, customer_id TEXT NOT NULL REFERENCES customers(id),
    title TEXT NOT NULL, stage TEXT NOT NULL, amount_minor INTEGER NOT NULL,
    currency_code TEXT NOT NULL, probability INTEGER NOT NULL,
    expected_on TEXT NOT NULL, loss_reason TEXT NOT NULL DEFAULT '', note TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT,
    record_version INTEGER NOT NULL DEFAULT 1)''');
  await db.execute('''CREATE TABLE customer_tags (
    customer_id TEXT NOT NULL REFERENCES customers(id), tag TEXT NOT NULL,
    PRIMARY KEY(customer_id,tag))''');
  await db.execute('''CREATE TABLE customer_segments (
    id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE, rule_json TEXT NOT NULL,
    created_at TEXT NOT NULL)''');
  await db.execute('CREATE INDEX opportunities_customer ON opportunities(customer_id,stage,expected_on)');
  await db.execute('CREATE INDEX customer_tags_tag ON customer_tags(tag,customer_id)');
}

// Amounts are exact hundredths. No exchange rates or purchase amounts are inferred.
int parseSalesAmount(String input) {
  if (!RegExp(r'^\d{1,12}(\.\d{1,2})?$').hasMatch(input.trim())) {
    throw const UserFacingError('金额须为非负数字，最多12位整数及2位小数');
  }
  final parts = input.trim().split('.');
  return int.parse(parts.first) * 100 + int.parse(parts.length == 1 ? '00' : parts.last.padRight(2, '0'));
}
String salesAmount(int minor) => '${minor ~/ 100}.${(minor % 100).toString().padLeft(2, '0')}';
String forecastAmount(String value,{bool weighted=false}) {
  var minor=BigInt.parse(value);
  if(weighted)minor=(minor+BigInt.from(50))~/BigInt.from(100);
  return '${minor~/BigInt.from(100)}.${(minor%BigInt.from(100)).toString().padLeft(2,'0')}';
}
String _salesLike(String value) => '%${value.trim().replaceAll('\\', '\\\\').replaceAll('%', '\\%').replaceAll('_', '\\_')}%';

extension SalesDatabase on CrmDatabase {
  Future<void> saveOpportunity(String customerId, DataRow values, {CrmRecord? existing}) async {
    final title = (values['title']?.toString() ?? '').trim();
    final stage = values['stage']?.toString() ?? '';
    final currency = values['currency_code']?.toString() ?? '';
    final probability = int.tryParse(values['probability'].toString());
    final date = values['expected_on']?.toString() ?? '';
    final parsed = DateTime.tryParse(date);
    final reason = (values['loss_reason']?.toString() ?? '').trim();
    if (title.isEmpty || !dealStages.containsKey(stage)) throw const UserFacingError('请填写商机名称并选择阶段');
    if (!{'CNY','USD','EUR','JPY','KRW','HKD','MOP','SGD','CAD','MXN','GBP','AUD'}.contains(currency)) {
      throw const UserFacingError('请选择商机币种');
    }
    if (probability == null || probability < 0 || probability > 100) throw const UserFacingError('赢单概率须为0–100的整数');
    if (parsed == null || dateLabel(parsed) != date || parsed.year < 1900 || parsed.year > 2200) {
      throw const UserFacingError('请选择有效的预计成交日期');
    }
    if (stage == 'lost' && reason.isEmpty) throw const UserFacingError('输单时请记录原因');
    final amount = parseSalesAmount(values['amount_text']?.toString() ?? '');
    await connection.transaction((tx) async {
      await _checkCustomer(tx, customerId);
      final fields = <String,Object?>{'customer_id':customerId,'title':title,'stage':stage,
        'amount_minor':amount,'currency_code':currency,'expected_on':date,
        'probability':stage == 'won' ? 100 : stage == 'lost' ? 0 : probability,
        'loss_reason':stage == 'lost' ? reason : '', 'note':(values['note']?.toString() ?? '').trim()};
      final id = existing?.id ?? newId();
      if (existing == null) {
        await tx.insert('opportunities', {..._newRow(id),...fields});
      } else {
        final n = await tx.update('opportunities', {...fields,'updated_at':utcNow(),
          'record_version':existing.integer('record_version') + 1},
          where:'id=? AND customer_id=? AND deleted_at IS NULL AND record_version=?',
          whereArgs:[id,customerId,existing.integer('record_version')]);
        if (n != 1) throw const UserFacingError('商机已变化，请重新打开');
      }
      await _event(tx,'opportunity_save',id,'保存商机：$title（${dealStages[stage]}）');
    });
  }

  Future<List<CrmRecord>> opportunities({String? customerId, String? stage, int offset = 0,
    String query = '', String attention = 'all', String sort = 'date', DateTime? month,
    String? currency, String bucket = 'all'}) async {
    const sorts = {'date':'o.expected_on,o.id','updated':'o.updated_at DESC,o.id',
      'probability':'o.probability DESC,o.expected_on,o.id'};
    if (!sorts.containsKey(sort) || !{'all','open','overdue'}.contains(attention) ||
      !{'all','pipeline','won','lost'}.contains(bucket)) throw const UserFacingError('商机筛选条件无效');
    final where = <String>['o.deleted_at IS NULL','c.deleted_at IS NULL'];
    final args = <Object?>[];
    if (customerId != null) { where.add('o.customer_id=?'); args.add(customerId); }
    if (stage != null) { where.add('o.stage=?'); args.add(stage); }
    if (query.trim().isNotEmpty) {
      where.add("(o.title LIKE ? ESCAPE '\\' OR c.name LIKE ? ESCAPE '\\' OR o.note LIKE ? ESCAPE '\\')");
      final q = _salesLike(query); args.addAll([q,q,q]);
    }
    if (attention != 'all' || bucket == 'pipeline') where.add("o.stage NOT IN ('won','lost')");
    if (attention == 'overdue') { where.add('o.expected_on<?'); args.add(dateLabel(DateTime.now())); }
    if (bucket == 'won' || bucket == 'lost') { where.add('o.stage=?'); args.add(bucket); }
    if (month != null) {
      where.add('o.expected_on>=? AND o.expected_on<?');
      args.addAll([dateLabel(DateTime(month.year,month.month)),dateLabel(DateTime(month.year,month.month+1))]);
    }
    if (currency != null) { where.add('o.currency_code=?'); args.add(currency); }
    return (await connection.rawQuery('''SELECT o.*,c.name customer_name FROM opportunities o
      JOIN customers c ON c.id=o.customer_id WHERE ${where.join(' AND ')}
      ORDER BY ${sorts[sort]} LIMIT 101 OFFSET ?''', [...args,offset])).map(CrmRecord.new).toList();
  }

  Future<List<CrmRecord>> forecast(DateTime month,{ReportScope? scope}) => connection.transaction((tx) async {
    final begin = dateLabel(DateTime(month.year,month.month,1));
    final end = dateLabel(DateTime(month.year,month.month+1,1));
    final now=DateTime.now();
    final reader=_ReportReader(tx,scope??ReportScope(start:month,end:DateTime(month.year,month.month+1),now:now));
    final query=ReportQuery('opportunities',condition:'x.expected_on>=? AND x.expected_on<?',args:[begin,end]);
    final (where,args)=reader.filter(query);
    final groups=<String,Map<String,BigInt>>{};
    for(var offset=0;;offset+=500){
    final rows=await tx.rawQuery('''SELECT x.currency_code,x.stage,x.amount_minor,x.probability
      FROM ${query.from} WHERE $where ORDER BY x.id LIMIT 500 OFFSET ?''',[...args,offset]);
    for(final row in rows){
      final group=groups.putIfAbsent(row['currency_code'] as String,()=>{
        'pipeline':BigInt.zero,'weighted':BigInt.zero,'won':BigInt.zero,'deal_count':BigInt.zero,
        'open_count':BigInt.zero,'won_count':BigInt.zero,'lost_count':BigInt.zero});
      final amount=BigInt.from(row['amount_minor'] as int);
      group['deal_count']=group['deal_count']!+BigInt.one;
      if(row['stage']=='won'){group['won']=group['won']!+amount;group['won_count']=group['won_count']!+BigInt.one;}
      if(row['stage']=='lost')group['lost_count']=group['lost_count']!+BigInt.one;
      if(row['stage']!='won'&&row['stage']!='lost'){
        group['open_count']=group['open_count']!+BigInt.one;
        group['pipeline']=group['pipeline']!+amount;
        group['weighted']=group['weighted']!+amount*BigInt.from(row['probability'] as int);
      }
    }
    if(rows.length<500)break;
    }
    return [for(final e in groups.entries)CrmRecord({'currency_code':e.key,
      for(final total in e.value.entries)total.key:total.value.toString()})];
  });

  Future<void> saveCustomerProfile(CrmRecord customer, String lifecycle, int days, List<String> tags) async {
    final clean = tags.map((t)=>t.trim()).where((t)=>t.isNotEmpty).toSet().toList();
    if (!lifecycleLabels.containsKey(lifecycle) || days < 1 || days > 3650) throw const UserFacingError('跟进周期须为1–3650天');
    if (clean.length > 20 || clean.any((t)=>t.length > 30)) throw const UserFacingError('每位客户最多20个标签，每个最多30字');
    await connection.transaction((tx) async {
      final n = await tx.update('customers', {'lifecycle':lifecycle,'followup_days':days,
        'updated_at':utcNow(),'record_version':customer.integer('record_version')+1},
        where:'id=? AND deleted_at IS NULL AND record_version=?',
        whereArgs:[customer.id,customer.integer('record_version')]);
      if(n != 1) throw const UserFacingError('客户已变化，请重新打开');
      await tx.delete('customer_tags',where:'customer_id=?',whereArgs:[customer.id]);
      for(final tag in clean) { await tx.insert('customer_tags',{'customer_id':customer.id,'tag':tag}); }
      await _event(tx,'customer_profile',customer.id,'更新客户分层、标签及跟进周期');
    });
  }
  Future<List<String>> customerTags(String id) async => (await connection.query('customer_tags',
    where:'customer_id=?',whereArgs:[id],orderBy:'tag')).map((r)=>r['tag'] as String).toList();
  Future<List<String>> allTags() async => (await connection.rawQuery('''SELECT DISTINCT t.tag FROM customer_tags t
    JOIN customers c ON c.id=t.customer_id WHERE c.deleted_at IS NULL ORDER BY t.tag''')).map((r)=>r['tag'] as String).toList();

  Future<List<CrmRecord>> segmentCustomers({String rule='all', String lifecycle='', String tag='', int offset=0}) async {
    if(!segmentLabels.containsKey(rule) || (lifecycle.isNotEmpty && !lifecycleLabels.containsKey(lifecycle))) {
      throw const UserFacingError('客户分群条件无效');
    }
    final now=utcNow();
    final conditions = <String,String>{
      'all':'1=1','never':'x.last_contact IS NULL',
      'stale':"julianday(?) - julianday(COALESCE(x.last_contact,x.created_at)) >= x.followup_days",
      'unplanned':'x.next_contact IS NULL','overdue':'x.next_contact < ?',
      'open_deal':"EXISTS(SELECT 1 FROM opportunities o WHERE o.customer_id=x.id AND o.deleted_at IS NULL AND o.stage NOT IN ('won','lost'))"};
    return (await connection.rawQuery('''SELECT * FROM (SELECT c.*,
      (SELECT MAX(i.occurred_at) FROM interactions i WHERE i.customer_id=c.id AND i.deleted_at IS NULL) last_contact,
      (SELECT MIN(t.planned_at) FROM tasks t WHERE t.customer_id=c.id AND t.deleted_at IS NULL AND t.status='pending') next_contact
      FROM customers c WHERE c.deleted_at IS NULL) x WHERE ${conditions[rule]}
      ${lifecycle.isEmpty ? '' : 'AND x.lifecycle=?'}
      ${tag.isEmpty ? '' : 'AND EXISTS(SELECT 1 FROM customer_tags g WHERE g.customer_id=x.id AND g.tag=?)'}
      ORDER BY COALESCE(x.last_contact,x.created_at),x.id LIMIT 101 OFFSET ?''',
      [if(rule=='stale'||rule=='overdue') now,if(lifecycle.isNotEmpty) lifecycle,if(tag.isNotEmpty) tag,offset])).map(CrmRecord.new).toList();
  }
  Future<List<CrmRecord>> savedSegments() async => (await connection.query('customer_segments',orderBy:'name')).map(CrmRecord.new).toList();
  Future<void> saveSegment(String name, String rule, String lifecycle, String tag, {CrmRecord? existing}) async {
    if(name.trim().isEmpty || name.trim().length>40 || !segmentLabels.containsKey(rule) ||
      (lifecycle.isNotEmpty && !lifecycleLabels.containsKey(lifecycle))) throw const UserFacingError('请填写40字以内的分群名称及有效条件');
    await connection.transaction((tx) async {
      final found=await tx.query('customer_segments',where:'name=? AND id<>?',whereArgs:[name.trim(),existing?.id??'']);
      if(found.isNotEmpty) throw const UserFacingError('分群名称已存在，请换一个名称');
      final fields = <String,Object?>{'name':name.trim(),
        'rule_json':jsonEncode({'rule':rule,'lifecycle':lifecycle,'tag':tag})};
      if (existing == null) {
        await tx.insert('customer_segments',{'id':newId(),...fields,'created_at':utcNow()});
      } else {
        final n = await tx.update('customer_segments',fields,where:'id=? AND name=? AND rule_json=?',
          whereArgs:[existing.id,existing.text('name'),existing.text('rule_json')]);
        if(n!=1) throw const UserFacingError('分群已变化，请重新选择后保存');
      }
      await _event(tx,existing==null?'segment_create':'segment_update',existing?.id,
        '${existing==null?'保存':'更新'}客户分群：${name.trim()}');
    });
  }
  Future<void> removeSegment(String id) async => connection.transaction((tx) async {
    await tx.delete('customer_segments',where:'id=?',whereArgs:[id]);
    await _event(tx,'segment_remove',id,'移除保存的分群条件');
  });

  Future<List<CrmRecord>> globalSearch(String query, {int offset=0, String kind=''}) async {
    if(!{'','客户','联系人','商机','联系','任务','购买'}.contains(kind)) throw const UserFacingError('搜索类型无效');
    if(query.trim().isEmpty) return [];
    final q=_salesLike(query);
    final phone=_salesLike(phoneKey(query));
    return (await connection.rawQuery('''SELECT * FROM (
      SELECT c.id customer_id,c.name customer_name,'客户' kind,c.id object_id,c.name title,
        c.note detail,c.updated_at at FROM customers c WHERE c.deleted_at IS NULL
        AND (c.name LIKE ? ESCAPE '\\' OR c.note LIKE ? ESCAPE '\\' OR c.short_name LIKE ? ESCAPE '\\'
          OR EXISTS(SELECT 1 FROM customer_aliases a WHERE a.customer_id=c.id AND a.name LIKE ? ESCAPE '\\'))
      UNION ALL SELECT c.id,c.name,'联系人',p.id,p.name,p.phone || ' ' || p.email,p.updated_at
        FROM contacts p JOIN customers c ON c.id=p.customer_id WHERE c.deleted_at IS NULL AND p.deleted_at IS NULL
        AND (p.name LIKE ? ESCAPE '\\' OR p.phone_key LIKE ? ESCAPE '\\' OR p.email LIKE ? ESCAPE '\\')
      UNION ALL SELECT c.id,c.name,'商机',o.id,o.title,o.note,o.updated_at
        FROM opportunities o JOIN customers c ON c.id=o.customer_id WHERE c.deleted_at IS NULL AND o.deleted_at IS NULL
        AND (o.title LIKE ? ESCAPE '\\' OR o.note LIKE ? ESCAPE '\\')
      UNION ALL SELECT c.id,c.name,'联系',i.id,i.method,i.content,i.occurred_at
        FROM interactions i JOIN customers c ON c.id=i.customer_id WHERE c.deleted_at IS NULL AND i.deleted_at IS NULL AND i.content LIKE ? ESCAPE '\\'
      UNION ALL SELECT c.id,c.name,'任务',t.id,t.title,t.status,t.planned_at
        FROM tasks t JOIN customers c ON c.id=t.customer_id WHERE c.deleted_at IS NULL AND t.deleted_at IS NULL AND t.title LIKE ? ESCAPE '\\'
      UNION ALL SELECT c.id,c.name,'购买',p.id,p.item_name,p.content,p.created_at
        FROM purchases p JOIN customers c ON c.id=p.customer_id WHERE c.deleted_at IS NULL AND p.deleted_at IS NULL
        AND (p.item_name LIKE ? ESCAPE '\\' OR p.contract_no LIKE ? ESCAPE '\\' OR p.content LIKE ? ESCAPE '\\')
      ) WHERE (?='' OR kind=?) ORDER BY at DESC,kind,object_id LIMIT 101 OFFSET ?''',
      [q,q,q,q,q,phoneKey(query).isEmpty?q:phone,q,q,q,q,q,q,q,q,kind,kind,offset])).map(CrmRecord.new).toList();
  }

  Future<List<CrmRecord>> customerTimeline(String id, {int offset=0, String kind='',
    DateTime? from, DateTime? through}) async {
    if(!{'','联系','购买','任务','商机','资料变更'}.contains(kind)) throw const UserFacingError('活动类型无效');
    if(from!=null && through!=null && through.isBefore(from)) throw const UserFacingError('结束日期不能早于开始日期');
    final where=<String>['EXISTS(SELECT 1 FROM customers c WHERE c.id=? AND c.deleted_at IS NULL)'];
    final args=<Object?>[id,id,id,id,id,id,id];
    if(kind.isNotEmpty){where.add('kind=?');args.add(kind);}
    // Purchase dates are local calendar dates. Other events are stored UTC instants.
    const clock="CASE WHEN kind='购买' THEN julianday(at,'utc') ELSE julianday(at) END";
    if(from!=null){where.add('$clock >= julianday(?)');args.add(utcText(DateTime(from.year,from.month,from.day)));}
    if(through!=null){where.add('$clock < julianday(?)');args.add(utcText(DateTime(through.year,through.month,through.day+1)));}
    return (await connection.rawQuery('''SELECT * FROM (
      SELECT '联系' kind,id,occurred_at at,method title,content detail FROM interactions WHERE customer_id=? AND deleted_at IS NULL
      UNION ALL SELECT '购买',id,purchased_on,item_name,content FROM purchases WHERE customer_id=? AND deleted_at IS NULL
      UNION ALL SELECT '任务',id,planned_at,title,status FROM tasks WHERE customer_id=? AND deleted_at IS NULL
      UNION ALL SELECT '商机',id,updated_at,title,stage FROM opportunities WHERE customer_id=? AND deleted_at IS NULL
      UNION ALL SELECT '资料变更',e.id,e.occurred_at,e.summary,e.type FROM operation_events e
        WHERE e.object_id=? AND EXISTS(SELECT 1 FROM customers c WHERE c.id=? AND c.deleted_at IS NULL)
      ) WHERE ${where.join(' AND ')} ORDER BY $clock DESC,kind,id LIMIT 101 OFFSET ?''',
      [...args,offset])).map(CrmRecord.new).toList();
  }

  Future<List<CrmRecord>> duplicateCustomers({int offset=0}) async =>
    (await connection.rawQuery('''SELECT c.*,
      CASE WHEN EXISTS(SELECT 1 FROM customers d WHERE d.id<>c.id AND d.deleted_at IS NULL AND d.name_key=c.name_key)
        THEN '客户名称相同' ELSE '电话地区、号码及分机相同，或邮箱相同' END duplicate_reason
      FROM customers c WHERE c.deleted_at IS NULL AND (
        EXISTS(SELECT 1 FROM customers d WHERE d.id<>c.id AND d.deleted_at IS NULL AND d.name_key=c.name_key)
        OR EXISTS(SELECT 1 FROM contacts a JOIN contacts b ON a.customer_id<>b.customer_id
          JOIN customers d ON d.id=b.customer_id AND d.deleted_at IS NULL
          WHERE a.customer_id=c.id AND a.deleted_at IS NULL AND b.deleted_at IS NULL
          AND ((a.phone_key<>'' AND a.phone_key=b.phone_key AND a.phone_region=b.phone_region AND a.extension=b.extension)
            OR (a.email<>'' AND lower(a.email)=lower(b.email)))))
      ORDER BY c.name_key,c.id LIMIT 101 OFFSET ?''',[offset])).map(CrmRecord.new).toList();

  Future<void> archiveCustomer(CrmRecord customer) async => connection.transaction((tx) async {
    final n=await tx.rawUpdate('''UPDATE customers SET deleted_at=?,updated_at=?,record_version=record_version+1
      WHERE id=? AND deleted_at IS NULL AND record_version=?''',[utcNow(),utcNow(),customer.id,customer.integer('record_version')]);
    if(n!=1) throw const UserFacingError('客户已变化，请重新打开');
    // Related rows stay intact; every active query excludes the archived parent.
    await _event(tx,'customer_archive',customer.id,'客户移入回收站，关联资料保留');
  });
  Future<List<CrmRecord>> recycledCustomers({int offset=0}) async => (await connection.query('customers',
    where:'deleted_at IS NOT NULL',orderBy:'deleted_at DESC,id',limit:101,offset:offset)).map(CrmRecord.new).toList();
  Future<void> restoreCustomer(CrmRecord customer) async => connection.transaction((tx) async {
    final n=await tx.rawUpdate('''UPDATE customers SET deleted_at=NULL,updated_at=?,record_version=record_version+1
      WHERE id=? AND deleted_at IS NOT NULL AND record_version=?''',[utcNow(),customer.id,customer.integer('record_version')]);
    if(n!=1) throw const UserFacingError('回收站记录已变化，请刷新');
    await _event(tx,'customer_restore',customer.id,'恢复客户及关联资料；保留原任务时间和状态');
  });
}

import Foundation

struct ReportScope: Sendable, Equatable {
    var start: Date
    var end: Date
    var now: Date = Date()
    var country = ""
    var party = ""
    var category = ""
    var currency = ""
    var method = ""
    var productCategory = ""
    var regionID = ""
    var province = ""
    var city = ""
    var district = ""
    var cutoff: Date { min(end, now) }
    var purchaseEnd: String { CRMTime.day(cutoff == now ? Calendar.current.date(byAdding: .day, value: 1, to: cutoff)! : cutoff) }
}

struct ReportQuery: Sendable {
    var kind: String
    var condition = "1=1"
    var args: [Cell] = []
    var customers = false
    var planned = false
    var after: Date?
    var before: Date?
    func and(_ sql: String, _ args: [Cell] = []) -> Self { var copy = self; copy.condition = "(\(condition)) AND (\(sql))"; copy.args += args; return copy }
    func asCustomers() -> Self { var copy = self; copy.customers = true; return copy }
    func between(_ after: Date? = nil, _ before: Date? = nil) -> Self { var copy = self; copy.planned = true; copy.after = after; copy.before = before; return copy }
    var from: String {
        switch kind {
        case "customers": return "customers x JOIN customers c ON c.id=x.id"
        case "changes": return "task_changes x JOIN tasks t ON t.id=x.task_id JOIN customers c ON c.id=t.customer_id"
        default: return "\(SQLiteConnection.quoted(kind)) x JOIN customers c ON c.id=x.customer_id"
        }
    }
    var table: String { customers ? "customers" : kind == "changes" ? "task_changes" : kind }
}

struct ReportMetric: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let count: Int
    let query: ReportQuery
    var note = ""
    var display: String? = nil
    var denominator: Int? = nil
    var denominatorQuery: ReportQuery? = nil
    var overrideScope: ReportScope? = nil
    var value: String { display ?? denominator.map { $0 == 0 ? "—" : String(format: "%.1f%%", Double(count) * 100 / Double($0)) } ?? String(count) }
}
struct ReportGroup: Identifiable, Sendable {
    let id = UUID()
    var title: String
    var items: [ReportMetric]
    var note = ""
    var regionDepth: Int? = nil
}
struct CRMReport: Sendable {
    let scope: ReportScope
    let epoch: Int
    var metrics: [ReportMetric]
    var groups: [ReportGroup]
}

final class ReportReader {
    let db: SQLiteConnection
    let scope: ReportScope
    let epoch: Int
    init(_ db: SQLiteConnection, _ scope: ReportScope, _ epoch: Int) { self.db = db; self.scope = scope; self.epoch = epoch }
    func filter(_ q: ReportQuery) throws -> (String, [Cell]) {
        guard ["customers", "changes", "interactions", "tasks", "opportunities", "purchases"].contains(q.kind), !q.planned || q.kind == "tasks" else { throw CRMError("报表查询无效") }
        var clauses = ["c.deleted_at IS NULL", q.kind == "changes" ? "t.deleted_at IS NULL" : "x.deleted_at IS NULL", "(\(q.condition))"], args = q.args
        for (field, value) in [("c.country_code", scope.country), ("c.party_type", scope.party), ("c.province", scope.province), ("c.city", scope.city), ("c.district", scope.district)] where !value.isEmpty { clauses.append(field + "=?"); args.append(.text(value)) }
        if q.kind == "opportunities" && !scope.currency.isEmpty { clauses.append("x.currency_code=?"); args.append(.text(scope.currency)) }
        if q.kind == "interactions" && !scope.method.isEmpty { clauses.append("x.method=?"); args.append(.text(scope.method)) }
        if !scope.category.isEmpty { clauses.append("EXISTS(SELECT 1 FROM customer_categories cc WHERE cc.customer_id=c.id AND cc.category_id=?)"); args.append(.text(scope.category)) }
        if !scope.regionID.isEmpty { clauses.append("c.region_id IN (WITH RECURSIVE branch(id) AS (SELECT id FROM regions WHERE id=? UNION SELECT r.id FROM regions r JOIN branch b ON r.parent_id=b.id) SELECT id FROM branch)"); args.append(.text(scope.regionID)) }
        if q.kind == "purchases" && !scope.productCategory.isEmpty {
            clauses.append("EXISTS(SELECT 1 FROM products p WHERE p.id=x.product_id AND p.product_category_id IN (WITH RECURSIVE branch(id) AS (SELECT id FROM product_categories WHERE id=? UNION SELECT k.id FROM product_categories k JOIN branch b ON k.parent_id=b.id) SELECT id FROM branch))"); args.append(.text(scope.productCategory))
        }
        return (clauses.joined(separator: " AND "), args)
    }
    func period(_ kind: String, _ field: String, dateOnly: Bool = false) -> ReportQuery {
        guard scope.cutoff > scope.start else { return ReportQuery(kind: kind, condition: "0=1") }
        return ReportQuery(kind: kind).and("x.\(field)>=? AND x.\(field)<?", [.text(dateOnly ? CRMTime.day(scope.start) : CRMTime.utc(scope.start)), .text(dateOnly ? scope.purchaseEnd : CRMTime.utc(scope.cutoff))])
    }
    func plannedRows(_ q: ReportQuery) throws -> [Row] {
        let (whereSQL, args) = try filter(q)
        let after = q.after.flatMap { CRMTime.key(CRMTime.utc($0)) }, before = q.before.flatMap { CRMTime.key(CRMTime.utc($0)) }
        var cursor = "", selected: [(Row, UTCKey)] = []
        while true {
            let rows = try db.rows("SELECT x.*,c.name customer_name FROM \(q.from) WHERE \(whereSQL) AND x.id>? ORDER BY x.id COLLATE BINARY LIMIT 500", args + [.text(cursor)])
            for row in rows { if let key = CRMTime.key(row.text("planned_at")), after.map({ key >= $0 }) ?? true, before.map({ key < $0 }) ?? true { selected.append((row, key)) } }
            guard let last = rows.last else { break }; cursor = last.text("id"); if rows.count < 500 { break }
        }
        selected.sort { $0.1 == $1.1 ? $0.0.text("id").utf8.lexicographicallyPrecedes($1.0.text("id").utf8) : $0.1 < $1.1 }
        return selected.map(\.0)
    }
    func count(_ q: ReportQuery) throws -> Int {
        if q.planned { let rows = try plannedRows(q); return q.customers ? Set(rows.map { $0.text("customer_id") }).count : rows.count }
        let (whereSQL, args) = try filter(q)
        return Int(try db.rows("SELECT COUNT(DISTINCT \(q.customers ? "c.id" : "x.id")) n FROM \(q.from) WHERE \(whereSQL)", args).first?.int("n") ?? 0)
    }
    func metric(_ title: String, _ q: ReportQuery, note: String = "") throws -> ReportMetric { ReportMetric(title: title, count: try count(q), query: q, note: note) }
    func ratio(_ title: String, _ numerator: ReportQuery, _ denominator: ReportQuery, note: String) throws -> ReportMetric {
        ReportMetric(title: title, count: try count(numerator), query: numerator, note: note, denominator: try count(denominator), denominatorQuery: denominator)
    }
    func records(_ q: ReportQuery, offset: Int, limit: Int = 50) throws -> [Record] {
        if q.planned {
            let rows = try plannedRows(q)
            if q.customers {
                let ids = Set(rows.map { $0.text("customer_id") }); var customers: [Row] = []
                for id in ids { if let row = try db.rows("SELECT * FROM customers WHERE id=?", [.text(id)]).first { customers.append(row) } }
                customers.sort { a, b in let left = a.text("name"), right = b.text("name"); return left == right ? a.text("id").utf8.lexicographicallyPrecedes(b.text("id").utf8) : left.utf8.lexicographicallyPrecedes(right.utf8) }
                return customers.dropFirst(offset).prefix(limit).map { Record(values: $0, epoch: epoch) }
            }; return rows.dropFirst(offset).prefix(limit).map { Record(values: $0, epoch: epoch) }
        }
        let (whereSQL, args) = try filter(q)
        let selection = q.customers ? "DISTINCT c.*" : "x.*,c.name customer_name"
        let order: String
        if q.customers || q.kind == "customers" { order = "c.name COLLATE BINARY,c.id COLLATE BINARY" }
        else { order = ["interactions": "x.occurred_at DESC,x.id", "tasks": "x.planned_at,x.id", "opportunities": "x.expected_on,x.id", "purchases": "x.purchased_on DESC,x.id", "changes": "x.changed_at DESC,x.id"][q.kind] ?? "x.id" }
        return try db.rows("SELECT \(selection) FROM \(q.from) WHERE \(whereSQL) ORDER BY \(order) LIMIT ? OFFSET ?", args + [.integer(Int64(limit)), .integer(Int64(offset))]).map { Record(values: $0, epoch: epoch) }
    }
    func group(_ title: String, _ q: ReportQuery, _ expression: String, trend: Bool = false, names: [String: String] = [:], note: String = "") throws -> ReportGroup {
        guard !q.planned else { throw CRMError("计划范围不能用于SQL分组") }
        let (whereSQL, args) = try filter(q)
        let rows = try db.rows("SELECT \(expression) k,COUNT(DISTINCT \(q.customers ? "c.id" : "x.id")) n FROM \(q.from) WHERE \(whereSQL) GROUP BY \(expression) ORDER BY \(trend ? "k" : "n DESC,k")", args)
        return ReportGroup(title: title, items: rows.map { row in
            let raw = row.text("k")
            return ReportMetric(title: names[raw] ?? (raw.isEmpty ? "未填写 / 未关联" : raw), count: Int(row.int("n")), query: q.and("\(expression) IS ?", [row["k"] ?? .null]))
        }, note: note)
    }
    func trend(_ title: String, _ q: ReportQuery, _ field: String, dateOnly: Bool = false) throws -> ReportGroup {
        let days = Int(scope.cutoff.timeIntervalSince(scope.start) / 86400), day = dateOnly ? "date(x.\(field))" : "date(x.\(field),'localtime')"
        let expression = days <= 45 ? day : days <= 180 ? "date(\(day),'-6 days','weekday 1')" : "strftime('%Y-%m',\(day))"
        var group = try group(title, q, expression, trend: true, note: "按本地日历分组；各期去重客户数不可直接相加")
        let lookup = Dictionary(uniqueKeysWithValues: group.items.map { ($0.title, $0) })
        let cal = Calendar.current; var cursor = cal.startOfDay(for: scope.start)
        if days > 180 { cursor = cal.date(from: cal.dateComponents([.year, .month], from: cursor))! }
        else if days > 45 { let weekday = cal.component(.weekday, from: cursor); cursor = cal.date(byAdding: .day, value: -((weekday + 5) % 7), to: cursor)! }
        var items: [ReportMetric] = []
        while cursor < scope.cutoff {
            let key = days > 180 ? String(CRMTime.day(cursor).prefix(7)) : CRMTime.day(cursor)
            items.append(lookup[key] ?? ReportMetric(title: key, count: 0, query: q.and("\(expression)=?", [.text(key)])))
            cursor = cal.date(byAdding: days > 180 ? .month : .day, value: days > 180 ? 1 : days <= 45 ? 1 : 7, to: cursor)!
        }; group.items = items; return group
    }
    func money(_ title: String, _ q: ReportQuery, weighted: Bool = false) throws -> ReportGroup {
        let (whereSQL, args) = try filter(q); var totals: [String: Decimal] = [:]
        for row in try db.rows("SELECT x.amount_minor,x.probability,x.currency_code FROM \(q.from) WHERE \(whereSQL)", args) {
            let amount = Decimal(row.int("amount_minor")) * Decimal(weighted ? row.int("probability") : 1)
            totals[row.text("currency_code"), default: 0] += amount
        }
        return ReportGroup(title: title, items: try totals.keys.sorted().map { currency in
            var cents = totals[currency]! / (weighted ? 100 : 1), rounded = Decimal()
            NSDecimalRound(&rounded, &cents, 0, .plain)
            var metric = try metric(currency, q.and("x.currency_code=?", [.text(currency)]), note: weighted ? "概率加权预测，不代表确定收入" : "币种独立汇总，不代表收款")
            metric.display = NSDecimalNumber(decimal: rounded / 100).stringValue; return metric
        })
    }
    func health(_ rule: String) -> ReportQuery {
        let last = "(SELECT MAX(i.occurred_at) FROM interactions i WHERE i.customer_id=c.id AND i.deleted_at IS NULL)"
        let next = "(SELECT MIN(t.planned_at) FROM tasks t WHERE t.customer_id=c.id AND t.deleted_at IS NULL AND t.status='pending')"
        switch rule {
        case "never": return ReportQuery(kind: "customers", condition: "\(last) IS NULL")
        case "stale": return ReportQuery(kind: "customers", condition: "julianday(?) - julianday(COALESCE(\(last),c.created_at)) >= c.followup_days", args: [.text(CRMTime.utc(scope.now))])
        case "unplanned": return ReportQuery(kind: "customers", condition: "\(next) IS NULL")
        default: return ReportQuery(kind: "customers", condition: "\(next) < ?", args: [.text(CRMTime.utc(scope.now))])
        }
    }
    func healthGroup() throws -> ReportGroup { ReportGroup(title: "客户关注 · 当前快照", items: try ["never", "stale", "unplanned", "overdue"].map { try metric(DisplayText.values[$0] ?? $0, health($0)) }, note: "不同条件可重叠，不能相加") }
}

extension CRMDatabase {
    func reportPage(scope: ReportScope, query: ReportQuery, epoch expected: Int, offset: Int) throws -> RecordPage {
        try requireEpoch(expected)
        return try db().transaction { let reader = ReportReader(try db(), scope, epoch); return RecordPage(items: try reader.records(query, offset: offset), total: try reader.count(query), epoch: epoch) }
    }
    func reportRegions(scope: ReportScope, query: ReportQuery, depth: Int, expectedEpoch: Int) throws -> ReportGroup {
        try requireEpoch(expectedEpoch); guard (0...3).contains(depth) else { throw CRMError("地区层级无效") }
        var group = try ReportReader(db(), scope, epoch).group("地区明细", query, ["c.country_code", "c.province", "c.city", "c.district"][depth])
        group.regionDepth = depth; return group
    }
    func workbench() throws -> CRMReport {
        try db().transaction {
            let now = Date(), begin = Calendar.current.startOfDay(for: Date()), end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))!
            let scope = ReportScope(start: begin, end: end, now: now), r = ReportReader(try db(), ReportScope(start: begin, end: end, now: now), epoch)
            let pending = ReportQuery(kind: "tasks", condition: "x.status='pending'")
            return CRMReport(scope: scope, epoch: epoch, metrics: [try r.metric("今日待办", pending.between(begin, end)), try r.metric("逾期待办", pending.between(nil, now)), try r.metric("全部待办", pending)], groups: [try r.healthGroup()])
        }
    }
    func statistics(_ scope: ReportScope, section: String, overviewTrend: String = "contacts") throws -> CRMReport {
        guard scope.end >= scope.start else { throw CRMError("结束时间不能早于开始时间") }
        return try db().transaction {
            let r = ReportReader(try db(), scope, epoch), customers = ReportQuery(kind: "customers")
            let fresh = r.period("customers", "created_at"), contacts = r.period("interactions", "occurred_at"), completed = r.period("tasks", "completed_at").and("x.status='completed'"), deals = r.period("opportunities", "created_at")
            let purchases = r.period("purchases", "purchased_on", dateOnly: true).and("x.status='confirmed'"), open = ReportQuery(kind: "opportunities", condition: "x.stage NOT IN ('won','lost')")
            let overdue = ReportQuery(kind: "tasks", condition: "x.status='pending'").between(nil, scope.now), staleDeals = open.and("x.expected_on<?", [.text(CRMTime.day(scope.now))])
            var metrics: [ReportMetric] = [], groups: [ReportGroup] = []
            switch section {
            case "overview":
                metrics = [try r.metric("新增客户", fresh, note: "本地建档时间，含导入"), try r.metric("联系客户", contacts.asCustomers(), note: "实际联系时间，客户去重"), try r.metric("完成任务", completed, note: "完成登记时间"), try r.metric("新增商机", deals)]
                let trend = overviewTrend == "fresh" ? fresh : overviewTrend == "deals" ? deals : overviewTrend == "interactions" ? contacts : contacts.asCustomers()
                groups.append(try r.trend("期间趋势", trend, ["fresh", "deals"].contains(overviewTrend) ? "created_at" : "occurred_at"))
                let elapsed = scope.cutoff.timeIntervalSince(scope.start)
                if elapsed > 0 {
                    var prior = scope; prior.start = scope.start.addingTimeInterval(-elapsed); prior.end = scope.start
                    let previous = ReportReader(try db(), prior, epoch)
                    let pairs = [("新增客户", previous.period("customers", "created_at")), ("联系客户", previous.period("interactions", "occurred_at").asCustomers()), ("完成任务", previous.period("tasks", "completed_at").and("x.status='completed'")), ("新增商机", previous.period("opportunities", "created_at"))]
                    var items: [ReportMetric] = []
                    for (i, pair) in pairs.enumerated() { var metric = try previous.metric(pair.0, pair.1); metric.overrideScope = prior; metric.note = "本期 \(metrics[i].count)，前一等时长期间 \(metric.count)"; items.append(metric) }
                    groups.append(ReportGroup(title: "前一等时长期间对照", items: items, note: "非完整上月"))
                }
                groups.append(ReportGroup(title: "当前风险 · 截至现在", items: [try r.metric("逾期任务", overdue), try r.metric("长期未联系客户", r.health("stale")), try r.metric("超期商机", staleDeals)], note: "当前快照，不随历史期间变化"))
            case "customers":
                metrics = [try r.metric("当前客户", customers, note: "当前快照"), try r.metric("期间新增", fresh), try r.ratio("联系覆盖率", contacts.asCustomers().and("c.created_at<? AND x.occurred_at>=c.created_at", [.text(CRMTime.utc(scope.cutoff))]), customers.and("c.created_at<?", [.text(CRMTime.utc(scope.cutoff))]), note: "期间联系且非建档前补录 / 截止时已建档的当前可见客户")]
                groups = [try r.trend("新增客户趋势", fresh, "created_at"), try r.group("当前客户分层", customers, "c.lifecycle", names: DisplayText.values), try r.group("当前来源分布", customers, "COALESCE(NULLIF(trim(c.source),''),'未填写')"), try r.group("当前国家/地区", customers, "c.country_code"), try r.group("当前客户类型", customers, "c.party_type", names: DisplayText.values), try r.healthGroup()]
            case "activity":
                let contactCount = try r.count(contacts.asCustomers()), times = try r.count(contacts)
                metrics = [try r.metric("实际联系次数", contacts), try r.metric("联系客户数", contacts.asCustomers()), ReportMetric(title: "客均联系频次", count: times, query: contacts, display: contactCount == 0 ? "—" : String(format: "%.1f 次", Double(times) / Double(contactCount))), try r.metric("完成任务", completed), try r.ratio("按时登记率", completed.and("x.completed_at<=x.planned_at"), completed, note: "登记时间不晚于保存计划时间，不代表真实按时联系"), try r.metric("取消任务", r.period("tasks", "canceled_at").and("x.status='canceled'")), try r.metric("改期次数", r.period("changes", "changed_at")), try r.metric("改期任务数", ReportQuery(kind: "tasks").and("EXISTS(SELECT 1 FROM task_changes h WHERE h.task_id=x.id AND h.changed_at>=? AND h.changed_at<?)", [.text(CRMTime.utc(scope.start)), .text(CRMTime.utc(scope.cutoff))])), try r.metric("当前逾期任务", overdue)]
                groups = [try r.trend("联系次数趋势", contacts, "occurred_at"), try r.trend("完成任务趋势", completed, "completed_at"), try r.group("联系方式", contacts, "x.method")]
                let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: scope.now))!, weekEnd = Calendar.current.date(byAdding: .day, value: 8, to: Calendar.current.startOfDay(for: scope.now))!
                groups.append(try r.group("未来7天计划", ReportQuery(kind: "tasks", condition: "x.status='pending'").and("x.planned_at>=? AND x.planned_at<?", [.text(CRMTime.utc(tomorrow)), .text(CRMTime.utc(weekEnd))]), "date(x.planned_at,'localtime')", trend: true, note: "从明天开始的7个本地日历日，不是已完成业绩"))
            case "deals":
                metrics = [try r.metric("当前在途", open), try r.metric("期间新增", deals), try r.metric("当前超期", staleDeals), try r.ratio("批次已决赢单率", deals.and("x.stage='won'"), deals.and("x.stage IN ('won','lost')"), note: "所选期间新建商机的当前结果，不是当期实际成交率"), try r.metric("批次仍在途", deals.and("x.stage NOT IN ('won','lost')"))]
                groups = [try r.trend("新增商机趋势", deals, "created_at"), try r.group("当前阶段分布", ReportQuery(kind: "opportunities"), "x.stage", names: DisplayText.values), try r.group("新建批次当前结果", deals, "x.stage", names: DisplayText.values), try r.group("当前输单原因", ReportQuery(kind: "opportunities", condition: "x.stage='lost'"), "COALESCE(NULLIF(trim(x.loss_reason),''),'未填写')", note: "自由文本原文分组；不是期间输单事件"), try r.money("当前在途金额", open), try r.money("当前在途加权预测", open, weighted: true)]
            case "purchases":
                let earlier = "EXISTS(SELECT 1 FROM purchases p WHERE p.customer_id=c.id AND p.deleted_at IS NULL AND p.status='confirmed' AND p.purchased_on<x.purchased_on)"
                let multiple = purchases.asCustomers().and("(SELECT COUNT(DISTINCT p.purchased_on) FROM purchases p WHERE p.customer_id=c.id AND p.deleted_at IS NULL AND p.status='confirmed' AND p.purchased_on<?)>=2", [.text(scope.purchaseEnd)])
                metrics = [try r.metric("已确认购买记录", purchases, note: "按购买日期，不是订单数"), try r.metric("购买客户", purchases.asCustomers()), try r.metric("首次记录购买客户", purchases.and("NOT " + earlier).asCustomers(), note: "基于现有记录，不代表真实首次成交"), try r.metric("再次记录购买客户", purchases.and(earlier).asCustomers(), note: "与首次客户可重叠"), try r.ratio("多购买日期客户占比", multiple, purchases.asCustomers(), note: "至少两个购买日期，不是订单级复购率"), try r.metric("待确认购买记录", r.period("purchases", "purchased_on", dateOnly: true).and("x.status='pending'"))]
                func names(_ table: String) throws -> [String: String] { Dictionary(uniqueKeysWithValues: try db().rows("SELECT id,name FROM \(table)").map { ($0.text("id"), $0.text("name")) }) }
                groups = [try r.trend("确认购买记录趋势", purchases, "purchased_on", dateOnly: true), try r.group("商品记录排行", purchases, "COALESCE(x.product_id,'')", names: names("products"), note: "按商品ID区分，不是销售额排行"), try r.group("商品购买客户排行", purchases.asCustomers(), "COALESCE(x.product_id,'')", names: names("products")), try r.group("购买业务类别", purchases, "x.category_id", names: names("categories")), try r.group("商品当前分类", purchases, "COALESCE((SELECT p.product_category_id FROM products p WHERE p.id=x.product_id),'')", names: names("product_categories"), note: "按当前商品分类，历史分类变更会重算")]
            default: throw CRMError("统计分类无效")
            }
            let regionQuery = section == "activity" ? contacts.asCustomers() : section == "deals" ? deals : section == "purchases" ? purchases.asCustomers() : fresh
            var region = try r.group("期间地区分布", regionQuery, "c.country_code", note: "按客户当前归属，点击可继续下钻"); region.regionDepth = 0; groups.append(region)
            groups.append(ReportGroup(title: "资料待完善 · 当前可见记录", items: [
                try r.metric("国家/标准地区待完善", customers.and("c.country_code='' OR (c.country_code<>'SG' AND c.region_id IS NULL)")),
                try r.metric("来源未填写", customers.and("trim(c.source)=''")),
                try r.metric("无主要联系人", customers.and("NOT EXISTS(SELECT 1 FROM contacts p WHERE p.customer_id=c.id AND p.deleted_at IS NULL AND p.is_primary=1)")),
                try r.metric("无可用联系方式", customers.and("NOT EXISTS(SELECT 1 FROM contacts p WHERE p.customer_id=c.id AND p.deleted_at IS NULL AND (trim(p.phone)<>'' OR trim(p.email)<>'' OR trim(p.wechat)<>''))")),
                try r.metric("购买未关联商品", ReportQuery(kind: "purchases", condition: "x.product_id IS NULL")),
                try r.metric("购买金额未规范化", ReportQuery(kind: "purchases"), note: "购买金额保存原文，全部未纳入金额汇总")]))
            return CRMReport(scope: scope, epoch: epoch, metrics: metrics, groups: groups)
        }
    }
}

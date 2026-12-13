import SwiftUI

struct TimelineView: View {
    @EnvironmentObject var store: CRMStore
    let customer: String
    @State private var rows: [Record] = []
    @State private var more = false
    @State private var kind = ""
    @State private var period = false
    @State private var start = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
    @State private var end = Date()
    var body: some View {
        List {
            Picker("类型", selection: $kind) { Text("全部").tag(""); ForEach(["interactions", "purchases", "tasks", "opportunities", "operation_events"], id: \.self) { Text(DisplayText.tables[$0] ?? $0).tag($0) } }
            Toggle("按日期筛选", isOn: $period)
            if period { DatePicker("开始", selection: $start, displayedComponents: .date); DatePicker("结束", selection: $end, displayedComponents: .date) }
            ForEach(rows) { row in NavigationLink { RecordDetailView(table: row.text("kind"), id: row.id) } label: {
                VStack(alignment: .leading) { Text(row.title); Text(row.text("detail")).font(.subheadline); Text(CRMTime.display(row.text("at"))).font(.caption).foregroundColor(.secondary) }
            } }
            if more { Button("加载更多") { Task { await load(more: true) } } }
        }.navigationTitle("客户时间线").task { await load() }
        .onChange(of: kind) { _ in Task { await load() } }.onChange(of: period) { _ in Task { await load() } }
        .onChange(of: start) { _ in Task { await load() } }.onChange(of: end) { _ in Task { await load() } }
        .onChange(of: store.change) { _ in Task { await load() } }
    }
    @MainActor private func load(more append: Bool = false) async {
        do {
            guard !period || end >= start else { throw CRMError("结束日期不能早于开始日期") }
            let page = try await store.database.timeline(customer, offset: append ? rows.count : 0, kind: kind,
                start: period ? Calendar.current.startOfDay(for: start) : nil,
                end: period ? Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: end)) : nil)
            rows = append ? rows + Array(page.prefix(50)) : Array(page.prefix(50)); more = page.count > 50
        } catch { store.error = error.localizedDescription }
    }
}

struct CustomerHistoryView: View {
    @EnvironmentObject var store: CRMStore
    let customer: Record
    @State private var aliases: [Record] = []
    @State private var addresses: [Record] = []
    @State private var proposed: Record?
    var body: some View {
        List {
            Section("曾用名") { ForEach(aliases) { row in LabeledValue(title: CRMTime.display(row.text("recorded_at")), value: row.text("name")) } }
            Section("地址历史") { ForEach(addresses) { row in
                VStack(alignment: .leading, spacing: 8) {
                    Text(CRMTime.display(row.text("changed_at"))).font(.caption)
                    if let address = try? CRMValue.object(row.text("snapshot_json")) {
                        Text(["country_code", "province", "city", "district", "address", "postal_code"].compactMap { address[$0] as? String }.filter { !$0.isEmpty }.joined(separator: " · "))
                    }
                    Button("恢复此地址") { proposed = row }
                }
            } }
        }.navigationTitle("客户历史")
        .confirmationDialog("确认将此历史地址恢复到客户资料？", isPresented: Binding(get: { proposed != nil }, set: { if !$0 { proposed = nil } }), titleVisibility: .visible) {
            Button("确认恢复") { if let address = proposed { Task { await store.perform { try await store.database.restoreAddress(customer, snapshot: address) }; proposed = nil } } }; Button("取消", role: .cancel) { proposed = nil }
        }
        .task { await load() }.onChange(of: store.change) { _ in Task { await load() } }
    }
    @MainActor private func load() async { do {
        aliases = try await store.database.records("SELECT * FROM customer_aliases WHERE customer_id=? ORDER BY recorded_at DESC,id", [.text(customer.id)])
        addresses = try await store.database.records("SELECT * FROM customer_address_history WHERE customer_id=? ORDER BY changed_at DESC,id", [.text(customer.id)])
    } catch { store.error = error.localizedDescription } }
}

extension CRMDatabase {
    func restoreAddress(_ customer: Record, snapshot: Record) throws {
        try requireEpoch(customer.epoch)
        let fields = try CRMValue.object(snapshot.text("snapshot_json")).mapValues(Cell.decode)
        try db().transaction {
            let old = try current("customers", customer)
            guard snapshot.text("customer_id") == customer.id, let saved = try record("customer_address_history", id: snapshot.id), saved.values == snapshot.values else { throw CRMError("历史地址已变化") }
            let keys: Set<String> = ["country_code", "region_id", "province", "city", "district", "address", "postal_code"]
            guard Set(fields.keys) == keys else { throw CRMError("历史地址结构无效") }
            var merged = old; merged.merge(fields) { _, new in new }; try validateAddress(merged)
            try db().insert("customer_address_history", ["id": .text(CRMValue.id()), "customer_id": .text(customer.id), "changed_at": .text(CRMTime.utc()), "snapshot_json": .text(try CRMValue.json(old.filter { keys.contains($0.key) }.jsonObject))])
            try persist("customers", fields: fields, original: customer); try event("customer_address_restore", customer.id, "恢复历史地址")
        }; revision += 1
    }
}

struct PurchaseHistoryView: View {
    @EnvironmentObject var store: CRMStore
    let purchase: Record
    @State private var plans: [Record] = []
    @State private var renewals: [Record] = []
    var body: some View {
        List {
            Section("到期计划（包括已完成及取消）") { ForEach(plans) { plan in NavigationLink { RecordDetailView(table: "tasks", id: plan.text("task_id")) } label: { LabeledValue(title: DisplayText.values[plan.text("kind")] ?? plan.text("kind"), value: plan.text("expires_on")) } } }
            Section("追加的实际续期记录") { ForEach(renewals) { row in VStack(alignment: .leading, spacing: 5) {
                Text((DisplayText.values[row.text("kind")] ?? "期限") + "：" + row.text("previous_expires_on") + " → " + row.text("new_expires_on"))
                Text("生效：" + row.text("effective_on")).font(.caption); Text(row.text("note")); Text(CRMTime.display(row.text("created_at"))).font(.caption).foregroundColor(.secondary)
            } } }
        }.navigationTitle("到期与续期历史").task { do {
            try await store.database.requireEpoch(purchase.epoch)
            plans = try await store.database.records("SELECT * FROM purchase_expiry_plans WHERE purchase_id=? ORDER BY created_at DESC,id", [.text(purchase.id)])
            renewals = try await store.database.records("SELECT * FROM purchase_renewals WHERE purchase_id=? ORDER BY created_at DESC,id", [.text(purchase.id)])
        } catch { store.error = error.localizedDescription } }
    }
}

struct SegmentsView: View {
    @EnvironmentObject var store: CRMStore
    @State private var rows: [Record] = []
    @State private var editing: Record?
    @State private var name = ""
    @State private var ruleName = "all"
    @State private var lifecycle = ""
    @State private var tag = ""
    var body: some View {
        List { ForEach(rows) { row in
            let rule = (try? CRMValue.object(row.text("rule_json"))) ?? [:]
            NavigationLink(row.title) { RecordListView(query: RecordQuery(table: "customers", lifecycle: rule["lifecycle"] as? String ?? "", tag: rule["tag"] as? String ?? "", segment: rule["rule"] as? String ?? "all"), title: row.title) }
                .contextMenu { Button("编辑分群") { name = row.title; ruleName = rule["rule"] as? String ?? "all"; lifecycle = rule["lifecycle"] as? String ?? ""; tag = rule["tag"] as? String ?? ""; editing = row }; Button("删除分群", role: .destructive) { Task { await store.perform { try await store.database.removeSegment(row) } } } }
        } }.navigationTitle("保存的分群").task { await load() }.onChange(of: store.change) { _ in Task { await load() } }
        .sheet(item: $editing) { row in NavigationView { Form {
            TextField("分群名称", text: $name)
            ChoiceField(label: "客户分群", value: $ruleName, options: ["all", "never", "stale", "unplanned", "overdue", "open_deal"])
            ChoiceField(label: "生命周期", value: $lifecycle, options: [""] + CRMValue.lifecycle)
            TextField("标签", text: $tag)
            Button("保存") { Task {
                if await store.perform({ try await store.database.saveSegment(name: name, rule: ruleName, lifecycle: lifecycle, tag: tag, original: row, expectedEpoch: row.epoch) }) { editing = nil }
            } }
            Button("另存为新分群") { Task {
                if await store.perform({ try await store.database.saveSegment(name: name, rule: ruleName, lifecycle: lifecycle, tag: tag, original: nil, expectedEpoch: row.epoch) }) { editing = nil }
            } }
        }.navigationTitle("编辑分群").toolbar { Button("取消") { editing = nil } } } }
    }
    @MainActor private func load() async { do { rows = try await store.database.records("SELECT * FROM customer_segments ORDER BY name,id") } catch { store.error = error.localizedDescription } }
}

struct ForecastView: View {
    @EnvironmentObject var store: CRMStore
    @State private var month = Date()
    @State private var rows: [ForecastRow] = []
    var body: some View {
        List {
            DatePicker("预测月份", selection: $month, displayedComponents: .date)
            ForEach(rows) { row in Section(row.currency) {
                LabeledValue(title: "在途金额", value: row.display(row.pipeline)); LabeledValue(title: "概率加权预计金额", value: row.display(row.weighted))
                LabeledValue(title: "赢单金额", value: row.display(row.won)); LabeledValue(title: "输单金额", value: row.display(row.lost))
                NavigationLink("查看该月明细") { RecordListView(query: monthQuery(row.currency), allowsCreate: false) }
            } }
            Text("按预计成交月份分组，币种分别汇总；概率加权金额不代表实际收入。").font(.footnote).foregroundColor(.secondary)
        }.navigationTitle("销售预测").task { await load() }.onChange(of: month) { _ in Task { await load() } }.onChange(of: store.change) { _ in Task { await load() } }
    }
    private func monthQuery(_ currency: String) -> RecordQuery {
        let begin = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: month))!
        return RecordQuery(table: "opportunities", start: begin, end: Calendar.current.date(byAdding: .month, value: 1, to: begin), timeField: "expected_on", exactField: "currency_code", exactValue: currency)
    }
    @MainActor private func load() async { do { rows = try await store.database.forecast(month: month) } catch { store.error = error.localizedDescription } }
}

struct GlobalSearchView: View {
    @EnvironmentObject var store: CRMStore
    @State private var query = ""
    @State private var pages: [String: RecordPage] = [:]
    @State private var loading = false
    private let tables = ["customers", "contacts", "opportunities", "interactions", "tasks", "purchases"]
    var body: some View {
        List {
            if loading { ProgressView() }
            if CRMValue.trim(query).isEmpty { Text("输入关键词搜索全部业务资料") }
            ForEach(tables, id: \.self) { table in
                if let page = pages[table], page.total > 0 {
                    Section(header: Text(LocalizedStringKey(DisplayText.tables[table] ?? table))) {
                        ForEach(page.items) { row in NavigationLink { RecordDetailView(table: table, id: row.id) } label: { RecordSummary(table: table, row: row) } }
                        NavigationLink("查看全部 \(page.total) 条") { RecordListView(query: RecordQuery(table: table, search: query), allowsCreate: false) }
                    }
                }
            }
            if !loading && !CRMValue.trim(query).isEmpty && pages.values.allSatisfy({ $0.total == 0 }) { Text("暂无匹配资料") }
        }.navigationTitle("全局搜索").searchable(text: $query, prompt: "搜索客户、联系人、商机、联系、任务、购买")
        .task(id: query + String(store.change)) { await search() }
    }
    @MainActor private func search() async {
        let text = query
        guard !CRMValue.trim(text).isEmpty else { pages = [:]; loading = false; return }
        loading = true
        do {
            try await Task.sleep(nanoseconds: 250_000_000)
            var result: [String: RecordPage] = [:]
            for table in tables {
                try Task.checkCancellation()
                result[table] = try await store.database.page(RecordQuery(table: table, search: text), limit: 5)
            }
            try Task.checkCancellation()
            pages = result; loading = false
        } catch is CancellationError { } catch { loading = false; store.error = error.localizedDescription }
    }
}

struct NativeExpiryEntry: Identifiable {
    let purchase: Record
    let kind: String
    var id: String { purchase.id + ":" + kind }
    var details: [String: Any]? { try? CRMValue.object(purchase.text("details_json")) }
    var permanent: Bool { kind == "license" && details?["license_kind"] as? String == "permanent" }
    var raw: String { details?[kind + "_expires_on"] as? String ?? "" }
    var valid: Bool { !permanent && CRMTime.date(raw) != nil }
    var dateLabel: String { permanent ? "永久授权（历史日期不参与筛选）" : valid ? raw : "日期未知 / 异常" }
    var rank: Int { valid ? 0 : permanent ? 2 : 1 }
}

struct SoftwareExpiryView: View {
    @EnvironmentObject var store: CRMStore
    @State private var rows: [Record] = []
    @State private var kind = "all"
    @State private var window = "due"
    @State private var status = ""
    @State private var search = ""
    @State private var version = ""
    @State private var hardware = ""
    @State private var rangeStart = ""
    @State private var rangeEnd = ""
    @State private var sort = "id"
    @State private var visible = 50
    var filtered: [NativeExpiryEntry] {
        let today = CRMTime.day(), end = CRMTime.day(Calendar.current.date(byAdding: .day, value: 30, to: Date())!)
        let entries = rows.flatMap { row in [NativeExpiryEntry(purchase: row, kind: "license"), NativeExpiryEntry(purchase: row, kind: "maintenance")] }
        return entries.filter { entry in
            let row = entry.purchase
            guard kind == "all" || entry.kind == kind, status.isEmpty || row.text("status") == status else { return false }
            let text = [row.title, row.text("customer_name"), row.text("customer_no"), row.text("customer_short_name"), row.text("product_code"), row.text("contract_no")].joined(separator: " ")
            guard search.isEmpty || text.localizedCaseInsensitiveContains(search) else { return false }
            for (key, needle) in [("software_version", version), ("hardware_lock_no", hardware)] where !CRMValue.trim(needle).isEmpty {
                guard let value = entry.details?[key] as? String, value.localizedCaseInsensitiveContains(CRMValue.trim(needle)) else { return false }
            }
            if window == "all" { return true }
            if window == "unknown" { return !entry.permanent && !entry.valid }
            guard entry.valid else { return false }
            switch window {
            case "due": return entry.raw <= end
            case "overdue": return entry.raw < today
            case "today": return entry.raw == today
            case "next30days": return entry.raw >= today && entry.raw <= end
            case "range": return CRMTime.date(rangeStart) != nil && CRMTime.date(rangeEnd) != nil && entry.raw >= rangeStart && entry.raw <= rangeEnd
            default: return false
            }
        }.sorted { left, right in
            if sort == "date" {
                if left.rank != right.rank { return left.rank < right.rank }
                if left.valid && right.valid && left.raw != right.raw { return left.raw < right.raw }
            }
            if left.purchase.id != right.purchase.id { return left.purchase.id.utf8.lexicographicallyPrecedes(right.purchase.id.utf8) }
            return left.kind < right.kind
        }
    }
    var body: some View {
        List {
            Section("筛选") {
                Picker("期限类型", selection: $kind) { Text("授权与维保").tag("all"); Text("授权").tag("license"); Text("维保").tag("maintenance") }
                Picker("到期范围", selection: $window) {
                    Text("逾期及未来30天").tag("due"); Text("已逾期").tag("overdue"); Text("今天到期").tag("today"); Text("今天至未来30天").tag("next30days"); Text("全部（含永久）").tag("all"); Text("日期未知 / 异常").tag("unknown"); Text("自定义日期范围").tag("range")
                }
                if window == "range" { CalendarTextField(label: "开始日期", value: $rangeStart); CalendarTextField(label: "结束日期（含）", value: $rangeEnd) }
                ChoiceField(label: "购买状态", value: $status, options: ["", "pending", "confirmed"])
                TextField("软件版本包含", text: $version); TextField("硬件锁号包含", text: $hardware)
                Picker("排序", selection: $sort) { Text("购买ID").tag("id"); Text("到期日期从早到晚").tag("date") }
                Button("重置筛选") { kind = "all"; window = "due"; status = ""; version = ""; hardware = ""; search = ""; rangeStart = ""; rangeEnd = ""; visible = 50 }
            }
            Section("共 \(filtered.count) 项期限") { ForEach(Array(filtered.prefix(visible))) { entry in NavigationLink { RecordDetailView(table: "purchases", id: entry.purchase.id) } label: {
                VStack(alignment: .leading) { RecordSummary(table: "purchases", row: entry.purchase); Text((entry.kind == "license" ? "授权：" : "维保：") + entry.dateLabel).font(.caption).foregroundColor(.secondary) }
            } }; if visible < filtered.count { Button("加载更多") { visible += 50 } } }
            Text("购买已确认不代表已付款。到期计划须明确安排；直接更正日期不会同步历史计划。").font(.footnote).foregroundColor(.secondary)
        }.navigationTitle("软件到期总览").searchable(text: $search).task { await load() }.onChange(of: store.change) { _ in Task { await load() } }
    }
    @MainActor private func load() async { do { rows = try await store.database.softwarePurchases() } catch { store.error = error.localizedDescription } }
}

struct SoftwareUsageView: View {
    @EnvironmentObject var store: CRMStore
    @State private var rows: [Record] = []
    @State private var state = "all"
    @State private var status = ""
    @State private var search = ""
    @State private var ascending = false
    @State private var visible = 50
    private func stateKey(_ row: Record) -> String? {
        guard let details = try? CRMValue.object(row.text("details_json")) else { return nil }
        return details["usage_state"] == nil ? "" : details["usage_state"] as? String
    }
    var filtered: [Record] {
        rows.filter { row in
            guard status.isEmpty || row.text("status") == status else { return false }
            let key = stateKey(row), known = ["", "normal", "needs_guidance", "blocked", "not_using"]
            if state == "review" { if let key, known.contains(key) { return false } }
            else if state == "support" { guard let key, ["needs_guidance", "blocked"].contains(key) else { return false } }
            else if state != "all" { guard key == state else { return false } }
            let details = (try? CRMValue.object(row.text("details_json"))) ?? [:]
            let text = [row.title, row.text("customer_name"), row.text("customer_no"), row.text("customer_short_name"), row.text("product_code"), row.text("contract_no"), details["usage_feedback"] as? String ?? "", details["license_no"] as? String ?? "", details["hardware_lock_no"] as? String ?? ""].joined(separator: " ")
            return search.isEmpty || text.localizedCaseInsensitiveContains(search)
        }.sorted { left, right in
            if left.text("updated_at") == right.text("updated_at") { return left.id < right.id }
            return ascending ? left.text("updated_at") < right.text("updated_at") : left.text("updated_at") > right.text("updated_at")
        }
    }
    var body: some View {
        List {
            Picker("使用情况", selection: $state) {
                Text("全部").tag("all"); Text("待了解").tag(""); Text("正常使用").tag("normal"); Text("需要指导").tag("needs_guidance"); Text("使用受阻").tag("blocked"); Text("暂未使用").tag("not_using"); Text("需要支持").tag("support"); Text("历史资料待核").tag("review")
            }
            ChoiceField(label: "购买状态", value: $status, options: ["", "pending", "confirmed"])
            Toggle("按资料更新时间从早到晚", isOn: $ascending)
            Section("共 \(filtered.count) 条") { ForEach(Array(filtered.prefix(visible))) { row in NavigationLink { RecordDetailView(table: "purchases", id: row.id) } label: {
                VStack(alignment: .leading) { RecordSummary(table: "purchases", row: row); Text(stateKey(row).map { $0.isEmpty ? "待了解" : DisplayText.values[$0] ?? "历史资料待核" } ?? "历史资料待核").font(.caption).foregroundColor(.secondary) }
            } }; if visible < filtered.count { Button("加载更多") { visible += 50 } } }
        }.navigationTitle("软件使用跟进").searchable(text: $search).task { await load() }.onChange(of: store.change) { _ in Task { await load() } }
    }
    @MainActor private func load() async { do { rows = try await store.database.softwarePurchases() } catch { store.error = error.localizedDescription } }
}

extension CRMDatabase {
    func softwarePurchases() throws -> [Record] {
        try records("SELECT p.*,c.name customer_name,c.customer_no,c.short_name customer_short_name FROM purchases p JOIN customers c ON c.id=p.customer_id JOIN categories k ON k.id=p.category_id WHERE p.deleted_at IS NULL AND c.deleted_at IS NULL AND k.kind='software' ORDER BY p.id")
    }
}

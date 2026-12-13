import SwiftUI

struct RecordDestination: Identifiable { let id = UUID(); let table: String; let original: Record?; var customer = "" }
struct RecordListView: View {
    @EnvironmentObject var store: CRMStore
    @State var query: RecordQuery
    var title: String? = nil
    var allowsCreate = true
    @State private var rows: [Record] = []
    @State private var total = 0
    @State private var loading = false
    @State private var loaded = false
    @State private var requestID = UUID()
    @State private var displayedQuery: RecordQuery?
    @State private var displayedRevision: Int?
    @State private var windowStart = 0
    @State private var windowAnchors: [Int: Record] = [:]
    private static let pageSize = 50
    private static let windowSize = 300
    private struct Request: Hashable {
        let query: RecordQuery?
        let revision: Int
    }
    @State private var filters = false
    @State private var editor: RecordDestination?
    @State private var saveSegment = false
    @State private var segmentName = ""
    @State private var customFields: [Record] = []
    var editable: Bool { ["customers", "contacts", "products", "purchases", "tasks", "interactions", "opportunities", "categories", "product_categories", "custom_field_definitions"].contains(query.table) }
    var body: some View {
        List {
            if query.table == "customers" && query.customer.isEmpty && !query.recycled {
                Section {
                    NavigationLink("保存的客户分群") { SegmentsView() }
                    NavigationLink("联系人目录") { RecordListView(query: RecordQuery(table: "contacts")) }
                }
            }
            if query.table == "opportunities" && query.customer.isEmpty { NavigationLink("销售预测 · 按币种") { ForecastView() } }
            Section(header: Text("共 \(total) 条")) {
                if windowStart > 0 {
                    Button("上一页") { Task { await load(previous: true) } }.disabled(loading)
                }
                ForEach(rows) { row in
                    NavigationLink { RecordDetailView(table: query.table, id: row.id) } label: { RecordSummary(table: query.table, row: row) }
                }
                if loading { ProgressView() }
                else if loaded && rows.isEmpty { Text("暂无匹配资料").foregroundColor(.secondary) }
                if windowStart + rows.count < total { Button("加载更多") { Task { await load(more: true) } }.disabled(loading) }
            }
        }
        .navigationTitle(title ?? DisplayText.tables[query.table] ?? query.table)
        .searchable(text: $query.search, prompt: "搜索名称、内容或联系方式")
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button { filters = true } label: { Image(systemName: "line.3.horizontal.decrease.circle") }.accessibilityLabel("筛选")
                if allowsCreate && editable && !query.recycled {
                    Button { editor = RecordDestination(table: query.table, original: nil, customer: query.customer) } label: { Image(systemName: "plus") }.accessibilityLabel("新增")
                }
            }
        }
        .sheet(isPresented: $filters) { NavigationView { filterForm }.navigationViewStyle(.stack) }
        .sheet(item: $editor) { item in NavigationView { RecordEditor(table: item.table, original: item.original, customer: item.customer) }.navigationViewStyle(.stack) }
        .sheet(isPresented: $saveSegment) {
            NavigationView { Form { TextField("分群名称", text: $segmentName); Button("保存当前条件") { Task { let epoch = await store.database.generation(); if await store.perform({ try await store.database.saveSegment(name: segmentName, rule: query.segment, lifecycle: query.lifecycle, tag: query.tag, original: nil, expectedEpoch: epoch) }) { saveSegment = false } } } }.navigationTitle("保存分群").toolbar { Button("取消") { saveSegment = false } } }
        }
        .task { if query.table == "customers" { do { customFields = try await store.database.customDefinitions("customer") } catch { store.error = error.localizedDescription } } }
        .task(id: Request(query: filters ? nil : query, revision: store.change)) {
            guard !filters else { return }
            await load(debounce: !query.search.isEmpty)
        }
        .refreshable { await load() }
    }
    private var filterForm: some View {
        Form {
            if query.table == "customers" {
                ChoiceField(label: "客户分群", value: $query.segment, options: ["all", "never", "stale", "unplanned", "overdue", "open_deal"])
                ChoiceField(label: "生命周期", value: $query.lifecycle, options: [""] + CRMValue.lifecycle)
                ChoiceField(label: "客户类型", value: $query.party, options: ["", "unspecified", "organization", "individual"])
                ChoiceField(label: "国家/地区", value: $query.country, options: [""] + CRMValue.countries)
                TextField("标签", text: $query.tag)
                ReferenceField(label: "业务类别", table: "categories", selected: $query.category)
                Toggle("仅国家/标准地区待完善", isOn: $query.unresolved)
                TextField("省 / 地区原文", text: $query.province); TextField("市原文", text: $query.city); TextField("区县原文", text: $query.district)
                customSelector("自定义文本字段", type: "text", selected: $query.customTextField)
                if !query.customTextField.isEmpty {
                    Picker("匹配方式", selection: $query.customTextMatch) { Text("包含").tag("contains"); Text("精确原文").tag("exact"); Text("未填写").tag("unfilled") }
                    if query.customTextMatch != "unfilled" { TextField("匹配文字", text: $query.customText) }
                }
                customSelector("自定义布尔字段", type: "boolean", selected: $query.customBooleanField)
                if !query.customBooleanField.isEmpty { Picker("布尔值", selection: $query.customBooleanMatch) { Text("是").tag("true"); Text("否").tag("false"); Text("未填写").tag("unfilled") } }
                customSelector("置顶标记字段", type: "boolean", selected: $query.pinField)
                customSelector("手工顺序字段", type: "decimal", selected: $query.orderField)
                if !query.orderField.isEmpty { Text("手工顺序仅使用0–999999999的标准整数文本，其余值排在后面。").font(.footnote).foregroundColor(.secondary) }
                Button("保存此分群") { filters = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { saveSegment = true } }
            }
            if query.table == "tasks" {
                ChoiceField(label: "状态", value: $query.status, options: ["", "pending", "completed", "canceled"])
                Button("全部计划时间") { query.start = nil; query.end = nil; query.timeField = "planned_at" }
                Button("逾期未完成") { query.status = "pending"; query.start = nil; query.end = Date(); query.timeField = "planned_at" }
                Button("今天") { query.start = Calendar.current.startOfDay(for: Date()); query.end = Calendar.current.date(byAdding: .day, value: 1, to: query.start!); query.timeField = "planned_at" }
                Button("未来7天") { query.start = Calendar.current.startOfDay(for: Date()); query.end = Calendar.current.date(byAdding: .day, value: 7, to: query.start!); query.timeField = "planned_at" }
            }
            if query.table == "opportunities" {
                ChoiceField(label: "阶段", value: $query.status, options: [""] + CRMValue.stages)
                Picker("关注范围", selection: $query.attention) { Text("全部").tag("all"); Text("在途").tag("open"); Text("超期未决").tag("overdue") }
            }
            if query.table == "purchases" { ChoiceField(label: "状态", value: $query.status, options: ["", "pending", "confirmed"]) }
            if query.table == "products" { ReferenceField(label: "商品分类及下级", table: "product_categories", selected: $query.category); Toggle("仅启用商品", isOn: $query.enabledOnly) }
            if query.table == "contacts" { Toggle("仅主要联系人", isOn: $query.primaryOnly) }
            Picker("排序", selection: $query.sort) {
                Text("最近更新").tag("updated"); Text("名称").tag("name"); if query.table == "opportunities" { Text("赢单概率").tag("probability") }
                if query.table == "customers" { Text("最近建档").tag("created"); Text("最近联系").tag("last_contact"); Text("下次计划").tag("next_contact") }
            }
            Button("清除筛选") { query = RecordQuery(table: query.table, customer: query.customer, recycled: query.recycled) }
        }.navigationTitle("筛选").toolbar { Button("完成") { filters = false } }
    }
    private func customSelector(_ label: String, type: String, selected: Binding<String>) -> some View {
        Picker(label, selection: selected) {
            Text("不使用").tag("")
            ForEach(customFields.filter { $0.text("value_type") == type && $0.int("enabled") == 1 }) { field in
                let labels = (try? CRMValue.object(field.text("labels_json"))) ?? [:]
                Text(labels[store.language] as? String ?? labels[field.text("default_locale")] as? String ?? field.id).tag(field.id)
            }
        }
    }
    @MainActor private func load(more: Bool = false, previous: Bool = false, debounce: Bool = false) async {
        let requested = query, revision = store.change
        let continuing = more || previous
        if continuing && (loading || displayedQuery != requested || displayedRevision != revision) { return }
        let token = UUID(); requestID = token; loading = true
        defer { if requestID == token { loading = false } }
        do {
            if debounce { try await Task.sleep(nanoseconds: 250_000_000) }
            try Task.checkCancellation()
            let offset = more ? windowStart + rows.count : previous ? max(0, windowStart - Self.windowSize) : 0
            let rotated = more && rows.count >= Self.windowSize
            let cursor = more ? rows.last : previous ? windowAnchors[offset] : nil
            let result = try await store.database.page(requested, offset: offset,
                                                       limit: previous ? Self.windowSize : Self.pageSize,
                                                       after: cursor, knownTotal: continuing ? total : nil)
            try Task.checkCancellation()
            guard requestID == token, query == requested, store.change == revision else { return }
            if rotated, let cursor { windowAnchors[offset] = cursor }
            if !continuing { windowAnchors = [:] }
            if rotated || previous || !more {
                windowStart = offset
                rows = result.items
            } else {
                rows += result.items
            }
            total = result.total; loaded = true
            displayedQuery = requested; displayedRevision = revision
        } catch is CancellationError { } catch { if requestID == token { store.error = error.localizedDescription } }
    }

}

struct RecordSummary: View {
    let table: String
    let row: Record
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(row.title).font(.headline)
            let detail = [row.text("customer_name"), row.text("phone"), row.text("country_code"), DisplayText.values[row.text("status")] ?? row.text("status"), DisplayText.values[row.text("stage")] ?? row.text("stage")].filter { !$0.isEmpty }.joined(separator: " · ")
            if !detail.isEmpty { Text(detail).font(.subheadline).foregroundColor(.secondary) }
            if table == "customers" {
                if !row.text("primary_name").isEmpty { Text("主联系人：\(row.text("primary_name"))").font(.caption) }
                if !row.text("tag_labels").isEmpty { Text(row.text("tag_labels")).font(.caption).foregroundColor(.secondary) }
                if !row.text("last_contact").isEmpty { Text("最近联系：\(CRMTime.display(row.text("last_contact")))").font(.caption).foregroundColor(.secondary) }
                if !row.text("next_contact").isEmpty { Text("下次跟进：\(CRMTime.display(row.text("next_contact")))").font(.caption).foregroundColor(.secondary) }
            }
            if table == "tasks" { Text(CRMTime.display(row.text("planned_at"))).font(.caption).foregroundColor(.secondary) }
            if table == "opportunities" { Text("\(row.text("currency_code")) \(NSDecimalNumber(decimal: Decimal(row.int("amount_minor")) / 100).stringValue) · \(row.text("expected_on"))").font(.caption).foregroundColor(.secondary) }
        }.padding(.vertical, 3)
    }
}

struct ChoiceField: View {
    let label: String
    @Binding var value: String
    let options: [String]
    var body: some View {
        Picker(LocalizedStringKey(label), selection: $value) {
            ForEach(options, id: \.self) { option in Text(LocalizedStringKey(option.isEmpty ? "未选择 / 全部" : DisplayText.values[option] ?? option)).tag(option) }
            if !options.contains(value) { Text("\(value)（历史值）").tag(value) }
        }
    }
}

struct ReferenceField: View {
    @EnvironmentObject var store: CRMStore
    let label: String
    let table: String
    var customer = ""
    var allowNone = true
    @Binding var selected: String
    @State private var row: Record?
    var body: some View {
        NavigationLink {
            ReferencePicker(title: label, table: table, customer: customer, allowNone: allowNone, selected: $selected)
        } label: {
            HStack { Text(LocalizedStringKey(label)); Spacer(); Text(selected.isEmpty ? store.t("未选择") : row?.title ?? store.t("读取中…")).foregroundColor(.secondary).multilineTextAlignment(.trailing) }
        }.task(id: selected + String(store.change)) {
            do { row = selected.isEmpty ? nil : try await store.database.record(table, id: selected) }
            catch { store.error = error.localizedDescription }
        }
    }
}

struct ReferencePicker: View {
    @EnvironmentObject var store: CRMStore
    @Environment(\.dismiss) var dismiss
    let title: String
    let table: String
    var customer = ""
    var allowNone = true
    @Binding var selected: String
    @State private var search = ""
    @State private var rows: [Record] = []
    @State private var total = 0
    @State private var busy = false
    @State private var token = UUID()
    @State private var windowStart = 0
    @State private var windowAnchors: [Int: Record] = [:]
    @State private var renderedSearch = ""
    @State private var renderedRevision: Int?
    private struct Request: Hashable { let search: String; let revision: Int }
    private static let windowSize = 300

    var body: some View {
        List {
            if allowNone { Button("明确不选择") { selected = ""; dismiss() } }
            if windowStart > 0 { Button("上一页") { Task { await load(previous: true) } }.disabled(busy) }
            ForEach(rows) { row in Button { selected = row.id; dismiss() } label: { HStack { RecordSummary(table: table, row: row); Spacer(); if selected == row.id { Image(systemName: "checkmark") } } } }
            if busy { ProgressView() }
            if windowStart + rows.count < total { Button("加载更多") { Task { await load(more: true) } }.disabled(busy) }
        }.navigationTitle(title).searchable(text: $search)
        .task(id: Request(search: search, revision: store.change)) { await load(debounce: !search.isEmpty) }
    }
    @MainActor private func load(more: Bool = false, previous: Bool = false, debounce: Bool = false) async {
        let continuing = more || previous, revision = store.change
        if continuing && (busy || search != renderedSearch || revision != renderedRevision) { return }
        let id = UUID(); token = id; busy = true
        defer { if token == id { busy = false } }
        var q = RecordQuery(table: table); q.customer = customer; q.search = search; q.enabledOnly = true; q.sort = "name"
        do {
            if debounce { try await Task.sleep(nanoseconds: 250_000_000) }
            try Task.checkCancellation()
            let offset = more ? windowStart + rows.count : previous ? max(0, windowStart - Self.windowSize) : 0
            let rotated = more && rows.count >= Self.windowSize
            let cursor = more ? rows.last : previous ? windowAnchors[offset] : nil
            let page = try await store.database.page(q, offset: offset, limit: previous ? Self.windowSize : 50,
                                                     after: cursor, knownTotal: continuing ? total : nil)
            try Task.checkCancellation()
            guard token == id, q.search == search, revision == store.change else { return }
            if rotated, let cursor { windowAnchors[offset] = cursor }
            if !continuing { windowAnchors = [:] }
            if rotated || previous || !more { windowStart = offset; rows = page.items } else { rows += page.items }
            total = page.total; renderedSearch = search; renderedRevision = revision
        } catch is CancellationError { } catch { if token == id { store.error = error.localizedDescription } }
    }
}

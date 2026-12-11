import SwiftUI
import UIKit

struct ActionSheetRoute: Identifiable { let id = UUID(); let action: String; let record: Record }
struct LabeledValue: View {
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) { Text(LocalizedStringKey(title)).font(.caption).foregroundColor(.secondary); Text(value.isEmpty ? "未填写" : value).textSelection(.enabled) }.padding(.vertical, 2)
    }
}

struct RecordDetailView: View {
    @EnvironmentObject var store: CRMStore
    let table: String
    let id: String
    @State private var row: Record?
    @State private var loaded = false
    @State private var editor: RecordDestination?
    @State private var action: ActionSheetRoute?
    @State private var confirmation = ""
    @State private var relations: [String: Record] = [:]
    @State private var customLabels: [String: String] = [:]
    @State private var categories: [String] = []
    @State private var tags: [String] = []
    var body: some View {
        List {
            if let row {
                Section { Text(row.title).font(.title2).textSelection(.enabled); if row.deleted { Text("已移入回收站").foregroundColor(.orange) } }
                if table == "customers" { customerActions(row) }
                if let parent = relations["customer_id"] { NavigationLink("所属客户：\(parent.title)") { RecordDetailView(table: "customers", id: parent.id) } }
                if table == "tasks" { taskActions(row) }
                if table == "interactions" {
                    Button("纠正实际联系") { action = ActionSheetRoute(action: "correctInteraction", record: row) }
                    NavigationLink("来源与下一次计划") { FollowupHistoryView(record: row, fromTask: false) }
                }
                if table == "purchases" {
                    Section("购买跟进") {
                        Button("软件使用回访") { action = ActionSheetRoute(action: "usage", record: row) }
                        Button("安排到期计划") { action = ActionSheetRoute(action: "expiry", record: row) }
                        Button("登记实际续期") { action = ActionSheetRoute(action: "renew", record: row) }
                        NavigationLink("到期计划与续期历史") { PurchaseHistoryView(purchase: row) }
                    }
                }
                if table == "contacts" {
                    Section("联系") {
                        if !row.text("phone").isEmpty { Button("拨打 \(row.text("phone"))") { confirmation = "phone" }; Button("复制电话") { UIPasteboard.general.string = row.text("phone") + (row.text("extension").isEmpty ? "" : " 转 " + row.text("extension")) } }
                        Button("记录实际联系") { action = ActionSheetRoute(action: "contactInteraction", record: row) }
                        Button("安排跟进") { action = ActionSheetRoute(action: "contactTask", record: row) }
                    }
                }
                if table == "products" {
                    NavigationLink("关联购买记录") { RecordListView(query: RecordQuery(table: "purchases", exactField: "product_id", exactValue: row.id), allowsCreate: false) }
                    NavigationLink("关联客户（去重）") { RecordListView(query: RecordQuery(table: "customers", product: row.id), allowsCreate: false) }
                }
                if table == "customers" && (!categories.isEmpty || !tags.isEmpty) { Section("分类与标签") { LabeledValue(title: "业务类别", value: categories.joined(separator: "、")); LabeledValue(title: "标签", value: tags.joined(separator: "、")) } }
                Section("资料详情") {
                    ForEach(visibleFields(row), id: \.self) { key in
                        if let linked = relations[key], let target = referenceTable(key) { NavigationLink(DisplayText.field(key, table: table, language: store.language) + "：" + linked.title) { RecordDetailView(table: target, id: linked.id) } }
                        else { LabeledValue(title: DisplayText.field(key, table: table, language: store.language), value: key.hasSuffix("_at") ? CRMTime.display(row.text(key)) : DisplayText.values[row.text(key)] ?? row.text(key)) }
                    }
                }
                if let details = try? CRMValue.object(row.text("details_json")), !details.isEmpty {
                    Section("购买补充资料") { ForEach(details.keys.sorted(), id: \.self) { key in LabeledValue(title: DisplayText.extraFields[key] ?? key, value: describe(details[key])) } }
                }
                if let custom = try? CRMValue.object(row.text("custom_values_json")), !custom.isEmpty {
                    Section("自定义资料") { ForEach(custom.keys.sorted(), id: \.self) { key in LabeledValue(title: customLabels[key] ?? key, value: describe(custom[key])) } }
                }
                if table == "custom_field_definitions", let labels = try? CRMValue.object(row.text("labels_json")) { Section("五语标签") { ForEach(labels.keys.sorted(), id: \.self) { key in LabeledValue(title: key, value: describe(labels[key])) } } }
                if table == "customers" { Section { Button(row.deleted ? "恢复客户" : "移入回收站", role: row.deleted ? nil : .destructive) { confirmation = "archive" } } }
            } else if loaded { Text("资料不存在或当前无法读取") } else { ProgressView() }
        }.navigationTitle(DisplayText.tables[table] ?? "详情")
        .toolbar { if let row, !row.deleted, ["customers", "contacts", "products", "purchases", "opportunities", "categories", "product_categories", "custom_field_definitions"].contains(table) { Button("编辑") { editor = RecordDestination(table: table, original: row, customer: row.text("customer_id")) } } }
        .sheet(item: $editor) { item in NavigationView { RecordEditor(table: item.table, original: item.original, customer: item.customer) }.navigationViewStyle(.stack) }
        .sheet(item: $action) { item in NavigationView {
            if item.action == "expiry" || item.action == "renew" { LifecycleEditor(purchase: item.record, renewal: item.action == "renew") }
            else if item.action == "contactTask" || item.action == "contactInteraction" { FollowupEditor(mode: item.action == "contactTask" ? "create" : "interaction", original: item.record, customer: item.record.text("customer_id")) }
            else { FollowupEditor(mode: item.action, original: item.record, customer: item.record.text("customer_id")) }
        }.navigationViewStyle(.stack) }
        .confirmationDialog(confirmation == "phone" ? "拨打电话？" : confirmation == "cancelTask" ? "取消此跟进计划？" : "确认更改客户回收站状态？", isPresented: Binding(get: { !confirmation.isEmpty }, set: { if !$0 { confirmation = "" } }), titleVisibility: .visible) {
            if let row {
                Button("确认", role: confirmation == "phone" || row.deleted ? nil : .destructive) {
                    let mode = confirmation; confirmation = ""
                    if mode == "phone" {
                        let number = CRMValue.phoneKey(row.text("phone")); if let url = URL(string: "tel:" + number) { UIApplication.shared.open(url) }
                    } else { Task { await store.perform {
                        if mode == "cancelTask" { try await store.database.modifyTask(row, action: "cancel", title: row.text("title"), contact: row.values["contact_id"] ?? .null, planned: nil, reason: "") }
                        else { try await store.database.archive(row, restore: row.deleted) }
                    } } }
                }
            }; Button("取消", role: .cancel) { confirmation = "" }
        }
        .task { await load() }.onChange(of: store.change) { _ in Task { await load() } }
    }
    @ViewBuilder private func customerActions(_ row: Record) -> some View {
        if !row.deleted {
            Section("客户业务") {
                ForEach(["contacts", "purchases", "interactions", "tasks", "opportunities"], id: \.self) { target in NavigationLink(DisplayText.tables[target] ?? target) { RecordListView(query: RecordQuery(table: target, customer: row.id)) } }
                NavigationLink("客户时间线") { TimelineView(customer: row.id) }
                NavigationLink("曾用名与地址历史") { CustomerHistoryView(customer: row) }
            }
        }
    }
    @ViewBuilder private func taskActions(_ row: Record) -> some View {
        Section("跟进操作") {
            if row.text("status") == "pending" && !row.deleted {
                Button("完成并记录实际联系") { action = ActionSheetRoute(action: "complete", record: row) }
                Button("改期") { action = ActionSheetRoute(action: "reschedule", record: row) }
                Button("纠正事项 / 联系人") { action = ActionSheetRoute(action: "correct", record: row) }
                Button("取消计划", role: .destructive) { confirmation = "cancelTask" }
            }
            if row.text("status") == "canceled" && !row.deleted { Button("恢复为待办") { action = ActionSheetRoute(action: "restore", record: row) } }
            NavigationLink("来源、结果与改期历史") { FollowupHistoryView(record: row, fromTask: true) }
        }
    }
    private func visibleFields(_ row: Record) -> [String] {
        let hidden: Set<String> = ["id", "name_key", "phone_key", "code_key", "custom_values_json", "details_json", "labels_json", "record_version", "customer_id"]
        let known = (DisplayText.catalog?.columns[table] ?? []).map { $0[0] }
        return (known.isEmpty ? row.values.keys.sorted() : known).filter { !hidden.contains($0) && $0 != "__null_fields" && row.values[$0] != nil }
    }
    private func referenceTable(_ key: String) -> String? {
        ["customer_id": "customers", "contact_id": "contacts", "category_id": "categories", "business_category_id": "categories", "product_id": "products", "product_category_id": "product_categories", "source_task_id": "tasks", "source_interaction_id": "interactions", "result_interaction_id": "interactions"][key]
    }
    private func describe(_ value: Any?) -> String { guard let value else { return "" }; if value is NSNull { return "空值" }; if let s = value as? String { return DisplayText.values[s] ?? s }; return String(describing: value) }
    @MainActor private func load() async {
        do {
            row = try await store.database.record(table, id: id); loaded = true; relations = [:]
            guard let row else { return }
            for key in row.values.keys { if let target = referenceTable(key), !row.text(key).isEmpty { relations[key] = try await store.database.record(target, id: row.text(key)) } }
            if let entity = ["customers": "customer", "contacts": "contact", "products": "product"][table] {
                for definition in try await store.database.customDefinitions(entity) {
                    let labels = try CRMValue.object(definition.text("labels_json")); customLabels[definition.id] = labels[store.language] as? String ?? labels[definition.text("default_locale")] as? String ?? definition.id
                }
            }
            if table == "customers" {
                let metadata = try await store.database.relatedMetadata(id); tags = metadata.1
                categories = try await store.database.records("SELECT k.* FROM categories k JOIN customer_categories l ON l.category_id=k.id WHERE l.customer_id=? ORDER BY k.sort_order,k.id", [.text(id)]).map(\.title)
            }
        } catch { store.error = error.localizedDescription }
    }
}

struct FollowupHistoryView: View {
    @EnvironmentObject var store: CRMStore
    let record: Record
    let fromTask: Bool
    @State private var changes: [Record] = []
    @State private var next: [Record] = []
    var body: some View {
        List {
            if fromTask {
                if !record.text("source_interaction_id").isEmpty { NavigationLink("来源实际联系") { RecordDetailView(table: "interactions", id: record.text("source_interaction_id")) } }
                if !record.text("result_interaction_id").isEmpty { NavigationLink("完成结果联系") { RecordDetailView(table: "interactions", id: record.text("result_interaction_id")) } }
            } else if !record.text("source_task_id").isEmpty { NavigationLink("完成来源任务") { RecordDetailView(table: "tasks", id: record.text("source_task_id")) } }
            ForEach(next) { task in NavigationLink(task.title) { RecordDetailView(table: "tasks", id: task.id) } }
            Section("改期记录") { ForEach(changes) { row in VStack(alignment: .leading) { Text(CRMTime.display(row.text("old_planned_at")) + " → " + CRMTime.display(row.text("new_planned_at"))); Text(row.text("reason")).foregroundColor(.secondary); Text(CRMTime.display(row.text("changed_at"))).font(.caption) } } }
        }.navigationTitle("跟进历史").task { do {
            try await store.database.requireEpoch(record.epoch)
            if fromTask { changes = try await store.database.records("SELECT * FROM task_changes WHERE task_id=? ORDER BY changed_at DESC,id", [.text(record.id)]) }
            let source = fromTask ? record.text("result_interaction_id") : record.id
            if !source.isEmpty { next = try await store.database.records("SELECT * FROM tasks WHERE source_interaction_id=? ORDER BY created_at,id", [.text(source)]) }
        } catch { store.error = error.localizedDescription } }
    }
}

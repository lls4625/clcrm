import SwiftUI
import UIKit

struct WorkbenchView: View {
    @EnvironmentObject var store: CRMStore
    @State private var report: CRMReport?
    @State private var priorities: [Record] = []
    @State private var attention: [Record] = []
    @State private var editor: RecordDestination?
    var body: some View {
        List {
            Section("快捷操作") {
                NavigationLink("全局搜索") { GlobalSearchView() }
                Button("新建客户") { editor = RecordDestination(table: "customers", original: nil) }
                Button("记录实际联系") { editor = RecordDestination(table: "interactions", original: nil) }
                Button("安排跟进") { editor = RecordDestination(table: "tasks", original: nil) }
            }
            if let report {
                Section("跟进待办") { ForEach(report.metrics) { metric in NavigationLink { ReportRecordsView(scope: report.scope, metric: metric, epoch: report.epoch) } label: { HStack { Text(metric.title); Spacer(); Text(metric.value).font(.title3).foregroundColor(.blue) } } } }
                Section("优先处理") { ForEach(priorities) { row in NavigationLink { RecordDetailView(table: "tasks", id: row.id) } label: { RecordSummary(table: "tasks", row: row) } } }
                Section("需要关注的客户") { ForEach(attention) { row in NavigationLink { RecordDetailView(table: "customers", id: row.id) } label: { RecordSummary(table: "customers", row: row) } } }
                ForEach(report.groups) { group in Section(header: Text(group.title), footer: Text(group.note)) { ForEach(group.items) { metric in NavigationLink { ReportRecordsView(scope: report.scope, metric: metric, epoch: report.epoch) } label: { HStack { Text(metric.title); Spacer(); Text(metric.value).foregroundColor(.secondary) } } } } }
            } else { ProgressView() }
            Section("业务入口") {
                NavigationLink("全部任务及历史") { RecordListView(query: RecordQuery(table: "tasks")) }
                NavigationLink("商品资料") { RecordListView(query: RecordQuery(table: "products")) }
                NavigationLink("软件到期总览") { SoftwareExpiryView() }
                NavigationLink("软件使用跟进") { SoftwareUsageView() }
                NavigationLink("统计中心") { StatisticsView() }
            }
        }.navigationTitle(store.t("nav.workbench"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editor) { item in NavigationView { RecordEditor(table: item.table, original: nil) }.navigationViewStyle(.stack) }
        .task { await load() }.onChange(of: store.change) { _ in Task { await load() } }.refreshable { await load() }
    }
    @MainActor private func load() async {
        do {
            report = try await store.database.workbench()
            guard let report else { return }
            priorities = try await store.database.page(RecordQuery(table: "tasks", status: "pending", end: report.scope.end, timeField: "planned_at"), limit: 5).items
            attention = try await store.database.page(RecordQuery(table: "customers", segment: "stale", sort: "last_contact"), limit: 3).items
        } catch { store.error = error.localizedDescription }
    }
}

struct StatisticsView: View {
    var isTabRoot = false
    @EnvironmentObject var store: CRMStore
    @State private var section = "overview"
    @State private var trend = "contacts"
    @State private var start = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
    @State private var end = Date()
    @State private var country = ""
    @State private var party = ""
    @State private var category = ""
    @State private var currency = ""
    @State private var method = ""
    @State private var productCategory = ""
    @State private var report: CRMReport?
    @State private var filters = false
    @State private var busy = false
    @State private var request = UUID()
    var body: some View {
        List {
            Picker("统计分类", selection: $section) { Text("概览").tag("overview"); Text("客户").tag("customers"); Text("跟进").tag("activity"); Text("商机").tag("deals"); Text("购买").tag("purchases") }.pickerStyle(.segmented)
            Section("所选期间") {
                DatePicker("开始日期", selection: $start, displayedComponents: .date)
                DatePicker("结束日期", selection: $end, displayedComponents: .date)
                HStack { ForEach([1, 2, 3], id: \.self) { months in Button("近\(months)个月") { start = Calendar.current.date(byAdding: .month, value: -months, to: Date())!; end = Date() }.buttonStyle(.borderless) } }
                if section == "overview" { Picker("趋势", selection: $trend) { Text("联系客户").tag("contacts"); Text("联系次数").tag("interactions"); Text("新增客户").tag("fresh"); Text("新增商机").tag("deals") } }
                Button("更新统计") { Task { await load() } }.disabled(busy)
            }
            if busy { ProgressView() }
            if let report {
                Section("指标") { ForEach(report.metrics) { metric in metricLink(metric, report) } }
                ForEach(report.groups) { group in Section(header: Text(group.title), footer: Text(group.note)) {
                    ForEach(group.items) { metric in
                        if let depth = group.regionDepth {
                            NavigationLink { RegionReportView(scope: report.scope, query: metric.query, epoch: report.epoch, depth: depth + 1, title: metric.title) } label: { metricLabel(metric) }
                        } else { metricLink(metric, report) }
                    }
                } }
                Button("复制统计摘要") {
                    let text = "ClCrm \(CRMTime.day(report.scope.start)) 至 \(CRMTime.day(report.scope.end))\n" + (report.metrics + report.groups.flatMap(\.items)).map { "\($0.title)：\($0.value)\($0.note.isEmpty ? "" : "（" + $0.note + "）")" }.joined(separator: "\n")
                    UIPasteboard.general.string = text
                }
            }
        }.navigationTitle(store.t("nav.statistics"))
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { filters = true } label: {
                    if isTabRoot {
                        Label("筛选", systemImage: "line.3.horizontal.decrease.circle")
                            .labelStyle(.iconOnly)
                    } else {
                        Text("筛选")
                    }
                }
            }
        }
        .sheet(isPresented: $filters) { NavigationView { Form {
            ChoiceField(label: "国家/地区", value: $country, options: [""] + CRMValue.countries)
            ChoiceField(label: "客户类型", value: $party, options: ["", "unspecified", "organization", "individual"])
            ReferenceField(label: "客户业务类别", table: "categories", selected: $category)
            ChoiceField(label: "商机币种", value: $currency, options: CRMValue.currencies)
            ChoiceField(label: "联系方法", value: $method, options: [""] + CRMValue.methods)
            ReferenceField(label: "购买商品分类及下级", table: "product_categories", selected: $productCategory)
        }.navigationTitle("统计筛选").toolbar { Button("应用") { filters = false; Task { await load() } } } }.navigationViewStyle(.stack) }
        .task { await load() }.onChange(of: section) { _ in Task { await load() } }.onChange(of: trend) { _ in Task { await load() } }
        .onChange(of: store.change) { _ in Task { await load() } }
    }
    private func metricLabel(_ metric: ReportMetric) -> some View {
        HStack { VStack(alignment: .leading, spacing: 4) { Text(metric.title); if !metric.note.isEmpty { Text(metric.note).font(.caption).foregroundColor(.secondary) } }; Spacer(); Text(metric.value).foregroundColor(.blue) }
    }
    private func metricLink(_ metric: ReportMetric, _ report: CRMReport) -> some View {
        NavigationLink { ReportRecordsView(scope: metric.overrideScope ?? report.scope, metric: metric, epoch: report.epoch) } label: { metricLabel(metric) }
    }
    @MainActor private func load() async {
        let token = UUID(); request = token; busy = true
        let scope = ReportScope(start: Calendar.current.startOfDay(for: start), end: Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: end))!, country: country, party: party, category: category, currency: currency, method: method, productCategory: productCategory)
        do { let result = try await store.database.statistics(scope, section: section, overviewTrend: trend); if token == request { report = result } }
        catch { if token == request { store.error = error.localizedDescription } }
        if token == request { busy = false }
    }
}

struct ReportRecordsView: View {
    @EnvironmentObject var store: CRMStore
    let scope: ReportScope
    let metric: ReportMetric
    let epoch: Int
    @State private var rows: [Record] = []
    @State private var total = 0
    @State private var busy = false
    @State private var denominator = false
    var query: ReportQuery { denominator ? metric.denominatorQuery ?? metric.query : metric.query }
    var body: some View {
        List {
            if metric.denominatorQuery != nil { Toggle("查看分母资料", isOn: $denominator) }
            if !metric.note.isEmpty { Text(metric.note).font(.footnote).foregroundColor(.secondary) }
            Section("匹配 \(total) 条") {
                ForEach(rows) { row in NavigationLink { RecordDetailView(table: query.table == "task_changes" ? "tasks" : query.table, id: query.table == "task_changes" ? row.text("task_id") : row.id) } label: { RecordSummary(table: query.table, row: row) } }
                if busy { ProgressView() }
                if rows.count < total { Button("加载更多") { Task { await load(more: true) } }.disabled(busy) }
            }
        }.navigationTitle(metric.title).task { await load() }.onChange(of: denominator) { _ in Task { await load() } }.onChange(of: store.change) { _ in Task { await load() } }
    }
    @MainActor private func load(more: Bool = false) async {
        if busy { return }; busy = true; defer { busy = false }
        do { let page = try await store.database.reportPage(scope: scope, query: query, epoch: epoch, offset: more ? rows.count : 0); rows = more ? rows + page.items : page.items; total = page.total }
        catch { store.error = error.localizedDescription }
    }
}

struct RegionReportView: View {
    @EnvironmentObject var store: CRMStore
    let scope: ReportScope
    let query: ReportQuery
    let epoch: Int
    let depth: Int
    let title: String
    @State private var group: ReportGroup?
    var body: some View {
        List {
            NavigationLink("查看全部匹配记录") { ReportRecordsView(scope: scope, metric: ReportMetric(title: title, count: 0, query: query), epoch: epoch) }
            if let group { ForEach(group.items) { metric in NavigationLink { RegionReportView(scope: scope, query: metric.query, epoch: epoch, depth: depth + 1, title: metric.title) } label: { HStack { Text(metric.title); Spacer(); Text(metric.value) } } } }
        }.navigationTitle(title).task {
            guard depth < 4 else { return }
            do { group = try await store.database.reportRegions(scope: scope, query: query, depth: depth, expectedEpoch: epoch) } catch { store.error = error.localizedDescription }
        }
    }
}

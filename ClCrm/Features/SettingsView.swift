import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject var store: CRMStore
    @State private var scale = 1.0
    @State private var systemFont = true
    var body: some View {
        Form {
            Section { HStack(spacing: 12) { Image(systemName: "person.2.crop.square.stack.fill").font(.largeTitle).foregroundColor(.blue); VStack(alignment: .leading) { Text("ClCrm").font(.title2); Text(store.t("settings.tagline")).font(.caption).foregroundColor(.secondary) } } }
            Section(store.t("settings.general")) {
                Picker(store.t("settings.language"), selection: Binding(get: { store.preferences["ui_language"] ?? "system" }, set: { value in Task { await store.set("ui_language", value) } })) {
                    Text("跟随系统").tag("system"); Text("简体中文").tag("zh-Hans"); Text("繁體中文").tag("zh-Hant"); Text("English").tag("en"); Text("日本語").tag("ja"); Text("한국어").tag("ko")
                }
                Picker(store.t("settings.theme"), selection: Binding(get: { store.preferences["theme"] ?? "system" }, set: { value in Task { await store.set("theme", value) } })) { Text("跟随系统").tag("system"); Text(store.t("settings.light")).tag("light"); Text(store.t("settings.dark")).tag("dark") }
                NavigationLink(store.t("settings.fontSize")) { fontForm }
            }
            Section(store.t("settings.remindersDisplay")) { NavigationLink(store.t("settings.followUpReminder")) { NotificationSettingsView() } }
            Section(store.t("settings.business")) {
                NavigationLink("商品资料") { RecordListView(query: RecordQuery(table: "products")) }
                NavigationLink(store.t("settings.businessCategories")) { CategoryManagementView(product: false) }
                NavigationLink(store.t("settings.productCategories")) { CategoryManagementView(product: true) }
                NavigationLink(store.t("settings.customFields")) { RecordListView(query: RecordQuery(table: "custom_field_definitions")) }
                NavigationLink(store.t("settings.regions")) { CountryRegionBrowser() }
                NavigationLink("软件到期总览") { SoftwareExpiryView() }
                NavigationLink("软件使用跟进") { SoftwareUsageView() }
                NavigationLink(store.t("settings.amountFormat")) { InfoView(title: "金额与数量", text: "购买数量、金额与工时保留输入原文；不猜测币种，不自动汇总购买金额。商机金额按百分之一最小单位保存，币种分别统计。") }
            }
            Section(store.t("settings.dataSecurity")) {
                NavigationLink(store.t("settings.backup")) { DataExchangeView(backupOnly: true) }
                NavigationLink(store.t("settings.exchange")) { DataExchangeView() }
                NavigationLink(store.t("settings.duplicates")) { RecordListView(query: RecordQuery(table: "customers", segment: "duplicates"), title: "重复资料候选", allowsCreate: false) }
                NavigationLink(store.t("settings.recycle")) { RecordListView(query: RecordQuery(table: "customers", recycled: true), title: "回收站", allowsCreate: false) }
                NavigationLink(store.t("settings.history")) { RecordListView(query: RecordQuery(table: "operation_events"), allowsCreate: false) }
                NavigationLink(store.t("settings.storage")) { InfoView(title: "数据存储与删除", text: "资料保存在本机应用沙盒。卸载应用可能删除本机资料，请先导出完整JSON备份。客户移入回收站会从正常列表、统计与提醒中隐藏，关联历史仍保留；可从回收站恢复。") }
                NavigationLink(store.t("settings.permissions")) { InfoView(title: "权限说明", text: "通知权限仅在主动开启提醒时申请。导入、导出由系统文件选择器处理。拨号前再次确认。本应用不自动访问通讯录，也不自动上传客户资料。") }
            }
            Section(store.t("settings.supportAbout")) {
                NavigationLink(store.t("settings.about")) { InfoView(title: "ClCrm", text: "离线客户档案与业务跟进\n版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "3.0.0")（\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1")）") }
                NavigationLink(store.t("settings.supportScope")) { InfoView(title: "功能边界", text: "本地客户档案、业务跟进、商机及统计。iCloud Drive 是手动文件备份入口，不代表自动同步或上传完成。附件、安全锁、真实支付、评分地址和备份加密仍未开放。") }
                NavigationLink(store.t("settings.licenses")) { InfoView(title: "资源与许可", text: "应用采用 Apple SwiftUI、SQLite、GRDB 7.12.1（MIT）、Foundation 与 UserNotifications。\n\n地区数据：Google LLC，2026-10-30。\n许可：Creative Commons Attribution 4.0 International（CC-BY-4.0）\nhttps://creativecommons.org/licenses/by/4.0/\n来源：https://chromium-i18n.appspot.com/ssl-address\n沿用原项目整理的地址元数据及澳门地理分组。该资料不等同于完整行政区划或街道地址名册。") }
                NavigationLink(store.t("settings.privacyTerms")) { InfoView(title: "隐私与条款", text: "客户资料保存在本机。导出的JSON与Excel文件未加密，分享前请核对接收人。应用不提供真实支付或在线授权服务。正式发布的政策、联系方式与服务条款仍需维护者提供。") }
            }
        }.navigationTitle(store.t("nav.settings"))
        .onAppear { scale = Double(store.preferences["font_scale"] ?? "1") ?? 1; systemFont = store.preferences["font_system"] != "false" }
    }
    private var fontForm: some View {
        Form {
            Toggle("跟随系统字号", isOn: $systemFont)
            if !systemFont { Slider(value: $scale, in: 0.85...2.4, step: 0.05); Text(String(format: "%.2f ×", scale)) }
            Section("预览") { Text("客户档案与下一次跟进").font(.system(size: 17 * scale)); Text("记录客户反馈和下一步安排。").font(.system(size: 15 * scale)) }
            Button("保存字号") { Task { await store.perform { try await store.database.fontPreference(system: systemFont, scale: scale) } } }
            Button("恢复默认（跟随系统）") { systemFont = true; scale = 1; Task { await store.perform { try await store.database.fontPreference(system: true, scale: 1) } } }
        }.navigationTitle(store.t("settings.fontSize"))
    }
}

extension CRMDatabase {
    func fontPreference(system: Bool, scale: Double) throws {
        guard scale.isFinite, (0.85...2.4).contains(scale) else { throw CRMError("字号设置无效") }
        try db().transaction { try preference("font_system", value: system ? "true" : "false"); try preference("font_scale", value: String(scale)) }
    }
}

struct NotificationSettingsView: View {
    @EnvironmentObject var store: CRMStore
    @State private var busy = false
    @State private var status = ""
    func toggle(_ key: String, defaultOn: Bool) -> Binding<Bool> {
        Binding(get: { store.preferences[key].map { $0 == "true" } ?? defaultOn }, set: { value in Task {
            busy = true
            await store.perform {
                if key == "reminder_enabled" && value { try await store.notifications.requestPermission() }
                try await store.database.preference(key, value: value ? "true" : "false")
            }; status = store.notifications.status; busy = false
        } })
    }
    var body: some View {
        Form {
            Toggle("开启跟进提醒", isOn: toggle("reminder_enabled", defaultOn: false))
            Toggle("隐藏通知中的客户与事项", isOn: toggle("notice_private", defaultOn: true))
            Toggle("提前一个本地日历日提醒", isOn: toggle("reminder_advance_day", defaultOn: true))
            Text(status).font(.footnote).foregroundColor(.secondary)
            Text("最多安排60条未来提醒。启动、回到前台和资料变化时重新协调；没有后台无限续排。")
            Button("打开系统通知设置") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
        }.disabled(busy).navigationTitle("跟进提醒").task { await store.reconcile(); status = store.notifications.status }
    }
}

struct InfoView: View {
    let title: String
    let text: String
    var body: some View { ScrollView { Text(text).frame(maxWidth: .infinity, alignment: .leading).padding().textSelection(.enabled) }.navigationTitle(title) }
}

struct CountryRegionBrowser: View {
    var body: some View { List(CRMValue.countries, id: \.self) { code in NavigationLink(Locale(identifier: "zh-Hans").localizedString(forRegionCode: code) ?? code) { RegionPicker(country: code, parent: nil) { _ in } } }.navigationTitle("地区资料") }
}

struct CategoryManagementView: View {
    @EnvironmentObject var store: CRMStore
    let product: Bool
    @State private var rows: [Record] = []
    @State private var epoch = -1
    @State private var editor: RecordDestination?
    var table: String { product ? "product_categories" : "categories" }
    var body: some View {
        List { ForEach(rows) { row in NavigationLink(row.title + (row.int("enabled") == 0 ? "（停用）" : "")) { RecordDetailView(table: table, id: row.id) } }.onMove { source, target in
            rows.move(fromOffsets: source, toOffset: target)
            let ordered = rows
            Task { await store.perform { try await store.database.reorderCategories(ordered, product: product, expectedEpoch: epoch) }; await load() }
        } }.navigationTitle(product ? "商品分类" : "业务类别").toolbar { ToolbarItemGroup(placement: .navigationBarTrailing) { EditButton(); Button { editor = RecordDestination(table: table, original: nil) } label: { Image(systemName: "plus") } } }
        .sheet(item: $editor) { item in NavigationView { RecordEditor(table: item.table, original: nil) } }
        .task { await load() }.onChange(of: store.change) { _ in Task { await load() } }
    }
    @MainActor private func load() async { do { rows = try await store.database.records("SELECT * FROM \(table) ORDER BY sort_order,name,id"); epoch = await store.database.generation() } catch { store.error = error.localizedDescription } }
}

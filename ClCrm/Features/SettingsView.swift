import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject var store: CRMStore
    @Environment(\.familySystemTextSize) private var systemTextSize

    private func ui(_ key: String) -> String {
        let localized = store.t("family.ui." + key)
        return localized == "family.ui." + key ? key : localized
    }

    private var themeSelection: Binding<FamilyAppearance> {
        Binding(get: { FamilyAppearance(rawValue: store.preferences["theme"] ?? "") ?? .system },
                set: { value in Task { await store.set("theme", value.rawValue) } })
    }

    private var languageSelection: Binding<String> {
        Binding(get: { store.preferences["ui_language"] ?? "system" },
                set: { value in Task { await store.set("ui_language", value) } })
    }

    private var textSizeSelection: Binding<Int> {
        Binding(get: { store.interfaceFontStep },
                set: { store.setInterfaceFontStep($0) })
    }

    var body: some View {
        List {
            Section(ui("外观")) {
                FamilyAppearancePicker(selection: themeSelection, tr: ui)
            }
            Section {
                Picker(selection: languageSelection) {
                    Text(ui("跟随系统")).tag("system")
                    Text("简体中文").tag("zh-Hans")
                    Text("繁體中文").tag("zh-Hant")
                    Text("日本語").tag("ja")
                    Text("한국어").tag("ko")
                    Text("English").tag("en")
                } label: {
                    Label(ui("语言"), systemImage: "globe")
                }
                .pickerStyle(.menu)
            }
            Section {
                NavigationLink {
                    FamilyTextSizePage(saved: textSizeSelection, systemSize: systemTextSize, tr: ui)
                } label: {
                    if #available(iOS 16, *) {
                        LabeledContent {
                            Text(ui(FamilyTextSize.label(textSizeSelection.wrappedValue))).foregroundStyle(.secondary)
                        } label: {
                            Label(ui("文字大小"), systemImage: "textformat.size")
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(ui("文字大小"), systemImage: "textformat.size")
                            Text(ui(FamilyTextSize.label(textSizeSelection.wrappedValue))).foregroundStyle(.secondary)
                        }
                    }
                }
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
        }
        .navigationTitle(store.t("nav.settings"))
        .navigationBarTitleDisplayMode(.inline)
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

enum FamilyAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: Self { self }
    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }
    var previewAssetName: String {
        switch self {
        case .system: "AppearanceSystemGlass"
        case .light: "AppearanceLightGlass"
        case .dark: "AppearanceDarkGlass"
        }
    }
}

private struct FamilyAppearancePicker: View {
    @Binding var selection: FamilyAppearance
    let tr: (String) -> String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize { VStack(spacing: 10) { cards } }
            else { HStack(alignment: .top, spacing: 10) { cards } }
        }
        .padding(.vertical, 4)
    }

    private var cards: some View {
        ForEach(FamilyAppearance.allCases) { option in
            Button {
                selection = option
            } label: {
                VStack(alignment: .center, spacing: 10) {
                    FamilyAppearancePreview(appearance: option)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.horizontal, -8)
                        .padding(.top, -8)

                    Text(tr(option.title))
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, alignment: .center)

                    Image(systemName: selection == option ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(
                            selection == option
                                ? Color(uiColor: .systemBlue)
                                : Color(uiColor: .secondaryLabel)
                        )
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(8)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                .overlay {
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(
                            selection == option ? Color(uiColor: .systemBlue) : Color(uiColor: .separator),
                            lineWidth: selection == option ? 2 : 1
                        )
                }
                .contentShape(RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selection == option ? .isSelected : [])
        }
    }
}

private struct FamilyAppearancePreview: View {
    let appearance: FamilyAppearance

    var body: some View {
        Image(appearance.previewAssetName)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity, alignment: .center)
            .accessibilityHidden(true)
    }
}

enum FamilyTextSize {
    struct Option {
        let storageValue: Int
        let size: DynamicTypeSize
        let label: String
    }

    static let system = -1
    static let standardIndex = 3
    static let firstAccessibilityIndex = 7
    static let options: [Option] = [
        Option(storageValue: 7, size: .xSmall, label: "最小"),
        Option(storageValue: 0, size: .small, label: "较小"),
        Option(storageValue: 1, size: .medium, label: "小"),
        Option(storageValue: 2, size: .large, label: "标准"),
        Option(storageValue: 3, size: .xLarge, label: "较大"),
        Option(storageValue: 4, size: .xxLarge, label: "大"),
        Option(storageValue: 5, size: .xxxLarge, label: "特大"),
        Option(storageValue: 6, size: .accessibility1, label: "辅助功能 1"),
        Option(storageValue: 8, size: .accessibility2, label: "辅助功能 2"),
        Option(storageValue: 9, size: .accessibility3, label: "辅助功能 3"),
        Option(storageValue: 10, size: .accessibility4, label: "辅助功能 4"),
        Option(storageValue: 11, size: .accessibility5, label: "辅助功能 5")
    ]

    static func valid(_ storageValue: Int) -> Bool {
        storageValue == system || size(storageValue) != nil
    }

    static func size(_ storageValue: Int) -> DynamicTypeSize? {
        options.first(where: { $0.storageValue == storageValue })?.size
    }

    static func label(_ storageValue: Int) -> String {
        options.first(where: { $0.storageValue == storageValue })?.label ?? "跟随系统"
    }

    static func index(for size: DynamicTypeSize) -> Int {
        options.firstIndex(where: { $0.size == size }) ?? standardIndex
    }

    static func index(forStorageValue storageValue: Int) -> Int {
        options.firstIndex(where: { $0.storageValue == storageValue }) ?? standardIndex
    }

    static func storageValue(at index: Int) -> Int {
        options.indices.contains(index) ? options[index].storageValue : options[standardIndex].storageValue
    }
}

private struct FamilyTextSizePage: View {
    @Binding var saved: Int
    @AppStorage("family.interfaceFontAccessibilitySizes") private var allowsAccessibilitySizes = false
    @AppStorage("family.interfaceFontLastManualValue") private var lastManualValue = -1
    let systemSize: DynamicTypeSize
    let tr: (String) -> String

    private var followsSystem: Binding<Bool> {
        Binding(
            get: { saved == FamilyTextSize.system },
            set: { followsSystem in
                if followsSystem {
                    if FamilyTextSize.size(saved) != nil { lastManualValue = saved }
                    saved = FamilyTextSize.system
                } else {
                    let index = FamilyTextSize.index(for: systemSize)
                    saved = FamilyTextSize.size(lastManualValue) != nil
                        ? lastManualValue : FamilyTextSize.storageValue(at: index)
                }
            }
        )
    }

    private var accessibilitySizes: Binding<Bool> {
        Binding(
            get: { accessibilityRangeEnabled },
            set: { enabled in
                allowsAccessibilitySizes = enabled
                if !enabled,
                   saved != FamilyTextSize.system,
                   currentIndex >= FamilyTextSize.firstAccessibilityIndex {
                    saved = FamilyTextSize.storageValue(at: FamilyTextSize.firstAccessibilityIndex - 1)
                }
            }
        )
    }

    private var currentIndex: Int {
        guard saved != FamilyTextSize.system else { return FamilyTextSize.index(for: systemSize) }
        return FamilyTextSize.index(forStorageValue: saved)
    }

    private var accessibilityRangeEnabled: Bool {
        if followsSystem.wrappedValue { return systemSize.isAccessibilitySize }
        return allowsAccessibilitySizes || currentIndex >= FamilyTextSize.firstAccessibilityIndex
    }

    private var maximumIndex: Int {
        accessibilityRangeEnabled ? FamilyTextSize.options.count - 1 : FamilyTextSize.firstAccessibilityIndex - 1
    }

    private var sliderValue: Binding<Double> {
        Binding(
            get: { Double(min(currentIndex, maximumIndex)) },
            set: { value in
                let index = Int(value.rounded())
                if followsSystem.wrappedValue { allowsAccessibilitySizes = accessibilityRangeEnabled }
                if index >= FamilyTextSize.firstAccessibilityIndex {
                    allowsAccessibilitySizes = true
                }
                saved = FamilyTextSize.storageValue(at: index)
            }
        )
    }

    var body: some View {
        Form {
            Section {
                Toggle(tr("跟随系统"), isOn: followsSystem)
                if followsSystem.wrappedValue {
                    HStack {
                        Text(tr("文字大小"))
                        Spacer()
                        Text(tr(FamilyTextSize.options[currentIndex].label)).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } footer: {
                if followsSystem.wrappedValue { Text(tr("使用系统设置的文字大小")) }
            }

            Section(tr("预览")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("客户跟进示例"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tint)
                    Text(tr("客户档案")).font(.headline)
                    Text(tr("已记录客户对报价的反馈。")).font(.body)
                    Divider().padding(.vertical, 4)
                    Text(tr("下次跟进"))
                        .font(.headline)
                        .foregroundStyle(.tint)
                    Text(tr("星期五联系客户确认交付日期。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            Section {
                HStack(spacing: 12) {
                    Image(systemName: "textformat.size.smaller")
                        .accessibilityHidden(true)
                    Slider(
                        value: sliderValue,
                        in: 0...Double(maximumIndex),
                        step: 1
                    )
                    .accessibilityLabel(Text(tr("文字大小")))
                    .accessibilityValue(Text(tr(FamilyTextSize.options[currentIndex].label)))
                    Image(systemName: "textformat.size.larger")
                        .accessibilityHidden(true)
                }

                Toggle(tr("更大的辅助功能字体"), isOn: accessibilitySizes)
                    .disabled(followsSystem.wrappedValue)
            }
        }
        .navigationTitle(tr("文字大小"))
        .navigationBarTitleDisplayMode(.inline)
    }
}


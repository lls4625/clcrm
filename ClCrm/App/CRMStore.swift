import SwiftUI

@MainActor final class CRMStore: ObservableObject {
    let database = CRMDatabase()
    let notifications = NotificationService()
    @Published var ready = false
    @Published var opening = false
    @Published var error: String?
    @Published var change = 0
    @Published var preferences: [String: String] = [:]
    @Published var notificationTask: String?
    var language: String {
        if let selected = preferences["ui_language"], CRMValue.languages.contains(selected) { return selected }
        for code in Locale.preferredLanguages {
            if code.hasPrefix("zh") { return code.contains("Hant") || code.contains("TW") || code.contains("HK") || code.contains("MO") ? "zh-Hant" : "zh-Hans" }
            for language in ["en", "ja", "ko"] where code.hasPrefix(language) { return language }
        }; return "zh-Hans"
    }
    var theme: ColorScheme? { preferences["theme"] == "dark" ? .dark : preferences["theme"] == "light" ? .light : nil }
    @Published private var pendingInterfaceFontStep: Int?
    private var fontWriteTask: Task<Void, Never>?

    var interfaceFontStep: Int {
        if let pendingInterfaceFontStep { return pendingInterfaceFontStep }
        if let value = Int(preferences["interface_font_step"] ?? ""), FamilyTextSize.valid(value) { return value }
        guard preferences["font_system"] == "false" else { return FamilyTextSize.system }
        let scale = Double(preferences["font_scale"] ?? "1") ?? 1
        switch scale {
        case ..<0.95: return 0
        case ..<1.1: return 2
        case ..<1.25: return 3
        case ..<1.5: return 5
        case ..<1.9: return 6
        default: return 9
        }
    }

    func setInterfaceFontStep(_ value: Int) {
        guard FamilyTextSize.valid(value) else { return }
        pendingInterfaceFontStep = value
        let previous = fontWriteTask
        fontWriteTask = Task { [weak self] in
            await previous?.value
            guard let self, self.pendingInterfaceFontStep == value else { return }
            do {
                try await self.database.preference("interface_font_step", value: String(value))
                let saved = try await self.database.preferences()
                self.preferences = saved
            } catch { self.error = error.localizedDescription }
            if self.pendingInterfaceFontStep == value { self.pendingInterfaceFontStep = nil }
        }
    }

    func t(_ key: String) -> String {
        guard let path = Bundle.main.path(forResource: language, ofType: "lproj"), let bundle = Bundle(path: path) else { return key }
        return bundle.localizedString(forKey: key, value: DisplayText.fallback[key] ?? key, table: nil)
    }
    func start() async {
        guard !opening else { return }; opening = true; defer { opening = false }
        do {
            try await database.open(); preferences = try await database.preferences(); ready = true
            notifications.onOpen = { [weak self] id in self?.notificationTask = id }
            if let id = notifications.takePending() { notificationTask = id }
            await reconcile()
        } catch { self.error = error.localizedDescription }
    }
    @discardableResult func perform(_ action: () async throws -> Void) async -> Bool {
        do { try await action(); preferences = try await database.preferences(); change += 1; await reconcile(); return true }
        catch { self.error = error.localizedDescription; return false }
    }
    func refresh() async { guard ready else { return }; preferences = (try? await database.preferences()) ?? preferences; change += 1; await reconcile() }
    func reconcile() async { await notifications.reconcile(database: database, preferences: preferences, title: t("reminder.privateTitle"), body: t("reminder.privateBody")) }
    func set(_ key: String, _ value: String) async { await perform { try await database.preference(key, value: value) } }
}

enum DisplayText {
    static let fallback = ["nav.workbench": "工作台", "nav.customers": "客户", "nav.opportunities": "商机", "nav.statistics": "统计", "nav.settings": "设置", "reminder.privateTitle": "跟进提醒", "reminder.privateBody": "有一项客户跟进待处理"]
    static let tables = ["customers": "客户", "contacts": "联系人", "products": "商品", "purchases": "购买记录", "tasks": "跟进计划", "interactions": "实际联系", "opportunities": "商机", "categories": "业务类别", "product_categories": "商品分类", "custom_field_definitions": "自定义字段", "regions": "地区资料", "operation_events": "操作记录", "customer_segments": "保存的分群", "customer_aliases": "曾用名", "customer_address_history": "地址历史", "task_changes": "改期历史", "purchase_expiry_plans": "到期计划", "purchase_renewals": "续期记录"]
    static let values = ["pending": "待处理", "confirmed": "已成交", "completed": "已完成", "canceled": "已取消", "new": "需求确认", "proposal": "方案报价", "negotiation": "商务洽谈", "won": "赢单", "lost": "流失 / 输单", "unclassified": "未分层", "lead": "潜在客户", "active": "合作客户", "dormant": "休眠客户", "unspecified": "类型未确认", "organization": "公司 / 机构", "individual": "个人客户", "physical": "实物商品", "software": "软件", "service": "服务", "normal": "正常使用", "needs_guidance": "需要指导", "blocked": "使用受阻", "not_using": "暂未使用", "term": "期限授权", "permanent": "永久授权", "license": "授权", "maintenance": "维保", "all": "全部客户", "never": "从未联系", "stale": "长期未联系", "unplanned": "未安排跟进", "overdue": "跟进逾期", "open_deal": "有在途商机"]
    static let extraFields = ["software_version": "软件版本", "modules": "模块", "license_quantity": "授权数量", "license_no": "授权编号", "hardware_lock_no": "硬件锁号", "license_status": "授权状态", "license_feedback": "授权反馈", "license_kind": "授权类型", "license_expires_on": "授权到期日", "maintenance_expires_on": "维保到期日", "usage_state": "软件使用情况", "usage_feedback": "软件使用反馈", "usage_checked_on": "最近了解日期", "style_no": "款号", "color": "颜色", "size": "尺码", "delivery_on": "交付日期", "service_scope": "服务范围", "service_start_on": "服务开始日", "service_end_on": "服务结束日", "agreed_times": "约定次数", "agreed_hours": "约定工时", "tags": "客户标签（逗号分隔）", "amount_text": "金额原文", "followup_days": "跟进周期天数", "enabled": "启用", "sort_order": "排序", "reason": "原因"]
    static let catalog = try? ExchangeCatalog()
    static func field(_ key: String, table: String, language: String = "zh-Hans") -> String {
        if let label = catalog?.columns[table]?.first(where: { $0[0] == key })?[1] { return catalog?.label(label, language: language) ?? label }
        return extraFields[key] ?? key
    }
}

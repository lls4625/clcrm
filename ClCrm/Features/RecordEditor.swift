import SwiftUI

struct RecordEditor: View {
    let table: String
    let original: Record?
    var customer = ""
    var body: some View {
        if table == "tasks" || table == "interactions" { FollowupEditor(mode: table == "tasks" ? "create" : "interaction", original: original, customer: customer) }
        else { MasterEditor(table: table, original: original, customer: customer) }
    }
}

struct MasterEditor: View {
    @EnvironmentObject var store: CRMStore
    @Environment(\.dismiss) var dismiss
    let table: String
    let original: Record?
    var customer: String
    @State private var fields: [String: String] = [:]
    @State private var categories: [Record] = []
    @State private var selectedCategories = Set<String>()
    @State private var definitions: [Record] = []
    @State private var customText: [String: String] = [:]
    @State private var customPresent = Set<String>()
    @State private var customBooleans: [String: Bool] = [:]
    @State private var originalCustom = "{}"
    @State private var detailText: [String: String] = [:]
    @State private var detailTouched = Set<String>()
    @State private var detailLocked = Set<String>()
    @State private var definitionLabels: [String: String] = [:]
    @State private var epoch = -1
    @State private var loaded = false
    @State private var saving = false
    @State private var allowDuplicate = false
    @State private var refreshProduct = false
    @State private var addressDrafts: [String: [String: String]] = [:]
    private var entity: String? { ["customers": "customer", "contacts": "contact", "products": "product"][table] }
    func binding(_ key: String) -> Binding<String> { Binding(get: { fields[key] ?? "" }, set: { fields[key] = $0 }) }
    func toggle(_ key: String) -> Binding<Bool> { Binding(get: { fields[key] == "1" }, set: { fields[key] = $0 ? "1" : "0" }) }
    func label(_ key: String) -> String { DisplayText.field(key, table: table, language: store.language) }
    @ViewBuilder func text(_ key: String, multiline: Bool = false) -> some View {
        if multiline { VStack(alignment: .leading) { Text(label(key)).font(.caption).foregroundColor(.secondary); TextEditor(text: binding(key)).frame(minHeight: 70) } }
        else { TextField(label(key), text: binding(key)).textInputAutocapitalization(.never) }
    }
    @ViewBuilder func reference(_ key: String, target: String, parent: String = "", required: Bool = false) -> some View {
        ReferenceField(label: label(key), table: target, customer: parent, allowNone: !required, selected: binding(key))
    }
    var body: some View {
        Form {
            if !loaded { ProgressView("读取资料") }
            else {
                if ["contacts", "purchases", "opportunities"].contains(table) {
                    Section("所属客户") {
                        if original == nil && customer.isEmpty { reference("customer_id", target: "customers", required: true) }
                        else { Text(fields["customer_name"] ?? "客户").foregroundColor(.secondary) }
                    }
                }
                entityForm
                if !definitions.isEmpty { customForm }
                if table == "customers" || table == "contacts" { Toggle(table == "customers" ? "已核对同名客户，允许独立建档" : "已核对重复电话，允许保存", isOn: $allowDuplicate) }
                Button("保存") { Task { await save() } }.disabled(saving)
            }
        }.navigationTitle((original == nil ? "新增" : "编辑") + (DisplayText.tables[table] ?? "资料"))
        .toolbar { ToolbarItem(placement: .navigationBarLeading) { Button("取消") { dismiss() }.disabled(saving) }; ToolbarItem(placement: .navigationBarTrailing) { if saving { ProgressView() } } }
        .interactiveDismissDisabled(saving)
        .task { await load() }
        .onChange(of: fields["product_id"]) { value in
            guard loaded, let value, !value.isEmpty, value != original?.text("product_id") else { return }
            Task { do {
                if let product = try await store.database.record("products", id: value) {
                    guard fields["product_id"] == value else { return }
                    fields["item_name"] = product.text("name"); fields["specification"] = product.text("specification"); fields["unit"] = product.text("unit")
                    if !product.text("business_category_id").isEmpty { fields["category_id"] = product.text("business_category_id") }
                }
            } catch { store.error = error.localizedDescription } }
        }
    }
    @ViewBuilder private var entityForm: some View {
        switch table {
        case "customers": customerForm
        case "contacts": contactForm
        case "products": productForm
        case "purchases": purchaseForm
        case "opportunities": opportunityForm
        case "categories", "product_categories":
            Section("类别资料") {
                text("name")
                if table == "product_categories" { reference("parent_id", target: "product_categories") }
                Toggle("启用", isOn: toggle("enabled")); text("sort_order")
            }
        case "custom_field_definitions": definitionForm
        default: EmptyView()
        }
    }
    private var customerForm: some View {
        Group {
            Section("基本资料") {
                text("name"); text("short_name")
                ChoiceField(label: "客户类型", value: binding("party_type"), options: ["unspecified", "organization", "individual"])
                text("source"); text("note", multiline: true)
            }
            Section("所在地") {
                NavigationLink("国家/地区：\(fields["country_code"] ?? "未选择")") {
                    CountryPicker(current: fields["country_code"] ?? "") { code in
                        let old = fields["country_code"] ?? ""; let keys = ["region_id", "province", "city", "district", "address", "postal_code"]
                        addressDrafts[old] = Dictionary(uniqueKeysWithValues: keys.map { ($0, fields[$0] ?? "") })
                        fields["country_code"] = code
                        for key in keys { fields[key] = addressDrafts[code]?[key] ?? "" }
                    }
                }
                if !(fields["country_code"] ?? "").isEmpty {
                    NavigationLink("选择标准地区") { RegionPicker(country: fields["country_code"]!, parent: nil) { path in
                        fields["region_id"] = path.last?.id ?? ""
                        for (i, key) in ["province", "city", "district"].enumerated() { fields[key] = i < path.count ? path[i].text("name") : "" }
                    } }
                }
                if !(fields["region_id"] ?? "").isEmpty { Button("解除标准地区关联，手工修改") { fields["region_id"] = "" } }
                Group { text("province"); text("city"); text("district") }.disabled(!(fields["region_id"] ?? "").isEmpty)
                text("address"); text("postal_code")
            }
            Section("业务类别") {
                ForEach(categories) { category in
                    Toggle(category.title + (category.int("enabled") != 1 || category.deleted ? "（停用历史）" : ""), isOn: Binding(get: { selectedCategories.contains(category.id) }, set: { value in if value { selectedCategories.insert(category.id) } else { selectedCategories.remove(category.id) } }))
                        .disabled((category.int("enabled") != 1 || category.deleted) && !selectedCategories.contains(category.id))
                }
            }
            Section("客户经营") {
                ChoiceField(label: "客户分层", value: binding("lifecycle"), options: CRMValue.lifecycle)
                text("followup_days"); text("tags")
            }
        }
    }
    private var contactForm: some View {
        Section("联系人资料") {
            text("name"); text("phone"); ChoiceField(label: "号码地区", value: binding("phone_region"), options: [""] + CRMValue.countries)
            text("extension"); text("email"); text("position"); text("wechat"); Toggle("主要联系人", isOn: toggle("is_primary")); text("note", multiline: true)
        }
    }
    private var productForm: some View {
        Section("商品资料") {
            Group {
            text("name"); text("code"); ChoiceField(label: "商品类型", value: binding("product_type"), options: ["physical", "software", "service"])
            reference("product_category_id", target: "product_categories"); reference("business_category_id", target: "categories")
            }
            Group {
            text("specification"); text("unit"); text("price_text"); ChoiceField(label: "币种", value: binding("currency_code"), options: CRMValue.currencies)
            Toggle("启用", isOn: toggle("enabled")); text("note", multiline: true)
            }
        }
    }
    private var purchaseForm: some View {
        Group {
            Section("购买资料") {
                Group {
                reference("category_id", target: "categories", required: true)
                reference("product_id", target: "products")
                reference("contact_id", target: "contacts", parent: fields["customer_id"] ?? "")
                CalendarTextField(label: "购买日期", value: binding("purchased_on"))
                text("item_name"); text("content", multiline: true); ChoiceField(label: "购买状态", value: binding("status"), options: ["pending", "confirmed"])
                }
                Group {
                text("specification"); text("quantity_text"); text("unit"); text("amount_text"); ChoiceField(label: "币种", value: binding("currency_code"), options: CRMValue.currencies)
                text("contract_no"); text("delivery_status"); text("note", multiline: true)
                if original != nil { Toggle("明确刷新关联商品编码快照", isOn: $refreshProduct) }
                }
            }
            Section("分类补充资料") {
                ForEach(detailKeys, id: \.self) { key in
                    let binding = Binding<String>(get: { detailText[key] ?? "" }, set: { detailText[key] = $0; detailTouched.insert(key) })
                    if detailLocked.contains(key) { LabeledValue(title: DisplayText.extraFields[key] ?? key, value: "非文本历史值，保留只读") }
                    else if key == "license_kind" { ChoiceField(label: "授权类型", value: binding, options: ["", "term", "permanent"]) }
                    else if key == "usage_state" { ChoiceField(label: "使用情况", value: binding, options: ["", "normal", "needs_guidance", "blocked", "not_using"]) }
                    else if key.hasSuffix("_on") { CalendarTextField(label: DisplayText.extraFields[key] ?? key, value: binding) }
                    else { TextField(DisplayText.extraFields[key] ?? key, text: binding) }
                }
            }
        }
    }
    private var detailKeys: [String] {
        switch categories.first(where: { $0.id == fields["category_id"] })?.text("kind") {
        case "software": return ["software_version", "modules", "license_quantity", "license_kind", "license_no", "hardware_lock_no", "license_status", "license_feedback", "license_expires_on", "maintenance_expires_on", "usage_state", "usage_feedback", "usage_checked_on"]
        case "clothing": return ["style_no", "color", "size", "delivery_on"]
        case "service": return ["service_scope", "service_start_on", "service_end_on", "agreed_times", "agreed_hours"]
        default: return []
        }
    }
    private var opportunityForm: some View {
        Section("商机资料") {
            text("title"); ChoiceField(label: "销售阶段", value: binding("stage"), options: CRMValue.stages)
            TextField("预计金额（最多两位小数）", text: binding("amount_text")); ChoiceField(label: "币种", value: binding("currency_code"), options: CRMValue.currencies.filter { !$0.isEmpty })
            if !["won", "lost"].contains(fields["stage"] ?? "") { text("probability") }
            CalendarTextField(label: "预计成交日期", value: binding("expected_on"))
            if fields["stage"] == "lost" { text("loss_reason", multiline: true) }; text("note", multiline: true)
        }
    }
    private var definitionForm: some View {
        Group {
            Section("字段定义") {
                ChoiceField(label: "所属资料", value: binding("entity_type"), options: ["customer", "contact", "product"]).disabled(original != nil)
                ChoiceField(label: "数据类型", value: binding("value_type"), options: ["text", "decimal", "date", "boolean"]).disabled(original != nil)
                ChoiceField(label: "默认标签语言", value: binding("default_locale"), options: CRMValue.languages)
                Toggle("启用", isOn: toggle("enabled")); text("sort_order")
            }
            Section("五语标签") { ForEach(CRMValue.languages, id: \.self) { code in TextField(code, text: Binding(get: { definitionLabels[code] ?? "" }, set: { definitionLabels[code] = $0 })) } }
        }
    }
    private var customForm: some View {
        Section("自定义资料") {
            ForEach(definitions) { field in
                let labels = (try? CRMValue.object(field.text("labels_json"))) ?? [:]
                let label = labels[store.language] as? String ?? labels[field.text("default_locale")] as? String ?? field.id
                VStack(alignment: .leading) {
                    Toggle(label, isOn: Binding(get: { customPresent.contains(field.id) }, set: { if $0 { customPresent.insert(field.id) } else { customPresent.remove(field.id) } }))
                    if customPresent.contains(field.id) {
                        if field.text("value_type") == "boolean" { Toggle("值", isOn: Binding(get: { customBooleans[field.id] ?? false }, set: { customBooleans[field.id] = $0 })) }
                        else if field.text("value_type") == "date" { CalendarTextField(label: label, value: Binding(get: { customText[field.id] ?? "" }, set: { customText[field.id] = $0 })) }
                        else { TextField(label, text: Binding(get: { customText[field.id] ?? "" }, set: { customText[field.id] = $0 })) }
                    }
                }.disabled(field.int("enabled") != 1)
            }
        }
    }
    @MainActor private func load() async {
        guard !loaded else { return }
        do {
            if let original { epoch = original.epoch } else { epoch = await store.database.generation() }
            fields = original?.values.mapValues(\.string) ?? [:]
            fields["customer_id"] = original?.text("customer_id") ?? customer
            if let parent = try await store.database.record("customers", id: fields["customer_id"] ?? "") { fields["customer_name"] = parent.title }
            let defaults = ["party_type": "unspecified", "lifecycle": "unclassified", "followup_days": "30", "is_primary": "0", "product_type": "physical", "enabled": "1", "sort_order": "0", "purchased_on": CRMTime.day(), "status": "pending", "stage": "new", "probability": "20", "entity_type": "customer", "value_type": "text", "default_locale": "zh-Hans"]
            for (key, value) in defaults where fields[key] == nil { fields[key] = value }
            if table == "opportunities", let original { fields["amount_text"] = NSDecimalNumber(decimal: Decimal(original.int("amount_minor")) / 100).stringValue }
            categories = try await store.database.records("SELECT * FROM categories ORDER BY sort_order,created_at,id")
            if table == "customers", let original {
                let metadata = try await store.database.relatedMetadata(original.id); selectedCategories = metadata.0; fields["tags"] = metadata.1.joined(separator: ", ")
            }
            if let entity {
                definitions = try await store.database.customDefinitions(entity); originalCustom = original?.text("custom_values_json") ?? "{}"
                let values = try CRMValue.flatObject(originalCustom)
                for (key, value) in values { customPresent.insert(key); if let s = value as? String { customText[key] = s } else if let b = value as? Bool { customBooleans[key] = b } }
            }
            if table == "purchases" {
                for (key, value) in try CRMValue.object(original?.text("details_json") ?? "{}") {
                    if let s = value as? String { detailText[key] = s } else if !(value is NSNull) { detailLocked.insert(key) }
                }
            }
            if table == "custom_field_definitions", let original { definitionLabels = (try CRMValue.object(original.text("labels_json"))).compactMapValues { $0 as? String } }
            try await store.database.requireEpoch(epoch); loaded = true
        } catch { store.error = error.localizedDescription }
    }
    @MainActor private func save() async {
        guard !saving else { return }; saving = true; defer { saving = false }
        do {
            let allowed: [String: [String]] = [
                "customers": ["name", "short_name", "source", "note", "country_code", "region_id", "province", "city", "district", "address", "postal_code", "party_type", "lifecycle", "followup_days"],
                "contacts": ["name", "phone", "position", "wechat", "email", "note", "phone_region", "extension", "is_primary"],
                "products": ["name", "code", "product_type", "product_category_id", "business_category_id", "specification", "unit", "price_text", "currency_code", "note", "enabled"],
                "purchases": ["category_id", "product_id", "contact_id", "purchased_on", "item_name", "content", "status", "specification", "quantity_text", "unit", "amount_text", "currency_code", "contract_no", "delivery_status", "note"],
                "opportunities": ["title", "stage", "amount_text", "currency_code", "probability", "expected_on", "loss_reason", "note"],
                "categories": ["name", "enabled", "sort_order"], "product_categories": ["name", "enabled", "sort_order", "parent_id"],
                "custom_field_definitions": ["entity_type", "value_type", "default_locale", "enabled", "sort_order"]]
            var input: Row = [:]
            for key in allowed[table] ?? [] {
                let value = fields[key] ?? ""
                if ["followup_days", "is_primary", "enabled", "sort_order", "probability"].contains(key) {
                    if key == "probability" && ["won", "lost"].contains(fields["stage"] ?? "") { input[key] = .integer(0) }
                    else { guard let number = Int64(value) else { throw CRMError("\(label(key))须为整数") }; input[key] = .integer(number) }
                } else { input[key] = key.hasSuffix("_id") && value.isEmpty ? .null : .text(value) }
            }
            var custom: CustomEdit?
            if entity != nil {
                var values: [String: Any] = [:]
                for field in definitions where customPresent.contains(field.id) {
                    values[field.id] = field.text("value_type") == "boolean" ? (customBooleans[field.id] ?? false) as Any : (customText[field.id] ?? "") as Any
                }; custom = CustomEdit(definitions: definitions, json: try CRMValue.json(values))
            }
            let patch = Dictionary(uniqueKeysWithValues: detailTouched.map { ($0, detailText[$0] ?? "") })
            for key in detailTouched where key.hasSuffix("_on") { if let value = patch[key], !value.isEmpty, CRMTime.date(value) == nil { throw CRMError("补充日期无效") } }
            let mergedDetails = detailText
            if (detailTouched.contains("service_start_on") || detailTouched.contains("service_end_on")), let from = mergedDetails["service_start_on"], let to = mergedDetails["service_end_on"], !from.isEmpty, !to.isEmpty, to < from { throw CRMError("服务结束日期不能早于开始日期") }
            let details = try CRMValue.json(patch)
            if table == "custom_field_definitions" { input["labels_json"] = .text(try CRMValue.json(definitionLabels)) }
            let data = input, customInput = custom, customerID = fields["customer_id"] ?? customer
            let success = await store.perform {
                switch table {
                case "customers": _ = try await store.database.saveCustomer(data, categories: selectedCategories, tags: (fields["tags"] ?? "").replacingOccurrences(of: "，", with: ",").components(separatedBy: ","), original: original, custom: customInput, expectedEpoch: epoch, allowDuplicate: allowDuplicate)
                case "contacts": try await store.database.saveContact(data, customer: customerID, original: original, custom: customInput, expectedEpoch: epoch, allowDuplicate: allowDuplicate)
                case "products": try await store.database.saveProduct(data, original: original, custom: customInput, expectedEpoch: epoch)
                case "purchases": try await store.database.savePurchase(data, detailsPatch: details, customer: customerID, original: original, expectedEpoch: epoch, refreshProduct: refreshProduct)
                case "opportunities": try await store.database.saveOpportunity(data, customer: customerID, original: original, expectedEpoch: epoch)
                case "categories", "product_categories": try await store.database.saveCategory(data, product: table == "product_categories", original: original, expectedEpoch: epoch)
                case "custom_field_definitions": try await store.database.saveDefinition(data, original: original, expectedEpoch: epoch)
                default: throw CRMError("资料编辑入口无效")
                }
            }; if success { dismiss() }
        } catch { store.error = error.localizedDescription }
    }
}

struct CalendarTextField: View {
    let label: String
    @Binding var value: String
    @State private var showing = false
    @State private var date = Date()
    var body: some View {
        HStack { TextField(label + " YYYY-MM-DD", text: $value).textInputAutocapitalization(.never); Button { date = CRMTime.date(value).map { d in
            let c = CRMTime.calendar.dateComponents([.year, .month, .day], from: d); return Calendar.current.date(from: c) ?? Date()
        } ?? Date(); showing = true } label: { Image(systemName: "calendar") }.buttonStyle(.borderless) }
        .sheet(isPresented: $showing) { NavigationView { Form { DatePicker(label, selection: $date, displayedComponents: .date).datePickerStyle(.graphical) }.navigationTitle(label).toolbar { ToolbarItem(placement: .navigationBarLeading) { Button("取消") { showing = false } }; ToolbarItem(placement: .navigationBarTrailing) { Button("选择") { value = CRMTime.day(date); showing = false } } } } }
    }
}

struct CountryPicker: View {
    @Environment(\.dismiss) var dismiss
    let current: String
    let choose: (String) -> Void
    @State private var proposed: String?
    var body: some View {
        List(CRMValue.countries, id: \.self) { code in Button(Locale(identifier: "zh-Hans").localizedString(forRegionCode: code) ?? code) {
            if current.isEmpty || code == current { choose(code); dismiss() } else { proposed = code }
        } }.navigationTitle("国家/地区")
        .confirmationDialog("切换国家后，当前地址会留在草稿中；保存时记录原地址历史。", isPresented: Binding(get: { proposed != nil }, set: { if !$0 { proposed = nil } }), titleVisibility: .visible) {
            Button("确认切换") { if let code = proposed { choose(code); dismiss() } }; Button("取消", role: .cancel) { proposed = nil }
        }
    }
}

struct RegionPicker: View {
    @EnvironmentObject var store: CRMStore
    let country: String
    let parent: String?
    let choose: ([Record]) -> Void
    @State private var rows: [Record] = []
    @State private var search = ""
    @State private var selected = false
    var body: some View {
        List {
            if let parent { Button("使用当前地区") { Task { await pick(parent) } } }
            if selected { Text("已选择，可返回继续填写地址").foregroundColor(.secondary) }
            ForEach(rows) { row in
                HStack {
                    Button { Task { await pick(row.id) } } label: { VStack(alignment: .leading) { Text(row.title); if !row.text("latin_name").isEmpty { Text(row.text("latin_name")).font(.caption).foregroundColor(.secondary) } } }
                    Spacer(); NavigationLink { RegionPicker(country: country, parent: row.id, choose: choose) } label: { Text("下级") }.fixedSize()
                }
            }
        }.navigationTitle("地区资料").searchable(text: $search).task { await load() }.onChange(of: search) { _ in Task { await load() } }
    }
    @MainActor private func pick(_ id: String) async { do { choose(try await store.database.regionPath(id)); selected = true } catch { store.error = error.localizedDescription } }
    @MainActor private func load() async {
        do {
            if search.isEmpty { rows = try await store.database.records("SELECT * FROM regions WHERE country_code=? AND parent_id IS ? ORDER BY name,id", [.text(country), parent.map(Cell.text) ?? .null]) }
            else { rows = try await store.database.records("SELECT * FROM regions WHERE country_code=? AND (instr(name,?)>0 OR instr(lower(latin_name),lower(?))>0) ORDER BY name,id", [.text(country), .text(search), .text(search)]) }
        } catch { store.error = error.localizedDescription }
    }
}

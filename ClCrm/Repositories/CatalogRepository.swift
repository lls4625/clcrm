import Foundation

extension CRMDatabase {
    func saveCategory(_ fields: Row, product: Bool, original: Record?, expectedEpoch: Int) throws {
        try requireEpoch(expectedEpoch)
        let table = product ? "product_categories" : "categories"
        let name = CRMValue.trim(fields.text("name")); guard !name.isEmpty else { throw CRMError("请填写类别名称") }
        try db().transaction {
            let old = try original.map { try current(table, $0, allowDeleted: true) }
            var values: Row = ["name": .text(name), "enabled": .integer(fields.int("enabled") == 1 ? 1 : 0), "sort_order": fields["sort_order"] ?? .integer(0)]
            if product {
                let parent = fields["parent_id"] ?? .null
                try reference(table, parent, previous: old?["parent_id"] ?? .null)
                var ancestor = parent.string, visited = Set<String>()
                while !ancestor.isEmpty {
                    guard ancestor != original?.id, visited.insert(ancestor).inserted, visited.count <= 100 else { throw CRMError("商品分类不能形成循环") }
                    ancestor = try record(table, id: ancestor)?.text("parent_id") ?? ""
                }
                values["parent_id"] = parent; values["name_key"] = .text(CRMValue.nameKey(name))
            } else {
                guard try db().rows("SELECT id FROM categories WHERE name=? AND id<>?", [.text(name), .text(original?.id ?? "")]).isEmpty else { throw CRMError("已存在同名业务类别") }
                values["kind"] = old?["kind"] ?? .text("general")
            }
            let id: String
            if let original, let old, !old.isNull("deleted_at") {
                values["updated_at"] = .text(CRMTime.utc()); values["record_version"] = .integer(original.version + 1)
                try db().update(table, values, where: "id=? AND record_version=?", args: [.text(original.id), .integer(original.version)]); id = original.id
            } else { id = try persist(table, fields: values, original: original) }
            try event("category_save", id, "保存类别：\(name)")
        }; revision += 1
    }
    func reorderCategories(_ ordered: [Record], product: Bool, expectedEpoch: Int) throws {
        try requireEpoch(expectedEpoch); let table = product ? "product_categories" : "categories"
        try db().transaction {
            let all = try records("SELECT * FROM \(table)")
            guard Set(all.map(\.id)) == Set(ordered.map(\.id)), all.count == ordered.count else { throw CRMError("类别已变化，请刷新后排序") }
            for (i, row) in ordered.enumerated() {
                _ = try current(table, row, allowDeleted: true)
                try db().update(table, ["sort_order": .integer(Int64(i)), "updated_at": .text(CRMTime.utc()), "record_version": .integer(row.version + 1)], where: "id=?", args: [.text(row.id)])
            }; try event("category_reorder", nil, "调整类别顺序")
        }; revision += 1
    }
    func saveProduct(_ input: Row, original: Record?, custom: CustomEdit?, expectedEpoch: Int) throws {
        try requireEpoch(expectedEpoch)
        guard !CRMValue.trim(input.text("name")).isEmpty else { throw CRMError("请填写商品名称") }
        let currency = input.text("currency_code"), price = input.text("price_text")
        guard CRMValue.currencies.contains(currency), price.isEmpty || (!currency.isEmpty && CRMValue.matches(price, #"^\d+(\.\d+)?$"#)) else { throw CRMError("参考价格须为非负十进制原文，并选择币种") }
        guard ["physical", "software", "service"].contains(input.text("product_type")) else { throw CRMError("商品类型无效") }
        try db().transaction {
            let old = try original.map { try current("products", $0) }
            var fields = try customChanges("product", old: old, edit: custom)
            for key in ["code", "name", "product_type", "specification", "unit", "price_text", "currency_code", "note"] { fields[key] = .text(CRMValue.trim(input.text(key))) }
            fields["code_key"] = .text(CRMValue.nameKey(input.text("code")))
            fields["enabled"] = .integer(input.int("enabled") == 1 ? 1 : 0)
            for (key, table) in [("product_category_id", "product_categories"), ("business_category_id", "categories")] {
                let selected = input[key] ?? .null; try reference(table, selected, previous: old?[key] ?? .null); fields[key] = selected
            }
            let id = try persist("products", fields: fields, original: original); try event("product_save", id, "保存商品资料")
        }; revision += 1
    }
    func savePurchase(_ input: Row, detailsPatch: String, customer: String, original: Record?, expectedEpoch: Int, refreshProduct: Bool = false) throws {
        try requireEpoch(expectedEpoch)
        for key in ["purchased_on", "category_id", "item_name", "content"] { guard !CRMValue.trim(input.text(key)).isEmpty else { throw CRMError("请补全购买必填资料") } }
        guard CRMTime.date(input.text("purchased_on")) != nil, ["pending", "confirmed"].contains(input.text("status")), CRMValue.currencies.contains(input.text("currency_code")) else { throw CRMError("购买日期、状态或币种无效") }
        let patch = try CRMValue.object(detailsPatch)
        try db().transaction {
            try customerExists(customer); let old = try original.map { try current("purchases", $0) }
            guard old == nil || old?.text("customer_id") == customer else { throw CRMError("购买所属客户不能改变") }
            try contactExists(input["contact_id"] ?? .null, customer: customer)
            try reference("categories", input["category_id"] ?? .null, previous: old?["category_id"] ?? .null, required: true)
            let product = input["product_id"] ?? .null
            let code: Cell
            if let old, old["product_id"] == product, !refreshProduct { code = old["product_code"] ?? .text("") }
            else {
                try reference("products", product)
                code = product == .null ? .text("") : .text(try record("products", id: product.string)?.text("code") ?? "")
            }
            var details = try CRMValue.object(old?.text("details_json") ?? "{}")
            for (key, value) in patch {
                // Editors send only touched text fields; all unknown historic JSON survives.
                guard value is String else { throw CRMError("补充字段须为文本，原始资料未修改") }
                if let before = details[key], !(before is String), !(before is NSNull) { throw CRMError("补充字段含非文本历史资料，不能覆盖") }
                details[key] = value
            }
            var fields: Row = ["customer_id": .text(customer), "product_id": product, "product_code": code, "contact_id": input["contact_id"] ?? .null, "details_json": .text(try CRMValue.json(details))]
            for key in ["category_id", "purchased_on", "item_name", "content", "status", "specification", "quantity_text", "unit", "amount_text", "contract_no", "delivery_status", "note", "currency_code"] { fields[key] = input[key] ?? .text("") }
            let id = try persist("purchases", fields: fields, original: original); try event(original == nil ? "purchase_create" : "purchase_update", id, "保存购买记录，保留历史快照")
        }; revision += 1
    }
    func lifecyclePurchase(_ original: Record, kind: String, expires: String) throws -> (Row, [String: Any]) {
        let old = try current("purchases", original); try customerExists(old.text("customer_id"))
        guard let category = try record("categories", id: old.text("category_id")), category.text("kind") == "software", ["license", "maintenance"].contains(kind) else { throw CRMError("请选择软件购买及有效期限类型") }
        let details = try CRMValue.object(old.text("details_json"))
        guard kind != "license" || details["license_kind"] as? String == "term" else { throw CRMError("只有期限授权支持到期计划或授权续期") }
        guard CRMTime.date(expires) != nil, details[kind + "_expires_on"] as? String == expires else { throw CRMError("原到期日期无效或已变化") }
        return (old, details)
    }
    func expiryPlan(_ original: Record, kind: String, expires: String, title: String, planned: Date, contact: Cell) throws -> String {
        try requireEpoch(original.epoch)
        let result = try db().transaction {
            let (old, _) = try lifecyclePurchase(original, kind: kind, expires: expires)
            let existing = try db().rows("SELECT task_id FROM purchase_expiry_plans WHERE purchase_id=? AND kind=? AND expires_on=?", [.text(original.id), .text(kind), .text(expires)])
            if let link = existing.first { return link.text("task_id") }
            guard planned > Date(), !CRMValue.trim(title).isEmpty else { throw CRMError("请填写事项并明确选择未来计划时间") }
            let customer = old.text("customer_id"); try contactExists(contact, customer: customer)
            let task = try insertTask(customer: customer, contact: contact, title: title, planned: planned, source: nil)
            try db().insert("purchase_expiry_plans", ["id": .text(CRMValue.id()), "purchase_id": .text(original.id), "task_id": .text(task), "kind": .text(kind), "expires_on": .text(expires), "created_at": .text(CRMTime.utc())])
            try event("purchase_expiry_plan", original.id, "安排到期计划：\(expires)"); return task
        }; revision += 1; return result
    }
    func renewPurchase(_ original: Record, kind: String, previous: String, next: String, effective: String, note: String) throws {
        try requireEpoch(original.epoch)
        guard !CRMValue.trim(note).isEmpty, let nextDate = CRMTime.date(next), let previousDate = CRMTime.date(previous), nextDate > previousDate,
              let effectiveDate = CRMTime.date(effective), let today = CRMTime.date(CRMTime.day()), effectiveDate <= today else { throw CRMError("新到期日须晚于原日期，生效日不晚于今天，并填写续期依据") }
        try db().transaction {
            let (old, originalDetails) = try lifecyclePurchase(original, kind: kind, expires: previous)
            guard old.text("status") == "confirmed" else { throw CRMError("只有已成交购买可登记续期") }
            var details = originalDetails; details[kind + "_expires_on"] = next
            try persist("purchases", fields: ["details_json": .text(try CRMValue.json(details))], original: original)
            try db().insert("purchase_renewals", ["id": .text(CRMValue.id()), "purchase_id": .text(original.id), "kind": .text(kind), "previous_expires_on": .text(previous), "new_expires_on": .text(next), "effective_on": .text(effective), "note": .text(CRMValue.trim(note)), "created_at": .text(CRMTime.utc()), "purchase_version_before": .integer(original.version)])
            try event("purchase_renewal", original.id, "登记续期：\(previous) → \(next)")
        }; revision += 1
    }
}

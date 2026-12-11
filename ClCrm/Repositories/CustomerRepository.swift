import Foundation
import CoreFoundation

struct CustomEdit: Sendable {
    let definitions: [Record]
    let json: String
}

extension CRMDatabase {
    func customDefinitions(_ entity: String) throws -> [Record] {
        try records("SELECT * FROM custom_field_definitions WHERE entity_type=? ORDER BY sort_order,created_at,id", [.text(entity)])
    }
    func customChanges(_ entity: String, old: Row?, edit: CustomEdit?) throws -> Row {
        guard let edit else { return [:] }
        let definitions = try customDefinitions(entity)
        guard definitions == edit.definitions else { throw CRMError("自定义字段定义已变化，请重新打开编辑") }
        let values = try CRMValue.flatObject(edit.json)
        let previous = try CRMValue.flatObject(old?.text("custom_values_json") ?? "{}")
        guard values.count <= 64 else { throw CRMError("自定义字段数量超过64个") }
        guard Set(values.keys).isSubset(of: Set(definitions.map(\.id))) else { throw CRMError("存在未知自定义字段") }
        for field in definitions {
            let value = values[field.id]
            if field.int("enabled") != 1 {
                let before = try CRMValue.json(["value": previous[field.id] ?? NSNull(), "present": previous[field.id] != nil])
                let after = try CRMValue.json(["value": value ?? NSNull(), "present": value != nil])
                guard before == after else { throw CRMError("停用字段只读，不能改写或清除历史值") }
            }
            guard let value else { continue }
            switch field.text("value_type") {
            case "text": guard let s = value as? String, s.utf16.count <= 4096 else { throw CRMError("自定义文本无效") }
            case "decimal": guard let s = value as? String, CRMValue.matches(s, #"^-?[0-9]+(\.[0-9]+)?$"#), s.utf16.count <= 128 else { throw CRMError("自定义数值须为精确十进制原文，最多128字元") }
            case "date": guard let s = value as? String, CRMTime.date(s) != nil else { throw CRMError("自定义日期无效") }
            case "boolean": guard let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { throw CRMError("自定义布尔值无效") }
            default: throw CRMError("自定义字段类型无效")
            }
        }
        return ["custom_values_json": .text(try CRMValue.json(values))]
    }
    func saveDefinition(_ fields: Row, original: Record?, expectedEpoch: Int) throws {
        try requireEpoch(expectedEpoch)
        guard ["customer", "contact", "product"].contains(fields.text("entity_type")),
              ["text", "decimal", "date", "boolean"].contains(fields.text("value_type")),
              CRMValue.languages.contains(fields.text("default_locale")) else { throw CRMError("字段类型或默认语言无效") }
        let labels = try CRMValue.flatObject(fields.text("labels_json"))
        guard fields.text("labels_json").utf16.count <= 8192 else { throw CRMError("字段标签过长") }
        guard Set(labels.keys).isSubset(of: Set(CRMValue.languages)), let defaultLabel = labels[fields.text("default_locale")] as? String,
              !CRMValue.trim(defaultLabel).isEmpty, labels.values.allSatisfy({ ($0 as? String).map { $0.utf16.count <= 200 } ?? false }) else { throw CRMError("请填写有效的字段标签") }
        try db().transaction {
            if let original {
                let old = try current("custom_field_definitions", original)
                guard old["entity_type"] == fields["entity_type"], old["value_type"] == fields["value_type"] else { throw CRMError("已建字段所属实体和类型不能修改") }
            }
            let count = try db().rows("SELECT COUNT(*) n FROM custom_field_definitions WHERE entity_type=?", [fields["entity_type"]!]).first?.int("n") ?? 0
            guard original != nil || count < 64, (-1_000_000...1_000_000).contains(fields.int("sort_order")) else { throw CRMError("每类最多64个字段，排序需在有效范围内") }
            var values = fields; values.removeValue(forKey: "deleted_at")
            let id = original?.id ?? CRMValue.id()
            values["updated_at"] = .text(CRMTime.utc()); values["record_version"] = .integer((original?.version ?? 0) + 1)
            if let original {
                try db().update("custom_field_definitions", values, where: "id=? AND record_version=?", args: [.text(id), .integer(original.version)])
            } else {
                values["id"] = .text(id); values["created_at"] = .text(CRMTime.utc()); try db().insert("custom_field_definitions", values)
            }
            try event("custom_field_save", id, "保存自定义字段")
        }; revision += 1
    }
    func validateAddress(_ fields: Row) throws {
        let country = fields.text("country_code")
        guard CRMValue.countries.contains(country) else { throw CRMError("请明确选择客户所在国家/地区") }
        guard ["unspecified", "organization", "individual"].contains(fields.text("party_type")) else { throw CRMError("客户类型无效") }
        let postal = fields.text("postal_code")
        let patterns = ["CN": #"^\d{6}$"#, "SG": #"^\d{6}$"#, "JP": #"^\d{3}-?\d{4}$"#, "KR": #"^\d{5}$"#, "MX": #"^\d{5}$"#, "US": #"^\d{5}(-\d{4})?$"#, "CA": #"^[ABCEGHJ-NPRSTVXY]\d[ABCEGHJ-NPRSTV-Z] ?\d[ABCEGHJ-NPRSTV-Z]\d$"#]
        if !postal.isEmpty, let pattern = patterns[country], !CRMValue.matches(postal.uppercased(), pattern) { throw CRMError("邮编格式与所选国家/地区不符") }
        if !fields.isNull("region_id") {
            let path = try regionPath(fields.text("region_id"))
            guard let leaf = path.last, leaf.text("country_code") == country else { throw CRMError("所选标准地区不属于此国家") }
            for (i, region) in path.prefix(3).enumerated() {
                guard fields.text(["province", "city", "district"][i]) == region.text("name") else { throw CRMError("标准地区名称已变化，请重新选择；手工修改前请解除关联") }
            }
        }
    }
    func saveCustomer(_ input: Row, categories: Set<String>, tags: [String], original: Record?, custom: CustomEdit?, expectedEpoch: Int, allowDuplicate: Bool = false) throws -> String {
        try requireEpoch(expectedEpoch)
        let name = CRMValue.trim(input.text("name")); guard !name.isEmpty else { throw CRMError("客户名称不能为空") }
        try validateAddress(input)
        let result = try db().transaction {
            let old = try original.map { try current("customers", $0) }
            if !allowDuplicate, try !db().rows("SELECT id FROM customers WHERE name_key=? AND id<>? AND deleted_at IS NULL LIMIT 1", [.text(CRMValue.nameKey(name)), .text(original?.id ?? "")]).isEmpty { throw CRMError("存在同名客户，请确认后再保存") }
            var values = try customChanges("customer", old: old, edit: custom)
            for key in ["name", "province", "city", "district", "address", "short_name", "source", "note", "country_code", "postal_code", "party_type"] { values[key] = .text(CRMValue.trim(input.text(key))) }
            values["name_key"] = .text(CRMValue.nameKey(name)); values["region_id"] = input["region_id"] ?? .null
            values["lifecycle"] = input["lifecycle"] ?? old?["lifecycle"] ?? .text("unclassified")
            values["followup_days"] = input["followup_days"] ?? old?["followup_days"] ?? .integer(30)
            guard CRMValue.lifecycle.contains(values.text("lifecycle")), (1...3650).contains(values.int("followup_days")) else { throw CRMError("生命周期或跟进周期无效") }
            if let old, let original {
                if old.text("name") != name { try db().insert("customer_aliases", ["id": .text(CRMValue.id()), "customer_id": .text(original.id), "name": old["name"]!, "recorded_at": .text(CRMTime.utc())]) }
                if old["country_code"] != values["country_code"] {
                    let snapshot = old.filter { ["country_code", "region_id", "province", "city", "district", "address", "postal_code"].contains($0.key) }
                    try db().insert("customer_address_history", ["id": .text(CRMValue.id()), "customer_id": .text(original.id), "changed_at": .text(CRMTime.utc()), "snapshot_json": .text(try CRMValue.json(snapshot.jsonObject))])
                }
            }
            if original == nil { values["customer_no"] = .text(CRMValue.id()) }
            let id = try persist("customers", fields: values, original: original)
            if original == nil { try db().update("customers", ["customer_no": .text(id)], where: "id=?", args: [.text(id)]) }
            let existing = Set(try db().rows("SELECT category_id FROM customer_categories WHERE customer_id=?", [.text(id)]).map { $0.text("category_id") })
            for category in categories { try reference("categories", .text(category), previous: existing.contains(category) ? .text(category) : .null, required: true) }
            try db().execute("DELETE FROM customer_categories WHERE customer_id=?", [.text(id)])
            for category in categories { try db().insert("customer_categories", ["customer_id": .text(id), "category_id": .text(category)]) }
            let cleanTags = Set(tags.map(CRMValue.trim).filter { !$0.isEmpty })
            guard cleanTags.count <= 20, cleanTags.allSatisfy({ $0.count <= 30 }) else { throw CRMError("标签最多20个，每个不超过30字") }
            try db().execute("DELETE FROM customer_tags WHERE customer_id=?", [.text(id)])
            for tag in cleanTags { try db().insert("customer_tags", ["customer_id": .text(id), "tag": .text(tag)]) }
            try event(original == nil ? "customer_create" : "customer_update", id, "保存客户")
            return id
        }; revision += 1; return result
    }
    func saveContact(_ input: Row, customer: String, original: Record?, custom: CustomEdit?, expectedEpoch: Int, allowDuplicate: Bool = false) throws {
        try requireEpoch(expectedEpoch)
        let name = CRMValue.trim(input.text("name")), phone = CRMValue.trim(input.text("phone")), email = CRMValue.trim(input.text("email"))
        guard !name.isEmpty || !phone.isEmpty else { throw CRMError("姓名、电话至少填写一项") }
        guard email.isEmpty || CRMValue.matches(email, #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#) else { throw CRMError("邮箱格式不正确") }
        try db().transaction {
            try customerExists(customer)
            let old = try original.map { try current("contacts", $0) }
            guard old == nil || old?.text("customer_id") == customer else { throw CRMError("联系人所属客户不能改变") }
            if !allowDuplicate, !phone.isEmpty, try !db().rows("SELECT p.id FROM contacts p JOIN customers c ON c.id=p.customer_id WHERE p.phone_key=? AND p.id<>? AND p.deleted_at IS NULL AND c.deleted_at IS NULL LIMIT 1", [.text(CRMValue.phoneKey(phone)), .text(original?.id ?? "")]).isEmpty { throw CRMError("发现相同电话，请确认后保存") }
            let region = input.text("phone_region")
            guard region.isEmpty || CRMValue.countries.contains(region) || old?.text("phone_region") == region else { throw CRMError("电话号码地区无效") }
            var fields = try customChanges("contact", old: old, edit: custom)
            for key in ["name", "phone", "position", "wechat", "email", "note", "phone_region", "extension"] { fields[key] = .text(CRMValue.trim(input.text(key))) }
            fields["phone_key"] = .text(CRMValue.phoneKey(phone)); fields["customer_id"] = .text(customer)
            fields["is_primary"] = .integer(input.int("is_primary") == 1 ? 1 : 0)
            if fields.int("is_primary") == 1 {
                try db().execute("UPDATE contacts SET is_primary=0,updated_at=?,record_version=record_version+1 WHERE customer_id=? AND is_primary=1 AND deleted_at IS NULL AND id<>?", [.text(CRMTime.utc()), .text(customer), .text(original?.id ?? "")])
            }
            let id = try persist("contacts", fields: fields, original: original); try event("contact_save", id, "保存联系人")
        }; revision += 1
    }
    func archive(_ customer: Record, restore: Bool = false) throws {
        try requireEpoch(customer.epoch)
        try db().transaction {
            let old = try current("customers", customer, allowDeleted: true)
            guard restore != old.isNull("deleted_at") else { throw CRMError("客户状态已变化") }
            try db().update("customers", ["deleted_at": restore ? .null : .text(CRMTime.utc()), "updated_at": .text(CRMTime.utc()), "record_version": .integer(customer.version + 1)], where: "id=? AND record_version=?", args: [.text(customer.id), .integer(customer.version)])
            try event(restore ? "customer_restore" : "customer_archive", customer.id, restore ? "恢复客户" : "客户移入回收站，保留全部关联历史")
        }; revision += 1
    }
    func regionPath(_ id: String) throws -> [Record] {
        var result: [Record] = [], seen: Set<String> = [], next = id
        while !next.isEmpty {
            guard seen.insert(next).inserted, seen.count <= 100, let row = try record("regions", id: next) else { throw CRMError("地区层级异常") }
            result.insert(row, at: 0); next = row.text("parent_id")
        }; return result
    }
}

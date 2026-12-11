import Foundation
import CoreFoundation

struct BackupSnapshot: Sendable {
    var created: String
    var sourceVersion: Int
    var schema: [String: [Row]]
    var tables: [String: [Row]]
    var count: Int { tables.values.reduce(0) { $0 + $1.count } }
    func bytes() throws -> Data {
        try JSONSerialization.data(withJSONObject: ["format": "clcrm.full-backup", "formatVersion": 1, "schemaVersion": 6, "createdAt": created, "encrypted": false,
            "schema": schema.mapValues { $0.map(\.jsonObject) }, "tables": tables.mapValues { $0.map(\.jsonObject) }], options: [.sortedKeys])
    }
}

struct RestorePreview: Sendable {
    let snapshot: BackupSnapshot
    let epoch: Int
    let revision: Int
}

enum BackupCodec {
    static let maxBytes = 32 * 1024 * 1024
    static func depth(_ bytes: Data) throws {
        var depth = 0, quoted = false, escaped = false
        for b in bytes {
            if quoted { if escaped { escaped = false } else if b == 92 { escaped = true } else if b == 34 { quoted = false } }
            else if b == 34 { quoted = true }
            else if b == 123 || b == 91 { depth += 1; if depth > 16 { throw CRMError("JSON嵌套过深") } }
            else if b == 125 || b == 93 { depth -= 1 }
        }
    }
    static func trusted(_ version: Int, installed: [String: [Row]]) throws -> [String: [Row]] {
        if version == 6 { return installed }
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: CRMDatabase.resource("BackupSchema\(version)", extension: "json")))
        guard let root = object as? [String: Any], let schema = (root["schema"] ?? root) as? [String: [[String: Any]]] else { throw CRMError("可信旧版结构缺失") }
        return try schema.mapValues { try $0.map { try $0.mapValues(Cell.decode) } }
    }
    static func decode(_ bytes: Data, installed: [String: [Row]]) throws -> BackupSnapshot {
        guard !bytes.isEmpty, bytes.count <= maxBytes, String(data: bytes, encoding: .utf8) != nil else { throw CRMError("备份须为UTF-8，大小不超过32MiB") }
        try depth(bytes)
        guard let root = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              Set(root.keys) == Set(["format", "formatVersion", "schemaVersion", "createdAt", "encrypted", "schema", "tables"]),
              root["format"] as? String == "clcrm.full-backup", try Cell.decode(root["formatVersion"]!) == .integer(1),
              let encrypted = root["encrypted"] as? NSNumber, CFGetTypeID(encrypted) == CFBooleanGetTypeID(), !encrypted.boolValue,
              let created = root["createdAt"] as? String, CRMTime.key(created) != nil,
              let schema = root["schema"] as? [String: [[String: Any]]], let data = root["tables"] as? [String: [[String: Any]]] else { throw CRMError("不是完整ClCrm备份") }
        let version = Int(try Cell.decode(root["schemaVersion"]!).number)
        guard (4...6).contains(version) else { throw CRMError("仅支持 schema 4、5、6 完整备份") }
        let sourceSchema = try trusted(version, installed: installed)
        let incomingSchema = try schema.mapValues { try $0.map { try $0.mapValues(Cell.decode) } }
        guard sourceSchema == incomingSchema, Set(data.keys) == Set(sourceSchema.keys) else { throw CRMError("备份结构与可信版本不一致") }
        var tables = try data.mapValues { try $0.map { try $0.mapValues(Cell.decode) } }
        try validateRows(tables, schema: sourceSchema)
        if version == 4 {
            for table in ["customers", "contacts", "products"] {
                tables[table] = tables[table]?.map { row in var copy = row; copy["custom_values_json"] = .text("{}"); return copy }
            }; tables["custom_field_definitions"] = []
        }
        if version < 6 { tables["purchase_expiry_plans"] = []; tables["purchase_renewals"] = [] }
        let result = BackupSnapshot(created: created, sourceVersion: version, schema: installed, tables: tables)
        try validate(result); return result
    }
    static func validateRows(_ tables: [String: [Row]], schema: [String: [Row]]) throws {
        guard Set(tables.keys) == Set(schema.keys), tables.values.reduce(0, { $0 + $1.count }) <= 100_000 else { throw CRMError("资料表不完整或总行数超过100000") }
        for (table, columns) in schema {
            let names = Set(columns.map { $0.text("name") })
            var primary = Set<String>()
            let keys = columns.filter { $0.int("pk") > 0 }.sorted { $0.int("pk") < $1.int("pk") }.map { $0.text("name") }
            for row in tables[table] ?? [] {
                guard Set(row.keys) == names else { throw CRMError("字段缺失或存在未知字段：\(table)") }
                for column in columns {
                    let name = column.text("name"), value = row[column.text("name")]!
                    if value == .null {
                        guard column.int("notnull") == 0 && column.int("pk") == 0 else { throw CRMError("必填字段为空：\(table).\(name)") }; continue
                    }
                    switch (column.text("type"), value) {
                    case ("TEXT", .text(let string)):
                        guard string.utf8.count <= 1_048_576 else { throw CRMError("单字段超过1MiB") }
                        if name.hasSuffix("_at"), CRMTime.key(string) == nil { throw CRMError("时间字段无效：\(table).\(name)") }
                        if name.hasSuffix("_on"), CRMTime.date(string) == nil { throw CRMError("日期字段无效：\(table).\(name)") }
                        if name.hasSuffix("_json") { try depth(Data(string.utf8)); _ = try CRMValue.object(string) }
                    case ("INTEGER", .integer(let n)):
                        if name == "record_version", n < 1 { throw CRMError("记录版本无效") }
                        if ["enabled", "is_primary"].contains(name), n != 0 && n != 1 { throw CRMError("布尔字段无效") }
                        if name == "followup_days", !(1...3650).contains(n) { throw CRMError("跟进周期无效") }
                    default: throw CRMError("字段类型不匹配：\(table).\(name)")
                    }
                }
                if !keys.isEmpty {
                    let identity = try CRMValue.json(keys.map { row[$0]!.json })
                    guard primary.insert(identity).inserted else { throw CRMError("重复主键：\(table)") }
                }
            }
        }
    }
    static func validate(_ snapshot: BackupSnapshot) throws {
        try validateRows(snapshot.tables, schema: snapshot.schema)
        guard try snapshot.bytes().count <= maxBytes else { throw CRMError("完整资料超过32MiB") }
        let temporary = try SQLiteConnection(path: ":memory:"); try CRMDatabase.install(temporary)
        try temporary.transaction {
            try temporary.execute("PRAGMA defer_foreign_keys=ON")
            for table in CRMDatabase.tables { for row in snapshot.tables[table] ?? [] { try temporary.insert(table, row) } }
            guard try temporary.rows("PRAGMA foreign_key_check").isEmpty else { throw CRMError("备份关联资料缺失") }
            for table in ["purchases", "tasks", "interactions"] {
                guard try temporary.rows("SELECT x.id FROM \(table) x JOIN contacts p ON p.id=x.contact_id WHERE p.customer_id<>x.customer_id LIMIT 1").isEmpty else { throw CRMError("联系人不属于记录客户") }
            }
            for field in ["source_interaction_id", "result_interaction_id"] {
                guard try temporary.rows("SELECT t.id FROM tasks t JOIN interactions i ON i.id=t.\(field) WHERE t.customer_id<>i.customer_id LIMIT 1").isEmpty else { throw CRMError("任务关联联系记录无效") }
            }
            guard try temporary.rows("SELECT i.id FROM interactions i LEFT JOIN tasks t ON t.id=i.source_task_id WHERE i.source_task_id IS NOT NULL AND (t.id IS NULL OR i.customer_id<>t.customer_id) LIMIT 1").isEmpty else { throw CRMError("联系记录关联任务无效") }
            guard try temporary.rows("SELECT p.id FROM purchase_expiry_plans p JOIN purchases b ON b.id=p.purchase_id JOIN tasks t ON t.id=p.task_id WHERE b.customer_id<>t.customer_id LIMIT 1").isEmpty else { throw CRMError("到期计划与购买客户不一致") }
        }
        for table in ["regions", "product_categories"] {
            let parents = Dictionary(uniqueKeysWithValues: (snapshot.tables[table] ?? []).map { ($0.text("id"), $0.text("parent_id")) })
            var checked = Set<String>()
            for id in parents.keys {
                var cursor = id, chain = Set<String>()
                while !cursor.isEmpty && !checked.contains(cursor) {
                    guard chain.insert(cursor).inserted, let parent = parents[cursor] else { throw CRMError("层级缺失或循环：\(table)") }; cursor = parent
                }; checked.formUnion(chain)
            }
        }
        for row in snapshot.tables["customers"] ?? [] {
            guard ["unspecified", "organization", "individual"].contains(row.text("party_type")), CRMValue.lifecycle.contains(row.text("lifecycle")) else { throw CRMError("客户类型或分层无效") }
        }
        for row in snapshot.tables["products"] ?? [] {
            guard ["physical", "software", "service"].contains(row.text("product_type")), CRMValue.currencies.contains(row.text("currency_code")), row.text("price_text").isEmpty || (!row.text("currency_code").isEmpty && CRMValue.matches(row.text("price_text"), #"^\d+(\.\d+)?$"#)) else { throw CRMError("商品类型、价格或币种无效") }
        }
        for row in snapshot.tables["purchases"] ?? [] { guard ["pending", "confirmed"].contains(row.text("status")), CRMValue.currencies.contains(row.text("currency_code")) else { throw CRMError("购买状态或币种无效") } }
        for row in snapshot.tables["tasks"] ?? [] { guard ["pending", "completed", "canceled"].contains(row.text("status")) else { throw CRMError("任务状态无效") } }
        for row in snapshot.tables["interactions"] ?? [] { guard CRMValue.methods.contains(row.text("method")) else { throw CRMError("联系方法无效") } }
        for row in snapshot.tables["opportunities"] ?? [] {
            let stage = row.text("stage"), chance = row.int("probability")
            guard CRMValue.stages.contains(stage), (0...100).contains(chance), (0...99_999_999_999_999).contains(row.int("amount_minor")),
                  CRMValue.currencies.filter({ !$0.isEmpty }).contains(row.text("currency_code")), stage != "won" || chance == 100,
                  stage != "lost" || (chance == 0 && !CRMValue.trim(row.text("loss_reason")).isEmpty),
                  row.text("expected_on") >= "1900-01-01", row.text("expected_on") <= "2200-12-31" else { throw CRMError("商机资料无效") }
        }
        for row in snapshot.tables["purchase_renewals"] ?? [] { guard row.text("new_expires_on") > row.text("previous_expires_on") else { throw CRMError("续期后的日期须晚于原日期") } }
        for row in snapshot.tables["customer_segments"] ?? [] {
            let rule = try CRMValue.object(row.text("rule_json"))
            guard ["all", "never", "stale", "unplanned", "overdue", "open_deal"].contains(rule["rule"] as? String ?? ""), let life = rule["lifecycle"] as? String, life.isEmpty || CRMValue.lifecycle.contains(life), rule["tag"] is String else { throw CRMError("分群条件无效") }
        }
        for row in snapshot.tables["app_settings"] ?? [] {
            let key = row.text("key"), value = row.text("value")
            if key == "theme", !["system", "light", "dark"].contains(value) { throw CRMError("主题设置无效") }
            if ["font_system", "reminder_enabled", "notice_private", "reminder_advance_day"].contains(key), !["true", "false"].contains(value) { throw CRMError("开关设置无效") }
            if key == "font_scale", !(Double(value).map { $0.isFinite && (0.85...2.4).contains($0) } ?? false) { throw CRMError("字号设置无效") }
            if key == "interface_font_step", !(Int(value).map { (-1...11).contains($0) } ?? false) { throw CRMError("字号设置无效") }
        }
        try validateCustom(snapshot.tables)
    }
    static func validateCustom(_ tables: [String: [Row]]) throws {
        let definitions = tables["custom_field_definitions"] ?? []
        for entity in ["customer", "contact", "product"] { guard definitions.filter({ $0.text("entity_type") == entity }).count <= 64 else { throw CRMError("每类资料最多64个自定义字段") } }
        for field in definitions {
            let labels = try CRMValue.flatObject(field.text("labels_json")), locale = field.text("default_locale")
            guard CRMValue.matches(field.text("id"), #"^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$"#), field.text("labels_json").utf16.count <= 8192,
                  ["customer", "contact", "product"].contains(field.text("entity_type")), ["text", "decimal", "date", "boolean"].contains(field.text("value_type")),
                  CRMValue.languages.contains(locale), !CRMValue.trim(labels[locale] as? String ?? "").isEmpty, labels.keys.allSatisfy({ CRMValue.languages.contains($0) }),
                  labels.values.allSatisfy({ ($0 as? String).map { $0.utf16.count <= 200 } ?? false }), (-1_000_000...1_000_000).contains(field.int("sort_order")) else { throw CRMError("自定义字段定义无效") }
        }
        for (table, entity) in [("customers", "customer"), ("contacts", "contact"), ("products", "product")] {
            let fields = Dictionary(uniqueKeysWithValues: definitions.filter { $0.text("entity_type") == entity }.map { ($0.text("id"), $0) })
            for row in tables[table] ?? [] {
                let values = try CRMValue.flatObject(row.text("custom_values_json"))
                guard values.count <= 64 else { throw CRMError("自定义值数量超过64个") }
                for (key, value) in values {
                    guard let field = fields[key] else { throw CRMError("自定义值引用未知字段") }
                    switch field.text("value_type") {
                    case "text": guard let s = value as? String, s.utf16.count <= 4096 else { throw CRMError("自定义文本无效") }
                    case "decimal": guard let s = value as? String, s.utf16.count <= 128, CRMValue.matches(s, #"^-?[0-9]+(\.[0-9]+)?$"#) else { throw CRMError("自定义小数无效") }
                    case "date": guard let s = value as? String, CRMTime.date(s) != nil else { throw CRMError("自定义日期无效") }
                    case "boolean": guard let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { throw CRMError("自定义布尔值无效") }
                    default: throw CRMError("自定义字段类型无效")
                    }
                }
            }
        }
    }
    static func requireQueryTimes(_ tables: [String: [Row]]) throws {
        for (table, rows) in tables { for (i, row) in rows.enumerated() { for (column, value) in row where column.hasSuffix("_at") && value != .null {
            guard CRMValue.matches(value.string, #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}Z$"#), let key = CRMTime.key(value.string), key.parts[0] >= 1 else { throw CRMError("时间文本无法被当前查询安全排序：\(table).\(column)，第\(i + 1)行；原资料未改写") }
        } } }
    }
}

extension CRMDatabase {
    func snapshot() throws -> BackupSnapshot {
        var tables: [String: [Row]] = [:], total = 0, bytes = 0
        for table in Self.tables {
            total += Int(try db().rows("SELECT COUNT(*) n FROM \(table)").first?.int("n") ?? 0)
            guard total <= 100_000 else { throw CRMError("完整备份最多100000行") }
            tables[table] = []; var offset = 0
            while true {
                let batch = try db().rows("SELECT * FROM \(table) LIMIT 200 OFFSET ?", [.integer(Int64(offset))])
                for row in batch {
                    bytes += try JSONSerialization.data(withJSONObject: row.jsonObject).count
                    guard bytes <= BackupCodec.maxBytes else { throw CRMError("完整备份超过32MiB") }
                    tables[table]!.append(row)
                }; if batch.count < 200 { break }; offset += 200
            }
        }
        return BackupSnapshot(created: CRMTime.utc(), sourceVersion: 6, schema: try Self.schema(db()), tables: tables)
    }
    func backupBytes() throws -> Data {
        try db().transaction { let data = try snapshot(); try BackupCodec.validate(data); return try data.bytes() }
    }
    func restorePreview(_ bytes: Data) throws -> RestorePreview {
        var snapshot = try BackupCodec.decode(bytes, installed: Self.schema(db()))
        snapshot.tables["operation_events"]!.append(restoreAudit(snapshot))
        try BackupCodec.validate(snapshot); try BackupCodec.requireQueryTimes(snapshot.tables)
        return RestorePreview(snapshot: snapshot, epoch: epoch, revision: revision)
    }
    private func restoreAudit(_ snapshot: BackupSnapshot) -> Row {
        ["id": .text(CRMValue.id()), "type": .text("full_backup_restore"), "object_id": .null, "occurred_at": .text(CRMTime.utc()), "summary": .text("从完整备份覆盖恢复本机资料（备份时间：\(snapshot.created)）")]
    }
    func restore(_ preview: RestorePreview) throws {
        try requireEpoch(preview.epoch)
        guard revision == preview.revision else { throw CRMError("预览后本机资料已变化，请重新选择备份") }
        restoring = true; defer { restoring = false }
        try BackupCodec.validate(preview.snapshot); try BackupCodec.requireQueryTimes(preview.snapshot.tables)
        try db().transaction {
            try db().execute("PRAGMA defer_foreign_keys=ON")
            for table in Self.tables { try db().execute("DELETE FROM \(table)") }
            for table in Self.tables { for row in preview.snapshot.tables[table] ?? [] { try db().insert(table, row) } }
            guard try db().rows("PRAGMA foreign_key_check").isEmpty else { throw CRMError("关联检查失败，已保留原资料") }
        }
        epoch += 1; revision += 1
    }
}

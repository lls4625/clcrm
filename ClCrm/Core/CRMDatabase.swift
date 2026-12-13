import Foundation

actor CRMDatabase {
    static let tables = ["customers", "customer_aliases", "categories", "customer_categories", "contacts", "purchases", "interactions", "tasks", "task_changes", "app_settings", "operation_events", "product_categories", "products", "regions", "customer_address_history", "opportunities", "customer_tags", "customer_segments", "custom_field_definitions", "purchase_expiry_plans", "purchase_renewals"]
    var connection: SQLiteConnection?
    var epoch = 0
    var revision = 0
    var restoring = false
    func db() throws -> SQLiteConnection { guard let connection else { throw CRMError("资料库尚未打开") }; return connection }
    func generation() -> Int { epoch }
    func requireEpoch(_ expected: Int) throws {
        guard !restoring, expected == epoch else { throw CRMError("资料库已恢复，请关闭后重新打开编辑") }
    }
    static func resource(_ name: String, extension ext: String) throws -> URL {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext) else { throw CRMError("缺少应用资源：\(name).\(ext)") }; return url
    }
    static func install(_ db: SQLiteConnection) throws {
        try migrate(db, from: 0)
    }
    static func migrate(_ db: SQLiteConnection, from version: Int, through target: Int = 6) throws {
        let sql = try String(contentsOf: resource("Schema", extension: "sql"), encoding: .utf8)
        var stage = 1
        for raw in sql.components(separatedBy: ";") {
            let statement = CRMValue.trim(raw)
            if statement.hasPrefix("ALTER TABLE customers ADD COLUMN party_type") { stage = 2 }
            if statement.hasPrefix("CREATE TABLE customer_address_history") { stage = 3 }
            if statement.hasPrefix("ALTER TABLE customers ADD COLUMN lifecycle") { stage = 4 }
            if statement.hasPrefix("CREATE TABLE custom_field_definitions") { stage = 5 }
            if statement.hasPrefix("CREATE TABLE purchase_expiry_plans") { stage = 6 }
            if stage > version && stage <= target && !statement.isEmpty { try db.execute(statement) }
        }
        try db.execute("PRAGMA user_version=\(target)")
    }
    static func seedRegions(_ db: SQLiteConnection) throws {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: resource("Regions", extension: "json")))
        guard let data = object as? [String: Any], let rows = data["regions"] as? [[String: Any]], let version = data["version"] as? String else { throw CRMError("地区资源格式无效") }
        try db.execute("PRAGMA defer_foreign_keys=ON")
        for source in rows { var row = try source.mapValues(Cell.decode); row["dataset_version"] = .text(version); try db.insert("regions", row) }
    }
    static func schema(_ db: SQLiteConnection) throws -> [String: [Row]] {
        var result: [String: [Row]] = [:]
        for table in tables {
            result[table] = try db.rows("PRAGMA table_info(\(SQLiteConnection.quoted(table)))").map { row in row.filter { $0.key != "cid" } }
        }
        return result
    }
    // These optional, derived indexes do not alter row format or the v4-v6 backup contract.
    // They are deliberately versioned independently of the document schema.
    static let performanceIndexes: [String: String] = [
        "crm_perf_customers_updated_v1": "ON customers(updated_at DESC,id) WHERE deleted_at IS NULL",
        "crm_perf_customers_created_v1": "ON customers(created_at DESC,id) WHERE deleted_at IS NULL",
        "crm_perf_customers_name_v1": "ON customers(name,id) WHERE deleted_at IS NULL",
        "crm_perf_contacts_updated_v1": "ON contacts(updated_at DESC,id) WHERE deleted_at IS NULL",
        "crm_perf_contacts_primary_v1": "ON contacts(customer_id,is_primary,id) WHERE deleted_at IS NULL",
        "crm_perf_tasks_time_v1": "ON tasks(crm_utc_order_v1(planned_at),id) WHERE deleted_at IS NULL",
        "crm_perf_tasks_status_time_v1": "ON tasks(status,crm_utc_order_v1(planned_at),id) WHERE deleted_at IS NULL",
        "crm_perf_tasks_customer_time_v1": "ON tasks(customer_id,crm_utc_order_v1(planned_at),id) WHERE deleted_at IS NULL",
        "crm_perf_purchases_updated_v1": "ON purchases(updated_at DESC,id) WHERE deleted_at IS NULL",
        "crm_perf_interactions_updated_v1": "ON interactions(updated_at DESC,id) WHERE deleted_at IS NULL",
        "crm_perf_opportunities_expected_v1": "ON opportunities(expected_on,id) WHERE deleted_at IS NULL",
        "crm_perf_opportunities_probability_v1": "ON opportunities(probability DESC,expected_on,id) WHERE deleted_at IS NULL",
        "crm_perf_operations_object_v1": "ON operation_events(object_id,occurred_at DESC,id)"
    ]
    static func installPerformanceIndexes(_ db: SQLiteConnection) throws {
        try db.transaction {
            for (name, suffix) in performanceIndexes {
                try db.execute("CREATE INDEX IF NOT EXISTS \(name) \(suffix)")
            }
        }
    }
    static func validateSchema(_ db: SQLiteConnection, version: Int = 6) throws {
        let actual = Set(try db.rows("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'").map { $0.text("name") })
        let reference = try SQLiteConnection(path: ":memory:"); try migrate(reference, from: 0, through: version)
        let expected = Set(try reference.rows("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'").map { $0.text("name") })
        guard actual == expected else { throw CRMError("资料表不匹配，原资料未修改") }
        guard try schema(db) == schema(reference), try db.rows("PRAGMA foreign_key_check").isEmpty else { throw CRMError("字段或关联关系异常，原资料未修改") }
        let indexSQL = "SELECT name,tbl_name,sql FROM sqlite_master WHERE type='index' AND sql IS NOT NULL ORDER BY name"
        func normalized(_ rows: [Row]) -> [Row] { rows.map { row in var copy = row; copy["sql"] = .text(row.text("sql").replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)); return copy } }
        let indexes = try normalized(db.rows(indexSQL))
        let comparable = try indexes.filter { row in
            let name = row.text("name")
            guard let suffix = performanceIndexes[name] else { return true }
            // SQLite omits IF NOT EXISTS when storing the DDL.
            guard version == 6, row.text("sql") == "CREATE INDEX \(name) \(suffix)" else {
                throw CRMError("资料库查询索引定义不匹配")
            }
            return false
        }
        guard try comparable == normalized(reference.rows(indexSQL)) else { throw CRMError("资料库索引与原版本不匹配") }
    }
    func open() throws {
        if connection != nil { return }
        let fm = FileManager.default
        let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("ClCrm", isDirectory: true)
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        let target = support.appendingPathComponent("clcrm.sqlite3")
        let documents = try fm.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let library = try fm.url(for: .libraryDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let candidates = [documents.appendingPathComponent("clcrm.sqlite3"), library.appendingPathComponent("LocalDatabase/clcrm.sqlite3")].filter { fm.fileExists(atPath: $0.path) }
        if !fm.fileExists(atPath: target.path) {
            guard candidates.count <= 1 else { throw CRMError("发现多份旧资料库，请先确认需要迁移的资料") }
            let temporary = support.appendingPathComponent("migration-\(CRMValue.id()).sqlite3")
            do {
                // Close the temporary handle before moving the complete database.
                do {
                    let destination = try SQLiteConnection(path: temporary.path)
                    if let source = candidates.first {
                        let old = try SQLiteConnection(path: source.path, readOnly: true)
                        let version = Int(try old.rows("PRAGMA user_version").first?.int("user_version") ?? 0)
                        guard (1...6).contains(version) else { throw CRMError("旧资料库版本不受支持，原文件未修改") }
                        try Self.validateSchema(old, version: version)
                        try old.copy(to: destination)
                        if version < 6 {
                            try destination.transaction {
                                try Self.migrate(destination, from: version)
                                if version < 2 { try Self.seedRegions(destination) }
                            }
                        }
                        try Self.validateSchema(destination)
                        for table in Self.tables {
                            if try old.rows("PRAGMA table_info(\(SQLiteConnection.quoted(table)))").isEmpty { continue }
                            let query = "SELECT COUNT(*) n FROM \(SQLiteConnection.quoted(table))"
                            guard try old.rows(query) == destination.rows(query) else { throw CRMError("旧资料复制不完整，未切换资料库") }
                        }
                    } else {
                        try destination.transaction {
                            try Self.install(destination)
                            try Self.seedRegions(destination)
                            for (id, name) in [("software", "软件"), ("clothing", "服装"), ("service", "服务")] {
                                var row = CRMValue.newRow(id); row["name"] = .text(name); row["kind"] = .text(id)
                                try destination.insert("categories", row)
                            }
                        }
                    }
                }
                try fm.moveItem(at: temporary, to: target)
            } catch { try? fm.removeItem(at: temporary); throw error }
        }
        let ready = try SQLiteConnection(path: target.path)
        guard try ready.rows("PRAGMA user_version").first?.int("user_version") == 6 else { throw CRMError("不支持此资料库版本") }
        try Self.validateSchema(ready)
        try Self.installPerformanceIndexes(ready)
        connection = ready
    }
    func records(_ sql: String, _ args: [Cell] = []) throws -> [Record] {
        try db().rows(sql, args).map { Record(values: $0, epoch: epoch) }
    }
    func record(_ table: String, id: String) throws -> Record? {
        guard Self.tables.contains(table) else { throw CRMError("资料类型无效") }
        return try records("SELECT * FROM \(SQLiteConnection.quoted(table)) WHERE id=?", [.text(id)]).first
    }
    func current(_ table: String, _ original: Record, allowDeleted: Bool = false) throws -> Row {
        try requireEpoch(original.epoch)
        guard let row = try db().rows("SELECT * FROM \(SQLiteConnection.quoted(table)) WHERE id=?", [.text(original.id)]).first,
              row.int("record_version") == original.version, allowDeleted || row.isNull("deleted_at") else { throw CRMError("资料已变化，请重新打开后编辑") }
        return row
    }
    func customerExists(_ id: String) throws {
        guard try db().rows("SELECT id FROM customers WHERE id=? AND deleted_at IS NULL", [.text(id)]).count == 1 else { throw CRMError("客户不存在或已移入回收站") }
    }
    func contactExists(_ id: Cell, customer: String, historical: Bool = false) throws {
        if id == .null { return }
        guard !id.string.isEmpty, try db().rows("SELECT id FROM contacts WHERE id=? AND customer_id=?\(historical ? "" : " AND deleted_at IS NULL")", [id, .text(customer)]).count == 1 else { throw CRMError("联系人不存在、不属于此客户或已停用") }
    }
    func reference(_ table: String, _ id: Cell, previous: Cell = .null, required: Bool = false) throws {
        if id == .null && !required { return }
        guard id != .null, let row = try db().rows("SELECT * FROM \(SQLiteConnection.quoted(table)) WHERE id=?", [id]).first,
              id == previous || (row.int("enabled") == 1 && row.isNull("deleted_at")) else { throw CRMError("所选类别或商品不存在、已停用") }
    }
    func event(_ type: String, _ id: String?, _ summary: String) throws {
        try db().insert("operation_events", ["id": .text(CRMValue.id()), "type": .text(type), "object_id": id.map(Cell.text) ?? .null, "occurred_at": .text(CRMTime.utc()), "summary": .text(summary)])
    }
    @discardableResult func persist(_ table: String, fields: Row, original: Record?) throws -> String {
        let id = original?.id ?? CRMValue.id(); var values = fields
        if let original {
            _ = try current(table, original)
            values["updated_at"] = .text(CRMTime.utc()); values["record_version"] = .integer(original.version + 1)
            guard try db().update(table, values, where: "id=? AND record_version=?", args: [.text(id), .integer(original.version)]) == 1 else { throw CRMError("记录已变化，未保存") }
        } else {
            values.merge(CRMValue.newRow(id)) { field, _ in field }; try db().insert(table, values)
        }
        return id
    }
    func preferences() throws -> [String: String] {
        Dictionary(uniqueKeysWithValues: try db().rows("SELECT * FROM app_settings").map { ($0.text("key"), $0.text("value")) })
    }
    func preference(_ key: String, value: String) throws {
        guard ["ui_language", "theme", "font_scale", "font_system", "interface_font_step", "reminder_enabled", "notice_private", "reminder_advance_day"].contains(key) else { throw CRMError("设置无效") }
        if key == "ui_language", !(["system"] + CRMValue.languages).contains(value) { throw CRMError("语言无效") }
        if key == "font_scale", !(Double(value).map { $0.isFinite && (0.85...2.4).contains($0) } ?? false) { throw CRMError("字号设置无效") }
        if key == "interface_font_step", !(Int(value).map { (-1...11).contains($0) } ?? false) { throw CRMError("字号设置无效") }
        try db().execute("INSERT INTO app_settings(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [.text(key), .text(value)])
        revision += 1
    }
}

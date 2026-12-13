import Foundation

struct RecordQuery: Hashable, Sendable {
    var table: String
    var customer = ""
    var search = ""
    var status = ""
    var country = ""
    var category = ""
    var party = ""
    var lifecycle = ""
    var tag = ""
    var segment = "all"
    var sort = "updated"
    var recycled = false
    var primaryOnly = false
    var enabledOnly = false
    var start: Date?
    var end: Date?
    var timeField = ""
    var exactField = ""
    var exactValue = ""
    var province = ""
    var city = ""
    var district = ""
    var regionID = ""
    var unresolved = false
    var product = ""
    var attention = "all"
    var customTextField = ""
    var customText = ""
    var customTextMatch = "contains"
    var customBooleanField = ""
    var customBooleanMatch = "true"
    var pinField = ""
    var orderField = ""
}

struct RecordPage: Sendable { let items: [Record]; let total: Int; let epoch: Int }

extension CRMDatabase {
    func predicate(_ query: RecordQuery) throws -> (String, String, [Cell]) {
        guard Self.tables.contains(query.table) else { throw CRMError("资料类型无效") }
        let table = query.table, columns = Set(try db().rows("PRAGMA table_info(\(SQLiteConnection.quoted(table)))").map { $0.text("name") })
        let child = ["contacts", "purchases", "interactions", "tasks", "opportunities"].contains(table)
        let from = "\(SQLiteConnection.quoted(table)) x" + (child ? " JOIN customers c ON c.id=x.customer_id" : "")
        var clauses = ["1=1"], args: [Cell] = []
        if columns.contains("deleted_at") { clauses.append(query.recycled ? "x.deleted_at IS NOT NULL" : "x.deleted_at IS NULL") }
        if child { clauses.append("c.deleted_at IS NULL") }
        func equal(_ field: String, _ value: String) { if !value.isEmpty, columns.contains(field) { clauses.append("x.\(SQLiteConnection.quoted(field))=?"); args.append(.text(value)) } }
        equal("customer_id", query.customer); equal("country_code", query.country); equal("party_type", query.party); equal("lifecycle", query.lifecycle)
        equal("province", query.province); equal("city", query.city); equal("district", query.district)
        if table == "customers" {
            if query.unresolved { clauses.append("(x.country_code='' OR (x.country_code<>'SG' AND x.region_id IS NULL))") }
            if !query.regionID.isEmpty { clauses.append("x.region_id IN (WITH RECURSIVE branch(id) AS (SELECT id FROM regions WHERE id=? UNION SELECT r.id FROM regions r JOIN branch b ON r.parent_id=b.id) SELECT id FROM branch)"); args.append(.text(query.regionID)) }
            if !query.product.isEmpty { clauses.append("EXISTS(SELECT 1 FROM purchases p WHERE p.customer_id=x.id AND p.product_id=? AND p.deleted_at IS NULL)"); args.append(.text(query.product)) }
            let custom = try customDefinitions("customer")
            for (id, type) in [(query.customTextField, "text"), (query.customBooleanField, "boolean"), (query.pinField, "boolean"), (query.orderField, "decimal")] where !id.isEmpty {
                guard custom.contains(where: { $0.id == id && $0.text("value_type") == type && $0.int("enabled") == 1 }) else { throw CRMError("所选客户自定义字段已停用或类型不匹配") }
            }
            let safeJSON = "CASE WHEN json_valid(x.custom_values_json) THEN CASE WHEN json_type(x.custom_values_json)='object' THEN x.custom_values_json ELSE '{}' END ELSE '{}' END"
            if !query.customTextField.isEmpty {
                guard ["contains", "exact", "unfilled"].contains(query.customTextMatch) else { throw CRMError("文本筛选方式无效") }
                if query.customTextMatch == "unfilled" {
                    clauses.append("CASE WHEN json_valid(x.custom_values_json) THEN CASE WHEN json_type(x.custom_values_json)='object' THEN (SELECT COUNT(*)=0 OR (COUNT(*)=1 AND MAX(CASE WHEN f.type='null' OR (f.type='text' AND f.value='') THEN 1 ELSE 0 END)=1) FROM json_each(x.custom_values_json) f WHERE f.key=?) ELSE 0 END ELSE 0 END")
                    args.append(.text(query.customTextField))
                } else {
                    let value = query.customTextMatch == "exact" ? query.customText : CRMValue.trim(query.customText)
                    guard !value.isEmpty else { throw CRMError("请填写文本筛选内容") }
                    let comparison = query.customTextMatch == "exact" ? "f.value = ? COLLATE BINARY" : "instr(lower(f.value),lower(?))>0"
                    clauses.append("EXISTS(SELECT 1 FROM json_each(\(safeJSON)) f WHERE f.key=? GROUP BY f.key HAVING COUNT(*)=1 AND f.type='text' AND \(comparison))")
                    args += [.text(query.customTextField), .text(value)]
                }
            }
            if !query.customBooleanField.isEmpty {
                guard ["true", "false", "unfilled"].contains(query.customBooleanMatch) else { throw CRMError("布尔筛选方式无效") }
                if query.customBooleanMatch == "unfilled" {
                    clauses.append("CASE WHEN json_valid(x.custom_values_json) THEN CASE WHEN json_type(x.custom_values_json)='object' THEN (SELECT COUNT(*)=0 OR (COUNT(*)=1 AND MAX(CASE WHEN f.type='null' THEN 1 ELSE 0 END)=1) FROM json_each(x.custom_values_json) f WHERE f.key=?) ELSE 0 END ELSE 0 END")
                    args.append(.text(query.customBooleanField))
                } else {
                    clauses.append("EXISTS(SELECT 1 FROM json_each(\(safeJSON)) f WHERE f.key=? GROUP BY f.key HAVING COUNT(*)=1 AND f.type=?)")
                    args += [.text(query.customBooleanField), .text(query.customBooleanMatch)]
                }
            }
        }
        if table == "opportunities", query.attention != "all" {
            guard ["open", "overdue"].contains(query.attention) else { throw CRMError("商机关注条件无效") }
            clauses.append("x.stage NOT IN ('won','lost')")
            if query.attention == "overdue" { clauses.append("x.expected_on<?"); args.append(.text(CRMTime.day())) }
        }
        if !query.status.isEmpty { equal(table == "opportunities" ? "stage" : "status", query.status) }
        if query.primaryOnly && table == "contacts" { clauses.append("x.is_primary=1") }
        if query.enabledOnly && columns.contains("enabled") { clauses.append("x.enabled=1") }
        if !query.category.isEmpty {
            if table == "customers" { clauses.append("EXISTS(SELECT 1 FROM customer_categories k WHERE k.customer_id=x.id AND k.category_id=?)"); args.append(.text(query.category)) }
            else if table == "products" {
                clauses.append("x.product_category_id IN (WITH RECURSIVE branch(id) AS (SELECT id FROM product_categories WHERE id=? UNION SELECT k.id FROM product_categories k JOIN branch b ON k.parent_id=b.id) SELECT id FROM branch)"); args.append(.text(query.category))
            } else { equal("category_id", query.category) }
        }
        if !query.tag.isEmpty && table == "customers" { clauses.append("EXISTS(SELECT 1 FROM customer_tags g WHERE g.customer_id=x.id AND g.tag=?)"); args.append(.text(query.tag)) }
        if !query.exactField.isEmpty {
            guard columns.contains(query.exactField) else { throw CRMError("筛选字段无效") }
            clauses.append("x.\(SQLiteConnection.quoted(query.exactField))=?"); args.append(.text(query.exactValue))
        }
        if table == "customers", query.segment != "all" {
            let health: [String: String] = [
                "never": "NOT EXISTS(SELECT 1 FROM interactions i WHERE i.customer_id=x.id AND i.deleted_at IS NULL)",
                "stale": "julianday(?) - julianday(COALESCE((SELECT MAX(i.occurred_at) FROM interactions i WHERE i.customer_id=x.id AND i.deleted_at IS NULL),x.created_at)) >= x.followup_days",
                "unplanned": "NOT EXISTS(SELECT 1 FROM tasks t WHERE t.customer_id=x.id AND t.deleted_at IS NULL AND t.status='pending')",
                "overdue": "EXISTS(SELECT 1 FROM tasks t WHERE t.customer_id=x.id AND t.deleted_at IS NULL AND t.status='pending' AND t.planned_at<?)",
                "open_deal": "EXISTS(SELECT 1 FROM opportunities o WHERE o.customer_id=x.id AND o.deleted_at IS NULL AND o.stage NOT IN ('won','lost'))",
                "duplicates": "EXISTS(SELECT 1 FROM customers d WHERE d.id<>x.id AND d.deleted_at IS NULL AND (d.name_key=x.name_key OR EXISTS(SELECT 1 FROM contacts a JOIN contacts b ON a.customer_id<>b.customer_id WHERE a.customer_id=x.id AND b.customer_id=d.id AND a.deleted_at IS NULL AND b.deleted_at IS NULL AND ((a.phone_key<>'' AND a.phone_key=b.phone_key AND a.phone_region=b.phone_region AND a.extension=b.extension) OR (a.email<>'' AND lower(a.email)=lower(b.email))))))"
            ]
            guard let condition = health[query.segment] else { throw CRMError("分群条件无效") }; clauses.append(condition)
            if ["stale", "overdue"].contains(query.segment) { args.append(.text(CRMTime.utc())) }
        }
        if !CRMValue.trim(query.search).isEmpty {
            let q = CRMValue.trim(query.search).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
            var tests: [String] = []
            for field in ["name", "short_name", "customer_no", "phone", "phone_key", "email", "position", "wechat", "title", "content", "item_name", "code", "product_code", "contract_no", "note", "summary", "latin_name"] where columns.contains(field) {
                tests.append("x.\(field) LIKE ? ESCAPE '\\'"); args.append(.text("%\(field == "phone_key" ? CRMValue.phoneKey(q) : q)%"))
            }
            if child { tests.append("c.name LIKE ? ESCAPE '\\'"); args.append(.text("%\(q)%")) }
            if table == "customers" {
                tests.append("EXISTS(SELECT 1 FROM customer_aliases a WHERE a.customer_id=x.id AND a.name LIKE ? ESCAPE '\\')"); args.append(.text("%\(q)%"))
                tests.append("EXISTS(SELECT 1 FROM contacts p WHERE p.customer_id=x.id AND p.deleted_at IS NULL AND (p.name LIKE ? ESCAPE '\\' OR (?<>'' AND p.phone_key LIKE ? ESCAPE '\\')))")
                args += [.text("%\(q)%"), .text(CRMValue.phoneKey(query.search)), .text("%\(CRMValue.phoneKey(q))%")]
            }
            clauses.append(tests.isEmpty ? "0=1" : "(" + tests.joined(separator: " OR ") + ")")
        }
        if !query.timeField.isEmpty {
            guard columns.contains(query.timeField) else { throw CRMError("时间字段无效") }
            let dateOnly = query.timeField.hasSuffix("_on")
            let date = "x.\(query.timeField)"
            let value = query.timeField == "planned_at" ? "crm_utc_order_v1(\(date))" : date
            func bound(_ date: Date) -> String {
                if dateOnly { return CRMTime.day(date) }
                let utc = CRMTime.utc(date)
                return query.timeField == "planned_at" ? CRMTime.orderedUTC(utc) ?? utc : utc
            }
            if query.timeField == "planned_at" { clauses.append("\(value) IS NOT NULL") }
            if let start = query.start { clauses.append("\(value)>=?"); args.append(.text(bound(start))) }
            if let end = query.end { clauses.append("\(value)<?"); args.append(.text(bound(end))) }

        }
        return (from, clauses.joined(separator: " AND "), args)
    }
    func page(_ query: RecordQuery, offset: Int = 0, limit: Int = 50, after: Record? = nil, knownTotal: Int? = nil) throws -> RecordPage {
        guard offset >= 0, (1...500).contains(limit) else { throw CRMError("分页参数无效") }
        return try db().transaction {
            let (from, predicate, args) = try predicate(query)
            let cols = Set(try db().rows("PRAGMA table_info(\(SQLiteConnection.quoted(query.table)))").map { $0.text("name") })
            var extra = ["contacts", "purchases", "interactions", "tasks", "opportunities"].contains(query.table) ? ",c.name customer_name,c.country_code customer_country_code" : ""
            if query.table == "customers" { extra = ", (SELECT COALESCE(NULLIF(p.name,''),p.phone) FROM contacts p WHERE p.customer_id=x.id AND p.is_primary=1 AND p.deleted_at IS NULL LIMIT 1) primary_name, (SELECT GROUP_CONCAT(tag,' · ') FROM customer_tags ct WHERE ct.customer_id=x.id) tag_labels, (SELECT MAX(occurred_at) FROM interactions i WHERE i.customer_id=x.id AND i.deleted_at IS NULL) last_contact, (SELECT MIN(planned_at) FROM tasks t WHERE t.customer_id=x.id AND t.status='pending' AND t.deleted_at IS NULL) next_contact" }
            let idOrder = cols.contains("id") ? "x.id" : cols.contains("customer_id") ? "x.customer_id" : "x.key"
            var order = cols.contains("updated_at") ? "x.updated_at DESC,\(idOrder)" : idOrder
            if query.sort == "name", cols.contains("name") { order = "x.name,\(idOrder)" }
            if query.table == "tasks" { order = "x.planned_at,\(idOrder)" }
            if query.table == "opportunities" { order = query.sort == "probability" ? "x.probability DESC,x.expected_on,\(idOrder)" : "x.expected_on,\(idOrder)" }
            if cols.contains("sort_order") { order = "x.sort_order,\(idOrder)" }
            var sortArgs: [Cell] = []
            if query.table == "customers" {
                if query.sort == "created" { order = "x.created_at DESC,x.id" }
                if query.sort == "last_contact" { order = "last_contact IS NOT NULL,last_contact,x.id" }
                if query.sort == "next_contact" { order = "next_contact IS NULL,next_contact,x.id" }
                let safeJSON = "CASE WHEN json_valid(x.custom_values_json) THEN CASE WHEN json_type(x.custom_values_json)='object' THEN x.custom_values_json ELSE '{}' END ELSE '{}' END"
                var prefix = ""
                if !query.pinField.isEmpty { prefix += "CASE WHEN EXISTS(SELECT 1 FROM json_each(\(safeJSON)) p WHERE p.key=? GROUP BY p.key HAVING COUNT(*)=1 AND p.type='true') THEN 0 ELSE 1 END,"; sortArgs.append(.text(query.pinField)) }
                if !query.orderField.isEmpty {
                    prefix += "COALESCE((SELECT CASE WHEN o.type='text' AND length(o.value) BETWEEN 1 AND 9 AND o.value NOT GLOB '*[^0-9]*' AND (o.value='0' OR o.value NOT GLOB '0*') AND instr(o.value,char(0))=0 THEN CAST(o.value AS INTEGER) ELSE 1000000000 END FROM json_each(\(safeJSON)) o WHERE o.key=? GROUP BY o.key HAVING COUNT(*)=1 AND NOT EXISTS(SELECT 1 FROM json_each(\(safeJSON)) d GROUP BY d.key HAVING COUNT(*)>1)),1000000000),"
                    sortArgs.append(.text(query.orderField))
                }; order = prefix + order
            }
            if query.timeField == "planned_at" { order = "crm_utc_order_v1(x.planned_at),x.id" }
            var cursor = "", cursorArgs: [Cell] = []
            if let after, after.epoch == epoch, cols.contains("id"), sortArgs.isEmpty {
                if order == idOrder {
                    cursor = " AND x.id>?"; cursorArgs = [.text(after.id)]
                } else if order == "crm_utc_order_v1(x.planned_at),x.id", let key = CRMTime.orderedUTC(after.text("planned_at")) {
                    cursor = " AND (crm_utc_order_v1(x.planned_at),x.id)>(?,?)"; cursorArgs = [.text(key), .text(after.id)]
                } else if let field = ["name", "planned_at", "expected_on", "sort_order"].first(where: { order == "x.\($0),x.id" }), let value = after.values[field], value != .null {
                    cursor = " AND (x.\(field),x.id)>(?,?)"; cursorArgs = [value, .text(after.id)]
                } else if let field = ["updated_at", "created_at"].first(where: { order == "x.\($0) DESC,x.id" }), let value = after.values[field], value != .null {
                    cursor = " AND x.\(field)<=? AND (x.\(field)<? OR x.id>?)"; cursorArgs = [value, value, .text(after.id)]
                }
            }
            let total = try knownTotal ?? Int(db().rows("SELECT COUNT(*) n FROM \(from) WHERE \(predicate)", args).first?.int("n") ?? 0)
            let rows = try records("SELECT x.*\(extra) FROM \(from) WHERE \(predicate)\(cursor) ORDER BY \(order) LIMIT ? OFFSET ?", args + cursorArgs + sortArgs + [.integer(Int64(limit)), .integer(Int64(cursor.isEmpty ? offset : 0))])
            return RecordPage(items: rows, total: total, epoch: epoch)
        }
    }
    func relatedMetadata(_ customer: String) throws -> (Set<String>, [String]) {
        (Set(try db().rows("SELECT category_id FROM customer_categories WHERE customer_id=?", [.text(customer)]).map { $0.text("category_id") }), try db().rows("SELECT tag FROM customer_tags WHERE customer_id=? ORDER BY tag", [.text(customer)]).map { $0.text("tag") })
    }
    func timeline(_ customer: String, offset: Int, kind: String = "", start: Date? = nil, end: Date? = nil) throws -> [Record] {
        try customerExists(customer)
        var conditions = ["(?='' OR kind=?)"], args = Array(repeating: Cell.text(customer), count: 5) + [.text(kind), .text(kind)]
        let clock = "CASE WHEN kind='purchases' THEN julianday(at,'utc') ELSE julianday(at) END"
        if let start { conditions.append("\(clock)>=julianday(?)"); args.append(.text(CRMTime.utc(start))) }
        if let end { conditions.append("\(clock)<julianday(?)"); args.append(.text(CRMTime.utc(end))) }
        args.append(.integer(Int64(offset)))
        return try records("""
        SELECT * FROM (
        SELECT 'interactions' kind,id,occurred_at at,method title,content detail FROM interactions WHERE customer_id=? AND deleted_at IS NULL
        UNION ALL SELECT 'purchases',id,purchased_on,item_name,content FROM purchases WHERE customer_id=? AND deleted_at IS NULL
        UNION ALL SELECT 'tasks',id,planned_at,title,status FROM tasks WHERE customer_id=? AND deleted_at IS NULL
        UNION ALL SELECT 'opportunities',id,updated_at,title,stage FROM opportunities WHERE customer_id=? AND deleted_at IS NULL
        UNION ALL SELECT 'operation_events',id,occurred_at,summary,type FROM operation_events WHERE object_id=?
        ) WHERE \(conditions.joined(separator: " AND ")) ORDER BY \(clock) DESC,kind,id LIMIT 51 OFFSET ?
        """, args)
    }
    func saveSegment(name: String, rule: String, lifecycle: String, tag: String, original: Record?, expectedEpoch: Int) throws {
        try requireEpoch(expectedEpoch)
        guard !CRMValue.trim(name).isEmpty, name.count <= 40, ["all", "never", "stale", "unplanned", "overdue", "open_deal"].contains(rule), lifecycle.isEmpty || CRMValue.lifecycle.contains(lifecycle) else { throw CRMError("分群名称或条件无效") }
        let json = try CRMValue.json(["rule": rule, "lifecycle": lifecycle, "tag": tag])
        try db().transaction {
            if let original {
                try requireEpoch(original.epoch)
                guard let current = try record("customer_segments", id: original.id), current.values == original.values else { throw CRMError("分群已变化") }
                try db().update("customer_segments", ["name": .text(CRMValue.trim(name)), "rule_json": .text(json)], where: "id=?", args: [.text(original.id)])
            } else { try db().insert("customer_segments", ["id": .text(CRMValue.id()), "name": .text(CRMValue.trim(name)), "rule_json": .text(json), "created_at": .text(CRMTime.utc())]) }
            try event("segment_save", original?.id, "保存客户分群")
        }; revision += 1
    }
    func removeSegment(_ original: Record) throws {
        try requireEpoch(original.epoch)
        try db().transaction {
            guard let current = try record("customer_segments", id: original.id), current.values == original.values else { throw CRMError("分群已变化") }
            try db().execute("DELETE FROM customer_segments WHERE id=?", [.text(original.id)])
            try event("segment_delete", original.id, "删除保存的分群，保留客户")
        }; revision += 1
    }
}

import Foundation

extension XLSXCodec {
    static func writeSheets(_ sheets: [(String, [[String]])]) throws -> Data {
        func xml(_ text: String) throws -> String {
            guard text.utf16.count <= 20000, text.unicodeScalars.allSatisfy({ [9, 10, 13].contains($0.value) || (0x20...0xD7FF).contains($0.value) || (0xE000...0xFFFD).contains($0.value) || (0x10000...0x10FFFF).contains($0.value) }) else { throw CRMError("文字超过上限或含XML不支持的字符；未截断原文") }
            return text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        let ns = "http://schemas.openxmlformats.org/spreadsheetml/2006/main", rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships", rels = "http://schemas.openxmlformats.org/package/2006/relationships"
        var files: [(String, Data)] = [], names = "", links = "", types = ""
        for (i, item) in sheets.enumerated() {
            let number = i + 1
            names += "<sheet name=\"\(try xml(item.0))\" sheetId=\"\(number)\" r:id=\"rId\(number)\"/>"
            links += "<Relationship Id=\"rId\(number)\" Type=\"\(rel)/worksheet\" Target=\"worksheets/sheet\(number).xml\"/>"
            types += "<Override PartName=\"/xl/worksheets/sheet\(number).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
            var sheet = "<worksheet xmlns=\"\(ns)\"><sheetData>"
            for (r, row) in item.1.enumerated() {
                guard row.count <= 100 else { throw CRMError("工作表超过100列") }
                sheet += "<row r=\"\(r + 1)\">"
                for (c, value) in row.enumerated() {
                    let column = (c < 26 ? "" : String(UnicodeScalar(64 + c / 26)!)) + String(UnicodeScalar(65 + c % 26)!)
                    sheet += "<c r=\"\(column)\(r + 1)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(try xml(value))</t></is></c>"
                }; sheet += "</row>"
            }; sheet += "</sheetData></worksheet>"
            files.append(("xl/worksheets/sheet\(number).xml", Data(sheet.utf8)))
        }
        files.append(("[Content_Types].xml", Data("<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>\(types)</Types>".utf8)))
        files.append(("_rels/.rels", Data("<Relationships xmlns=\"\(rels)\"><Relationship Id=\"rId1\" Type=\"\(rel)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>".utf8)))
        files.append(("xl/workbook.xml", Data("<workbook xmlns=\"\(ns)\" xmlns:r=\"\(rel)\"><sheets>\(names)</sheets></workbook>".utf8)))
        files.append(("xl/_rels/workbook.xml.rels", Data("<Relationships xmlns=\"\(rels)\">\(links)</Relationships>".utf8)))
        let data = CRMZip.store(files)
        guard data.count <= 10 * 1024 * 1024 else { throw CRMError("表格超过10MiB，请使用完整JSON备份") }; return data
    }
}

struct ExchangeCatalog {
    let sheets: [String: String]
    let columns: [String: [[String]]]
    let translations: [String: [String]]
    init() throws {
        let data = try Data(contentsOf: CRMDatabase.resource("Exchange", extension: "json"))
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], let sheets = root["sheets"] as? [String: String], let columns = root["columns"] as? [String: [[String]]], let translations = root["translations"] as? [String: [String]] else { throw CRMError("交换协议资源缺失") }
        self.sheets = sheets; self.columns = columns; self.translations = translations
    }
    func label(_ value: String, language: String) -> String { translations[value]?[CRMValue.languages.firstIndex(of: language) ?? 0] ?? value }
    func table(_ name: String) -> String? { sheets.keys.first { $0 == name || sheets[$0] == name || (translations[sheets[$0]!] ?? []).contains(name) } }
    func field(_ label: String, table: String) -> String? {
        let matches = (columns[table] ?? []).filter { $0[0] == label || $0[1] == label || (translations[$0[1]] ?? []).contains(label) }
        return matches.count == 1 ? matches[0][0] : nil
    }
}

struct ExchangePreview: Sendable {
    let epoch: Int
    let revision: Int
    let rows: [String: [Row]]
    let counts: [String: Int]
    let skipped: Int
    let reused: Int
    let duplicates: Bool
    let issues: [String]
    let sheets: [(String, [[String]])]
}

extension CRMDatabase {
    static let entityTables: Set<String> = ["customers", "contacts", "products", "custom_field_definitions", "categories", "customer_categories", "product_categories", "regions", "purchases"]
    func exchangeBytes(language: String, template: Bool = false, entityOnly: Bool = false) throws -> Data {
        try db().transaction {
            let catalog = try ExchangeCatalog(), snapshot = try snapshot()
            if entityOnly, !(snapshot.tables["purchase_expiry_plans"] ?? []).isEmpty || !(snapshot.tables["purchase_renewals"] ?? []).isEmpty { throw CRMError("到期及续期历史不能由部分实体包完整表达，请使用完整JSON备份") }
            let names = Self.tables.filter { catalog.columns[$0] != nil }
            var sheets: [(String, [[String]])] = [], metadata = [["ClCrmExchange", "8", language]], count = 0
            sheets.append((catalog.label("说明", language: language), [[template ? "空白资料模板：请保留结构表；购买仅支持完整快照导入。" : "资料快照：完整恢复请使用JSON备份；实体导入仅支持9张资料表。"], ["金额与数量保存原文；空值字段JSON用于区分NULL与空字符串。"]]))
            for table in names {
                let columns = catalog.columns[table]!, name = catalog.label(catalog.sheets[table]!, language: language)
                metadata.append([name] + columns.map { $0[0] })
                var content = [columns.map { catalog.label($0[1], language: language) }]
                if !template && (!entityOnly || Self.entityTables.contains(table)) {
                    for row in snapshot.tables[table] ?? [] {
                        count += 1; guard count <= 10000 else { throw CRMError("表格业务资料超过10000行，请使用JSON备份") }
                        content.append(try columns.map { column in
                            if column[0] == "__null_fields" { return try CRMValue.json(columns.map { $0[0] }.filter { $0 != "__null_fields" && row.isNull($0) }) }
                            guard let cell = row[column[0]] else { throw CRMError("导出缺少字段：\(table).\(column[0])") }; return cell.string
                        })
                    }
                }; sheets.append((name, content))
            }; sheets.insert(("_ClCrmSchema", metadata), at: 1)
            return try XLSXCodec.writeSheets(sheets)
        }
    }
    func exchangePreview(_ bytes: Data, reuseReferences: Bool = false) throws -> ExchangePreview {
        let decoded = try XLSXCodec.readSheets(bytes)
        guard decoded.failures.isEmpty else { throw CRMError("工作表读取失败：\(decoded.failures.joined(separator: "、"))") }
        let catalog = try ExchangeCatalog(), installed = try Self.schema(db())
        let metadata = decoded.sheets.first { $0.0 == "_ClCrmSchema" }?.1
        let version = metadata?.first.flatMap { $0.count > 1 ? Int($0[1]) : nil } ?? 1
        guard (1...8).contains(version), metadata == nil || metadata?.first?.first == "ClCrmExchange" else { throw CRMError("交换版本无效") }
        var result: [String: [Row]] = [:], counts: [String: Int] = [:], skipped = 0, reused = 0, duplicates = false, total = 0, issues: [String] = []
        let baseline = try snapshot(); var union = baseline.tables; var seenTables = Set<String>()
        let referenceTables: Set<String> = ["categories", "product_categories", "regions", "custom_field_definitions"]
        for (sheet, content) in decoded.sheets {
            if sheet == "_ClCrmSchema" || (["说明"] + (catalog.translations["说明"] ?? [])).contains(sheet) {
                if content.count > 100 { issues.append("管理表超过100行：\(sheet)") }; continue
            }
            guard let table = catalog.table(sheet) else { issues.append("未知工作表：\(sheet)"); continue }
            guard seenTables.insert(table).inserted else { issues.append("重复资料表：\(sheet)"); continue }
            let rows = content.dropFirst().filter { !$0.allSatisfy(\.isEmpty) }; total += rows.count
            guard total <= 10000 else { throw CRMError("业务资料超过10000行") }
            if !Self.entityTables.contains(table), !rows.isEmpty { issues.append("\(sheet)不支持实体导入，请使用完整JSON备份"); continue }
            let header = content.first ?? []
            let resolved = header.map { catalog.field($0, table: table) }
            guard resolved.allSatisfy({ $0 != nil }), Set(resolved.compactMap { $0 }).count == header.count else { issues.append("未知或重复表头：\(sheet)"); continue }
            let fields = resolved.compactMap { $0 }
            if let metadata {
                let declared = metadata.dropFirst().filter { $0.first == sheet }
                guard declared.count == 1, Array(declared[0].dropFirst()) == fields else { issues.append("结构声明缺失、重复或与表头不一致：\(sheet)"); continue }
            }
            for (index, values) in rows.enumerated() {
                do {
                    guard values.count <= fields.count else { throw CRMError("行中存在未知列") }
                    let input = Dictionary(uniqueKeysWithValues: fields.enumerated().map { ($0.element, $0.offset < values.count ? values[$0.offset] : "") })
                    let snapshot = !(input["__null_fields"] ?? "").isEmpty
                    guard !snapshot || (metadata != nil && (7...8).contains(version)) else { throw CRMError("快照需要第7或第8版结构声明") }
                    let published = Set((catalog.columns[table] ?? []).map { $0[0] }.filter { $0 != "__null_fields" })
                    let predatesCustom = version == 4 || version == 5
                    let legacyColumns = published.subtracting(predatesCustom ? ["custom_values_json"] : [])
                    let completeLegacy = (4...6).contains(version) && legacyColumns.isSubset(of: Set(fields)) && ["created_at", "updated_at", "record_version"].filter { legacyColumns.contains($0) }.allSatisfy { !(input[$0] ?? "").isEmpty }
                    let complete = snapshot || completeLegacy
                    if version < 6, table == "custom_field_definitions" || !["", "{}"].contains(input["custom_values_json"] ?? "") { throw CRMError("第6版以前不支持自定义字段") }
                    if table == "purchases", !snapshot || version < 7 { throw CRMError("购买仅支持v7/v8完整快照，不能从空白模板新建") }
                    var nulls = Set<String>()
                    if snapshot {
                        guard published.isSubset(of: Set(fields)), let list = try JSONSerialization.jsonObject(with: Data(input["__null_fields"]!.utf8)) as? [String], Set(list).count == list.count, Set(list).isSubset(of: published) else { throw CRMError("快照字段或空值字段JSON无效") }; nulls = Set(list)
                        for key in nulls {
                            guard let column = installed[table]?.first(where: { $0.text("name") == key }), column.int("pk") == 0, column.int("notnull") == 0, input[key] == "" else { throw CRMError("不可为空的字段：\(key)") }
                        }
                    }
                    var row: Row = [:]
                    for column in installed[table] ?? [] {
                        let key = column.text("name"); if ["name_key", "code_key", "phone_key"].contains(key) { continue }
                        let value = completeLegacy && predatesCustom && key == "custom_values_json" ? "{}" : input[key]
                        if nulls.contains(key) || (!snapshot && column.int("notnull") == 0 && column.int("pk") == 0 && (value ?? "").isEmpty) { row[key] = .null }
                        else if complete {
                            guard let text = value, key != "id" || !text.isEmpty else { throw CRMError("快照缺少字段：\(key)") }
                            if column.text("type") == "INTEGER" { guard CRMValue.matches(text, #"^-?[0-9]+$"#), let n = Int64(text) else { throw CRMError("整数字段无效：\(key)") }; row[key] = .integer(n) }
                            else { row[key] = .text(text) }
                        } else if let text = value, !text.isEmpty {
                            if column.text("type") == "INTEGER" { guard CRMValue.matches(text, #"^-?[0-9]+$"#), let n = Int64(text) else { throw CRMError("整数字段无效：\(key)") }; row[key] = .integer(n) }
                            else { row[key] = .text(text) }
                        } else if key == "id" { row[key] = .text(CRMValue.id()) }
                        else if ["created_at", "updated_at"].contains(key) { row[key] = .text(CRMTime.utc()) }
                        else if !column.isNull("dflt_value") {
                            let value = column.text("dflt_value")
                            row[key] = column.text("type") == "INTEGER" ? .integer(Int64(value) ?? 0) : .text(value.hasPrefix("'") && value.hasSuffix("'") ? String(value.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'") : value)
                        } else if column.int("notnull") == 0 && column.int("pk") == 0 { row[key] = .null }
                        else if column.text("type") == "TEXT" { row[key] = .text("") }
                        else { throw CRMError("缺少必填字段：\(key)") }
                    }
                    if table == "customers" || table == "product_categories" { row["name_key"] = .text(CRMValue.nameKey(row.text("name"))) }
                    if table == "contacts" { row["phone_key"] = .text(CRMValue.phoneKey(row.text("phone"))) }
                    if table == "products" { row["code_key"] = .text(CRMValue.nameKey(row.text("code"))) }
                    let pk = (installed[table] ?? []).filter { $0.int("pk") > 0 }.map { $0.text("name") }
                    for key in pk { let id = row.text(key); guard !CRMValue.trim(id).isEmpty, id.utf16.count <= 512, !id.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { throw CRMError("ID须为非空、无控制字符、最多512字元的原文") } }
                    if table == "customers", !complete, row.text("customer_no").isEmpty { row["customer_no"] = row["id"] }
                    let old = (union[table] ?? []).first { r in pk.allSatisfy { r[$0] == row[$0] } }
                    if let old {
                        if old == row { skipped += 1; continue }
                        if reuseReferences && referenceTables.contains(table), old.filter({ !["created_at", "updated_at", "record_version"].contains($0.key) }) == row.filter({ !["created_at", "updated_at", "record_version"].contains($0.key) }) { reused += 1; continue }
                        throw CRMError("相同ID的资料不同，不允许覆盖")
                    }
                    if table == "customer_categories", (baseline.tables["customers"] ?? []).contains(where: { $0["id"] == row["customer_id"] }) { throw CRMError("已有客户新增类别关联请在客户编辑页完成") }
                    if table == "customers" {
                        guard !row.text("country_code").isEmpty || complete else { throw CRMError("新建客户须明确国家/地区") }
                        if (union[table] ?? []).contains(where: { $0["name_key"] == row["name_key"] && $0.isNull("deleted_at") }) { duplicates = true }
                    }
                    result[table, default: []].append(row); union[table, default: []].append(row); counts[table, default: 0] += 1
                } catch { issues.append("\(sheet) 第\(index + 2)行：\(error.localizedDescription)") }
            }
        }
        if issues.isEmpty {
            var merged = baseline; merged.tables = union
            merged.tables["operation_events"]!.append(exchangeAudit())
            do { try BackupCodec.validate(merged); try BackupCodec.requireQueryTimes(result) } catch { issues.append(error.localizedDescription) }
        }
        return ExchangePreview(epoch: epoch, revision: revision, rows: result, counts: counts, skipped: skipped, reused: reused, duplicates: duplicates, issues: issues, sheets: decoded.sheets)
    }
    private func exchangeAudit() -> Row {
        ["id": .text(CRMValue.id()), "type": .text("entity_import"), "object_id": .null, "occurred_at": .text(CRMTime.utc()), "summary": .text("导入实体资料包，保留已有资料")]
    }
    func importExchange(_ preview: ExchangePreview, acknowledgeDuplicates: Bool) throws {
        try requireEpoch(preview.epoch)
        guard preview.revision == revision, preview.issues.isEmpty, !preview.duplicates || acknowledgeDuplicates else { throw CRMError("预览已过期、存在冲突或同名客户尚未确认") }
        try db().transaction {
            var merged = try snapshot()
            for (table, rows) in preview.rows { merged.tables[table, default: []].append(contentsOf: rows) }
            let audit = exchangeAudit(); merged.tables["operation_events"]!.append(audit)
            try BackupCodec.validate(merged); try BackupCodec.requireQueryTimes(preview.rows)
            try db().execute("PRAGMA defer_foreign_keys=ON")
            for table in Self.tables { for row in preview.rows[table] ?? [] { try db().insert(table, row) } }
            try db().insert("operation_events", audit)
        }; revision += 1
    }
}

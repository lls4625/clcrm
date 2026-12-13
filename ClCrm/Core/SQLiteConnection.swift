import Foundation
import GRDB

/// Actor-owned repository connection. GRDB manages the SQLite connection queue,
/// including reentrant statement access within the caller's synchronous transaction.
final class SQLiteConnection {
    private let queue: DatabaseQueue
    let path: String

    init(path: String, readOnly: Bool = false) throws {
        self.path = path
        var configuration = Configuration()
        configuration.readonly = readOnly
        configuration.foreignKeysEnabled = true
        configuration.busyMode = .timeout(5)
        configuration.prepareDatabase { db in
            db.add(function: DatabaseFunction("crm_utc_order_v1", argumentCount: 1, pure: true) { values in
                String.fromDatabaseValue(values[0]).flatMap(CRMTime.orderedUTC)
            })
        }
        do { queue = try DatabaseQueue(path: path, configuration: configuration) }
        catch let error as DatabaseError { throw CRMError(error.message ?? "无法打开资料库") }
    }

    private func statementArguments(_ cells: [Cell]) -> StatementArguments {
        StatementArguments(cells.map { cell -> DatabaseValue in
            switch cell {
            case .null: return .null
            case .integer(let value): return value.databaseValue
            case .text(let value): return value.databaseValue
            }
        })
    }

    private func mapErrors<T>(_ body: () throws -> T) throws -> T {
        do { return try body() }
        catch let error as DatabaseError { throw CRMError(error.message ?? "资料库操作失败") }
    }

    @discardableResult func execute(_ sql: String, _ args: [Cell] = []) throws -> Int {
        try mapErrors {
            try queue.unsafeReentrantWrite { db in
                try db.makeStatement(sql: sql).execute(arguments: statementArguments(args))
                return db.changesCount
            }
        }
    }

    func rows(_ sql: String, _ args: [Cell] = []) throws -> [Row] {
        var result: [Row] = []
        try forEachRow(sql, args) { result.append($0) }
        return result
    }

    func forEachRow(_ sql: String, _ args: [Cell] = [], _ visit: (Row) throws -> Void) throws {
        try mapErrors {
            try queue.unsafeReentrantRead { db in
                let statement = try db.makeStatement(sql: sql)
                let cursor = try GRDB.Row.fetchCursor(statement, arguments: statementArguments(args))
                while let source = try cursor.next() {
                    var row: Row = [:]
                    for (name, value) in source {
                        switch value.storage {
                        case .null: row[name] = .null
                        case .int64(let number): row[name] = .integer(number)
                        case .string(let string): row[name] = .text(string)
                        case .double, .blob: throw CRMError("资料库包含不受支持的字段类型：\(name)")
                        }
                    }
                    try visit(row)
                }
            }
        }
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try mapErrors { try queue.write { _ in try body() } }
    }

    static func quoted(_ identifier: String) -> String { "\"" + identifier.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
    func insert(_ table: String, _ row: Row) throws {
        let keys = row.keys.sorted()
        guard !keys.isEmpty else { throw CRMError("不能保存空记录") }
        try execute("INSERT INTO \(Self.quoted(table)) (\(keys.map(Self.quoted).joined(separator: ","))) VALUES (\(keys.map { _ in "?" }.joined(separator: ",")))", keys.map { row[$0]! })
    }
    @discardableResult func update(_ table: String, _ values: Row, where clause: String, args: [Cell]) throws -> Int {
        let keys = values.keys.sorted()
        return try execute("UPDATE \(Self.quoted(table)) SET \(keys.map { Self.quoted($0) + "=?" }.joined(separator: ",")) WHERE \(clause)", keys.map { values[$0]! } + args)
    }
    func copy(to destination: SQLiteConnection) throws {
        try mapErrors { try queue.backup(to: destination.queue) }
    }
}

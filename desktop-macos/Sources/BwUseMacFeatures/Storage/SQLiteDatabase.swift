import Foundation
import SQLite3

/// SQLite 绑定值。
enum SQLValue: Equatable {
    case integer(Int64)
    case real(Double)
    case text(String)
    case null
}

struct SQLiteError: Error, LocalizedError, Equatable {
    let code: Int32
    let message: String

    var errorDescription: String? { "数据库错误（\(code)）：\(message)" }
}

/// 对系统 libsqlite3 的最小封装，不引入第三方依赖。
/// 不是线程安全的抽象：由持有者保证只在同一个 actor 上使用（客户端里是主 actor）。
final class SQLiteDatabase {
    private let handle: OpaquePointer

    init(path: String) throws {
        var db: OpaquePointer?
        let rc = sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard rc == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "无法打开数据库"
            sqlite3_close(db)
            throw SQLiteError(code: rc, message: message)
        }
        handle = db
        try execute("PRAGMA foreign_keys = ON;")
    }

    static func inMemory() throws -> SQLiteDatabase {
        try SQLiteDatabase(path: ":memory:")
    }

    deinit {
        sqlite3_close(handle)
    }

    /// 执行一条或多条不需要参数的语句。
    func execute(_ sql: String) throws {
        var errorPointer: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(handle, sql, nil, nil, &errorPointer)
        guard rc == SQLITE_OK else {
            let message = errorPointer.map { String(cString: $0) } ?? lastMessage
            sqlite3_free(errorPointer)
            throw SQLiteError(code: rc, message: message)
        }
    }

    /// 执行一条带参数的写语句，返回受影响的行数。
    @discardableResult
    func run(_ sql: String, _ parameters: [SQLValue] = []) throws -> Int {
        let statement = try prepare(sql, parameters)
        defer { sqlite3_finalize(statement) }
        let rc = sqlite3_step(statement)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else { throw failure(rc) }
        return Int(sqlite3_changes(handle))
    }

    func query<T>(_ sql: String, _ parameters: [SQLValue] = [], _ map: (SQLiteRow) throws -> T) throws -> [T] {
        let statement = try prepare(sql, parameters)
        defer { sqlite3_finalize(statement) }
        var rows: [T] = []
        while true {
            let rc = sqlite3_step(statement)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw failure(rc) }
            rows.append(try map(SQLiteRow(statement: statement)))
        }
        return rows
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE;")
        do {
            let value = try body()
            try execute("COMMIT;")
            return value
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    func userVersion() throws -> Int {
        try query("PRAGMA user_version;") { Int($0.integer(0)) }.first ?? 0
    }

    func setUserVersion(_ version: Int) throws {
        try execute("PRAGMA user_version = \(version);")
    }

    private var lastMessage: String { String(cString: sqlite3_errmsg(handle)) }

    private func failure(_ rc: Int32) -> SQLiteError {
        SQLiteError(code: rc, message: lastMessage)
    }

    private func prepare(_ sql: String, _ parameters: [SQLValue]) throws -> OpaquePointer? {
        var statement: OpaquePointer?
        let rc = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard rc == SQLITE_OK else { throw failure(rc) }
        for (offset, value) in parameters.enumerated() {
            let index = Int32(offset + 1)
            let bindResult: Int32
            switch value {
            case .integer(let number): bindResult = sqlite3_bind_int64(statement, index, number)
            case .real(let number): bindResult = sqlite3_bind_double(statement, index, number)
            case .text(let string): bindResult = sqlite3_bind_text(statement, index, string, -1, Self.transient)
            case .null: bindResult = sqlite3_bind_null(statement, index)
            }
            guard bindResult == SQLITE_OK else {
                sqlite3_finalize(statement)
                throw failure(bindResult)
            }
        }
        return statement
    }

    // Swift 里用不了 SQLITE_TRANSIENT 宏；-1 表示让 SQLite 立即复制绑定的字符串，避免悬垂指针
    private static var transient: sqlite3_destructor_type {
        unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    }
}

/// 查询结果的一行，只在 `query` 的映射闭包里有效。
struct SQLiteRow {
    fileprivate let statement: OpaquePointer?

    func integer(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }
    func real(_ column: Int32) -> Double { sqlite3_column_double(statement, column) }
    func isNull(_ column: Int32) -> Bool { sqlite3_column_type(statement, column) == SQLITE_NULL }

    func text(_ column: Int32) -> String {
        guard let pointer = sqlite3_column_text(statement, column) else { return "" }
        return String(cString: pointer)
    }

    func optionalText(_ column: Int32) -> String? { isNull(column) ? nil : text(column) }
    func optionalReal(_ column: Int32) -> Double? { isNull(column) ? nil : real(column) }
}

import Foundation

struct ForecastRow: Identifiable, Sendable {
    var id: String { currency }
    let currency: String
    var pipeline: Decimal = 0
    var weighted: Decimal = 0
    var won: Decimal = 0
    var lost: Decimal = 0
    func display(_ value: Decimal) -> String { NSDecimalNumber(decimal: value / 100).stringValue }
}

extension CRMDatabase {
    func saveOpportunity(_ input: Row, customer: String, original: Record?, expectedEpoch: Int) throws {
        try requireEpoch(expectedEpoch)
        let stage = input.text("stage"), amount = CRMValue.trim(input.text("amount_text")), expected = input.text("expected_on")
        guard !CRMValue.trim(input.text("title")).isEmpty, CRMValue.stages.contains(stage), CRMValue.currencies.filter({ !$0.isEmpty }).contains(input.text("currency_code")),
              CRMValue.matches(amount, #"^\d{1,12}(\.\d{1,2})?$"#), CRMTime.date(expected) != nil, expected >= "1900-01-01", expected <= "2200-12-31" else { throw CRMError("请填写有效的商机名称、金额、币种和预计日期") }
        guard ["won", "lost"].contains(stage) || (0...100).contains(input.int("probability")) else { throw CRMError("赢单概率须为0–100") }
        guard stage != "lost" || !CRMValue.trim(input.text("loss_reason")).isEmpty else { throw CRMError("请填写输单原因") }
        let parts = amount.split(separator: "."); let cents = parts.count == 1 ? "00" : String(parts[1]).padding(toLength: 2, withPad: "0", startingAt: 0)
        guard let whole = Int64(parts[0]), let fraction = Int64(cents) else { throw CRMError("金额无效") }
        try db().transaction {
            try customerExists(customer)
            if let original { guard try current("opportunities", original).text("customer_id") == customer else { throw CRMError("商机所属客户不能改变") } }
            var fields: Row = ["customer_id": .text(customer), "amount_minor": .integer(whole * 100 + fraction), "probability": .integer(stage == "won" ? 100 : stage == "lost" ? 0 : input.int("probability"))]
            for key in ["title", "stage", "currency_code", "expected_on", "note"] { fields[key] = .text(CRMValue.trim(input.text(key))) }
            fields["loss_reason"] = .text(stage == "lost" ? CRMValue.trim(input.text("loss_reason")) : "")
            let id = try persist("opportunities", fields: fields, original: original); try event("opportunity_save", id, "保存商机")
        }; revision += 1
    }
    func forecast(month: Date) throws -> [ForecastRow] {
        let cal = Calendar.current; let start = cal.date(from: cal.dateComponents([.year, .month], from: month))!
        let end = cal.date(byAdding: .month, value: 1, to: start)!
        var result: [String: ForecastRow] = [:]
        for row in try db().rows("SELECT o.* FROM opportunities o JOIN customers c ON c.id=o.customer_id WHERE o.deleted_at IS NULL AND c.deleted_at IS NULL AND o.expected_on>=? AND o.expected_on<?", [.text(CRMTime.day(start)), .text(CRMTime.day(end))]) {
            let currency = row.text("currency_code"); var value = result[currency] ?? ForecastRow(currency: currency)
            let amount = Decimal(row.int("amount_minor"))
            switch row.text("stage") {
            case "won": value.won += amount
            case "lost": value.lost += amount
            default: value.pipeline += amount; value.weighted += amount * Decimal(row.int("probability")) / 100
            }; result[currency] = value
        }
        return result.values.sorted { $0.currency < $1.currency }
    }
}

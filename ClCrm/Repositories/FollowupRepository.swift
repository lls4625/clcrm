import Foundation

struct InteractionDraft: Sendable {
    var customer: String
    var contact: Cell = .null
    var occurred: Date = Date()
    var content = ""
    var method = "电话"
    var next: Date?
    var nextTitle = ""
    var nextContact: Cell = .null
    var usagePurchase: Record?
    var usageState = ""
    var usageFeedback = ""
}

extension CRMDatabase {
    func insertTask(customer: String, contact: Cell, title: String, planned: Date, source: String?) throws -> String {
        guard !CRMValue.trim(title).isEmpty else { throw CRMError("请填写跟进事项") }
        var row = CRMValue.newRow()
        row.merge(["customer_id": .text(customer), "contact_id": contact, "title": .text(CRMValue.trim(title)), "planned_at": .text(CRMTime.utc(planned)), "status": .text("pending"), "source_interaction_id": source.map(Cell.text) ?? .null]) { _, new in new }
        try db().insert("tasks", row); return row.text("id")
    }
    func createTask(customer: String, contact: Cell, title: String, planned: Date, expectedEpoch: Int) throws {
        try requireEpoch(expectedEpoch)
        try db().transaction {
            try customerExists(customer); try contactExists(contact, customer: customer)
            let id = try insertTask(customer: customer, contact: contact, title: title, planned: planned, source: nil)
            try event("task_create", id, "新建跟进任务")
        }; revision += 1
    }
    func editableTask(_ original: Record, status: String) throws -> Row {
        let old = try current("tasks", original); try customerExists(old.text("customer_id"))
        guard old.text("status") == status, old.isNull("completed_at"), old.isNull("result_interaction_id"),
              try db().rows("SELECT id FROM interactions WHERE source_task_id=? LIMIT 1", [.text(original.id)]).isEmpty else { throw CRMError("计划已变化或已有完成记录，不能修改") }
        return old
    }
    func modifyTask(_ original: Record, action: String, title: String, contact: Cell, planned: Date?, reason: String) throws {
        try requireEpoch(original.epoch)
        guard ["correct", "reschedule", "cancel", "restore"].contains(action) else { throw CRMError("任务操作无效") }
        try db().transaction {
            let old = try editableTask(original, status: action == "restore" ? "canceled" : "pending")
            var fields: Row = [:]
            if action == "correct" || action == "restore" {
                guard !CRMValue.trim(title).isEmpty else { throw CRMError("请填写跟进事项") }
                try contactExists(contact, customer: old.text("customer_id"), historical: action == "correct" && contact == old["contact_id"])
                fields["title"] = .text(CRMValue.trim(title)); fields["contact_id"] = contact
            }
            if action == "reschedule" || action == "restore" {
                guard let planned, planned > Date(), !CRMValue.trim(reason).isEmpty else { throw CRMError("请明确选择未来计划时间并填写原因") }
                fields["planned_at"] = .text(CRMTime.utc(planned))
                try db().insert("task_changes", ["id": .text(CRMValue.id()), "task_id": .text(original.id), "old_planned_at": old["planned_at"]!, "new_planned_at": fields["planned_at"]!, "changed_at": .text(CRMTime.utc()), "reason": .text((action == "restore" ? "恢复已取消计划：" : "") + CRMValue.trim(reason))])
            }
            if action == "cancel" { fields["status"] = .text("canceled"); fields["canceled_at"] = .text(CRMTime.utc()) }
            if action == "restore" { fields["status"] = .text("pending"); fields["canceled_at"] = .null }
            try persist("tasks", fields: fields, original: original); try event("task_" + action, original.id, "更新跟进计划，保留来源及历史")
        }; revision += 1
    }
    func recordInteraction(_ input: InteractionDraft, completing: Record?, expectedEpoch: Int) throws {
        try requireEpoch(expectedEpoch)
        guard !CRMValue.trim(input.content).isEmpty, CRMValue.methods.contains(input.method), input.occurred <= Date() else { throw CRMError("请填写已发生的实际联系内容与有效方法") }
        if let next = input.next { guard next >= input.occurred, !CRMValue.trim(input.nextTitle).isEmpty else { throw CRMError("下次计划不能早于实际联系，并需填写事项") } }
        try db().transaction {
            try customerExists(input.customer); try contactExists(input.contact, customer: input.customer)
            if input.next != nil { try contactExists(input.nextContact, customer: input.customer) }
            if let completing {
                let old = try editableTask(completing, status: "pending")
                guard old.text("customer_id") == input.customer else { throw CRMError("该任务不属于此客户") }
            }
            var interaction = CRMValue.newRow(); let id = interaction.text("id")
            interaction.merge(["customer_id": .text(input.customer), "contact_id": input.contact, "occurred_at": .text(CRMTime.utc(input.occurred)), "method": .text(input.method), "content": .text(CRMValue.trim(input.content)), "source_task_id": completing.map { .text($0.id) } ?? .null]) { _, new in new }
            try db().insert("interactions", interaction)
            if let purchase = input.usagePurchase { try observeUsage(purchase, input: input, interaction: id) }
            if let next = input.next { _ = try insertTask(customer: input.customer, contact: input.nextContact, title: input.nextTitle, planned: next, source: id) }
            if let completing {
                try persist("tasks", fields: ["status": .text("completed"), "completed_at": .text(CRMTime.utc()), "result_interaction_id": .text(id)], original: completing)
            }
            try event(completing == nil ? "interaction_create" : "task_complete", completing?.id ?? id, "记录实际联系及下一次安排")
        }; revision += 1
    }
    func observeUsage(_ purchase: Record, input: InteractionDraft, interaction: String) throws {
        let old = try current("purchases", purchase)
        guard old.text("customer_id") == input.customer, try record("categories", id: old.text("category_id"))?.text("kind") == "software",
              ["", "normal", "needs_guidance", "blocked", "not_using"].contains(input.usageState) else { throw CRMError("请选择此客户的软件购买及有效使用状态") }
        var details = try CRMValue.object(old.text("details_json")); let before = details
        let date = CRMTime.day(input.occurred)
        if let priorID = details["usage_last_interaction_id"] as? String, let prior = try record("interactions", id: priorID), let time = CRMTime.parse(prior.text("occurred_at")), time > input.occurred { throw CRMError("本次回访早于已关联使用回访，请从普通联系入口补录") }
        if let previous = details["usage_checked_on"] as? String, CRMTime.date(previous) != nil, previous > date { throw CRMError("本次回访早于已保存的使用观察") }
        var patch = ["usage_state": input.usageState, "usage_checked_on": date, "usage_last_interaction_id": interaction]
        if !input.usageFeedback.isEmpty { patch["usage_feedback"] = input.usageFeedback }
        for (key, value) in patch {
            guard details[key] == nil || details[key] is NSNull || details[key] is String else { throw CRMError("使用情况含有非文本历史资料，未保存本次回访") }; details[key] = value
        }
        try persist("purchases", fields: ["details_json": .text(try CRMValue.json(details))], original: purchase)
        let keys = Set(patch.keys)
        try event("purchase_usage_observed", purchase.id, CRMValue.json(["interaction_id": interaction, "customer_id": input.customer, "before": before.filter { keys.contains($0.key) }, "after": details.filter { keys.contains($0.key) }]))
    }
    func correctInteraction(_ original: Record, occurred: Date, content: String, method: String, contact: Cell) throws {
        try requireEpoch(original.epoch)
        guard !CRMValue.trim(content).isEmpty, occurred <= Date() else { throw CRMError("请填写有效实际联系内容与时间") }
        try db().transaction {
            let old = try current("interactions", original); let customer = old.text("customer_id"); try customerExists(customer)
            guard method == old.text("method") || CRMValue.methods.contains(method) else { throw CRMError("联系方法无效") }
            try contactExists(contact, customer: customer, historical: contact == old["contact_id"])
            let previousDate = CRMTime.parse(old.text("occurred_at")).map(CRMTime.day), newDate = CRMTime.day(occurred)
            if previousDate != newDate {
                for purchase in try records("SELECT * FROM purchases WHERE customer_id=? AND deleted_at IS NULL", [.text(customer)]) {
                    guard var details = try? CRMValue.object(purchase.text("details_json")), details["usage_last_interaction_id"] as? String == original.id else { continue }
                    guard let previousDate, details["usage_checked_on"] as? String == previousDate else { throw CRMError("关联使用观察日期已被单独调整，请先核对购买资料") }
                    details["usage_checked_on"] = newDate
                    try persist("purchases", fields: ["details_json": .text(try CRMValue.json(details))], original: purchase)
                    try event("purchase_usage_date_corrected", purchase.id, CRMValue.json(["interaction_id": original.id, "before": previousDate, "after": newDate]))
                }
            }
            try persist("interactions", fields: ["occurred_at": .text(CRMTime.utc(occurred)), "method": .text(method), "content": .text(CRMValue.trim(content)), "contact_id": contact], original: original)
            try event("interaction_correct", original.id, "纠正实际联系，保留原任务及下一次计划")
        }; revision += 1
    }
}

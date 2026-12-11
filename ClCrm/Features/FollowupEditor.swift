import SwiftUI

struct FollowupEditor: View {
    @EnvironmentObject var store: CRMStore
    @Environment(\.dismiss) var dismiss
    let mode: String
    let original: Record?
    var customer = ""
    @State private var customerID = ""
    @State private var contact = ""
    @State private var title = ""
    @State private var content = ""
    @State private var method = "电话"
    @State private var occurred = Date()
    @State private var planned = Date()
    @State private var timeChosen = false
    @State private var nextEnabled = false
    @State private var next = Date()
    @State private var nextChosen = false
    @State private var nextTitle = ""
    @State private var sameContact = true
    @State private var nextContact = ""
    @State private var reason = ""
    @State private var usageID = ""
    @State private var usagePurchase: Record?
    @State private var usageState = ""
    @State private var usageFeedback = ""
    @State private var epoch = -1
    @State private var loaded = false
    @State private var saving = false
    var interaction: Bool { ["interaction", "complete", "correctInteraction", "usage"].contains(mode) }
    var heading: String { ["create": "新建跟进", "interaction": "记录实际联系", "complete": "完成跟进", "correct": "纠正计划", "reschedule": "改期", "restore": "恢复计划", "correctInteraction": "纠正实际联系", "usage": "软件使用回访"][mode] ?? "跟进" }
    var body: some View {
        Form {
            if !loaded { ProgressView() }
            else {
                if original == nil && customer.isEmpty { ReferenceField(label: "所属客户", table: "customers", allowNone: false, selected: $customerID) }
                if interaction {
                    Section("实际联系") {
                        ReferenceField(label: "实际联系人", table: "contacts", customer: customerID, selected: $contact)
                        DatePicker("实际发生时间", selection: $occurred, in: ...Date())
                        ChoiceField(label: "联系方法", value: $method, options: CRMValue.methods)
                        TextEditor(text: $content).frame(minHeight: 100).accessibilityLabel("实际联系内容")
                    }
                    if mode != "correctInteraction" {
                        Section("下一次跟进") {
                            Toggle("同时安排下一次", isOn: $nextEnabled)
                            if nextEnabled {
                                TextField("跟进事项", text: $nextTitle)
                                DatePicker("下次时间", selection: $next).onChange(of: next) { _ in nextChosen = true }
                                Button("确认使用此时间") { nextChosen = true }
                                if !nextChosen { Text("请选择或明确确认下次时间").font(.caption).foregroundColor(.secondary) }
                                Toggle("沿用本次联系人", isOn: $sameContact)
                                if !sameContact { ReferenceField(label: "计划联系人", table: "contacts", customer: customerID, selected: $nextContact) }
                            }
                        }
                        Section("软件使用观察（选填）") {
                            ReferenceField(label: "软件购买", table: "purchases", customer: customerID, selected: $usageID)
                            if !usageID.isEmpty {
                                ChoiceField(label: "使用情况", value: $usageState, options: ["", "normal", "needs_guidance", "blocked", "not_using"])
                                TextField("使用反馈", text: $usageFeedback)
                            }
                        }
                    }
                } else {
                    Section("计划") {
                        if mode != "reschedule" { TextField("跟进事项", text: $title); ReferenceField(label: "计划联系人", table: "contacts", customer: customerID, selected: $contact) }
                        if mode != "correct" {
                            DatePicker("计划时间", selection: $planned).onChange(of: planned) { _ in timeChosen = true }
                            Button("确认使用此时间") { timeChosen = true }
                            HStack { ForEach([1, 3, 7, 30], id: \.self) { days in Button("\(days)天后") { planned = Calendar.current.date(byAdding: .day, value: days, to: Date())!; timeChosen = true }.buttonStyle(.borderless) } }
                            if !timeChosen { Text("请明确选择计划时间").font(.caption).foregroundColor(.secondary) }
                        }
                        if ["restore", "reschedule"].contains(mode) { TextField("原因", text: $reason) }
                    }
                }
                Button("保存") { Task { await save() } }.disabled(saving || customerID.isEmpty)
            }
        }.navigationTitle(heading)
        .toolbar { ToolbarItem(placement: .navigationBarLeading) { Button("取消") { dismiss() }.disabled(saving) }; ToolbarItem(placement: .navigationBarTrailing) { if saving { ProgressView() } } }
        .interactiveDismissDisabled(saving)
        .task { await load() }
        .onChange(of: usageID) { id in Task { do { usagePurchase = id.isEmpty ? nil : try await store.database.record("purchases", id: id) } catch { store.error = error.localizedDescription } } }
        .onChange(of: customerID) { _ in if loaded && original == nil { contact = ""; nextContact = ""; usageID = ""; usagePurchase = nil } }
    }
    @MainActor private func load() async {
        guard !loaded else { return }
        epoch = await store.database.generation()
        if let original { epoch = original.epoch }
        customerID = original?.text("customer_id") ?? customer; contact = original?.text("contact_id") ?? ""
        if mode == "create" || mode == "interaction", let original, original.values["phone_key"] != nil { contact = original.id }
        title = original?.text("title") ?? ""
        if let original {
            if mode == "correctInteraction" { content = original.text("content"); method = original.text("method"); occurred = CRMTime.parse(original.text("occurred_at")) ?? Date() }
            if let date = CRMTime.parse(original.text("planned_at")) { planned = date }
            if mode == "usage" { usageID = original.id; usagePurchase = original }
        }
        loaded = true
    }
    @MainActor private func save() async {
        saving = true; defer { saving = false }
        let success = await store.perform {
            if interaction {
                if mode == "correctInteraction", let original { try await store.database.correctInteraction(original, occurred: occurred, content: content, method: method, contact: contact.isEmpty ? .null : .text(contact)) }
                else {
                    guard !nextEnabled || nextChosen else { throw CRMError("请明确选择下次时间") }
                    guard usageID.isEmpty || usagePurchase?.id == usageID else { throw CRMError("软件购买尚未读取，请稍后重试") }
                    var draft = InteractionDraft(customer: customerID); draft.contact = contact.isEmpty ? .null : .text(contact)
                    draft.occurred = occurred; draft.method = method; draft.content = content; draft.next = nextEnabled ? next : nil; draft.nextTitle = nextTitle
                    let nextID = sameContact ? contact : nextContact; draft.nextContact = nextID.isEmpty ? .null : .text(nextID)
                    draft.usagePurchase = usageID.isEmpty ? nil : usagePurchase; draft.usageState = usageState; draft.usageFeedback = usageFeedback
                    try await store.database.recordInteraction(draft, completing: mode == "complete" ? original : nil, expectedEpoch: epoch)
                }
            } else if mode == "create" {
                guard timeChosen else { throw CRMError("请明确选择计划时间") }
                try await store.database.createTask(customer: customerID, contact: contact.isEmpty ? .null : .text(contact), title: title, planned: planned, expectedEpoch: epoch)
            } else if let original {
                guard mode == "correct" || timeChosen else { throw CRMError("请明确选择计划时间") }
                try await store.database.modifyTask(original, action: mode, title: title, contact: contact.isEmpty ? .null : .text(contact), planned: mode == "correct" ? nil : planned, reason: reason)
            }
        }; if success { dismiss() }
    }
}

struct LifecycleEditor: View {
    @EnvironmentObject var store: CRMStore
    @Environment(\.dismiss) var dismiss
    let purchase: Record
    let renewal: Bool
    @State private var kind = "license"
    @State private var title = ""
    @State private var contact = ""
    @State private var planned = Date()
    @State private var chosen = false
    @State private var next = ""
    @State private var effective = CRMTime.day()
    @State private var note = ""
    @State private var saving = false
    var previous: String { ((try? CRMValue.object(purchase.text("details_json")))?[kind + "_expires_on"] as? String) ?? "" }
    var body: some View {
        Form {
            ChoiceField(label: "期限类型", value: $kind, options: ["license", "maintenance"])
            LabeledValue(title: "原到期日期", value: previous)
            if renewal {
                CalendarTextField(label: "新到期日期", value: $next); CalendarTextField(label: "实际生效日期", value: $effective); TextField("续期依据 / 备注", text: $note)
            } else {
                TextField("跟进事项", text: $title)
                ReferenceField(label: "计划联系人", table: "contacts", customer: purchase.text("customer_id"), selected: $contact)
                DatePicker("计划时间", selection: $planned).onChange(of: planned) { _ in chosen = true }
                Button("确认使用此时间") { chosen = true }
            }
            Button("保存") { Task {
                saving = true
                let success = await store.perform {
                    if renewal { try await store.database.renewPurchase(purchase, kind: kind, previous: previous, next: next, effective: effective, note: note) }
                    else { guard chosen else { throw CRMError("请明确选择未来计划时间") }; _ = try await store.database.expiryPlan(purchase, kind: kind, expires: previous, title: title, planned: planned, contact: contact.isEmpty ? .null : .text(contact)) }
                }; saving = false; if success { dismiss() }
            } }.disabled(saving)
        }.navigationTitle(renewal ? "登记实际续期" : "安排到期跟进").toolbar { Button("取消") { dismiss() }.disabled(saving) }.interactiveDismissDisabled(saving)
    }
}

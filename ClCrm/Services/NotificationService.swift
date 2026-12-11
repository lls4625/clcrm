import Foundation
import Combine
import UserNotifications

@MainActor final class NotificationService: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published var status = ""
    var onOpen: ((String) -> Void)?
    private var pending: String?
    private var running = false
    private var requested: (CRMDatabase, [String: String], String, String)?
    override init() { super.init(); UNUserNotificationCenter.current().delegate = self }
    func takePending() -> String? { defer { pending = nil }; return pending }
    func requestPermission() async throws {
        guard try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) else { throw CRMError("请在系统设置中允许通知") }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.content.userInfo["taskId"] as? String
        Task { @MainActor in if let id { if let onOpen = self.onOpen { onOpen(id) } else { self.pending = id } } }
        completionHandler()
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) { completionHandler([.banner, .sound, .list]) }
    func reconcile(database: CRMDatabase, preferences: [String: String], title: String, body: String) async {
        requested = (database, preferences, title, body)
        guard !running else { return }; running = true; defer { running = false }
        while let request = requested {
            requested = nil
            do { try await replace(database: request.0, preferences: request.1, title: request.2, body: request.3) }
            catch { status = "提醒协调失败：\(error.localizedDescription)" }
        }
    }
    private func replace(database: CRMDatabase, preferences: [String: String], title: String, body: String) async throws {
        let center = UNUserNotificationCenter.current(), now = Date()
        let enabled = preferences["reminder_enabled"] == "true", privateContent = preferences["notice_private"] != "false", advance = preferences["reminder_advance_day"] != "false"
        let epoch = await database.generation()
        let delivered = await center.deliveredNotifications()
        var remove: [String] = []
        for item in delivered where item.request.identifier.hasPrefix("clcrm.task.") {
            let info = item.request.content.userInfo, taskID = info["taskId"] as? String ?? "", isAdvance = item.request.identifier == "clcrm.task.\(taskID).1"
            if !enabled || (privateContent && info["privateContent"] as? Bool != true) || (!advance && isAdvance) { remove.append(item.request.identifier); continue }
            if !taskID.isEmpty {
                let task = try await database.record("tasks", id: taskID)
                let parent = try await task.flatMapAsync { try await database.record("customers", id: $0.text("customer_id")) }
                if task == nil || task?.deleted == true || parent?.deleted != false || task?.text("status") != "pending" { remove.append(item.request.identifier); continue }
                if let saved = info["plannedAt"] as? String, let a = CRMTime.key(saved), let b = CRMTime.key(task!.text("planned_at")), a != b { remove.append(item.request.identifier) }
            }
        }
        try await database.requireEpoch(epoch)
        center.removeDeliveredNotifications(withIdentifiers: remove)
        let current = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: current.filter { $0.identifier.hasPrefix("clcrm.task.") }.map(\.identifier))
        guard enabled else { status = "提醒已关闭"; return }
        let permission = await center.notificationSettings()
        guard [.authorized, .provisional, .ephemeral].contains(permission.authorizationStatus) else { status = "系统尚未允许通知"; return }
        var query = RecordQuery(table: "tasks"); query.status = "pending"; query.timeField = "planned_at"; query.start = now
        var candidates: [(Record, Int, Date)] = [], offset = 0
        while true {
            let page = try await database.page(query, offset: offset, limit: 500)
            for task in page.items {
                guard let due = CRMTime.parse(task.text("planned_at")), due > now else { continue }
                candidates.append((task, 0, due))
                if advance, let earlier = Calendar.current.date(byAdding: .day, value: -1, to: due), earlier > now { candidates.append((task, 1, earlier)) }
            }
            offset += page.items.count
            if offset >= page.total || offset >= 10000 { break }
        }
        try await database.requireEpoch(epoch)
        candidates.sort { $0.2 < $1.2 }
        var scheduled = 0, failed = 0
        for (task, days, fire) in candidates.prefix(60) {
            let content = UNMutableNotificationContent(); content.title = privateContent ? title : task.text("customer_name")
            content.body = privateContent ? body : task.text("title") + "\n" + CRMTime.display(task.text("planned_at")); content.sound = .default
            content.userInfo = ["taskId": task.id, "plannedAt": task.text("planned_at"), "privateContent": privateContent]
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, fire.timeIntervalSinceNow), repeats: false)
            do { try await center.add(UNNotificationRequest(identifier: "clcrm.task.\(task.id).\(days)", content: content, trigger: trigger)); scheduled += 1 } catch { failed += 1 }
        }
        status = "已安排 \(scheduled) 条，等待 \(max(0, candidates.count - scheduled - failed)) 条，失败 \(failed) 条"
    }
}

private extension Optional {
    func flatMapAsync<T>(_ transform: (Wrapped) async throws -> T?) async rethrows -> T? {
        if let value = self { return try await transform(value) }; return nil
    }
}

import SwiftUI
import UserNotifications
import DocumentModel

// Cold launch may have no in-memory copy of a queued reminder. Preserve
// actual device identifiers until the owner is readable or edited again.
struct DocsAlertPlan {
    let desired: [TextBlockReminder]
    let removePending: [String]
    let removeDelivered: [String]

    init(reminders: [TextBlockReminder], now: Date, pending: [String], delivered: [String],
         unreadable: Set<UUID>, limit: Int = 48) {
        func protected(_ id: String) -> Bool {
            guard id.hasPrefix(TextBlockReminder.prefix) else { return false }
            let fields = id.dropFirst(TextBlockReminder.prefix.count).split(separator: ".", maxSplits: 2)
            guard fields.count == 3, let owner = UUID(uuidString: String(fields[0])) else { return false }
            return unreadable.contains(owner)
        }
        let reserved = Set(pending.filter(protected))
        let readable = reminders.filter { !unreadable.contains($0.address.noteID) }
        let scheduled = TextBlockReminder.pending(readable, now: now, limit: max(0, limit - reserved.count))
        desired = scheduled
        removePending = TextBlockReminder.obsolete(pending, keeping: scheduled).filter { !reserved.contains($0) }
        removeDelivered = TextBlockReminder.obsolete(delivered, keeping: readable).filter { !protected($0) }
    }
}

@MainActor
final class TextTaskAlerts: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = TextTaskAlerts()
    private static let key = "veritas.textTaskAlerts.enabled"
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: TextTaskAlerts.key)
    @Published private(set) var status = "Reminders are available in Tasks."
    @Published private(set) var asking = false
    @Published var tapped: String?

    private var activeIDs = Set<UUID>()
    private var inboxID: UUID?
    private var inboxGeneration = UUID()
    // Do not prune pending or delivered notifications from a partial boot snapshot.
    private var queueReady = false
    private var reminders = [UUID: [TextBlockReminder]]()
    private var edits = [UUID: [TextBlockReminder]]()
    private var scan: Task<Void, Never>?
    private var unreadable = Set<UUID>()
    private var revision = UUID()

    // A list refresh can supply the same projection unless a newer scan or edit owns the queue.
    var listTicket: UUID? { enabled && scan == nil ? revision : nil }

    func accept(_ result: DocsTaskScan, ticket: UUID?, summaries: [NoteCardSummary]) {
        guard enabled, let ticket, ticket == revision, scan == nil else { return }
        let ids = Set(NoteCardSummary.latestByID(summaries).values.filter {
            $0.deletedAt == nil && $0.isTextDocument
        }.map(\.id))
        guard ids == activeIDs else { return }
        revision = UUID()
        install(result, inboxGeneration: inboxGeneration)
    }
    private var syncing = false
    private var dirty = false

    func installIfEnabled() {
        guard enabled else { return }
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil { center.delegate = self }
    }

    func setEnabled(_ value: Bool, store: VeritasLibraryStore, summaries: [NoteCardSummary]) async {
        guard !asking, !store.isRecordDraft else { return }
        asking = true
        defer { asking = false }
        if value {
            do {
                let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                guard allowed else {
                    status = "Alerts unavailable. Check Settings or the host app. Reminder dates still work here."
                    return
                }
            } catch {
                status = "Could not enable local alerts. Reminder dates still work here."
                return
            }
        }
        revision = UUID()
        enabled = value
        UserDefaults.standard.set(value, forKey: Self.key)
        if value {
            installIfEnabled()
            refresh(store: store, summaries: summaries)
        } else {
            scan?.cancel()
            scan = nil
            reminders = [:]
            unreadable.removeAll()
            edits = [:]
            inboxID = nil
            inboxGeneration = UUID()
            queueReady = false
            tapped = nil
            sync()
        }
    }

    func refresh(store: VeritasLibraryStore, summaries: [NoteCardSummary], membershipOnly: Bool = false) {
        guard enabled, !store.isRecordDraft else { return }
        let ids = Set(NoteCardSummary.latestByID(summaries).values.filter {
            $0.deletedAt == nil && $0.isTextDocument
        }.map(\.id))
        if membershipOnly && (queueReady || scan != nil) && ids == activeIDs { return }
        revision = UUID()
        activeIDs = ids
        scan?.cancel()
        edits = edits.filter { ids.contains($0.key) }
        let generation = inboxGeneration
        queueReady = false
        scan = Task {
            let result: DocsTaskScan
            do {
                result = try await DocsTaskScan.read(summaries, store: store, remindersOnly: true)
            } catch {
                guard !Task.isCancelled else { return }
                scan = nil
                edits = [:]
                status = "Could not refresh task alerts. Try again from Tasks."
                return
            }
            guard !Task.isCancelled, enabled else { return }
            scan = nil
            install(result, inboxGeneration: generation)
        }
    }

    private func install(_ result: DocsTaskScan, inboxGeneration started: UUID) {
        guard !result.inboxUnavailable else {
            edits = [:]
            queueReady = false
            status = "Inbox could not be read. Existing alerts were kept. Refresh Tasks to retry."
            return
        }
        var next = result.remindersByOwner
        if started == inboxGeneration {
            inboxID = result.inboxID
        } else {
            // A confirmed Inbox replacement or deletion arrived while the worker was reading.
            if let stale = result.inboxID { next[stale] = nil }
            if let current = inboxID { next[current] = reminders[current] }
        }
        unreadable = result.failedOwnerIDs.intersection(activeIDs).subtracting(edits.keys)
        next.merge(edits.filter { activeIDs.contains($0.key) }) { _, live in live }
        reminders = next
        edits = [:]
        queueReady = true
        sync()
    }

    // Call only after successful publication. A read error must never be passed as removal.
    func changedInbox(_ verified: ManagedTaskInbox?) {
        guard enabled else { return }
        if let note = verified?.owner, activeIDs.contains(note.id) {
            queueReady = false
            revision = UUID()
            status = "Inbox conflicts with a document. Refresh Tasks to retry."
            return
        }
        inboxGeneration = UUID()
        revision = UUID()
        if let prior = inboxID { reminders[prior] = nil }
        inboxID = verified?.owner.id
        if let note = verified?.owner {
            reminders[note.id] = TextTaskRow.rows(in: note).compactMap(TextBlockReminder.init)
        }
        if scan == nil && queueReady { sync() }
    }

    /// Called at the same commit boundaries as RTF, including undo and redo.
    func changed(_ note: VeritasDocument) {
        guard enabled, activeIDs.contains(note.id) else { return }
        let current = note.textBlocks?.contains(where: { $0.task?.reminder != nil }) == true
            ? TextTaskRow.rows(in: note).compactMap(TextBlockReminder.init) : []
        revision = UUID()
        if scan != nil { edits[note.id] = current }
        let recovered = unreadable.remove(note.id) != nil
        guard recovered || reminders[note.id] != current else { return }
        reminders[note.id] = current
        if scan == nil && queueReady { sync() }
    }

    // Serialize requests across suspension points. A completion or undo while
    // add() is pending always causes another comparison against the latest set.
    private func sync() {
        dirty = true
        guard !syncing else { return }
        syncing = true
        Task {
            while dirty {
                dirty = false
                await reconcile()
            }
            syncing = false
        }
    }

    private func reconcile() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        let allowed = enabled && [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
        let all = allowed ? reminders.values.flatMap { $0 } : []
        let now = Date()
        let pending = await center.pendingNotificationRequests()
        let delivered = await center.deliveredNotifications()
        guard !dirty, !enabled || queueReady else { return }
        let ids = pending.map(\.identifier)
        let plan = DocsAlertPlan(reminders: all, now: now, pending: ids,
                                 delivered: delivered.map { $0.request.identifier },
                                 unreadable: enabled ? unreadable : [])
        let desired = plan.desired
        if !plan.removePending.isEmpty { center.removePendingNotificationRequests(withIdentifiers: plan.removePending) }
        if !plan.removeDelivered.isEmpty { center.removeDeliveredNotifications(withIdentifiers: plan.removeDelivered) }
        guard allowed else {
            status = enabled ? "Alerts unavailable. Check Settings or the host app. Dates remain in Tasks." : "Device alerts off."
            return
        }
        var failures = 0
        for item in desired where !ids.contains(item.id) {
            guard !dirty, enabled, queueReady else { return }
            guard item.time > Date() else { continue }
            do { try await center.add(Self.request(item)) }
            catch { failures += 1 }
        }
        let confirmed = await center.pendingNotificationRequests()
        guard !dirty, enabled, queueReady else { return }
        let queued = Set(confirmed.map(\.identifier))
        let count = desired.filter { queued.contains($0.id) }.count
        let future = all.filter { $0.time > now }.count
        status = "\(count) of \(future) future reminders queued on this device."
        if !unreadable.isEmpty { status += " Existing alerts kept for \(unreadable.count) unreadable notes." }
        if failures > 0 || count < desired.count { status += " Some alerts are unavailable. Check Tasks." }
        if future > desired.count { status += " The next 48 are refreshed when Veritas opens." }
        if settings.alertSetting == .disabled { status += " Banners are disabled in Settings." }
    }

    static func request(_ item: TextBlockReminder) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "Veritas"
        content.body = "A task reminder is due. Open Tasks to review it."
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let components = calendar.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: item.time)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        return UNNotificationRequest(identifier: item.id, content: content, trigger: trigger)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                             withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(notification.request.identifier.hasPrefix(TextBlockReminder.prefix) ? [.banner, .list] : [])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                             withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.identifier
        if id.hasPrefix(TextBlockReminder.prefix), response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            Task { @MainActor in self.tapped = id }
        }
        completionHandler()
    }
}

struct TaskAlertControls: View {
    @ObservedObject private var alerts = TextTaskAlerts.shared
    let store: VeritasLibraryStore
    let summaries: [NoteCardSummary]

    var body: some View {
        Section {
            Toggle("Local Alerts on This Device", isOn: Binding(get: { alerts.enabled }, set: { enabled in
                Task { await alerts.setEnabled(enabled, store: store, summaries: summaries) }
            }))
            .disabled(alerts.asking)
            Text(alerts.status).font(.footnote).foregroundStyle(.secondary)
        } footer: {
            Text("Alerts omit note and task text. Delivery depends on iPad settings. In LiveContainer, check Fix Local Notifications if permission is unavailable.")
        }
    }
}

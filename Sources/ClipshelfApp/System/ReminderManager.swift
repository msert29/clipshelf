import Foundation
import AppKit
import UserNotifications
import ClipshelfCore

/// Manages both time-based UserNotifications reminders and "When I return to <App>" workspace triggers.
public final class ReminderManager: NSObject, UNUserNotificationCenterDelegate {
    public var onReminderTriggered: ((Clip) -> Void)?

    private let database: ClipDatabase
    private var appReturnReminders: [UUID: (bundleID: String, appName: String)] = [:]
    private var workspaceObserver: NSObjectProtocol?
    private var canUseUserNotifications: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    public init(database: ClipDatabase) {
        self.database = database
        super.init()
        if canUseUserNotifications {
            let center = UNUserNotificationCenter.current()
            center.delegate = self
        }
        startObservingAppActivations()
        reloadPendingReminders()
    }

    deinit {
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
        }
    }

    public func requestAuthorizationIfNeeded() {
        guard canUseUserNotifications else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    public func reloadPendingReminders() {
        appReturnReminders.removeAll()
        let clips = (try? database.fetchClipsWithReminders()) ?? []
        for clip in clips {
            guard let reminder = clip.reminder else { continue }
            switch reminder {
            case .onReturnToSourceApp(let bundleID, let appName):
                appReturnReminders[clip.id] = (bundleID, appName)
            case .date(let fireDate):
                if fireDate > Date() {
                    scheduleTimeNotification(for: clip, at: fireDate)
                }
            }
        }
    }

    public func setReminder(_ reminder: ClipReminder?, for clip: Clip) {
        var updated = clip
        updated.reminder = reminder
        try? database.update(updated)

        cancelNotification(for: clip.id)
        appReturnReminders.removeValue(forKey: clip.id)

        guard let reminder else { return }
        switch reminder {
        case .date(let fireDate):
            requestAuthorizationIfNeeded()
            scheduleTimeNotification(for: updated, at: fireDate)
        case .onReturnToSourceApp(let bundleID, let appName):
            appReturnReminders[clip.id] = (bundleID, appName)
        }
    }

    private func scheduleTimeNotification(for clip: Clip, at date: Date) {
        guard canUseUserNotifications else { return }
        let interval = max(1, date.timeIntervalSinceNow)
        let content = UNMutableNotificationContent()
        content.title = "Clipshelf Reminder"
        content.body = clip.title
        content.sound = .default
        content.userInfo = ["clipID": clip.id.uuidString]

        if let thumbPath = clip.thumbnailPath ?? (clip.kind.isImageLike ? clip.blobPath : nil) {
            let sourceURL = database.blobStore.url(for: thumbPath)
            let tmpCopy = FileManager.default.temporaryDirectory
                .appendingPathComponent("reminder-\(clip.id.uuidString).\(sourceURL.pathExtension.isEmpty ? "png" : sourceURL.pathExtension)")
            try? FileManager.default.removeItem(at: tmpCopy)
            if (try? FileManager.default.copyItem(at: sourceURL, to: tmpCopy)) != nil,
               let attachment = try? UNNotificationAttachment(identifier: clip.id.uuidString, url: tmpCopy, options: nil) {
                content.attachments = [attachment]
            }
        }

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let request = UNNotificationRequest(identifier: "clip-reminder-\(clip.id.uuidString)", content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }

    private func cancelNotification(for clipID: UUID) {
        guard canUseUserNotifications else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["clip-reminder-\(clipID.uuidString)"])
    }

    private func startObservingAppActivations() {
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let activeBundleID = app.bundleIdentifier else { return }

            let matchedClipIDs = self.appReturnReminders
                .filter { $0.value.bundleID == activeBundleID }
                .map(\.key)

            for clipID in matchedClipIDs {
                self.appReturnReminders.removeValue(forKey: clipID)
                if var clip = try? self.database.fetchClip(id: clipID) {
                    // Fire once and clear
                    clip.reminder = nil
                    try? self.database.update(clip)
                    self.deliverImmediateNotification(for: clip, subtitle: "Returned to \(app.localizedName ?? activeBundleID)")
                    self.onReminderTriggered?(clip)
                }
            }
        }
    }

    private func deliverImmediateNotification(for clip: Clip, subtitle: String) {
        guard canUseUserNotifications else { return }
        let content = UNMutableNotificationContent()
        content.title = "Clipshelf Reminder"
        content.subtitle = subtitle
        content.body = clip.title
        content.sound = .default
        content.userInfo = ["clipID": clip.id.uuidString]
        let req = UNNotificationRequest(
            identifier: "clip-return-\(clip.id.uuidString)-\(Date().timeIntervalSince1970)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req)
    }

    // MARK: - UNUserNotificationCenterDelegate

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let idStr = response.notification.request.content.userInfo["clipID"] as? String,
           let uuid = UUID(uuidString: idStr),
           var clip = try? database.fetchClip(id: uuid) {
            if case .date = clip.reminder {
                clip.reminder = nil
                try? database.update(clip)
            }
            DispatchQueue.main.async {
                self.onReminderTriggered?(clip)
            }
        }
        completionHandler()
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}

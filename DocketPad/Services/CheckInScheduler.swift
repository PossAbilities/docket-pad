import Foundation
import UserNotifications

/// The weekday morning nudge: "3 things you wrote down still need a decision."
enum CheckInScheduler {
    private static let weekdays = 2...6 // Monday to Friday
    private static func identifier(_ weekday: Int) -> String { "checkin-\(weekday)" }

    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func schedule(openCount: Int, enabled: Bool, hour: Int, minute: Int) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: weekdays.map(identifier))
        guard enabled, openCount > 0 else { return }

        let content = UNMutableNotificationContent()
        content.title = "Docket Pad"
        content.body = openCount == 1
            ? "One thing you wrote down still needs a decision."
            : "\(openCount) things you wrote down still need a decision."
        content.sound = .default

        for weekday in weekdays {
            var when = DateComponents()
            when.weekday = weekday
            when.hour = hour
            when.minute = minute
            let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: true)
            center.add(UNNotificationRequest(identifier: identifier(weekday), content: content, trigger: trigger))
        }
    }
}

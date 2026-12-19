import Foundation
@preconcurrency import UserNotifications
import ShionProtocol
import ShionKit

/// Notification Service Extension enriching `mutable-content: 1` APNs payloads with localized quick-action buttons.
public final class NotificationService: UNNotificationServiceExtension {
    override public init() { super.init() }

    override public func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        guard let mutable = request.content.mutableCopy() as? UNMutableNotificationContent else {
            contentHandler(request.content); return
        }
        if let payload = try? ShionNotificationSupport.decodePayload(from: request.content.userInfo) {
            let lang = ShionL10n.currentLanguage
            let (dynCategory, catId) = ShionNotificationSupport.dynamicNotificationCategory(for: payload, language: lang)
            var categories = ShionNotificationSupport.defaultNotificationCategories(language: lang)
            categories.insert(dynCategory)
            UNUserNotificationCenter.current().setNotificationCategories(categories)

            mutable.categoryIdentifier = catId
            mutable.title = payload.aps.alert.title
            if let sub = payload.aps.alert.subtitle, !sub.isEmpty { mutable.subtitle = sub }
            mutable.body = payload.aps.alert.body
            if let tid = payload.aps.threadId, !tid.isEmpty { mutable.threadIdentifier = tid }
            if let level = payload.aps.interruptionLevel {
                mutable.interruptionLevel = switch level {
                case .passive: .passive
                case .active: .active
                case .timeSensitive: .timeSensitive
                }
            }
        }
        contentHandler(mutable)
    }
}

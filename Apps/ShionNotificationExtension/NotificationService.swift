import Foundation
@preconcurrency import UserNotifications
import ShionProtocol
import ShionKit

/// Notification Service Extension (`NSExtensionPrincipalClass = $(PRODUCT_MODULE_NAME).NotificationService`).
/// Enriches incoming `mutable-content: 1` APNs payloads and dynamically registers localized per-card lock-screen quick-action buttons.
public final class NotificationService: UNNotificationServiceExtension {
    override public init() {
        super.init()
    }

    override public func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        guard let mutableContent = (request.content.mutableCopy() as? UNMutableNotificationContent) else {
            contentHandler(request.content)
            return
        }

        if let payload = try? ShionNotificationSupport.decodePayload(from: request.content.userInfo) {
            let activeLanguage = ShionL10n.currentLanguage
            let (dynamicCategory, categoryIdentifier) = ShionNotificationSupport.dynamicNotificationCategory(
                for: payload,
                language: activeLanguage
            )

            var categories = ShionNotificationSupport.defaultNotificationCategories(language: activeLanguage)
            categories.insert(dynamicCategory)
            UNUserNotificationCenter.current().setNotificationCategories(categories)

            mutableContent.categoryIdentifier = categoryIdentifier
            mutableContent.title = payload.aps.alert.title
            if let subtitle = payload.aps.alert.subtitle, !subtitle.isEmpty {
                mutableContent.subtitle = subtitle
            }
            mutableContent.body = payload.aps.alert.body

            if let threadId = payload.aps.threadId, !threadId.isEmpty {
                mutableContent.threadIdentifier = threadId
            }

            if let level = payload.aps.interruptionLevel {
                switch level {
                case .passive:
                    mutableContent.interruptionLevel = .passive
                case .active:
                    mutableContent.interruptionLevel = .active
                case .timeSensitive:
                    mutableContent.interruptionLevel = .timeSensitive
                }
            }
        }

        contentHandler(mutableContent)
    }

    override public func serviceExtensionTimeWillExpire() {
        // Enrichment in `didReceive` executes synchronously with zero network wait.
    }
}

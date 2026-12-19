import Foundation
@preconcurrency import UserNotifications
import ShionProtocol
import ShionKit

private final class NotificationDeliveryState: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: ((UNNotificationContent) -> Void)?
    private var content: UNMutableNotificationContent?

    init(handler: @escaping (UNNotificationContent) -> Void, content: UNMutableNotificationContent) {
        self.handler = handler
        self.content = content
    }

    func finish() {
        let pair = lock.withLock { () -> (((UNNotificationContent) -> Void)?, UNMutableNotificationContent?) in
            let currentHandler = handler
            let currentContent = content
            handler = nil
            content = nil
            return (currentHandler, currentContent)
        }
        if let h = pair.0, let c = pair.1 {
            h(c)
        }
    }
}

private final class ActiveDeliveryHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var current: NotificationDeliveryState?

    func store(_ state: NotificationDeliveryState) {
        lock.withLock { current = state }
    }

    func take() -> NotificationDeliveryState? {
        lock.withLock {
            defer { current = nil }
            return current
        }
    }
}

private struct CategoryMergePayload: @unchecked Sendable {
    let dynamicCategory: UNNotificationCategory
    let defaultCategories: Set<UNNotificationCategory>
}

/// Notification Service Extension enriching `mutable-content: 1` APNs payloads with localized quick-action buttons.
public final class NotificationService: UNNotificationServiceExtension {
    private let activeDelivery = ActiveDeliveryHolder()

    override public init() { super.init() }

    override public func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        guard let mutable = request.content.mutableCopy() as? UNMutableNotificationContent else {
            contentHandler(request.content); return
        }
        guard let payload = try? ShionNotificationSupport.decodePayload(from: request.content.userInfo) else {
            contentHandler(mutable); return
        }

        let lang = ShionL10n.currentLanguage
        let (dynCategory, catId) = ShionNotificationSupport.dynamicNotificationCategory(for: payload, language: lang)
        let defaultCategories = ShionNotificationSupport.defaultNotificationCategories(language: lang)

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

        let deliveryState = NotificationDeliveryState(handler: contentHandler, content: mutable)
        activeDelivery.store(deliveryState)
        let mergeBox = CategoryMergePayload(dynamicCategory: dynCategory, defaultCategories: defaultCategories)

        Task {
            let center = UNUserNotificationCenter.current()
            let existing = await center.notificationCategories()
            var merged = existing.filter { $0.identifier != mergeBox.dynamicCategory.identifier }
            for defaultCat in mergeBox.defaultCategories where !merged.contains(where: { $0.identifier == defaultCat.identifier }) {
                merged.insert(defaultCat)
            }
            merged.insert(mergeBox.dynamicCategory)
            center.setNotificationCategories(merged)
            deliveryState.finish()
        }
    }

    override public func serviceExtensionTimeWillExpire() {
        activeDelivery.take()?.finish()
    }
}

import Foundation
import ShionProtocol

/// Held locally while a routing choice is unresolved. No chat message has been sent yet.
public struct ShionRouteQuestion: Equatable, Sendable {
    public let origin: ContextRouteRequestOrigin
    public let content: String
    public let choices: [ThreadLocation]
    let model: ModelSlotId
    let explicitModel: Bool
    let thinkingLevel: String?
    let compareEfforts: [ModelEffort]?
    let comparison: [ModelSlotId]?
    let attachments: [AttachmentRef]?
    let pills: [ContextAttachment]
    let references: [ContextReference]?
    let selection: AnswerSelection?
    let choiceLabel: String?
    let originalLocation: ThreadLocation?
}

extension ThreadSummary {
    public var location: ThreadLocation {
        let branch = branches?.first { $0.branchId == activeBranchId }
        return ThreadLocation(threadId: threadId, branchId: activeBranchId, entryId: branch?.headEntryId)
    }

    public var activeBranch: ThreadBranchInfo? { branches?.first { $0.branchId == activeBranchId } }
    public var activeBindings: [ContextBinding] {
        branches?.first { $0.branchId == activeBranchId }?.bindings ?? []
    }
}

extension ShionStore {
    public func bindings(threadId: String, branchId: String) -> [ContextBinding] {
        branches(for: threadId).first { $0.branchId == branchId }?.bindings ?? []
    }

    public func asides(of thread: ThreadSummary) -> [ThreadSummary] {
        threads.filter { $0.returnTo?.threadId == thread.threadId && $0.returnTo?.branchId == thread.activeBranchId }
    }

    public func linkedDiscussions(for source: ContextSource) -> [ThreadLocation] {
        threads.flatMap { thread in
            (thread.branches ?? []).compactMap { branch -> ThreadLocation? in
                guard branch.bindings?.contains(where: { $0.source == source && $0.linkedBy != nil }) == true else { return nil }
                return ThreadLocation(threadId: thread.threadId, branchId: branch.branchId)
            }
        }
    }

    public func navigate(to location: ThreadLocation, quick: Bool = false) {
        selectBranch(threadId: location.threadId, branchId: location.branchId)
        if quick {
            startFreshQuickAsk = false
            activeScratchThreadId = location.threadId
            quickTarget = location
        } else {
            focusThread(location.threadId)
        }
    }

    public func automaticQuickAsk() {
        startFreshQuickAsk = false
        quickTarget = nil
    }

    public func changeContext(threadId: String, branchId: String, source: ContextSource, action: ContextChangeAction) async throws {
        guard let rest = makeRESTClient() else { throw ShionWebSocketError.notConnected }
        let change = ContextChange(branchId: branchId, source: source, action: action)
        let generation = endpointGeneration
        let updated = try await rest.updateContext(threadId: threadId, change: change)
        guard generation == endpointGeneration else { throw CancellationError() }
        guard updated.threadId == threadId else { throw ShionRESTError.invalidResponse }
        upsertThread(updated)
    }

    public func submitRoutedPrompt(
        content: String, origin: ContextRouteRequestOrigin, current: ThreadSummary?,
        primaryModel: ModelSlotId, compareModels: [ModelSlotId]? = nil,
        attachments: [AttachmentRef]? = nil, contextRefs: [ContextReference]? = nil
    ) async throws {
        let draft = origin == .discussion ? composerDraft(for: current) : quickDraft
        guard !draft.isSubmitting, draft.routeQuestion == nil else { throw ShionRESTError.invalidResponse }
        let generation = endpointGeneration
        draft.submission = .sending
        defer { draft.submission = .idle }
        let selected = draft.pills.isEmpty ? selectedContextAttachments : draft.pills
        let route: ContextRoute
        if origin == .fresh || draft.destination == .independent {
            route = ContextRoute(action: .create, reason: "explicit_new", skipRecall: true)
        } else if case .discussion(let location) = draft.destination {
            route = ContextRoute(action: .resume, reason: "manual", target: location)
        } else if draft.destination == .aside, let current {
            route = ContextRoute(action: .aside, reason: "manual", target: current.location, skipRecall: true)
        } else if draft.choice != nil, let current {
            route = ContextRoute(action: .resume, reason: "user_choice", target: current.location)
        } else if origin == .discussion && current == nil {
            route = ContextRoute(action: .create, reason: "explicit_new", skipRecall: true)
        } else if origin == .quick, let quickTarget {
            route = ContextRoute(action: .resume, reason: "manual", target: quickTarget)
        } else if !autoRoutingEnabled {
            // A new automatic Quick Ask still permits recall, unlike an explicit fresh start.
            route = ContextRoute(action: current == nil ? .create : .resume,
                                 reason: "auto_routing_disabled", target: current?.location)
        } else {
            guard let rest = makeRESTClient() else { throw ShionWebSocketError.notConnected }
            if current?.threadId.hasPrefix("pending-") == true { throw ShionRESTError.invalidResponse }
            // Only object IDs and the question go to the planner. Never send pill bodies.
            var fileIds = attachments?.map(\.attachmentId) ?? []
            for ref in contextRefs ?? [] where ref.source.kind == .library { fileIds.append(ref.source.sourceId) }
            for pill in selected where pill.sourceExtId == "shion.reader" { fileIds.append(pill.pillId) }
            draft.submission = .resolving
            route = try await rest.resolveContext(ContextRouteRequest(
                origin: origin, content: content, current: current?.location,
                fileIds: fileIds.isEmpty ? nil : Array(fileIds.prefix(12)), model: primaryModel
            ))
            draft.submission = .sending
        }
        guard generation == endpointGeneration else { throw CancellationError() }
        let overrides = (compareModels ?? []).compactMap { id -> ModelEffort? in
            guard let level = draft.thinkingByModel[id] else { return nil }
            return ModelEffort(modelId: id, level: level)
        }
        let question = ShionRouteQuestion(
            origin: origin, content: content, choices: route.choices ?? [],
            model: primaryModel, explicitModel: draft.explicitModel, thinkingLevel: draft.thinkingByModel[primaryModel],
            compareEfforts: overrides.isEmpty ? nil : overrides, comparison: compareModels, attachments: attachments,
            pills: selected, references: contextRefs, selection: draft.choice, choiceLabel: draft.choiceLabel, originalLocation: current?.location
        )
        if route.action == .clarify {
            draft.routeQuestion = question
            draft.consume(selected)
            return
        }
        try await deliver(question, route: route)
        draft.clearChoice(); draft.destination = .automatic
        draft.consume(selected)
    }

    public func confirmRoute(_ location: ThreadLocation?, in source: ShionComposerDraft? = nil) async throws {
        let draft = source ?? (quickDraft.routeQuestion != nil ? quickDraft : composerDraft(for: selectedThread))
        guard draft === quickDraft || draft === composerDraft(for: selectedThread),
              let question = draft.routeQuestion, !draft.isSubmitting else { return }
        guard location == nil || question.choices.contains(where: { $0 == location }) else { throw ShionRESTError.invalidResponse }
        draft.submission = .sending
        defer { draft.submission = .idle }
        let route = ContextRoute(action: location == nil ? .create : .resume, reason: "manual",
                                 target: location, skipRecall: location == nil ? true : nil)
        try await deliver(question, route: route)
        draft.routeQuestion = nil; draft.clearChoice(); draft.destination = .automatic
    }

    private func deliver(_ message: ShionRouteQuestion, route: ContextRoute) async throws {
        let quick = message.origin != .discussion
        switch route.action {
        case .resume:
            guard let target = route.target, !target.threadId.hasPrefix("pending-"),
                  let thread = allThreads.first(where: { $0.threadId == target.threadId }),
                  thread.archived != true, !isScratchThreadExpired(thread),
                  branches(for: target.threadId).contains(where: { $0.branchId == target.branchId }) else {
                throw ShionRESTError.invalidResponse
            }
            let sameBranch = message.originalLocation?.threadId == target.threadId &&
                message.originalLocation?.branchId == target.branchId
            // Both views already load the visible branch's history independently.
            if autoRoutingEnabled || !sameBranch {
                let generation = endpointGeneration
                navigate(to: target, quick: quick)
                await loadThreadHistoryIfNeeded(threadId: target.threadId, branchId: target.branchId)
                guard generation == endpointGeneration else { throw CancellationError() }
            }
            try await sendPrompt(
                threadId: target.threadId, content: message.content, branchId: target.branchId,
                modelOverride: message.model == .auto && !message.explicitModel ? nil : message.model,
                compareModels: message.comparison, attachments: message.attachments,
                contextAttachments: message.pills, contextRefs: message.references, skipRecall: route.skipRecall,
                selection: sameBranch ? message.selection : nil,
                thinkingLevel: message.thinkingLevel, compareEfforts: message.compareEfforts
            )
            if quick {
                quickTarget = nil
                if !message.explicitModel, message.model == .auto,
                   let t = threads.first(where: { $0.threadId == target.threadId }) {
                    quickDraft.inheritModel(t.primaryModel ?? .auto, thinking: t.thinkingLevel)
                }
            }
        case .create, .aside:
            let standalone = !quick && route.action == .create
            let newSource = standalone && message.originalLocation == nil ? pendingNewSource : nil
            _ = try await createThread(
                mode: .scratch, title: quick ? nil : String(message.content.prefix(48)),
                primaryModel: message.model, initialPrompt: message.content, attachments: message.attachments,
                contextAttachments: message.pills, compareModels: message.comparison,
                returnTo: route.action == .aside ? route.target : nil,
                contextRefs: message.references, skipRecall: route.skipRecall, inWorkspace: standalone,
                focusMain: !quick, linkedSource: newSource, thinkingLevel: message.thinkingLevel, compareEfforts: message.compareEfforts
            )
            if newSource != nil { pendingNewSource = nil }
            if quick { startFreshQuickAsk = false }
        case .clarify: throw ShionRESTError.invalidResponse
        }
    }
}

import ShionProtocol

/// 一段讨论，服务端说它是什么样。本机还没送到的话不放这里。
///
/// 快照整份换掉，从不合并：旧内容以后还会变（卡片在别处被点掉、旧的失败重新答），
/// 自己留着的旧页收不到这些变化。
struct TalkFeed: Sendable {
    enum Result: Equatable {
        case ignored, applied, gone, rewatch
        /// first：新订阅的第 0 份。中途补发的不算，它可能比刚送到的话还早。
        case snapshot(first: Bool)
    }

    private(set) var summary: SessionSummary?
    private(set) var lines: [ShionProtocol.Line] = []
    private(set) var hasOlder = false
    /// 整份换过几次；整段没了也算一次。
    private(set) var version = 0
    private var order = Order()

    /// 重订时带上手上最早那一行，服务端从它给到最后。
    var oldest: String? { lines.first?.id }
    var waiting: Bool { order.waiting }

    mutating func watch(as sub: String) { order.watch(as: sub) }

    mutating func take(_ frame: ServerFrame) -> Result {
        switch frame {
        case .snapshot(let snapshot):
            guard case .session(let view) = snapshot.value else { return .ignored }
            return step(snapshot.sub, snapshot.n, snapshot: true) { feed in
                feed.summary = view.summary; feed.lines = view.lines; feed.hasOlder = view.hasOlder; feed.version += 1
                return .snapshot(first: snapshot.n == 0)
            }
        case .put(let put):
            return step(put.sub, put.n) { feed in
                switch put.item {
                case .summary(let summary): feed.summary = summary
                case .input(let input): feed.put(.input(input))
                case .answer(let answer): feed.put(.answer(answer))
                case .unknown: break
                }
                return .applied
            }
        case .append(let append):
            return step(append.sub, append.n) { $0.add(append) ? .applied : .rewatch }
        case .gone(let gone):
            // 就算中间缺了帧也要马上拿走
            guard order.owns(gone.sub) else { return .ignored }
            let version = version + 1
            self = TalkFeed(); self.version = version
            return .gone
        case .unknown:
            return .rewatch
        }
    }

    private mutating func step(_ sub: String, _ n: Int, snapshot: Bool = false, apply: (inout TalkFeed) -> Result) -> Result {
        switch order.step(sub: sub, n: n, snapshot: snapshot) {
        case .skip: return .ignored
        case .rewatch: return .rewatch
        case .apply:
            // 对不上的那一帧之后，旧的一串都不能再接着画了
            switch apply(&self) { case .rewatch: order.lose(); return .rewatch; case let result: return result }
        }
    }

    /// 同一个号就整行换掉，没有就加在最后。
    private mutating func put(_ line: ShionProtocol.Line) {
        if let i = lines.lastIndex(where: { $0.id == line.id }) { lines[i] = line } else { lines.append(line) }
    }

    /// 接一段字。找不到要接的地方，说明中间漏了什么。
    private mutating func add(_ append: Append) -> Bool {
        guard let i = lines.lastIndex(where: { $0.id == append.answerId }), case .answer(var answer) = lines[i],
              let b = answer.blocks.firstIndex(where: { $0.id == append.blockId }), case .text(var block) = answer.blocks[b] else { return false }
        block.text += append.text
        answer.blocks[b] = .text(block)
        lines[i] = .answer(answer)
        return true
    }
}

extension ShionProtocol.Line {
    var id: String {
        switch self { case .input(let input): input.inputId; case .answer(let answer): answer.answerId; case .unknown: "" }
    }
}
extension ShionProtocol.Block {
    var id: String { switch self { case .text(let block): block.id; case .search(let block): block.id; case .unknown(let block): block.id } }
}

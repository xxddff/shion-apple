import AVFoundation
import Observation
import ShionKit

/// 录课、录会、录网课。整个 App 一个：在哪个画面、开不开窗口都接着录，直到 `stop()`。
@MainActor @Observable public final class Recorder {
    /// 声音从哪里来。文件的左边是麦克风，右边是电脑，次序不能改。
    public enum Source: String, CaseIterable, Codable, Sendable { case microphone, computer }

    /// 一路声音现在的样子。
    public struct Track: Equatable, Sendable {
        /// 开着没有。没给权限的会自己关掉，原因在 `problem`。
        public var isOn = false
        /// 已经多少秒没声音了。
        public var silent = 0
        /// 没开成，或者断了、正在重新接。
        public var problem: Problem?
        public init(isOn: Bool = false, silent: Int = 0, problem: Problem? = nil) { self.isOn = isOn; self.silent = silent; self.problem = problem }
    }

    /// 正在录的这一段，没在录就是空的。
    public private(set) var recording: Recording?
    /// 录了多少秒。
    public private(set) var seconds = 0
    public private(set) var tracks: [Source: Track] = [:]
    /// 现在有多响，0 到 1，一秒变十次。
    public private(set) var levels: [Source: Double] = [:]
    /// 写不进磁盘，收尾没写成的也算。这里有了，就是已经停好了；录到的还在，用 `unfinished(in:)` 找回。
    public private(set) var trouble: Problem?

    @ObservationIgnored private let pickup: @Sendable (Source) -> any Pickup
    @ObservationIgnored private var tape: Tape?
    @ObservationIgnored private var starting: Task<Void, Never>?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var stopping: Task<Recording?, Never>?

    public convenience init() { self.init { DevicePickup($0) } }
    init(pickup: @escaping @Sendable (Source) -> any Pickup) { self.pickup = pickup }

    /// 开始录，从这一刻起就写进 folder。第一次用某一路时系统会问权限，不等用户点完就返回。
    /// 上一段还在收尾的，等它收好再开始。
    public func start(_ sources: Set<Source>, in folder: URL) async {
        _ = await stopping?.value
        guard recording == nil else { return }
        let recording = Recording(id: UUID().uuidString.lowercased(), started: .now)
        self.recording = recording; trouble = nil
        let starting = Task {
            do {
                let tape = try await Tape.begin(recording, in: folder, pickup: pickup)
                for source in sources { await tape.turn(source, on: true) }
                self.tape = tape
                running = Task { [weak self] in
                    // 录着的时候别让 Mac 自己睡着，也别被系统放慢。合上盖子还是会睡
                    let busy = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "recording")
                    await tape.run { look in Task { @MainActor in self?.show(look, of: recording.id) } }
                    ProcessInfo.processInfo.endActivity(busy)
                }
            } catch { self.recording = nil; trouble = Problem(RecorderProblem.unwritable) }
        }
        self.starting = starting
        await starting.value
    }

    /// 录的时候随时开关某一路。另一路不受影响，关着的那一边是静音。
    public func turn(_ source: Source, on: Bool) async { await starting?.value; await tape?.turn(source, on: on) }

    /// 停下，返回录好的这一段。返回了就是写完了，可以退出程序；同时有几处叫停，等的是同一次，拿到的也是同一段。
    /// 哪一路都没开成的，什么也没录到，不留文件，给空的。收尾没写成的，`seconds` 空着，原因在 `trouble`。
    @discardableResult public func stop() async -> Recording? { await end().value }

    private func end() -> Task<Recording?, Never> {
        if let stopping { return stopping }
        let stopping = Task { () -> Recording? in
            defer { self.stopping = nil }
            // 刚点了开始，文件还在建：等它建好再停，一眨眼的事。不等的话，停了以后设备又会自己开起来
            await starting?.value
            guard let tape else { return nil }
            self.tape = nil
            running?.cancel(); await running?.value
            let done = await tape.finish(at: .now), problem = await tape.look.trouble
            // 停好了才说出了什么问题：界面一看到就会去找回，那时这一段不能还算正在录
            recording = nil; seconds = 0; tracks = [:]; levels = [:]; trouble = problem
            if done.sources.isEmpty { try? done.remove(in: tape.folder); return nil }
            return done
        }
        self.stopping = stopping
        return stopping
    }

    /// 上次没停好的：App 被强行结束了，或者断电了。算好各有多长，以后就和正常停下的一样。
    /// 这次读不出多长的，`seconds` 照旧空着，声音不动，下次再叫还会给。刚点开始就没了的，里面什么也没有，顺手收走。
    public func unfinished(in folder: URL) async -> [Recording] {
        var found: [Recording] = []
        for var one in Recording.all(in: folder) where one.seconds == nil && one.id != recording?.id {
            // 只有个文件头，不到一两千字节。录进去一秒就有几千
            if let size = try? one.sound(in: folder).resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 3000 { try? one.remove(in: folder); continue }
            if let length = try? await AVURLAsset(url: one.sound(in: folder)).load(.duration), length.isNumeric { one.seconds = length.seconds; try? one.save(in: folder) }
            found.append(one)
        }
        return found
    }

    /// 预览和截图用：摆出录着的样子，不碰设备，也不写文件。
    public static func posing(seconds: Int, tracks: [Source: Track], levels: [Source: Double] = [:], trouble: Problem? = nil) -> Recorder {
        let recorder = Recorder()
        recorder.recording = Recording(id: "posing", started: .now)
        recorder.seconds = seconds; recorder.tracks = tracks; recorder.levels = levels; recorder.trouble = trouble
        return recorder
    }

    /// id：是哪一段的。上一段的可能来晚了，不能算到这一段头上。
    func show(_ look: Tape.Look, of id: String) {
        guard tape != nil, recording?.id == id else { return }
        if seconds != look.seconds { seconds = look.seconds }
        if tracks != look.tracks { tracks = look.tracks }
        if levels != look.levels { levels = look.levels }
        if look.trouble != nil { _ = end() }
    }
}

/// 没录成的原因，`rawValue` 就是 `Problem.code`。
public enum RecorderProblem: String, CaseIterable, Error {
    case microphoneDenied = "microphone_denied"         // 用户没让用麦克风
    case microphoneMissing = "microphone_missing"       // 这台 Mac 现在没有麦克风，插上就自己接着录
    case computerDenied = "computer_sound_denied"       // 用户没让录电脑的声音
    case deviceFailed = "sound_device_failed"           // 声音设备出错了，过几秒会自己再试，`reason` 是系统的错误号
    case unwritable = "recording_unwritable"            // 写不进磁盘，整段停了，录到的还在

    /// 没给权限的，在系统设置的哪一页改。
    public var settings: URL? {
        let page: String? = switch self { case .microphoneDenied: "Privacy_Microphone"; case .computerDenied: "Privacy_AudioCapture"; default: nil }
        return page.flatMap { URL(string: "x-apple.systempreferences:com.apple.preference.security?" + $0) }
    }
}
extension Problem {
    init(_ reason: RecorderProblem, _ params: [String: String] = [:]) { self.init(code: reason.rawValue, params: params) }
}

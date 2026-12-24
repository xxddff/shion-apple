"""只在试的分支里改：defaults 里写了 try-recording，录音就用造出来的声音，不碰设备、不弹权限。
写法：microphone=voice;computer=quiet。voice 像说话，quiet 没人说话，denied 没给权限，missing 没有麦克风"""
from pathlib import Path
p = Path("Sources/ShionMacSystem/Recorder.swift"); s = p.read_text()
old = "public convenience init() { self.init { DevicePickup($0) } }"
assert s.count(old) == 1
s = s.replace(old, """public convenience init() {
        self.init { source in
            for part in (UserDefaults.standard.string(forKey: "try-recording") ?? "").split(separator: ";") {
                let pair = part.split(separator: "=").map(String.init)
                if pair.count == 2, pair[0] == source.rawValue { return Played(source, pair[1]) }
            }
            return DevicePickup(source)
        }
    }""")
s += """
final class Played: Pickup, @unchecked Sendable {
    private let source: Recorder.Source, kind: String, closed = Mutex(false)
    init(_ source: Recorder.Source, _ kind: String) { self.source = source; self.kind = kind }
    var isCurrent: Bool { true }
    func open(_ hear: @escaping @Sendable (Heard) -> Void) async throws {
        if kind == "denied" { throw source == .microphone ? RecorderProblem.microphoneDenied : .computerDenied }
        if kind == "missing" { throw RecorderProblem.microphoneMissing }
        let loud = kind == "voice"
        Task.detached { [weak self] in
            var at = Moment.now.awake, n = 0
            while let self, !self.closed.withLock({ $0 }) {
                let now = Moment.now.awake
                while at + 0.02 <= now {
                    // 像说话：两秒有声，一秒停
                    let on = loud && (Double(n) / 48000).truncatingRemainder(dividingBy: 3) < 2
                    let samples = (0..<960).map { i -> Float in
                        let t = Double(n + i) / 48000
                        return on ? Float(sin(t * 2 * .pi * 220) * 0.22 * abs(sin(t * 2 * .pi * 3))) : Float.random(in: -0.0004...0.0004)
                    }
                    hear(Heard(samples: samples, from: at, to: at + 0.02)); at += 0.02; n += 960
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }
    func close() { closed.withLock { $0 = true } }
}
"""
if "import Synchronization" not in s: s = s.replace("import Observation\n", "import Observation\nimport Synchronization\n", 1)
p.write_text(s)

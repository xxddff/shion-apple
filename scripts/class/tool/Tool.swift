// 试验用的几样：造教室里的声音、一段段听完、换成读音、边写边读录音文件。
import AppKit
@preconcurrency import AVFoundation
import Foundation
import Speech

@main struct Tool {
    static let begin = ContinuousClock.now
    @MainActor static func main() {
        setvbuf(stdout, nil, _IOLBF, 0)
        let a = Array(CommandLine.arguments.dropFirst())
        // live 要问权限，得像个正经的 App
        if a.first == "live" { NSApplication.shared.setActivationPolicy(.regular); Task { do { try await Live.run(Array(a.dropFirst())) } catch { print("出错", error) }; exit(0) }; NSApplication.shared.run() }
        else { Task { await command(a); exit(0) }; dispatchMain() }
    }

    @concurrent static func command(_ a: [String]) async {
        do {
            switch a.first {
            case "classroom": try await makeClassroom(a[1], a[2], a[3])
            case "batch": try await batch(a[1], a[2], most: Double(a[3])!, Array(a.dropFirst(4)))
            case "read": for line in try String(contentsOfFile: a[1], encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false) { print(reading(String(line), a[2])) }
            case "grow": try await grow(a[1], hours: Double(a[2])!)
            default: print("不认识", a)
            }
        } catch { print("出错", (error as NSError).domain, (error as NSError).code, error); exit(1) }
    }

    static func makeClassroom(_ teacher: String, _ other: String, _ out: String) async throws {
        try await write(classroom(read(URL(filePath: teacher)), read(URL(filePath: other))), to: URL(filePath: out))
    }

    /// 从头到尾一段段听完，能多快就多快。每段一行：从几秒到几秒、用了几秒、识别的进程一共用了几秒处理器、占多少内存；再一种语言一行字。
    /// 后面还能写：new（用新的那种识别），far（离得远），left、right（双声道的哪一边），keep（模型一直留着），loop=几秒（不够长就从头再来，直到这么长）。
    static func batch(_ path: String, _ list: String, most: Double, _ how: [String]) async throws {
        let url = URL(filePath: path), locales = list.split(separator: ",").map { Locale(identifier: String($0)) }
        var sound = try await read(url, side: how.contains("left") ? 0 : how.contains("right") ? 1 : nil)
        let engine: Engine = how.contains("new") ? .new : .old, modules = locales.map { Voice(engine, $0).module }
        if engine == .new, !SpeechTranscriber.isAvailable { return print("出错", "这台 Mac 用不了新的那种") }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) { try await request.downloadAndInstall() }
        let whole = how.first { $0.hasPrefix("loop=") }.flatMap { Double($0.dropFirst(5)) } ?? Double(sound.count) / 16000
        let once = sound.count; if whole * 16000 > Double(once) { sound += sound.prefix(Int(most * 16000)) }        // 接缝那里也够长
        print("开始", path, list, most, how, String(format: "%.0f 秒", whole), usage(), separator: "\t")
        var at = 0, base = 0.0
        while base + Double(at) / 16000 < whole - 0.5 {
            let end = cut(sound, from: at, most: most), start = ContinuousClock.now
            let heard = try await listen(to: sound[at..<end], at: base + Double(at) / 16000, in: locales, engine: engine, hints: how.contains("far") ? [.farField] : [], retention: how.contains("keep") ? .processLifetime : .lingering)
            print("段", String(format: "%.2f\t%.2f\t%.2f", base + Double(at) / 16000, base + Double(end) / 16000, (ContinuousClock.now - start) / .seconds(1)), usage(), separator: "\t")
            for (i, words) in heard.enumerated() {
                print("字", list.split(separator: ",")[i], String(format: "%.2f", sure(words)), words.map { "\($0.text)|\(String(format: "%.2f|%.2f", $0.start, $0.end))|\($0.sure.map { String(format: "%.2f", $0) } ?? "-")" }.joined(separator: "\t"), separator: "\t")
            }
            at = end
            if at >= once { at -= once; base += Double(once) / 16000 }
        }
        print("完了", String(format: "%.1f 秒", (ContinuousClock.now - begin) / .seconds(1)), usage(), separator: "\t")
    }

    /// 识别的进程和这个程序自己，各用了几秒处理器、占多少内存（MB）。
    static func usage() -> String {
        let ps = Process(), out = Pipe(); ps.executableURL = URL(filePath: "/bin/ps"); ps.arguments = ["-Ao", "pid=,time=,rss=,comm="]; ps.standardOutput = out
        guard (try? ps.run()) != nil else { return "-" }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        func seconds(_ time: Substring) -> Double { time.split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) } }
        var parts: [String] = []
        for line in text.split(separator: "\n") {
            let cells = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard cells.count == 4, cells[3].hasSuffix("localspeechrecognition") || Int32(cells[0]) == getpid() else { continue }
            parts.append("\(cells[3].hasSuffix("localspeechrecognition") ? "识别" : "自己") \(String(format: "%.1f", seconds(cells[1]))) 秒 \((Int(cells[2]) ?? 0) / 1024) MB")
        }
        return parts.sorted().joined(separator: "，")
    }

    /// 换成读音，写法不同读法一样的就算对。日文换成罗马字，中文繁体换成简体。
    static func reading(_ text: String, _ language: String) -> String {
        guard language == "ja" else { return text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text }
        let range = CFRangeMake(0, text.utf16.count), tokens = CFStringTokenizerCreate(nil, text as CFString, range, CFOptionFlags(kCFStringTokenizerUnitWordBoundary), CFLocaleCreate(nil, CFLocaleIdentifier("ja" as CFString)))
        var all = ""
        while CFStringTokenizerAdvanceToNextToken(tokens) != [] {
            let token = CFStringTokenizerGetCurrentTokenRange(tokens), latin = CFStringTokenizerCopyCurrentTokenAttribute(tokens, CFOptionFlags(kCFStringTokenizerAttributeLatinTranscription)) as? String
            all += latin ?? (text as NSString).substring(with: NSRange(location: token.location, length: token.length))
        }
        return all
    }

    /// 照录音的写法写一个很长的文件，不收尾，看写到几分钟时读最后半分钟要多久，最后几秒读不读得到。
    static func grow(_ path: String, hours: Double) async throws {
        let url = URL(filePath: path); try? FileManager.default.removeItem(at: url)
        let rate = 48000, writer = try AVAssetWriter(url: url, fileType: .m4a)
        writer.movieFragmentInterval = CMTime(value: 1, timescale: 1)
        let track = writer.inputReceiver(for: AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 64_000]))
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate), channels: 2, interleaved: true)!.formatDescription
        try writer.start(); writer.startSession(atSourceTime: .zero)
        var second = 0
        for stop in [60, 600, 1800, 3600, 7200, 10800] where stop <= Int(hours * 3600) {
            while second < stop {
                // 左边每秒一个音，第几秒就是几赫兹；右边一直没有声音
                let tone = Float(200 + second % 600)
                var mixed = [Float](repeating: 0, count: rate * 2)
                for i in 0..<rate { mixed[i * 2] = sin(Float(i) / Float(rate) * tone * 2 * .pi) * 0.3 }
                let piece = CMReadySampleBuffer(audioDataBuffer: CMReadOnlyDataBlockBuffer(mixed.withUnsafeBytes { Data($0) }), formatDescription: format, sampleCount: rate, presentationTimeStamp: CMTime(value: CMTimeValue(second * rate), timescale: CMTimeScale(rate)))
                while try !track.appendImmediately(CMReadySampleBuffer(piece)) { try await Task.sleep(for: .milliseconds(1)) }
                second += 1
            }
            try await Task.sleep(for: .seconds(1.5))
            let start = ContinuousClock.now, length = try await AVURLAsset(url: url).load(.duration).seconds, asked = ContinuousClock.now
            let left = try await read(url, side: 0, from: Double(stop) - 30, to: Double(stop)), done = ContinuousClock.now
            let right = try await read(url, side: 1, from: Double(stop) - 30, to: Double(stop))
            print("写到 \(stop) 秒：文件说有 \(String(format: "%.2f", length)) 秒，问长度用了 \(String(format: "%.3f", (asked - start) / .seconds(1)))，读最后 30 秒用了 \(String(format: "%.3f", (done - asked) / .seconds(1)))，读到 \(String(format: "%.2f", Double(left.count) / 16000)) 秒，左边 \(loudness(left))，右边 \(loudness(right))")
        }
        _exit(0)        // 不收尾，和被强行结束的一样
    }
}

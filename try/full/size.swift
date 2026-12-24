// 没收尾的录音文件有多大：只有头、录了几秒静音、录了几秒说话那么响的噪音
import AVFoundation
setvbuf(stdout, nil, _IONBF, 0)
for (name, loud) in [("静音", Float(0)), ("很轻", 0.0005), ("噪音", 0.3)] {
    let file = URL(filePath: "/tmp/size-\(UUID()).m4a"), writer = try AVAssetWriter(url: file, fileType: .m4a)
    writer.movieFragmentInterval = CMTime(value: 1, timescale: 1)
    let track = writer.inputReceiver(for: AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 64000]))
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: true)!.formatDescription
    try writer.start(); writer.startSession(atSourceTime: .zero)
    func size() -> Int { (try? URL(filePath: file.path).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1 }
    func length() async -> String { do { let t = try await AVURLAsset(url: file).load(.duration); return "\(t.isNumeric ? "" : "不是数 ")\(t.seconds)" } catch { return "读不出 \((error as NSError).code)" } }
    /// 最外面几层盒子的名字和大小
    func boxes() -> String {
        guard let d = try? Data(contentsOf: URL(filePath: file.path)) else { return "-" }; var i = 0, out: [String] = []
        while i + 8 <= d.count, out.count < 12 { var n = d[i..<i + 4].reduce(0) { $0 << 8 | Int($1) }; let t = String(decoding: d[i + 4..<i + 8], as: UTF8.self); if n == 1, i + 16 <= d.count { n = d[i + 8..<i + 16].reduce(0) { $0 << 8 | Int($1) } }; out.append("\(t) \(n)"); if n < 8 { break }; i += n }
        return out.joined(separator: "、")
    }
    var line = "\(name)：刚建好 \(size())［\(boxes())］长度 \(await length())", at = 0
    usleep(1_500_000); line += "，一秒半后 \(size())［\(boxes())］长度 \(await length())"
    for second in 1...6 {
        for _ in 0..<10 {
            let noise = (0..<9600).map { _ in loud == 0 ? 0 : Float.random(in: -loud...loud) }
            let piece = CMReadySampleBuffer(audioDataBuffer: CMReadOnlyDataBlockBuffer(noise.withUnsafeBytes { Data($0) }), formatDescription: format, sampleCount: 4800, presentationTimeStamp: CMTime(value: CMTimeValue(at), timescale: 48000))
            while try !track.appendImmediately(CMReadySampleBuffer(piece)) { usleep(1000) }
            at += 4800
        }
        usleep(300_000); let length = (try? await AVURLAsset(url: file).load(.duration).seconds).map { String(format: "%.2f", $0) } ?? "读不出"
        line += "；\(second) 秒 \(size())（读得出 \(length)）" + (second == 3 ? "［\(boxes())］" : "")
    }
    print(line)
}

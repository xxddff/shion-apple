// 写文件的已经失败了，再叫它收尾会怎样。用法：fail <小磁盘上的文件夹> <finish|writing|both|none>
import AVFoundation
let folder = URL(filePath: CommandLine.arguments[1]), how = CommandLine.arguments[2], file = folder.appending(path: how + ".m4a")
setvbuf(stdout, nil, _IONBF, 0)
let writer = try AVAssetWriter(url: file, fileType: .m4a)
writer.movieFragmentInterval = CMTime(value: 1, timescale: 1)
let track = writer.inputReceiver(for: AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 64000]))
let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: true)!.formatDescription
try writer.start(); writer.startSession(atSourceTime: .zero)
var at = 0
for _ in 0..<20000 {
    let noise = (0..<9600).map { _ in Float.random(in: -0.5...0.5) }
    let piece = CMReadySampleBuffer(audioDataBuffer: CMReadOnlyDataBlockBuffer(noise.withUnsafeBytes { Data($0) }), formatDescription: format, sampleCount: 4800, presentationTimeStamp: CMTime(value: CMTimeValue(at), timescale: 48000))
    do { if try track.appendImmediately(CMReadySampleBuffer(piece)) { at += 4800 } else { usleep(2000) } } catch { print("\(how)：第 \(at / 48000) 秒写不进，status \(writer.status.rawValue)，\((error as NSError).domain) \((error as NSError).code)"); break }
    if writer.status != .writing { print("\(how)：第 \(at / 48000) 秒 status 变成 \(writer.status.rawValue)，写的那句没报错"); break }
}
if how == "finish" || how == "both" { track.finish(); print("\(how)：track.finish() 过了") }
if how == "writing" || how == "both" { await withCheckedContinuation { done in writer.finishWriting { done.resume() } }; print("\(how)：finishWriting 过了，status \(writer.status.rawValue)，\(String(describing: writer.error.map { ($0 as NSError).code }))") }
print("\(how)：没有被带倒")

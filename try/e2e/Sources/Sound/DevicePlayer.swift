// 从指定的设备放一段声音，第一个样本约好哪一刻响。直接在设备的回调里填，默认设备换来换去也不停，跟着那个设备自己的时钟走。
import AVFoundation
import CoreAudio

public final class DevicePlayer: @unchecked Sendable {
    private var samples: [Float] = [], first: Double?, proc: AudioDeviceIOProcID?
    private let device: AudioHardwareDevice
    public let done = DispatchSemaphore(value: 0)
    /// 第一个样本真的响起的时刻，开机以来的秒数。
    public private(set) var began = 0.0

    /// name：设备名开头，- 是系统默认的那个。
    public init(_ file: URL, on name: String, at start: Double) throws {
        let system = AudioHardwareSystem.shared
        device = try name == "-" ? system.defaultOutputDevice! : system.devices.first { try $0.name.hasPrefix(name) && !$0.outputStreamConfiguration.isEmpty }!
        let sound = try AVAudioFile(forReading: file), buffer = AVAudioPCMBuffer(pcmFormat: sound.processingFormat, frameCapacity: AVAudioFrameCount(sound.length))!
        try sound.read(into: buffer)
        samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        let rate = try device.nominalSampleRate
        AudioDeviceCreateIOProcIDWithBlock(&proc, device.id, DispatchQueue(label: "player", qos: .userInteractive)) { [self] _, _, _, output, time in
            let list = UnsafeMutableAudioBufferListPointer(output), at = AVAudioTime.seconds(forHostTime: time.pointee.mHostTime)
            guard let head = list.first, head.mNumberChannels > 0 else { return }
            let frames = Int(head.mDataByteSize) / 4 / Int(head.mNumberChannels), sample = time.pointee.mSampleTime
            if first == nil {
                let wait = max(0, ((start - at) * rate).rounded())
                guard wait < Double(frames) else { return }
                first = sample + wait; began = at + wait / rate
            }
            // 按设备走到第几个样本取，漏掉一轮就跳过去，不往后拖：量出来的错位只会是录音的，不是它的
            let next = Int(sample - first!)
            for buffer in list {
                let channels = Int(buffer.mNumberChannels), data = buffer.mData!.assumingMemoryBound(to: Float.self)
                for i in 0..<frames where samples.indices.contains(next + i) { for c in 0..<channels { data[i * channels + c] = samples[next + i] } }
            }
            if next >= samples.count { done.signal() }
        }
        try device.start(IOProcID: proc)
    }
}

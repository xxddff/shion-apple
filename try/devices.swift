// 列出这台 Mac 的声音设备，和正在用声音的程序。用法：swift try/devices.swift
import CoreAudio
import Foundation

func get<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ zero: T) -> T? {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<T>.size), value = zero
    return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
}
func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String { get(object, selector, "" as CFString).map { $0 as String } ?? "?" }
func list(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / 4)
    return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr ? ids : []
}
func channels(_ device: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
    var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
    let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16); defer { raw.deallocate() }
    guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw) == noErr else { return 0 }
    return UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self)).reduce(0) { $0 + Int($1.mNumberChannels) }
}

let system = AudioObjectID(kAudioObjectSystemObject)
let input = get(system, kAudioHardwarePropertyDefaultInputDevice, AudioObjectID(0)), output = get(system, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0))
print("默认输入 \(input ?? 0)，默认输出 \(output ?? 0)")
for device in list(system, kAudioHardwarePropertyDevices) {
    let transport = get(device, kAudioDevicePropertyTransportType, UInt32(0)) ?? 0
    let kind = String(bytes: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: transport >> $0) }, encoding: .ascii) ?? "?"
    print("设备 \(device)：\(text(device, kAudioObjectPropertyName)) | \(text(device, kAudioDevicePropertyDeviceUID)) | \(kind) | 进 \(channels(device, kAudioObjectPropertyScopeInput)) 出 \(channels(device, kAudioObjectPropertyScopeOutput)) | \(get(device, kAudioDevicePropertyNominalSampleRate, Float64(0)) ?? 0) Hz")
}
for process in list(system, kAudioHardwarePropertyProcessObjectList) {
    print("程序 \(process)：pid \(get(process, kAudioProcessPropertyPID, pid_t(0)) ?? 0) | \(text(process, kAudioProcessPropertyBundleID)) | 在放 \(get(process, kAudioProcessPropertyIsRunningOutput, UInt32(0)) ?? 9) 在收 \(get(process, kAudioProcessPropertyIsRunningInput, UInt32(0)) ?? 9)")
}
var pid = getpid(), mine = AudioObjectID(0), size = UInt32(4)
var translate = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
let status = AudioObjectGetPropertyData(system, &translate, 4, &pid, &size, &mine)
print("自己 pid \(pid) 对应的声音对象 \(mine)，状态 \(status)")

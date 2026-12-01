import AirvolCore
import AudioToolbox
import CoreAudio
import Foundation

/// `AudioSystem` backed by the CoreAudio HAL. Listener blocks run on `queue`.
final class CoreAudioSystem: AudioSystem {
    private let queue: DispatchQueue

    // CoreAudio four-character codes: vmvc = virtual main volume, vmbc = virtual main balance,
    // volm = per-channel volume scalar. Same set the Hammerspoon version watched.
    private static let volume = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
    private static let balance = kAudioHardwareServiceDeviceProperty_VirtualMainBalance
    private static let observed = [volume, balance, kAudioDevicePropertyVolumeScalar]

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    func defaultOutputDevice() -> DeviceID? {
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    func name(_ device: DeviceID) -> String? {
        string(device, kAudioObjectPropertyName)
    }

    func uid(_ device: DeviceID) -> String? {
        string(device, kAudioDevicePropertyDeviceUID)
    }

    /// CoreAudio uses 0.0–1.0; the guard uses 0–100 like the macOS volume slider.
    func volume(_ device: DeviceID) -> Double? {
        float(device, Self.volume).map { Double($0) * 100 }
    }

    func setVolume(_ device: DeviceID, _ volume: Double) {
        setFloat(device, Self.volume, Float32(volume / 100))
    }

    func balance(_ device: DeviceID) -> Double? {
        float(device, Self.balance).map(Double.init)
    }

    func setBalance(_ device: DeviceID, _ balance: Double) {
        setFloat(device, Self.balance, Float32(balance))
    }

    /// Per-ear volume scalars on the device's left and right stereo channels.
    func channelVolumes(_ device: DeviceID) -> ChannelVolumes? {
        let (left, right) = stereoChannels(device)
        guard let l = float(device, kAudioDevicePropertyVolumeScalar, element: left),
              let r = float(device, kAudioDevicePropertyVolumeScalar, element: right) else { return nil }
        return ChannelVolumes(left: Double(l) * 100, right: Double(r) * 100)
    }

    func setChannelVolumes(_ device: DeviceID, _ volumes: ChannelVolumes) {
        let (left, right) = stereoChannels(device)
        setFloat(device, kAudioDevicePropertyVolumeScalar, Float32(volumes.left / 100), element: left)
        setFloat(device, kAudioDevicePropertyVolumeScalar, Float32(volumes.right / 100), element: right)
    }

    func observeDevice(_ device: DeviceID, onChange: @escaping () -> Void) -> Cancellable {
        let block: AudioObjectPropertyListenerBlock = { _, _ in onChange() }
        // wildcard element: per-channel scalars report on channel elements, not on main
        let addresses = Self.observed.map { Self.address($0, element: kAudioObjectPropertyElementWildcard) }
        let registered = addresses.filter { address in
            var address = address
            return AudioObjectAddPropertyListenerBlock(device, &address, queue, block) == noErr
        }
        return Listener(object: device, addresses: registered, queue: queue, block: block)
    }

    /// Calls `onChange` on `queue` whenever macOS switches the default output device.
    func observeDefaultOutput(onChange: @escaping () -> Void) -> Cancellable {
        let block: AudioObjectPropertyListenerBlock = { _, _ in onChange() }
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        let system = AudioObjectID(kAudioObjectSystemObject)
        let status = AudioObjectAddPropertyListenerBlock(system, &address, queue, block)
        return Listener(object: system, addresses: status == noErr ? [address] : [], queue: queue, block: block)
    }

    // MARK: property access

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput,
                                element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private func string(_ device: DeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = Self.address(selector, scope: kAudioObjectPropertyScopeGlobal)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        guard status == noErr, let value else { return nil }
        // name and UID follow the CoreFoundation copy rule: the caller owns the string
        return value.takeRetainedValue() as String
    }

    /// Channel numbers of the left and right speakers; 1 and 2 when the device does not say.
    private func stereoChannels(_ device: DeviceID) -> (left: UInt32, right: UInt32) {
        var address = Self.address(kAudioDevicePropertyPreferredChannelsForStereo)
        var channels: (UInt32, UInt32) = (1, 2)
        var size = UInt32(MemoryLayout<(UInt32, UInt32)>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &channels)
        return status == noErr ? channels : (1, 2)
    }

    private func float(_ device: DeviceID, _ selector: AudioObjectPropertySelector,
                       element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> Float32? {
        var address = Self.address(selector, element: element)
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    /// Failures are not reported here; the guard verifies every set by reading it back.
    private func setFloat(_ device: DeviceID, _ selector: AudioObjectPropertySelector, _ value: Float32,
                          element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) {
        var address = Self.address(selector, element: element)
        var value = value
        _ = AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
    }
}

/// Removes a set of property listeners when cancelled. CoreAudio needs the same block to remove them.
private final class Listener: Cancellable {
    private let object: AudioObjectID
    private var addresses: [AudioObjectPropertyAddress]
    private let queue: DispatchQueue
    private let block: AudioObjectPropertyListenerBlock

    init(object: AudioObjectID, addresses: [AudioObjectPropertyAddress], queue: DispatchQueue,
         block: @escaping AudioObjectPropertyListenerBlock) {
        self.object = object
        self.addresses = addresses
        self.queue = queue
        self.block = block
    }

    func cancel() {
        for var address in addresses {
            AudioObjectRemovePropertyListenerBlock(object, &address, queue, block)
        }
        addresses = []
    }
}

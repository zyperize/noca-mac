import AppKit
import SwiftUI
import Carbon
import Darwin

@MainActor final class Performance: ObservableObject {
    @Published var highPressure = false
    @Published private(set) var pressure = "Unknown"
    @Published private(set) var appMemory: UInt64 = 0
    @Published private(set) var workerMemory: UInt64?
    @Published var modelStatus = "Not checked"
    @Published var modelOK: Bool?
    @Published private(set) var shortcutStatus = "Not registered"
    private var workerPID: Int32?
    private var timer: Timer?
    private var pressureSource: DispatchSourceMemoryPressure?
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var showWindow: (() -> Void)?

    init() {
        var level: Int32 = 0
        var size = MemoryLayout.size(ofValue: level)
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 {
            pressure = level == 1 ? "Normal" : (level == 2 ? "Warning" : "Critical")
            highPressure = level >= 4
        }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            guard let source else { return }
            let flags = source.data
            Task { @MainActor in
                guard let self else { return }
                self.highPressure = flags.contains(.critical)
                self.pressure = flags.contains(.critical) ? "Critical" : flags.contains(.warning) ? "Warning" : "Normal"
            }
        }
        pressureSource = source
        source.resume()
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
    }

    private func memory(_ pid: Int32) -> UInt64? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        let count = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size)
        return count == size ? info.pti_resident_size : nil
    }

    private func sample() {
        appMemory = memory(getpid()) ?? 0
        workerMemory = workerPID.flatMap { memory($0) }
        // The event source only fires on changes, so re-read the level or a launch-time warning sticks forever.
        var level: Int32 = 0, size = MemoryLayout.size(ofValue: level)
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 {
            highPressure = level >= 4
            pressure = level == 1 ? "Normal" : (level == 2 ? "Warning" : "Critical")
        }
    }

    func track(pid: Int32?) {
        workerPID = pid
        sample()
    }

    func register(_ show: @escaping () -> Void) {
        showWindow = show
        guard hotKey == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let status = GetEventParameter(event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr, key.signature == 0x4E4F4341, key.id == 1 else { return OSStatus(eventNotHandledErr) }
            let instance = Unmanaged<Performance>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in instance.showWindow?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
        guard status == noErr else { shortcutStatus = "Handler unavailable (\(status))"; return }
        let key = EventHotKeyID(signature: 0x4E4F4341, id: 1)
        let registered = RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey | optionKey), key, GetApplicationEventTarget(), 0, &hotKey)
        if registered == noErr {
            shortcutStatus = "Control + Option + Space"
        } else {
            if let eventHandler { RemoveEventHandler(eventHandler) }
            eventHandler = nil
            shortcutStatus = "Shortcut unavailable (\(registered))"
        }
    }

    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
        timer?.invalidate()
        pressureSource?.cancel()
    }
}

struct PerformancePanel: View {
    @ObservedObject var performance: Performance
    var checkModel: () -> Void = {}
    private func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Performance").font(.headline)
            LabeledContent("Memory pressure", value: performance.pressure)
                .foregroundStyle(performance.highPressure ? Color.orange : Color.primary)
            LabeledContent("App resident memory", value: bytes(performance.appMemory))
            LabeledContent("Worker resident memory", value: performance.workerMemory.map(bytes) ?? "Not running")
            LabeledContent("Model check", value: performance.modelStatus)
                .foregroundStyle(performance.modelOK == false ? Color.red : Color.primary)
            Button("Test model now", action: checkModel)
            LabeledContent("Global shortcut", value: performance.shortcutStatus)
        }
    }
}

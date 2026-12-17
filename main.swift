// FireVol: Mac volume keys for audio outputs that have no volume control.
//
// Some outputs (pro audio interfaces such as RME Fireface units, HDMI and
// DisplayPort monitors) give macOS no volume control, so the volume keys do
// nothing. FireVol taps the output with a muted Core Audio process tap
// (macOS 14.2+), applies gain, and plays it back to the same device.
// It is active only while such a device is the default output.

import Cocoa
import CoreAudio
import AudioToolbox

// MARK: - Settings and logging

let bundleID = "io.github.florianfreyd.firevol"
let defaults = UserDefaults.standard   // domain = bundle id
let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/FireVol.log")

func log(_ m: String) {
    let line = "\(Date()) \(m)\n"
    if let h = try? FileHandle(forWritingTo: logURL) {
        h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
    } else {
        try? line.write(to: logURL, atomically: true, encoding: .utf8)
    }
}

// MARK: - Core Audio helpers

let sys = AudioObjectID(kAudioObjectSystemObject)

func addr(_ sel: AudioObjectPropertySelector,
          _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
          _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: element)
}

func getString(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String {
    var a = addr(sel); var s: Unmanaged<CFString>?; var size = UInt32(MemoryLayout<CFString?>.size)
    guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &s) == noErr, let v = s else { return "" }
    return v.takeRetainedValue() as String
}

func defaultOutput() -> AudioObjectID {
    var a = addr(kAudioHardwarePropertyDefaultOutputDevice); var id = AudioObjectID(0); var size = UInt32(4)
    AudioObjectGetPropertyData(sys, &a, 0, nil, &size, &id)
    return id
}

func ownProcessObject() -> AudioObjectID {
    var a = addr(kAudioHardwarePropertyTranslatePIDToProcessObject); var pid = getpid()
    var obj = AudioObjectID(0); var size = UInt32(4)
    AudioObjectGetPropertyData(sys, &a, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &obj)
    return obj
}

/// True when macOS can already set this device's volume (then FireVol stays out of the way).
func hasSystemVolume(_ dev: AudioObjectID) -> Bool {
    let selectors = [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar]
    for sel in selectors {
        for el: UInt32 in [0, 1] {
            var a = addr(sel, kAudioDevicePropertyScopeOutput, el)
            var settable: DarwinBoolean = false
            if AudioObjectHasProperty(dev, &a), AudioObjectIsPropertySettable(dev, &a, &settable) == noErr, settable.boolValue {
                return true
            }
        }
    }
    return false
}

/// Which outputs FireVol controls: the `deviceMatch` setting if set, otherwise every output without a volume control.
func shouldControl(_ dev: AudioObjectID) -> Bool {
    let name = getString(dev, kAudioObjectPropertyName)
    if let match = defaults.string(forKey: "deviceMatch"), !match.isEmpty {
        return name.localizedCaseInsensitiveContains(match)
    }
    return !hasSystemVolume(dev)
}

// MARK: - Audio engine

final class Engine {
    var tapID = AudioObjectID(kAudioObjectUnknown)
    var aggID = AudioObjectID(kAudioObjectUnknown)
    var procID: AudioDeviceIOProcID?
    var target: Float = 1   // gain the audio thread ramps to
    var current: Float = 1
    var running = false
    var deviceName = ""
    // health counters, read by the stats timer
    var mismatches = 0
    var overloads = 0

    func start(device: AudioObjectID) -> Bool {
        stop()
        let uid = getString(device, kAudioDevicePropertyDeviceUID)
        let me = ownProcessObject()

        // Tap the device's own output stream, unmixed, and mute it while tapped.
        // (A stereo mixdown of a multichannel device comes out ~20 dB too quiet.)
        let desc = CATapDescription(excludingProcesses: me == 0 ? [] : [me], deviceUID: uid, stream: 0)
        desc.uuid = UUID(); desc.name = "FireVol"; desc.isPrivate = true
        desc.muteBehavior = .mutedWhenTapped
        let ts = AudioHardwareCreateProcessTap(desc, &tapID)
        guard ts == noErr else { log("tap failed \(ts)"); return false }

        // Private aggregate: the tap as input, the same device as output, one clock.
        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "FireVol",
            kAudioAggregateDeviceUIDKey: "\(bundleID).agg.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        let ag = AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggID)
        guard ag == noErr else { log("aggregate failed \(ag)"); stop(); return false }

        current = target
        let st = AudioDeviceCreateIOProcIDWithBlock(&procID, aggID, nil) { [unowned self] _, inData, _, outData, _ in
            let inBufs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
            let outBufs = UnsafeMutableAudioBufferListPointer(outData)
            for b in outBufs { if let p = b.mData { memset(p, 0, Int(b.mDataByteSize)) } }

            // The tap stream comes after the device's own input streams: use the last input buffer.
            guard let ob = outBufs.first, ob.mNumberChannels > 0, inBufs.count > 0 else { return }
            let ib = inBufs[inBufs.count - 1]
            guard ib.mNumberChannels > 0, let inData = ib.mData else { return }
            let nIn = Int(ib.mNumberChannels)
            let pin = inData.assumingMemoryBound(to: Float.self)
            let outFrames = Int(ob.mDataByteSize) / (4 * Int(ob.mNumberChannels))
            let inFrames = Int(ib.mDataByteSize) / (4 * nIn)
            let frames = min(outFrames, inFrames)
            if outFrames != inFrames { self.mismatches += 1 }
            if frames == 0 { return }

            // Copy every channel 1:1 with a smoothed gain ramp (no zipper noise on volume changes).
            let tgt = self.target; let start = self.current; let step = (tgt - start) / Float(frames)
            var base = 0
            for b in outBufs {
                let n = Int(b.mNumberChannels)
                guard let p = b.mData?.assumingMemoryBound(to: Float.self) else { base += n; continue }
                for c in 0..<n where base + c < nIn {
                    var g = start
                    for f in 0..<frames { g += step; p[f * n + c] = pin[f * nIn + base + c] * g }
                }
                base += n
            }
            self.current = tgt
        }
        let ds = st == noErr ? AudioDeviceStart(aggID, procID) : st
        guard ds == noErr else { log("start failed \(st) \(ds)"); stop(); return false }

        var ov = addr(kAudioDeviceProcessorOverload)
        AudioObjectAddPropertyListenerBlock(aggID, &ov, nil) { [weak self] _, _ in self?.overloads += 1 }
        running = true
        deviceName = getString(device, kAudioObjectPropertyName)
        log("running on \(deviceName)")
        return true
    }

    func stop() {
        if aggID != kAudioObjectUnknown {
            if let p = procID { AudioDeviceStop(aggID, p); AudioDeviceDestroyIOProcID(aggID, p) }
            AudioHardwareDestroyAggregateDevice(aggID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil; aggID = kAudioObjectUnknown; tapID = kAudioObjectUnknown; running = false
    }
}

// MARK: - On-screen volume display

final class HUD {
    private var panel: NSPanel?
    private var label: NSTextField?
    private var bar: NSLevelIndicator?
    private var hideWork: DispatchWorkItem?

    func show(level: Double, muted: Bool, device: String) {
        if panel == nil { build() }
        guard let panel, let label, let bar else { return }
        label.stringValue = muted ? "\(device)  muted" : "\(device)  \(Int((level * 100).rounded()))%"
        bar.doubleValue = muted ? 0 : level * 16
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.minY + 120))
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak panel] in
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; panel?.animator().alphaValue = 0 },
                                                 completionHandler: { panel?.orderOut(nil) })
        }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: w)
    }

    private func build() {
        let size = NSSize(width: 300, height: 64)
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.ignoresMouseEvents = true; p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let fx = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        fx.material = .hudWindow; fx.state = .active; fx.wantsLayer = true; fx.layer?.cornerRadius = 14
        let l = NSTextField(labelWithString: "")
        l.frame = NSRect(x: 16, y: 34, width: size.width - 32, height: 20)
        l.font = .systemFont(ofSize: 13, weight: .medium); l.alignment = .center; l.lineBreakMode = .byTruncatingMiddle
        let b = NSLevelIndicator(frame: NSRect(x: 16, y: 12, width: size.width - 32, height: 14))
        b.levelIndicatorStyle = .discreteCapacity; b.minValue = 0; b.maxValue = 16
        b.fillColor = .white; b.warningValue = 17; b.criticalValue = 17
        fx.addSubview(l); fx.addSubview(b); p.contentView = fx
        panel = p; label = l; bar = b
    }
}

// MARK: - Volume keys

private let NX_KEYTYPE_SOUND_UP: Int = 0
private let NX_KEYTYPE_SOUND_DOWN: Int = 1
private let NX_KEYTYPE_MUTE: Int = 7
private let NX_SYSDEFINED: UInt32 = 14

final class VolumeKeys {
    private var tap: CFMachPort?
    private var retry: Timer?
    let handler: (Int, Bool) -> Bool   // (key, fineStep) -> consumed

    init(handler: @escaping (Int, Bool) -> Bool) { self.handler = handler }

    func start() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(opts) { log("waiting for Accessibility permission (volume keys)") }
        install()
    }

    private func install() {
        let mask = CGEventMask(1 << NX_SYSDEFINED)
        let me = Unmanaged.passUnretained(self).toOpaque()
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: mask, callback: { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let keys = Unmanaged<VolumeKeys>.fromOpaque(info).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = keys.tap { CGEvent.tapEnable(tap: t, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            guard type.rawValue == NX_SYSDEFINED, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else {
                return Unmanaged.passUnretained(event)
            }
            let key = (ns.data1 & 0xFFFF0000) >> 16
            let down = ((ns.data1 & 0xFF00) >> 8) == 0xA
            guard [NX_KEYTYPE_SOUND_UP, NX_KEYTYPE_SOUND_DOWN, NX_KEYTYPE_MUTE].contains(key) else {
                return Unmanaged.passUnretained(event)
            }
            let fine = ns.modifierFlags.contains(.shift) && ns.modifierFlags.contains(.option)
            let consumed: Bool
            consumed = down ? keys.handler(key, fine) : keys.handler(-1, false)   // tap runs on the main run loop
            return consumed ? nil : Unmanaged.passUnretained(event)
        }, userInfo: me)
        guard let tap else {
            // No Accessibility permission yet: try again until it is granted.
            retry?.invalidate()
            retry = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in self?.install() }
            return
        }
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        log("volume keys active")
    }
}

// MARK: - App

final class App: NSObject, NSApplicationDelegate {
    let engine = Engine()
    let hud = HUD()
    var keys: VolumeKeys?
    let dnc = DistributedNotificationCenter.default()
    var level: Double = defaults.object(forKey: "level") as? Double ?? 1.0
    var muted = false
    var restartWork: DispatchWorkItem?
    var rateWatched = Set<AudioObjectID>()
    var lastBad = 0

    /// 16 key steps of 3 dB each, like the system volume; 100% = unity gain (audio untouched).
    func gain() -> Float {
        if muted || level <= 0 { return 0 }
        return Float(pow(10, (-48 * (1 - level)) / 20))
    }

    func apply(feedback: Bool) {
        engine.target = gain()
        defaults.set(level, forKey: "level")
        guard feedback, engine.running else { return }
        hud.show(level: level, muted: muted, device: engine.deviceName)
        let value = muted ? "mute" : "\(Int((level * 100).rounded()))"
        dnc.postNotificationName(.init("\(bundleID).level"), object: value, userInfo: nil, deliverImmediately: true)
    }

    func sync() {
        let dev = defaultOutput()
        let want = shouldControl(dev)
        log("default output: \(getString(dev, kAudioObjectPropertyName)) controlled=\(want)")
        if want && !rateWatched.contains(dev) {
            rateWatched.insert(dev)
            var r = addr(kAudioDevicePropertyNominalSampleRate)
            AudioObjectAddPropertyListenerBlock(dev, &r, .main) { [weak self] _, _ in
                log("sample rate changed"); self?.scheduleSync()
            }
        }
        if want { _ = engine.start(device: dev) } else { engine.stop() }
        apply(feedback: false)
    }

    func scheduleSync() {   // debounce bursts of device / rate notifications
        restartWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.sync() }
        restartWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }

    func step(_ delta: Double) { muted = false; level = min(1, max(0, level + delta)); apply(feedback: true) }
    @objc func up() { step(1.0 / 16) }
    @objc func down() { step(-1.0 / 16) }
    @objc func mute() { muted.toggle(); apply(feedback: true) }

    func applicationDidFinishLaunching(_ n: Notification) {
        // Scriptable from anywhere (Hammerspoon, Shortcuts, shell):
        //   notifications <bundleID>.up / .down / .mute
        for (name, sel) in [("up", #selector(up)), ("down", #selector(down)), ("mute", #selector(mute))] {
            dnc.addObserver(self, selector: sel, name: .init("\(bundleID).\(name)"), object: nil, suspensionBehavior: .deliverImmediately)
        }
        var a = addr(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(sys, &a, .main) { [weak self] _, _ in self?.scheduleSync() }
        var d = addr(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(sys, &d, .main) { [weak self] _, _ in
            // our own aggregate also changes the device list, so only resync while idle
            if self?.engine.running == false { self?.scheduleSync() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleSync()
        }
        // Log only when something goes wrong (dropped frames or CPU overloads).
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            guard let self, self.engine.running else { return }
            let bad = self.engine.mismatches + self.engine.overloads
            if bad != self.lastBad { log("glitches: frameMismatch=\(self.engine.mismatches) overloads=\(self.engine.overloads)") }
            self.lastBad = bad
        }

        if !defaults.bool(forKey: "disableKeys") {
            keys = VolumeKeys { [weak self] key, fine in
                guard let self, self.engine.running else { return false }
                switch key {
                case NX_KEYTYPE_SOUND_UP: self.step(fine ? 1.0 / 64 : 1.0 / 16)
                case NX_KEYTYPE_SOUND_DOWN: self.step(fine ? -1.0 / 64 : -1.0 / 16)
                case NX_KEYTYPE_MUTE: self.mute()
                default: break   // key release: swallow it too so macOS shows no "no volume" HUD
                }
                return true
            }
            keys?.start()
        }
        sync()
    }

    func applicationWillTerminate(_ n: Notification) { engine.stop() }
}

let app = NSApplication.shared
signal(SIGTERM, SIG_IGN)
let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termSource.setEventHandler { NSApp.terminate(nil) }
termSource.resume()
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

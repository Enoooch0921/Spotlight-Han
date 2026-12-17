// Local-only performance harness. Never uses personal files, app preferences or input events.
import Foundation
import AppKit
import CoreText
import CoreImage
import CoreVideo
import Darwin
import HanSearchCore

func uptime() -> Double { ProcessInfo.processInfo.systemUptime }
func writeJSON(_ value: Any, to url: URL) throws {
    try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]).write(to: url, options: .atomic)
}
func resourceSample() -> [String: Any] {
    var r = rusage_info_v6(), t = mach_timebase_info_data_t()
    mach_timebase_info(&t)
    let code = withUnsafeMutablePointer(to: &r) { p in
        p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) }
    }
    let state = OCRResourceState.current()
    var load = [Double](repeating: 0, count: 3); getloadavg(&load, 3)
    return ["time": uptime(), "cpuSeconds": Double(r.ri_user_time + r.ri_system_time) * Double(t.numer) / Double(t.denom) / 1e9,
            "energyJoules": Double(r.ri_energy_nj) / 1e9, "footprintMB": Double(r.ri_phys_footprint) / 1e6,
            "residentMB": Double(r.ri_resident_size) / 1e6, "neuralMB": Double(r.ri_neural_footprint) / 1e6,
            "readBytes": r.ri_diskio_bytesread, "writtenBytes": r.ri_diskio_byteswritten,
            "sampleError": code, "thermal": ProcessInfo.processInfo.thermalState.rawValue,
            "power": String(describing: state.power), "batteryPercent": state.batteryPercent ?? -1,
            "lowPower": state.lowPower, "load1": load[0]]
}
final class Samples: @unchecked Sendable {
    let queue = DispatchQueue(label: "HanOCRBenchmark.metrics", qos: .utility)
    var values: [[String: Any]] = []
    let timer: DispatchSourceTimer
    init() {
        timer = DispatchSource.makeTimerSource(queue: queue)
        values.append(resourceSample())
        timer.schedule(deadline: .now() + .milliseconds(250), repeating: .milliseconds(250))
        timer.setEventHandler { [weak self] in self?.values.append(resourceSample()) }
        timer.resume()
    }
    func finish() -> [[String: Any]] { queue.sync { timer.cancel(); values.append(resourceSample()); return values } }
}

func fixture(_ root: URL) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let width = 2400, height = 1700
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let phrases = ["會議紀錄與保固資料：台灣繁簡全文辨識測試", "设备型号 DL32，项目预算与进度确认。", "Spotlight Han background OCR performance measurement.", "2026年10月21日　合成文件，非個人資料。"]
    for row in 0..<26 {
        ctx.textPosition = CGPoint(x: 95, y: height - 110 - row * 60)
        let a: [NSAttributedString.Key: Any] = [.font: CTFontCreateWithName("PingFangTC-Regular" as CFString, 34, nil), .foregroundColor: CGColor(gray: 0.05, alpha: 1)]
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "\(row + 1). " + phrases[row % phrases.count], attributes: a)), ctx)
    }
    let image = ctx.makeImage()!
    for i in 0..<4 {
        let rep = NSBitmapImageRep(cgImage: image)
        try rep.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent("synthetic-\(i).png"))
    }
    var box = CGRect(x: 0, y: 0, width: 800, height: 566)
    let pdf = CGContext(root.appendingPathComponent("synthetic-scan.pdf") as CFURL, mediaBox: &box, nil)!
    for _ in 0..<8 { pdf.beginPDFPage(nil); pdf.draw(image, in: box); pdf.endPDFPage() }; pdf.closePDF()
    try "Synthetic fixtures only: four PNGs and one eight-page scanned PDF, 12 OCR pages per pass.\n".write(to: root.appendingPathComponent("../FIXTURE.txt"), atomically: true, encoding: .utf8)
}

/// A paced DSP deadline probe, not a CoreAudio device or a Logic project.
final class AudioProbe {
    var x = [Float](repeating: 0, count: 128)
    var y = [Float](repeating: 0, count: 128)
    var z1: [Float], z2: [Float]
    let voices: Int
    init(voices: Int) {
        self.voices = voices; z1 = [Float](repeating: 0, count: voices * 4); z2 = z1
        for i in 0..<128 { x[i] = sin(Float(i) * 0.07) * 0.1 }
    }
    @inline(never) func block() -> Float {
        var checksum: Float = 0
        for voice in 0..<voices {
            y = x
            for section in 0..<4 {
                let index = voice * 4 + section
                var a = z1[index], b = z2[index]
                for i in 0..<128 {
                    let input = y[i], output = input * 0.2 + a
                    a = input * 0.1 - output * 0.1 + b; b = input * 0.1 - output * 0.05
                    y[i] = output
                }
                z1[index] = a; z2[index] = b
            }
            checksum += y[127]
        }
        return checksum
    }
}
func audioProbe(seconds: Double, voices: Int) -> [String: Any] {
    let probe = AudioProbe(voices: voices), period = 128.0 / 48000.0
    let start = uptime(), stop = start + seconds
    var next = start, costs: [Double] = [], lateness: [Double] = [], missed = 0, checksum: Float = 0
    while uptime() < stop {
        let now = uptime(); if next > now { Thread.sleep(forTimeInterval: next - now) }
        let began = uptime(); lateness.append(max(0, began - next))
        checksum += probe.block(); let ended = uptime(); costs.append(ended - began)
        if ended > next + period { missed += 1 }
        next += period
        // Do not replay a backlog after being descheduled; count skipped slots.
        if ended > next + period { let skipped = Int((ended - next) / period); missed += skipped; next += Double(skipped) * period }
    }
    return ["kind": "paced_audio_dsp", "startTime": start, "endTime": uptime(), "duration": uptime()-start, "periodMs": period*1000, "voices": voices,
            "processingMs": costs.map { $0*1000 }, "startLateMs": lateness.map { $0*1000 }, "missedSlots": missed,
            "completedBlocks": costs.count, "checksum": checksum]
}
func videoProbe(seconds: Double) throws -> [String: Any] {
    let bounds = CGRect(x: 0, y: 0, width: 3840, height: 2160)
    let checker = CIFilter(name: "CICheckerboardGenerator", parameters: ["inputWidth": 32.0])!.outputImage!.cropped(to: bounds)
    let context = CIContext(options: [.cacheIntermediates: false])
    var buffer: CVPixelBuffer?
    guard CVPixelBufferCreate(kCFAllocatorDefault, 3840, 2160, kCVPixelFormatType_32BGRA,
          [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer) == kCVReturnSuccess, let buffer else { throw NSError(domain: "VideoProbe", code: 1) }
    func frame(_ n: Int) {
        autoreleasepool {
            let picture = checker.applyingFilter("CIExposureAdjust", parameters: ["inputEV": sin(Double(n)*0.04)*0.2])
                .applyingFilter("CIColorControls", parameters: ["inputSaturation": 1.2, "inputContrast": 1.05])
                .applyingFilter("CIGaussianBlur", parameters: ["inputRadius": 8]).cropped(to: bounds)
            context.render(picture, to: buffer, bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())
            // Force completed pixel access, rather than just timing command submission.
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            if let pointer = CVPixelBufferGetBaseAddress(buffer) { _ = pointer.load(as: UInt32.self) }
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        }
    }
    for i in 0..<10 { frame(i) }
    let period = 1.0/30.0, start = uptime(), stop = start + seconds
    var next = start, costs: [Double] = [], lateness: [Double] = [], missed = 0
    while uptime() < stop {
        let now=uptime(); if next > now { Thread.sleep(forTimeInterval: next-now) }
        let began=uptime(); lateness.append(max(0,began-next)); frame(costs.count)
        let ended=uptime(); costs.append(ended-began)
        if ended > next+period { missed += 1 }
        next += period
        if ended > next+period { let skipped=Int((ended-next)/period); missed += skipped; next += Double(skipped)*period }
    }
    return ["kind":"paced_4k30_ci_filters", "startTime":start, "endTime":uptime(), "duration":uptime()-start, "periodMs":period*1000,
            "processingMs":costs.map{$0*1000}, "startLateMs":lateness.map{$0*1000}, "missedSlots":missed,"completedFrames":costs.count]
}

@main struct OCRBenchmark {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count >= 3 else { fatalError("fixture ROOT | ocr MODE ROOT DB OUT DURATION | probe KIND OUT SECONDS [VOICES] | calibrate OUT") }
        switch args[1] {
        case "fixture": try fixture(URL(fileURLWithPath: args[2])); return
        case "calibrate":
            var observations: [[String: Any]] = [], selected = 32
            for voices in [32,64,128,256,512,1024] {
                let probe = AudioProbe(voices: voices); var costs: [Double] = [], checksum: Float = 0
                for _ in 0..<80 { let start=uptime(); checksum += probe.block(); costs.append(uptime()-start) }
                let average=costs.reduce(0,+)/Double(costs.count)
                observations.append(["voices":voices,"averageMs":average*1000,"checksum":checksum])
                if average < 0.0009 { selected=voices } else { break }
            }
            try writeJSON(["voices":selected,"observations":observations],to:URL(fileURLWithPath:args[2])); return
        case "probe":
            let kind=args[2], output=URL(fileURLWithPath:args[3]), seconds=Double(args[4])!
            let result = try await Task.detached(priority: .userInitiated) {
                if kind == "audio" { return audioProbe(seconds:seconds,voices:Int(args[5])!) }
                return try videoProbe(seconds:seconds)
            }.value
            try writeJSON(result,to:output); return
        case "ocr":
            let mode=args[2], root=URL(fileURLWithPath:args[3]), base=URL(fileURLWithPath:args[4]), output=URL(fileURLWithPath:args[5]), duration=Double(args[6])!
            let samples=Samples(), start=uptime()
            let result = try await Task.detached(priority: .background) { () async throws -> [String: Any] in
                var pages=0, passes=0, issues:[String]=[]
                let scheduler=OCRWorkScheduler {
                    if mode == "blocked" { return .waitingForPower }
                    let state=OCRResourceState.current()
                    if state.lowPower { return .lowPower }
                    if state.thermalElevated { return .cooling }
                    if state.power == .battery && (state.batteryPercent ?? 0) <= 30 { return .lowBattery }
                    return mode == "active" ? .active : .idle
                }
                let cancellation=ProcessCancellation()
                let deadline: DispatchSourceTimer?
                if duration > 0 && mode != "off" {
                    let timer=DispatchSource.makeTimerSource(queue:DispatchQueue.global(qos:.utility))
                    timer.schedule(deadline:.now()+duration)
                    timer.setEventHandler { cancellation.cancel() }; timer.resume(); deadline=timer
                } else { deadline=nil }
                defer { deadline?.cancel() }
                if mode == "off" { try await Task.sleep(for: .seconds(duration)) }
                else {
                    repeat {
                        let index=PersistentDocumentIndex(databaseURL:base.appendingPathComponent("pass-\(passes)/Documents.sqlite"),ocrScheduler:scheduler)
                        var snapshot=DocumentIndexSnapshot()
                        do {
                            snapshot=try index.synchronize(roots:[root],cancellation:cancellation)
                            while snapshot.pendingOCR > 0 && !cancellation.isCancelled {
                                try await Task.sleep(for: .seconds(1))
                                snapshot=try index.synchronize(roots:[root],cancellation:cancellation)
                            }
                        } catch is CancellationError { snapshot=try index.statistics(roots:[root]) }
                        pages += snapshot.ocrPages; issues += snapshot.issues.map{$0.reason.rawValue}; passes += 1
                        if mode == "blocked" || snapshot.deferredOCR > 0 || cancellation.isCancelled { break }
                    } while duration > 0 && uptime()-start < duration
                }
                return ["mode":mode,"pages":pages,"passes":passes,"issues":issues,"duration":uptime()-start]
            }.value
            var report=result
            report["samples"]=samples.finish(); report["runtimeOS"]=ProcessInfo.processInfo.operatingSystemVersionString
            report["note"]="Fixed scheduler branch, real Apple Vision and local index, installed debug Core objects; energy is kernel-attributed process energy, not whole-device power."
            try writeJSON(report,to:output); return
        default: fatalError("Unknown benchmark command")
        }
    }
}

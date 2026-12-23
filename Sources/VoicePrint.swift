import Accelerate
import AVFoundation
import CoreML

/// Tells whether a voice is the owner's. Runs on this Mac with the CAM++ speaker model.
/// A convenience filter, not a lock: a similar voice or a recording can still pass.
final class VoicePrint: @unchecked Sendable {
    static let shared = VoicePrint()
    static let rate = 16000.0
    /// The owner's voice as numbers, and how close a new voice must be. The bar comes from how
    /// alike the owner's own setup clips were, kept within sensible limits.
    struct Owner: Codable { var print: [Float]; var bar: Float; var learned: [[Float]]?; var noisy: [[Float]]? }
    /// How alike a voice was, and what it needed.
    struct Match { var score: Float; var bar: Float; var ok: Bool { score >= bar }; var clearlyOther: Bool { score < bar - 0.1 } }

    private let model: MLModel? = {
        guard let url = Bundle.main.url(forResource: "CamPlusPlus", withExtension: "mlmodelc") else { return nil }
        let c = MLModelConfiguration(); c.computeUnits = .cpuOnly   // The Neural Engine recompiles the model after every app update, which froze Jarvis for up to a minute.
        return try? MLModel(contentsOf: url, configuration: c)
    }()
    private let lock = NSLock()
    private var owner: Owner?

    private static var file: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Siddus Jarvis/voice.json")
    }
    private init() { owner = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode(Owner.self, from: $0) } }

    var available: Bool { model != nil }
    var enrolled: Bool { lock.withLock { owner != nil } }

    /// Saves the average of several clips. Only these numbers are kept, never the recordings.
    func enroll(_ clips: [[Float]]) -> Bool {
        let prints = clips.compactMap(embed)
        guard prints.count == clips.count, prints.count > 1 else { return false }
        func average(_ p: [[Float]]) -> [Float] { Self.unit((0..<p[0].count).map { i in p.reduce(0) { $0 + $1[i] } }) }
        // Compare each clip with the others: they must all sound like one person.
        let own = prints.indices.map { i in Self.dot(prints[i], average(prints.indices.filter { $0 != i }.map { prints[$0] })) }
        guard let worst = own.min(), worst > 0.6 else { return false }
        let new = Owner(print: average(prints), bar: min(0.7, max(0.5, worst - 0.1)),
                        // The same voice with a fan or traffic behind it, so a quiet setup also works in a noisy room.
                        noisy: [Float(0.15), 0.5].map { k in average(clips.compactMap { embed(Self.hiss($0, k)) }) })
        do {
            try FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(new).write(to: Self.file, options: .atomic)
        } catch { return false }
        lock.withLock { owner = new }
        return true
    }
    func forget() { try? FileManager.default.removeItem(at: Self.file); lock.withLock { owner = nil } }

    /// Whether this is the owner. Very short replies like "yes" are harder to judge, so their bar is a
    /// little lower. Nil when there's too little speech to tell.
    func isOwner(_ samples: [Float]) -> Bool? {
        guard enrolled else { return true }
        return match(samples)?.ok
    }
    func match(_ samples: [Float]) -> Match? {
        guard let o = lock.withLock({ owner }), let e = embed(samples) else { return nil }
        let short = Double(Self.trim(samples).count) < Self.rate * 1.2
        return Match(score: ([o.print] + (o.noisy ?? []) + (o.learned ?? [])).map { Self.dot(e, $0) }.max()!, bar: o.bar - (short ? 0.18 : 0))
    }
    /// "That was me": remembers how the owner sounded this time, such as further away or tired.
    /// Refuses a voice that is nothing like the owner's, which is more likely someone else.
    func learn(_ samples: [Float]) -> Bool {
        guard var o = lock.withLock({ owner }), let e = embed(samples), Self.dot(e, o.print) >= 0.25 else { return false }
        o.learned = Array(((o.learned ?? []) + [e]).suffix(6))
        guard let d = try? JSONEncoder().encode(o), (try? d.write(to: Self.file, options: .atomic)) != nil else { return false }
        let new = o
        lock.withLock { owner = new }
        return true
    }
    func hasEnoughSpeech(_ samples: [Float]) -> Bool { Double(Self.trim(samples).count) > Self.rate * 1.5 }

    func embed(_ samples: [Float]) -> [Float]? {
        var speech = Self.trim(samples)
        guard let model, speech.count >= Int(Self.rate * 0.5) else { return nil }
        // The model takes exactly five seconds: repeat short clips, and use the last part of long ones.
        let need = 400 + 499 * 160
        if speech.count > need { speech = Array(speech.suffix(need)) }
        let once = speech
        while speech.count < need { speech += once.prefix(need - speech.count) }
        let f = Self.features(speech)
        guard let input = try? MLMultiArray(shape: [1, 500, 80], dataType: .float16) else { return nil }
        input.withUnsafeMutableBufferPointer(ofType: Float16.self) { p, _ in for i in 0..<f.count { p[i] = Float16(f[i]) } }
        guard let out = try? model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["mel_features": input])),
              let v = out.featureValue(for: "embedding")?.multiArrayValue else { return nil }
        return Self.unit((0..<v.count).map { v[$0].floatValue })
    }

    private static func hiss(_ s: [Float], _ amount: Float) -> [Float] {
        let level = vDSP.rootMeanSquare(s) * amount * 1.732
        return s.map { $0 + Float.random(in: -1...1) * level }
    }
    static func dot(_ a: [Float], _ b: [Float]) -> Float { vDSP.dot(a, b) }
    private static func unit(_ v: [Float]) -> [Float] { vDSP.divide(v, max(1e-9, sqrt(vDSP.sumOfSquares(v)))) }

    /// Drops the quiet parts, so silence doesn't count as part of the voice.
    static func trim(_ s: [Float]) -> [Float] {
        let n = 320
        let levels = stride(from: 0, to: s.count - n + 1, by: n).map { vDSP.rootMeanSquare(s[$0..<$0 + n]) }
        guard let peak = levels.sorted().dropLast(levels.count / 50).last, peak > 0.0005 else { return [] }
        var keep = [Bool](repeating: false, count: levels.count)
        for (i, l) in levels.enumerated() where l > peak * 0.06 { for j in max(0, i - 4)...min(levels.count - 1, i + 4) { keep[j] = true } }
        return keep.enumerated().flatMap { $1 ? Array(s[$0 * n..<($0 + 1) * n]) : [] }
    }

    /// Kaldi-style 80-band log mel features with the mean removed, which is what CAM++ was trained on.
    private static let window: [Float] = (0..<400).map { powf(0.5 - 0.5 * cosf(2 * .pi * Float($0) / 399), 0.85) }
    private static let mel: [[Float]] = {
        func m(_ f: Float) -> Float { 1127 * logf(1 + f / 700) }
        let lo = m(20), step = (m(8000) - lo) / 81
        return (0..<80).map { b in
            let l = lo + Float(b) * step, c = l + step, r = c + step
            return (0..<256).map { k in let x = m(Float(k) * 16000 / 512); return x > l && x < r ? (x <= c ? (x - l) / step : (r - x) / step) : 0 }
        }
    }()
    private static let fft = vDSP.FFT(log2n: 9, radix: .radix2, ofType: DSPSplitComplex.self)!

    static func features(_ s: [Float]) -> [Float] {
        let frames = (s.count - 400) / 160 + 1
        var out = [Float](repeating: 0, count: frames * 80)
        var re = [Float](repeating: 0, count: 256), im = re, power = re
        for t in 0..<frames {
            var x = Array(s[t * 160..<t * 160 + 400])
            x = vDSP.add(-vDSP.mean(x), x)
            for i in stride(from: 399, to: 0, by: -1) { x[i] -= 0.97 * x[i - 1] }
            x[0] -= 0.97 * x[0]
            x = vDSP.multiply(x, window) + [Float](repeating: 0, count: 112)
            re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
                var z = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                x.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &z, 1, 256) }
                fft.forward(input: z, output: &z)
                z.imagp[0] = 0
                vDSP.squareMagnitudes(z, result: &power)
            } }
            for b in 0..<80 { out[t * 80 + b] = logf(max(vDSP.dot(power, mel[b]) / 4, 1.1920929e-7)) }
        }
        for b in 0..<80 {
            var mean: Float = 0
            for t in 0..<frames { mean += out[t * 80 + b] }
            mean /= Float(frames)
            for t in 0..<frames { out[t * 80 + b] -= mean }
        }
        return out
    }
}

/// Keeps the last few seconds of microphone sound in memory, for checking who spoke.
final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var converter: AVAudioConverter?
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: VoicePrint.rate, channels: 1, interleaved: false)!
    private let limit = Int(VoicePrint.rate * 15)

    func append(_ b: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        if converter?.inputFormat != b.format { converter = AVAudioConverter(from: b.format, to: format) }
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(b.frameLength) * VoicePrint.rate / b.format.sampleRate) + 32) else { return }
        var used = false
        converter.convert(to: out, error: nil) { _, status in
            if used { status.pointee = .noDataNow; return nil }
            used = true; status.pointee = .haveData; return b
        }
        guard let d = out.floatChannelData?[0] else { return }
        samples += UnsafeBufferPointer(start: d, count: Int(out.frameLength))
        if samples.count > limit { samples.removeFirst(samples.count - limit) }
    }
    func clear() { lock.withLock { samples.removeAll(keepingCapacity: true) } }
    func last(_ seconds: Double) -> [Float] { lock.withLock { Array(samples.suffix(Int(seconds * VoicePrint.rate))) } }
}

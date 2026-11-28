import AVFoundation

// MARK: - Audiodatei laden/speichern (v1.20.33)
//
// Stephan: Loop-Spur soll WAV-Dateien laden und als WAV ausgeben (z. B. für Logic). Laden liest
// jede Datei, die AVAudioFile kennt (WAV, AIFF, CAF, MP3, M4A …), rechnet auf Stereo und die
// Rate der Anlage um und legt einen neuen Speicher an (Main; nie veröffentlichtes PCM
// beschreiben). Die Taktzahl folgt der Dateilänge im Projekttempo (1…16 Takte); das
// Aufnahmetempo wird so gesetzt, dass die Datei genau diese Takte füllt — die vorhandene
// Zeitdehnung bringt sie dann ins Projekttempo. Länger als 16 Takte: abgeschnitten.

enum AudioLoopFileIO {
    enum ImportError: Error { case unreadable, tooShort, budget, busy }

    /// Takte, die eine Datei von `seconds` bei `barSeconds` ergibt (1…16, gerundet).
    static func bars(seconds: Double, barSeconds: Double) -> Int {
        guard seconds > 0, barSeconds > 0 else { return 1 }
        let b = Int((seconds / barSeconds).rounded())
        return min(AudioLoopStorage.barRange.upperBound, max(1, b))
    }

    static func load(_ url: URL, sampleRate sr: Double, bpm: Double, quartersPerBar q: Double) -> Result<AudioLoopStorage, ImportError> {
        guard sr > 0, bpm > 0, q > 0, let file = try? AVAudioFile(forReading: url) else { return .failure(.unreadable) }
        // Nur so viel lesen, wie 16 Takte im Projekttempo bzw. die Höchstdauer brauchen; die
        // Arbeitspuffer (Quelle, Stereo, umgerechnet) vorher ins Projektbudget (Codex LR-09).
        let fileRate = file.processingFormat.sampleRate
        let need = min(Double(AudioLoopStorage.barRange.upperBound) * q * 60 / bpm, AudioLoopSettings.maxSeconds) + 1
        let readFrames = min(file.length, Int64(need * fileRate))
        let chans = Int(file.processingFormat.channelCount)
        let scratch = Int(readFrames) * 4 * (chans + 2) + Int(Double(readFrames) * sr / max(1, fileRate)) * 8 + (1 << 20)
        guard AudioLoopStorage.reserve(bytes: scratch) else { return .failure(.budget) }
        defer { AudioLoopStorage.release(bytes: scratch) }
        guard readFrames > 0,
              let src = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(readFrames)),
              (try? file.read(into: src, frameCount: AVAudioFrameCount(readFrames))) != nil, src.frameLength > 0
        else { return .failure(.unreadable) }
        // Mono → beide Seiten; mehr als zwei Kanäle: die ersten beiden.
        let stereo: AVAudioPCMBuffer
        if src.format.channelCount == 2 && src.format.commonFormat == .pcmFormatFloat32 && !src.format.isInterleaved {
            stereo = src
        } else {
            guard let fmt = AVAudioFormat(standardFormatWithSampleRate: src.format.sampleRate, channels: 2),
                  let conv = AVAudioConverter(from: src.format, to: fmt),
                  let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: src.frameLength) else { return .failure(.unreadable) }
            if src.format.channelCount == 1 { conv.channelMap = [0, 0] }
            guard (try? conv.convert(to: out, from: src)) != nil else { return .failure(.unreadable) }
            stereo = out
        }
        let pcm: AVAudioPCMBuffer
        if abs(stereo.format.sampleRate - sr) >= 1 {
            guard let c = AudioLoopCodec.convert(stereo, to: sr) else { return .failure(.unreadable) }
            pcm = c
        } else { pcm = stereo }
        guard let ch = pcm.floatChannelData else { return .failure(.unreadable) }
        let n = Int(pcm.frameLength)
        let barSeconds = q * 60 / bpm
        let seconds = Double(n) / sr
        guard seconds >= 0.05 else { return .failure(.tooShort) }
        let bars = Self.bars(seconds: seconds, barSeconds: barSeconds)
        // Datei füllt die Takte genau (Aufnahmetempo daraus); zu lang: Projekttempo, abgeschnitten.
        let fitBPM = Double(bars) * q * 60 / seconds
        let useBPM = (bars == AudioLoopStorage.barRange.upperBound && seconds > Double(bars) * barSeconds) ||
                     !AudioLoopStorage.bpmRange.contains(fitBPM) ? bpm : fitBPM
        let barFrames = Int((q * 60 / useBPM * sr).rounded())
        guard barFrames > 0, AudioLoopStorage.fits(frames: barFrames * bars),
              let st = AudioLoopStorage(bars: bars, sampleRate: sr, bpm: useBPM, barFrames: barFrames)
        else { return .failure(.budget) }
        let copy = min(n, st.frames)
        st.left.write(from: ch[0], at: 0, count: copy)
        st.right.write(from: ch[1], at: 0, count: copy)
        return .success(st)
    }

    /// Schreibt das Material als WAV (24 Bit, Rate des Materials). false bei Fehlern.
    static func exportWAV(_ s: AudioLoopStorage, to url: URL) -> Bool {
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: s.sampleRate, channels: 2),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(s.frames)),
              let ch = buf.floatChannelData else { return false }
        buf.frameLength = AVAudioFrameCount(s.frames)
        s.left.read(into: ch[0], from: 0, count: s.frames)
        s.right.read(into: ch[1], from: 0, count: s.frames)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: s.sampleRate,
                                       AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 24,
                                       AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        do {
            try? FileManager.default.removeItem(at: url)
            let f = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try f.write(from: buf)
            return true
        } catch { return false }
    }
}

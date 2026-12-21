import Foundation
import AVFoundation

// MARK: - Import einer Audiodatei für die lineare Spur (v1.20.175)
//
// Das Vorladen rechnet keine Abtastrate um. Beim Import entsteht deshalb eine Kopie in der Rate des Ausgangs
// (CAF, Float32, Stereo) im FoF-Ordner „Audiodateien“; die Region verweist auf die Kopie. Läuft außerhalb von
// Main (Lesen, Umrechnen, Schreiben).

enum LinearAudioImport {
    enum Failure: Error { case unreadable, noFolder, conversion, empty, noOutput }

    /// Kopie von `url` in `rate` nach `folder`. Rückgabe: Datei und Länge in Frames.
    static func convert(_ url: URL, rate: Double, into folder: URL) throws -> (url: URL, frames: Int) {
        let src: AVAudioFile
        do { src = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false) }
        catch { throw Failure.unreadable }
        guard let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: false)
        else { throw Failure.conversion }
        let base = url.deletingPathExtension().lastPathComponent
        // Name vormerken: zwei Importe gleichen Namens wählen nie dieselbe Datei (Codex R9b-10).
        let dst = LinearAudioController.reserve(folder: folder, base: base)
        defer { LinearAudioController.release(dst) }
        let out: AVAudioFile
        do {
            out = try AVAudioFile(forWriting: dst, settings: outFormat.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        } catch { try? FileManager.default.removeItem(at: dst); throw Failure.conversion }
        var finished = false
        defer { if !finished { try? FileManager.default.removeItem(at: dst) } }   // jeder Fehler danach räumt auf (R9d-10)
        let inFormat = src.processingFormat
        guard let conv = AVAudioConverter(from: inFormat, to: outFormat) else { throw Failure.conversion }
        if inFormat.channelCount == 1 { conv.channelMap = [0, 0] }      // Mono auf beide Seiten
        let chunk: AVAudioFrameCount = 16_384
        guard let inBuf = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: chunk),
              let outBuf = AVAudioPCMBuffer(pcmFormat: outFormat,
                                            frameCapacity: AVAudioFrameCount(Double(chunk) * rate / inFormat.sampleRate) + 64)
        else { throw Failure.conversion }
        var written = 0, ended = false, readFailed = false
        while true {
            var err: NSError?
            let status = conv.convert(to: outBuf, error: &err) { _, outStatus in
                if ended { outStatus.pointee = .endOfStream; return nil }
                // Dateiende vor dem Lesen prüfen: komprimierte Dateien (m4a/AAC) melden ein Lesen am Ende als Fehler
                // statt mit null Frames (Stephan 15.12.2026, FTFR.m4a).
                if src.framePosition >= src.length { ended = true; outStatus.pointee = .endOfStream; return nil }
                do { try src.read(into: inBuf, frameCount: chunk) } catch {
                    if src.framePosition >= src.length { ended = true; outStatus.pointee = .endOfStream; return nil }
                    readFailed = true; ended = true
                }
                if inBuf.frameLength == 0 { ended = true; outStatus.pointee = .endOfStream; return nil }
                outStatus.pointee = .haveData
                return inBuf
            }
            if status == .error || err != nil || readFailed { try? FileManager.default.removeItem(at: dst); throw Failure.conversion }
            if outBuf.frameLength > 0 {
                do { try out.write(from: outBuf) } catch { try? FileManager.default.removeItem(at: dst); throw Failure.conversion }
                written += Int(outBuf.frameLength)
            }
            if status == .endOfStream || (status == .inputRanDry && ended) { break }
        }
        guard written > 0 else { throw Failure.empty }
        finished = true
        return (dst, written)
    }
}

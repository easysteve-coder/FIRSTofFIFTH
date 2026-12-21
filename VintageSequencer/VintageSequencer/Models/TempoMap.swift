import Foundation

/// Unveränderliche Puls↔Zeit-Abbildung des Stücks (Etappe 8a, Schritt 3; Codex 43/44): Abschnitte mit eigenem Tempo,
/// kumulierte Sekunden ab Song-Puls 0 und die Umkehrung. Gerechnet wird ungerundet in Sekunden; gerundet wird erst bei
/// der Umrechnung in Ausgabe- oder Dateiframes. Eine reguläre Tempokante ist stetig: die Zeit an der Kante ist von
/// beiden Seiten gleich. Vor dem Anfang und hinter dem Ende setzt sich die erste bzw. letzte Steigung fort.
struct TempoMap: Equatable {
    struct Segment: Equatable {
        let startPulse: Int
        let startSeconds: Double
        let secondsPerPulse: Double
        var bpm: Double { 60.0 / (secondsPerPulse * Double(MIDITime.pulsesPerQuarter)) }
    }

    /// Fassung (Sitzung/Karte): Anker, Reader-Aufträge und Take-Belege nennen sie, damit keine abgelöste Fassung
    /// durchrutscht.
    let version: UInt64
    /// Aufsteigend nach `startPulse`, das erste bei 0, benachbarte mit verschiedenem Tempo.
    let segments: [Segment]
    let totalPulses: Int

    static func secondsPerPulse(bpm: Double) -> Double {
        60.0 / (min(SongScene.bpmRange.upperBound, max(SongScene.bpmRange.lowerBound, bpm)) * Double(MIDITime.pulsesPerQuarter))
    }

    /// Abschnitte als Paare (Startpuls, BPM), aufsteigend ab 0 (Tests, Prüfstand).
    init(version: UInt64, tempi: [(pulse: Int, bpm: Double)], totalPulses: Int = 0) {
        self.version = version
        self.totalPulses = totalPulses
        var segs: [Segment] = []
        for t in tempi {
            let spp = Self.secondsPerPulse(bpm: t.bpm)
            let sec = segs.last.map { $0.startSeconds + Double(t.pulse - $0.startPulse) * $0.secondsPerPulse } ?? 0
            segs.append(Segment(startPulse: t.pulse, startSeconds: sec, secondsPerPulse: spp))
        }
        segments = segs.isEmpty ? [Segment(startPulse: 0, startSeconds: 0, secondsPerPulse: Self.secondsPerPulse(bpm: 120))] : segs
    }

    /// Ein Tempo für das ganze Stück.
    init(version: UInt64, bpm: Double, totalPulses: Int = 0) {
        self.version = version
        self.totalPulses = totalPulses
        segments = [Segment(startPulse: 0, startSeconds: 0, secondsPerPulse: Self.secondsPerPulse(bpm: bpm))]
    }

    /// Aus den Abschnitten des Arrangements; `tempo(scene)` liefert das aufgelöste BPM der Szene (> 0).
    init(version: UInt64, layout: ArrangementLayout, tempo: (Int) -> Double) {
        self.version = version
        totalPulses = layout.totalPulses
        var segs: [Segment] = []
        var seconds = 0.0
        for s in layout.sections {
            let spp = Self.secondsPerPulse(bpm: tempo(s.scene))
            if let last = segs.last {
                seconds = last.startSeconds + Double(s.startPulse - last.startPulse) * last.secondsPerPulse
                if last.secondsPerPulse == spp { continue }
            }
            segs.append(Segment(startPulse: s.startPulse, startSeconds: seconds, secondsPerPulse: spp))
        }
        if segs.isEmpty { segs = [Segment(startPulse: 0, startSeconds: 0, secondsPerPulse: Self.secondsPerPulse(bpm: tempo(0)))] }
        segments = segs
    }

    /// Abschnitt, in dem `pulse` liegt (an einer Kante: der rechte).
    func segmentIndex(atPulse pulse: Double) -> Int {
        var lo = 0, hi = segments.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if Double(segments[mid].startPulse) <= pulse { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// Rohfunktionen: Vorbedingung endliche Eingabe; der Renderpfad nutzt die geprüften Frame-Varianten.
    func seconds(atPulse pulse: Double) -> Double {
        let s = segments[segmentIndex(atPulse: pulse)]
        return s.startSeconds + (pulse - Double(s.startPulse)) * s.secondsPerPulse
    }

    func pulse(atSeconds seconds: Double) -> Double {
        var lo = 0, hi = segments.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if segments[mid].startSeconds <= seconds { lo = mid } else { hi = mid - 1 }
        }
        let s = segments[lo]
        return Double(s.startPulse) + (seconds - s.startSeconds) / s.secondsPerPulse
    }

    /// Tempo am Puls (rechts der Kante).
    func bpm(atPulse pulse: Double) -> Double { segments[segmentIndex(atPulse: pulse)].bpm }

    /// Frame bei `sampleRate` (gerundet, erst hier; halbe Frames von null weg). nil bei ungültiger Rate oder Lage
    /// (nicht endlich, außerhalb ±2^52 Frames) — der Aufrufer geht in seinen Fehlerpfad (Codex 45).
    func frame(atPulse pulse: Double, sampleRate: Double) -> Int64? {
        guard sampleRate.isFinite, sampleRate >= 1, pulse.isFinite else { return nil }
        let f = (seconds(atPulse: pulse) * sampleRate).rounded()
        guard f.isFinite, abs(f) < 4_503_599_627_370_496 else { return nil }
        return Int64(f)
    }

    /// Umkehrung (R46-04): gleicher Bereich wie der Hinweg (|frame| < 2^52), Rate mindestens 1 Hz, Ergebnis endlich.
    func pulse(atFrame frame: Int64, sampleRate: Double) -> Double? {
        guard sampleRate.isFinite, sampleRate >= 1, frame.magnitude < 4_503_599_627_370_496 else { return nil }
        let p = pulse(atSeconds: Double(frame) / sampleRate)
        return p.isFinite ? p : nil
    }
}

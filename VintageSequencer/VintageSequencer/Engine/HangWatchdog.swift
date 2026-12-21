import Foundation
import AppKit
import os

/// Hängerwächter (v1.20.316): ein eigener Thread prüft alle 0,5 s, ob Main noch Aufträge abarbeitet. Steht Main
/// länger als `threshold`, schreibt er einmal je Hänger die letzten Spuren (Bedienschritte, Engine-Vorgänge) ins
/// Systemprotokoll, Kategorie „hang“; beim Ende des Hängers die Dauer. Lesen:
/// `log show --predicate 'subsystem == "com.firstoffifth.sequencer" AND category == "hang"' --last 1h`
///
/// Spuren schreiben Main und Hintergrundthreads über `HangWatchdog.mark` — nie Echtzeit-Threads (Sperre).
final class HangWatchdog: @unchecked Sendable {
    static let shared = HangWatchdog()
    static let log = Logger(subsystem: "com.firstoffifth.sequencer", category: "hang")

    let threshold: TimeInterval = 2
    private let lock = NSLock()
    private var crumbs: [(time: Date, text: String)] = []
    private static let keep = 12
    /// Absendezeit der offenen Anfrage an Main (Systemuptime, Sekunden).
    private var pingSent: TimeInterval = 0
    private var pingOpen = false
    private var reported = false
    private var stallStart: TimeInterval = 0
    private var thread: Thread?
    private var eventMonitor: Any?

    /// Spur setzen (Main oder Hintergrund, nie Echtzeit).
    static func mark(_ text: @autoclosure () -> String) { shared.add(text()) }

    private func add(_ text: String) {
        lock.lock()
        crumbs.append((Date(), text))
        if crumbs.count > Self.keep { crumbs.removeFirst(crumbs.count - Self.keep) }
        lock.unlock()
    }

    /// Start auf Main (App-Start). Zweiter Aufruf ohne Wirkung.
    @MainActor func start() {
        guard thread == nil else { return }
        // Bedienschritte: Klick/Taste mit Fenster und getroffener Ansicht. Das Ereignis wird nicht verbraucht.
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { e in
            HangWatchdog.mark(Self.describe(e))
            return e
        }
        let t = Thread { [weak self] in self?.run() }
        t.name = "fof.hang-watchdog"
        t.qualityOfService = .utility
        thread = t
        t.start()
    }

    private static func describe(_ e: NSEvent) -> String {
        let kind: String
        switch e.type {
        case .leftMouseDown: kind = "Klick"
        case .rightMouseDown: kind = "Rechtsklick"
        default: kind = "Taste \(e.charactersIgnoringModifiers ?? "?")\(e.modifierFlags.contains(.command) ? " ⌘" : "")"
        }
        let window = e.window?.title ?? "?"
        var view = ""
        if let w = e.window, let content = w.contentView {
            let hit = content.hitTest(content.convert(e.locationInWindow, from: nil))
            view = hit.map { " " + String(describing: type(of: $0)) } ?? ""
        }
        return "\(kind) in „\(window)“\(view)"
    }

    private func run() {
        while true {
            Thread.sleep(forTimeInterval: 0.5)
            let now = ProcessInfo.processInfo.systemUptime
            lock.lock()
            let sendPing = !pingOpen
            if sendPing { pingOpen = true; pingSent = now }
            // Ab dem Absenden gemessen: schläft dieser Thread selbst länger (App Nap), ist das kein Hänger von Main.
            let stalled = sendPing ? 0 : now - pingSent
            let report = stalled > threshold && !reported
            if report { reported = true; stallStart = pingSent }
            let trail = report ? crumbs : []
            lock.unlock()
            if sendPing {
                DispatchQueue.main.async { [weak self] in self?.beat() }
            }
            if report {
                let now = Date()
                let lines = trail.map { String(format: "-%.1f s %@", now.timeIntervalSince($0.time), $0.text) }
                Self.log.error("Main reagiert seit \(stalled, format: .fixed(precision: 1), privacy: .public) s nicht. Letzte Spuren: \(lines.joined(separator: " | "), privacy: .public)")
            }
        }
    }

    private func beat() {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let was = reported ? now - stallStart : 0
        pingOpen = false
        reported = false
        lock.unlock()
        if was > 0 {
            Self.log.error("Main reagiert wieder nach \(was, format: .fixed(precision: 1), privacy: .public) s")
        }
    }
}

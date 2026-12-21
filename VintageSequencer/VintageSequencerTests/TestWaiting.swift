import Foundation

/// Wartet, bis `done` gilt, höchstens `seconds` Sekunden, in denen Main ansprechbar war (v1.20.316).
///
/// Im Volllauf belegen synchrone Messungen Main bis zu 40 s (Hängerwächter, Kategorie „hang“). Eine Frist nach der
/// Uhr lief dabei ab, und die Schleife gab auf, bevor die längst eingereihten Main-Aufträge (Ladeabschluss,
/// Vorberechnung) liefen. Hier zählt je Runde höchstens `step + 0,25 s`; nach einer Blockade läuft mindestens eine
/// weitere Runde, die zuvor eingereihte Aufträge vorlässt.
@MainActor func waitUntil(_ seconds: Double, step: UInt64 = 20_000_000, _ done: () -> Bool) async throws {
    var budget = seconds
    var last = ProcessInfo.processInfo.systemUptime
    while !done(), budget > 0 {
        try await Task.sleep(nanoseconds: step)
        let now = ProcessInfo.processInfo.systemUptime
        budget -= min(now - last, Double(step) / 1e9 + 0.25)
        last = now
    }
}

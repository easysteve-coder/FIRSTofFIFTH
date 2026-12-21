import Foundation
import QuartzCore

/// Diagnose für Layout-Endlosschleifen (v1.20.482, Hänger beim Ziehen eines Pattern-Clips am iMac): nur mit
/// `defaults write com.firstoffifth.sequencer layoutDiagnose -bool YES` aktiv. Schreibt je Body-Auswertung der
/// beobachteten Ansichten Zeit und Änderungsgrund (`_printChanges`) nach ~/Library/Logs/FIRSTofFIFTH-layout.txt.
enum LayoutDiag {
    static let on: Bool = {
        guard UserDefaults.standard.bool(forKey: "layoutDiagnose") else { return false }
        let path = NSHomeDirectory() + "/Library/Logs/FIRSTofFIFTH-layout.txt"
        FileManager.default.createFile(atPath: path, contents: Data("start\n".utf8))
        // `_printChanges` schreibt auf stdout: auf die Datei umlenken.
        let fd = open(path, O_WRONLY | O_APPEND)
        guard fd >= 0 else { return false }
        fflush(stdout)
        dup2(fd, STDOUT_FILENO)
        close(fd)
        setvbuf(stdout, nil, _IOLBF, 0)
        return true
    }()
    private static var lines = 0

    /// Main. Wahr, wenn der Aufrufer `_printChanges()` ausgeben soll (höchstens 200 000 Zeilen).
    static func mark() -> Bool {
        guard on, lines < 200_000 else { return false }
        lines += 1
        print(String(format: "%.3f", CACurrentMediaTime()), terminator: " ")
        return true
    }
}

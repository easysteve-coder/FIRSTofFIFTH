import AppKit
import SwiftUI
import Combine

// MARK: - Dokument-Undo mit Transportvertrag (v1.20.65, Codex R19/R20)
//
// Das Projekt hat einen eigenen Undo-Verlauf (`DocumentUndoManager`), den die Engine selbst
// erzeugt; Bearbeitungsfelder (Textfelder) behalten den des Fensters. Menü „Rückgängig/
// Wiederholen“, ⌘Z und ⇧⌘Z laufen über `UndoMenuItems`: bei aktivem Textfeld an das Textfeld,
// sonst an den Projektverlauf.
//
// Ein Schritt, der eine Taktart ändert oder ein ganzes Pattern tauscht, darf nur laufen, solange
// Main den ruhenden Transport besitzt (Taktvertrag „nur im Stillstand“, Entscheidung Stephan).
// Die Gruppe trägt dafür ein Kennzeichen am Aktionsnamen (`TransportUndoTag`; die Kennzeichen-API
// `setActionUserInfoValue` gibt es erst ab macOS 15). Gilt für die ganze Gruppe: jedes spätere
// `setActionName` derselben Gruppe behält es (`setActionName` überschrieben), gleich in welcher
// Reihenfolge die Teile registriert werden. `undo()`/`redo()` entscheiden VOR dem Ausführen:
// ohne Besitz bleibt alles, wie es ist.

enum TransportUndoTag: String {
    /// Taktart oder ganzes Pattern: nur unter Besitz des ruhenden Transports.
    case quiet = "\u{2060}"

    static func mark(_ name: String) -> String { plain(name) + quiet.rawValue }
    static func plain(_ name: String) -> String {
        var n = name
        while n.unicodeScalars.last == "\u{2060}" { n.unicodeScalars.removeLast() }
        return n
    }
    static func isMarked(_ name: String) -> Bool { name.unicodeScalars.last == "\u{2060}" }
}

final class DocumentUndoManager: UndoManager {
    weak var engine: SequencerEngine?
    let menuState = UndoMenuState()
    /// Die gerade offene Gruppe braucht den Transportvertrag.
    private var groupNeedsQuiet = false
    private var observers: [NSObjectProtocol] = []

    override init() {
        super.init()
        let nc = NotificationCenter.default
        // Eine neue oberste Gruppe beginnt (auch automatisch nach Ereignis): Kennzeichen gilt nicht
        // weiter. Ob die Mitteilung vor oder nach dem Zählen kommt, ist nicht festgelegt: ≤ 1.
        // Produktivcode öffnet keine eigenen Gruppen; verschachtelt gibt es nur in Tests.
        observers.append(nc.addObserver(forName: .NSUndoManagerDidOpenUndoGroup, object: self, queue: nil) { [weak self] _ in
            guard let self, self.groupingLevel <= 1 else { return }
            self.groupNeedsQuiet = false
            self.groupHasActions = false
            self.sealed = false
        })
        // Menütitel nie synchron aus einer Mitteilung (R21-02: `canRedo` postet selbst einen
        // Checkpoint): zusammengefasst im nächsten Main-Durchlauf.
        for n in [NSNotification.Name.NSUndoManagerCheckpoint, .NSUndoManagerDidUndoChange,
                  .NSUndoManagerDidRedoChange, .NSUndoManagerDidCloseUndoGroup] {
            observers.append(nc.addObserver(forName: n, object: self, queue: nil) { [weak self] _ in
                self?.scheduleMenuRefresh()
            })
        }
    }

    private var menuRefreshPending = false
    /// Während der Auffrischung: deren eigene Abfragen (`canUndo`/`canRedo` posten einen
    /// Checkpoint) planen keine weitere ein (R22-02).
    private var refreshingMenu = false
    #if DEBUG
    private(set) var _menuRefreshCount = 0
    #endif
    private func scheduleMenuRefresh() {
        guard !menuRefreshPending, !refreshingMenu else { return }
        menuRefreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.menuRefreshPending = false
            self.refreshMenu()
        }
    }

    override func removeAllActions() {
        super.removeAllActions()
        groupNeedsQuiet = false
        groupHasActions = false
        sealed = false
        scheduleMenuRefresh()
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    /// Die offene Gruppe braucht den Transportvertrag (aus `registerReversibleUndo`).
    /// Gilt bis zum Schließen der obersten Gruppe (Mitteilung, auch bei Gruppen nach Ereignis).
    func noteNeedsQuiet() { groupNeedsQuiet = true }

    /// Die offene Ereignisgruppe hat schon einen benannten Schritt (jede Registrierung über `registerReversibleUndo`
    /// setzt einen Namen).
    private var groupHasActions = false
    /// Schließt eine schon belegte Ereignisgruppe, damit der nächste Schritt eine eigene bekommt (Performance-Übernahme
    /// im Stoppabschluss nach einem MIDI-Take, R36-05). Leere Gruppen blieben als leerer Undo-Schritt stehen: daher nur
    /// bei belegter Gruppe.
    func closeUsedEventGroup() {
        guard groupingLevel == 1, groupHasActions else { return }
        super.endUndoGrouping(); super.beginUndoGrouping()
    }

    /// Die offene Gruppe ist abgeschlossen (Performance-Übernahme, R37-04): der nächste Schritt im selben Ereignis
    /// bekommt eine eigene Gruppe. Erst dann wird geteilt — ein sofortiges Neuöffnen hinterließe eine leere Gruppe,
    /// die als wirkungsloser Undo-Schritt stehen bliebe (gemessen).
    private var sealed = false
    func sealGroup() { sealed = groupingLevel == 1 }
    /// Vor jeder Registrierung (`registerReversibleUndo`) und vor jeder Untergruppe (`beginUndoGrouping`, R38-02):
    /// teilt nur auf Ebene 1; sonst bleibt die Versiegelung bestehen.
    func openIfSealed() {
        guard sealed, groupingLevel == 1 else { return }
        sealed = false
        super.endUndoGrouping(); super.beginUndoGrouping()
    }
    override func beginUndoGrouping() {
        openIfSealed()
        super.beginUndoGrouping()
    }
    /// Eintrag in der offenen Gruppe (aus `registerReversibleUndo`; ein Name allein ist keiner, R38).
    func noteRegistered() { groupHasActions = true }

    override func setActionName(_ actionName: String) {
        super.setActionName(groupNeedsQuiet ? TransportUndoTag.mark(actionName) : TransportUndoTag.plain(actionName))
    }

    // `undoNestedGroup` bleibt unberührt: `undo()` ruft es intern auf, die Prüfung ist dann schon
    // geschehen (R21-03); FoF ruft es nicht selbst auf.
    override func undo() { guarded(redo: false) { super.undo() } }
    override func redo() { guarded(redo: true) { super.redo() } }

    /// Genau eine Entscheidung je Befehl, vor dem nativen Undo/Redo.
    private func guarded(redo: Bool, _ op: () -> Void) {
        guard let engine, Thread.isMainThread else { op(); return }
        // Eben beendete Loop-Aufnahmen zuerst auf den Stapel (R3-02, R20-05/R21-03): einmal hier,
        // nicht mehr in der Will-Mitteilung. Dann gilt die Prüfung für die Gruppe, die wirklich
        // zurückgenommen wird; auch ein erster Take über leerem Stapel ist dann da.
        guard engine.prepareDocumentUndo() else { NSSound.beep(); return }
        guard redo ? canRedo : canUndo else { NSSound.beep(); return }
        let name = redo ? redoActionName : undoActionName
        if TransportUndoTag.isMarked(name) {
            engine.performTransportUndo(op)
        } else {
            op()
        }
        scheduleMenuRefresh()
    }

    func refreshMenu() {
        refreshingMenu = true
        defer { refreshingMenu = false }
        #if DEBUG
        _menuRefreshCount += 1
        #endif
        let u = canUndo ? undoMenuTitle(forUndoActionName: TransportUndoTag.plain(undoActionName)) : nil
        let r = canRedo ? redoMenuTitle(forUndoActionName: TransportUndoTag.plain(redoActionName)) : nil
        if menuState.undoTitle != u { menuState.undoTitle = u }
        if menuState.redoTitle != r { menuState.redoTitle = r }
    }
}

/// Menütitel von Rückgängig/Wiederholen (nur das Menü beobachtet sie).
final class UndoMenuState: ObservableObject {
    @Published var undoTitle: String?
    @Published var redoTitle: String?
}

/// Ansichten registrieren Projektschritte im Projektverlauf, nicht im Fensterverlauf. Jede
/// Hosting-Wurzel mit Projektschreibzugriff setzt ihn ausdrücklich (R21-05); ohne: kein Undo.
private struct DocumentUndoKey: EnvironmentKey {
    static let defaultValue: UndoManager? = nil
}
extension EnvironmentValues {
    var documentUndo: UndoManager? {
        get { self[DocumentUndoKey.self] }
        set { self[DocumentUndoKey.self] = newValue }
    }
}

/// Bearbeiten ▸ Rückgängig/Wiederholen: Textfeld im Fokus → dessen Verlauf, sonst das Projekt.
struct UndoMenuItems: View {
    let document: DocumentUndoManager
    @ObservedObject var state: UndoMenuState
    let s: Str

    var body: some View {
        Button(state.undoTitle ?? s.undoMenuPlain) { route(redo: false) }
            .keyboardShortcut("z", modifiers: .command)
        Button(state.redoTitle ?? s.redoMenuPlain) { route(redo: true) }
            .keyboardShortcut("z", modifiers: [.command, .shift])
    }

    /// Textfeld im Fokus: dessen eigener Verlauf (natives `undo:`); fehlt ein Empfänger, Signalton.
    /// Sonst der Projektverlauf — auch aus einem Plug-in-Fenster, wie in Logic.
    private func route(redo: Bool) {
        if NSApp.keyWindow?.firstResponder is NSText {
            if !NSApp.sendAction(Selector((redo ? "redo:" : "undo:")), to: nil, from: nil) { NSSound.beep() }
            return
        }
        redo ? document.redo() : document.undo()
    }
}

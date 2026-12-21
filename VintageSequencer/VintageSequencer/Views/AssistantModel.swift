import Foundation
import AppKit
import Combine

// MARK: - AssistantModel (v1.20.54, KI-Assistent; Chat seit v1.20.70)
//
// Chat: jede Nachricht ist ein Wunsch mit eigener Sitzung (höchstens drei Anfragen: die erste plus
// selbsttätige Fehlerkorrekturen). Das letzte gültige Rezept geht als Grundlage mit, damit
// Folgewünsche („Bass tiefer“) darauf aufbauen. Keine Rückfrage vor dem Senden (Stephan, v1.20.70).
// Generation gegen veraltete Ergebnisse. Senden im Hintergrund; Prüfen und Übernehmen auf Main.
// Nichts wird ohne Klick auf „Übernehmen“ geladen.

@MainActor final class AssistantModel: ObservableObject {
    enum Route: String, CaseIterable {
        case claudeCode, codex, mistral, server, copy
        /// Programm des Wegs (nil = Server oder Kopieren).
        var program: AssistantCLIAdapter.Kind? {
            switch self {
            case .claudeCode: return .claudeCode; case .codex: return .codex; case .mistral: return .mistral
            case .server, .copy: return nil
            }
        }
        var sends: Bool { self != .copy }
    }

    enum State: Equatable {
        case idle
        case sending
        case checking
        case adopting
        case adoptBusy
        case adoptMeterWhilePlaying
        case copied(used: Int)
        case repairCopied(used: Int)
        case proposal
        case repair([String])
        case failed(AssistantError)
        case unreadable(ProjectAssistant.AnswerError)
        case wishInvalid
        case needRequest
        case limitReached
        case sessionEnded
        case cancelled
        case channelsChanged
        case adopted
        case adoptFailed
        /// Vor der Übernahme ließ sich der Stand nicht als Version sichern (v1.20.78): nichts übernommen.
        case versionFailed
        /// Bauen nach Plan, Pattern für Pattern (v1.20.92): Schritt k von n beginnt.
        case buildingStep(Int, Int)
    }

    /// Arbeitsweise bei einem neuen Projekt (v1.20.92).
    enum Workflow: String, CaseIterable {
        /// Eigener Server: Plan, dann Pattern für Pattern; Programme: Plan, dann in einem Zug.
        case auto
        case oneShot, plan, stepwise
    }
    /// Worauf die laufende Anfrage antwortet.
    private enum Pending { case recipe, plan, piece(Int) }

    enum ProgramStatus: Equatable { case checking, ready, problem(AssistantError) }

    /// Ein Eintrag im Chat.
    struct ChatEntry: Identifiable {
        enum Kind {
            case user(String)
            case proposal(ProjectAssistant.Proposal)
            /// Die KI korrigiert ihr Rezept selbst (Fehlerliste).
            case repairing([String])
            case status(State)
            case sound(AssistantSoundReport)
            /// Plan der KI (v1.20.92) mit Klangvorschlägen je Spur.
            case plan(AssistantPlan, [String: [String]])
        }
        let id = UUID()
        let kind: Kind
    }

    /// Sendet über Programm oder Server; Tests ersetzen ihn.
    typealias Sender = @Sendable (Destination, [AssistantMessage]) async throws -> String
    typealias StatusChecker = @Sendable (AssistantCLIAdapter.Kind) async -> ProgramStatus

    /// Empfänger eines Sendens, auf Main festgelegt.
    enum Destination: Sendable, Equatable {
        case program(AssistantCLIAdapter.Kind, model: String = "", effort: String = "medium")
        case server(AssistantEndpoint, model: String, forceShape: Bool = false)
    }

    static let routeKey = "assistantRoute"
    static let serverBaseKey = "assistantServerBase"
    static let serverModelKey = "assistantServerModel"
    static let serverForceShapeKey = "assistantServerForceShape"
    static let claudeModelKey = "assistantClaudeModel"
    static let codexModelKey = "assistantCodexModel"
    static let codexEffortKey = "assistantCodexEffort"
    static let codexOwnSettingsKey = "assistantCodexOwnSettings"
    static let reuseChannelsKey = "assistantReuseChannels"
    static let workflowKey = "assistantWorkflow"
    static let drumsKey = "assistantDrums"
    /// Leer oder ungültig = Vorgabemodell des Programms.
    nonisolated static func cleanModel(_ s: String) -> String {
        let m = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return AssistantCLIAdapter.isValidModel(m) ? m : ""
    }
    static let notesKey = "assistantNotes"
    static let showLiveKey = "assistantShowLive"

    @Published var route: Route { didSet { guard route != oldValue else { return }; defaults.set(route.rawValue, forKey: Self.routeKey); endSession(); refreshProgramStatus() } }
    @Published var target: AssistantTarget = .newProject { didSet { guard target != oldValue else { return }; endSession(); lastRecipe = nil } }
    /// Eigener Server (OpenAI-kompatibel), z. B. `https://server:8443/v1`.
    @Published var serverBase: String { didSet { guard serverBase != oldValue else { return }; defaults.set(serverBase, forKey: Self.serverBaseKey); serverCheck = nil; endSession() } }
    /// Mitlesen (v1.20.79): was die KI gerade schreibt bzw. denkt, im Chat aufgeklappt.
    @Published var showLive: Bool { didSet { guard showLive != oldValue else { return }; defaults.set(showLive, forKey: Self.showLiveKey) } }
    /// Laufender Stand der Anfrage; eigenes Objekt, damit nur die Warteanzeige neu zeichnet.
    let live = AssistantLiveState()
    /// Zuletzt gemeldetes Modell je Weg (v1.20.81), für „Aktiv: …“ im Kopf.
    @Published private(set) var lastModels: [Route: String] = [:]
    /// Vibes eingestelltes Modell, gelesen beim Prüfen des Programms (nicht bei jedem Zeichnen).
    @Published private(set) var vibeModel: String?

    /// Was im Kopf steht: das gemeldete Modell, beim Server das eingestellte, bei Vibe seine Einstellung.
    var activeModel: String? {
        if let m = lastModels[route] { return m }
        switch route {
        case .server: let m = serverModel.trimmingCharacters(in: .whitespaces); return m.isEmpty ? nil : m
        case .mistral: return vibeModel
        case .claudeCode: let m = Self.cleanModel(claudeModel); return m.isEmpty ? nil : m
        case .codex: let m = codexChoice.model; return m.isEmpty ? nil : m
        default: return nil
        }
    }
    /// Hinweise für die KI (v1.20.77), gehen mit jeder Anfrage mit.
    @Published var notes: String { didSet { guard notes != oldValue else { return }; defaults.set(notes, forKey: Self.notesKey); endSession() } }
    /// Rezeptform am eigenen Server erzwingen (v1.20.86), Vorgabe aus.
    @Published var serverForceShape: Bool { didSet { guard serverForceShape != oldValue else { return }; defaults.set(serverForceShape, forKey: Self.serverForceShapeKey) } }
    /// Modell für Claude Code und Codex (v1.20.87), leer = Vorgabe des Programms.
    @Published var claudeModel: String { didSet { guard claudeModel != oldValue else { return }; defaults.set(claudeModel, forKey: Self.claudeModelKey); lastModels[.claudeCode] = nil; endSession() } }
    @Published var codexModel: String { didSet { guard codexModel != oldValue else { return }; defaults.set(codexModel, forKey: Self.codexModelKey); lastModels[.codex] = nil; endSession() } }
    /// Arbeitsweise (v1.20.92), Vorgabe automatisch.
    @Published var workflow: Workflow { didSet { guard workflow != oldValue else { return }; defaults.set(workflow.rawValue, forKey: Self.workflowKey); endSession() } }
    /// Was für die nächste Nachricht gilt: Planen nur für ein neues Projekt über einen sendenden Weg.
    var effectiveWorkflow: Workflow {
        guard target == .newProject, route.sends else { return .oneShot }
        if workflow == .auto { return route == .server ? .stepwise : .plan }
        return workflow
    }
    /// Offener Plan: Eingaben ändern ihn, „Bauen“ setzt ihn um.
    @Published private(set) var openPlan: AssistantPlan?
    @Published private(set) var planEntry: UUID?
    private var pending: Pending = .recipe
    private var planConversation: [AssistantMessage] = []
    private var planContext: AssistantContext?
    private var planCandidates: [String: [String]] = [:]
    private var planPicks: [AssistantContext.CatalogPick] = []
    private var buildPlan: AssistantPlan?
    private var buildPlanJSON = ""
    private var buildFirst: [String: Any]?
    private var buildPatterns: [[String: Any]] = []
    /// Neues Projekt: Kanäle des offenen Projekts weiterverwenden (v1.20.91, Vorgabe aus: eigene Kanäle).
    @Published var reuseChannels: Bool { didSet { guard reuseChannels != oldValue else { return }; defaults.set(reuseChannels, forKey: Self.reuseChannelsKey); endSession() } }
    /// Drums (v1.20.91): "" = KI entscheidet, "channel:Name" = dieser Kanal (behält sein Kit),
    /// "plugin:Hersteller: Name" = dieses Instrument in einem neuen Kanal.
    @Published var drumChoice: String { didSet { guard drumChoice != oldValue else { return }; defaults.set(drumChoice, forKey: Self.drumsKey); endSession() } }
    /// Modell und Nachdenken wie in Codex selbst eingestellt (v1.20.88, Vorgabe an).
    @Published var codexOwnSettings: Bool { didSet { guard codexOwnSettings != oldValue else { return }; defaults.set(codexOwnSettings, forKey: Self.codexOwnSettingsKey); lastModels[.codex] = nil; endSession() } }
    /// Liest die eigene Codex-Einstellung; Tests ersetzen sie.
    var codexSettingsReader: () -> (model: String?, effort: String?) = { AssistantCLIAdapter.codexUserSettings() }
    /// Was an Codex geht: eigene Einstellung oder die Felder in FoF.
    var codexChoice: (model: String, effort: String) {
        if codexOwnSettings {
            let own = codexSettingsReader()
            return (own.model ?? "", own.effort ?? "medium")
        }
        return (Self.cleanModel(codexModel), codexEffort)
    }
    @Published var codexEffort: String { didSet { guard codexEffort != oldValue else { return }; defaults.set(codexEffort, forKey: Self.codexEffortKey); endSession() } }
    @Published var serverModel: String { didSet { guard serverModel != oldValue else { return }; defaults.set(serverModel, forKey: Self.serverModelKey); endSession() } }
    /// Eingabefeld des Chats; Senden übernimmt den Text als Wunsch und leert das Feld.
    @Published var wish = ""
    @Published private(set) var chat: [ChatEntry] = []
    /// Eintrag des aktuellen Vorschlags (nur dort stehen Übernehmen/Verwerfen).
    @Published private(set) var proposalEntry: UUID?
    @Published var answer = "" { didSet { guard answer != oldValue, !settingAnswer else { return }; answerChanged() } }
    @Published private(set) var state: State = .idle
    @Published private(set) var requestsUsed = 0
    @Published private(set) var proposal: ProjectAssistant.Proposal?
    @Published private(set) var programStatus: ProgramStatus?
    /// Ergebnis von „Verbindung prüfen“ (v1.20.71): Modelle des Servers oder der Fehler.
    enum ServerCheck: Equatable { case checking, models([String]), failed(AssistantError) }
    @Published private(set) var serverCheck: ServerCheck?
    typealias ModelLister = @Sendable (AssistantEndpoint) async throws -> [String]
    private let modelLister: ModelLister
    private var serverCheckTask: Task<Void, Never>?
    /// Belegte Plätze, beim Öffnen des Fensters erfasst (Anzeige in der Zielwahl).
    @Published private(set) var usedSlots: Set<Int> = []

    private weak var engine: SequencerEngine?
    private let defaults: UserDefaults
    private let sender: Sender
    private let statusChecker: StatusChecker
    private let copy: (String) -> Void
    private let contextProvider: () -> AssistantContext
    /// Klangkatalog (v1.20.75); nil in Tests und ohne Katalog.
    private let catalog: SoundCatalog?

    private var conversation: [AssistantMessage] = []
    /// Wunsch der laufenden Sitzung und letztes gültiges Rezept des Gesprächs.
    private var sessionWish = ""
    /// Kanäle, die das neue Projekt dieser Sitzung behält (v1.20.91).
    private var frozenKeep: Set<UUID>?
    private var lastRecipe: Data?
    /// Dokument, zu dem `lastRecipe` gehört (R26-06).
    private var lastRecipeDocument: Int?
    /// Klangaufträge der eigenen Übernahmen; nur deren Berichte erscheinen im Chat (R26-06).
    private var soundTokens: Set<UUID> = []
    private var soundSink: AnyCancellable?
    private var frozenRequest: String?
    private var frozenContext: AssistantContext?
    private var repairText: String?
    private var settingAnswer = false
    private var generation = 0
    private var statusGeneration = 0
    private var task: Task<Void, Never>?
    private var statusTask: Task<Void, Never>?

    init(engine: SequencerEngine?, defaults: UserDefaults = .standard,
         context: (() -> AssistantContext)? = nil,
         catalog: SoundCatalog? = nil,
         sender: @escaping Sender = { try await AssistantModel.deliver($0, $1) },
         statusChecker: @escaping StatusChecker = { await AssistantModel.checkProgram($0) },
         modelLister: @escaping ModelLister = { try await AssistantServer.listModels($0) },
         copy: @escaping (String) -> Void = { NSPasteboard.general.clearContents(); NSPasteboard.general.setString($0, forType: .string) }) {
        self.engine = engine; self.defaults = defaults; self.sender = sender
        self.statusChecker = statusChecker; self.copy = copy; self.modelLister = modelLister
        self.contextProvider = context ?? { [weak engine] in engine?.assistantContext() ?? AssistantContext() }
        self.catalog = catalog
        catalog?.load()
        let stored = Route(rawValue: defaults.string(forKey: Self.routeKey) ?? "")
        route = stored ?? (AssistantCLIAdapter.isSupported(.claudeCode) ? .claudeCode : .copy)
        serverBase = defaults.string(forKey: Self.serverBaseKey) ?? ""
        serverModel = defaults.string(forKey: Self.serverModelKey) ?? ""
        serverForceShape = defaults.bool(forKey: Self.serverForceShapeKey)
        claudeModel = defaults.string(forKey: Self.claudeModelKey) ?? ""
        codexModel = defaults.string(forKey: Self.codexModelKey) ?? ""
        codexOwnSettings = defaults.object(forKey: Self.codexOwnSettingsKey) as? Bool ?? true
        reuseChannels = defaults.bool(forKey: Self.reuseChannelsKey)
        workflow = Workflow(rawValue: defaults.string(forKey: Self.workflowKey) ?? "") ?? .auto
        drumChoice = defaults.string(forKey: Self.drumsKey) ?? ""
        let effort = defaults.string(forKey: Self.codexEffortKey) ?? "medium"
        codexEffort = AssistantCLIAdapter.codexEfforts.contains(effort) ? effort : "medium"
        notes = defaults.string(forKey: Self.notesKey) ?? ""
        showLive = defaults.bool(forKey: Self.showLiveKey)
        refreshProgramStatus()
        refreshSlots()
        soundSink = engine?.rack.soundReports.receive(on: DispatchQueue.main).sink { [weak self] report in
            guard let self, let t = report.token, self.soundTokens.remove(t) != nil else { return }
            self.chat.append(ChatEntry(kind: .sound(report)))
        }
    }

    // MARK: Programme und Server

    nonisolated static func deliver(_ destination: Destination, _ messages: [AssistantMessage]) async throws -> String {
        switch destination {
        case .program(let kind, let model, let effort):
            guard let executable = AssistantCLIAdapter.locate(kind) else { throw AssistantError.programMissing }
            return try await AssistantCLIAdapter(kind: kind, executable: executable, model: model, effort: effort).send(messages)
        case .server(let endpoint, let model, let forceShape):
            // Die Sitzung gehört genau dieser Anfrage und endet mit ihr (Codex R13-06).
            let session = AssistantServer.makeSession()
            defer { session.invalidateAndCancel() }
            var server = AssistantServer(endpoint: endpoint, model: model)
            server.forceRecipeShape = forceShape
            return try await server.send(messages, session: session)
        }
    }

    nonisolated static func checkProgram(_ kind: AssistantCLIAdapter.Kind) async -> ProgramStatus {
        guard AssistantCLIAdapter.isSupported(kind) else { return .problem(.unsupportedSystem) }
        guard let executable = AssistantCLIAdapter.locate(kind) else { return .problem(.programMissing) }
        do {
            switch try await AssistantCLIAdapter(kind: kind, executable: executable).checkLogin() {
            case .subscription: return .ready
            case .notSignedIn: return .problem(.notSignedIn)
            case .notSubscription: return .problem(.notSubscription)
            }
        } catch let e as AssistantError { return .problem(e) }
        catch { return .problem(.programFailed) }
    }

    func refreshProgramStatus() {
        if route == .mistral { vibeModel = AssistantCLIAdapter.vibeActiveModel() }
        statusGeneration += 1
        statusTask?.cancel()                         // alte Prüfung beenden, auch beim Wechsel weg vom Programm (R12-07)
        statusTask = nil
        guard let kind = route.program else { programStatus = nil; return }
        programStatus = .checking
        let mine = statusGeneration, checker = statusChecker
        statusTask = Task { [weak self] in
            let status = await checker(kind)
            guard let self, self.statusGeneration == mine else { return }
            self.programStatus = status
        }
    }

    func refreshSlots() { usedSlots = contextProvider().usedSlots }

    /// Server erreichbar? Liefert seine Modelle zur Auswahl. Ist genau eins da und noch keins
    /// gewählt, wird es eingetragen.
    func checkServer() {
        serverCheckTask?.cancel()
        let endpoint: AssistantEndpoint
        do { endpoint = try AssistantEndpoint.parse(serverBase) }
        catch { serverCheck = .failed(.invalidAddress); return }
        serverCheck = .checking
        let lister = modelLister, base = serverBase
        serverCheckTask = Task { [weak self] in
            let result: ServerCheck
            do { result = .models(try await lister(endpoint)) }
            catch let e as AssistantError { result = .failed(e) }
            catch { result = .failed(.transport) }
            guard let self, !Task.isCancelled, self.serverBase == base else { return }
            self.serverCheck = result
            if case .models(let list) = result, list.count == 1,
               self.serverModel.trimmingCharacters(in: .whitespaces).isEmpty { self.serverModel = list[0] }
        }
    }

    /// Installierte Instrumente und Effekte neu lesen (beim Aufklappen des Chats).
    func refreshInstalled() {
        _ = engine?.rack.installedInstruments(refresh: true)
        _ = engine?.rack.installedEffects(refresh: true)
    }

    // MARK: Abfragen für die Ansicht

    var isBusy: Bool { state == .sending || state == .checking || state == .adopting }
    var canRepair: Bool { repairText != nil && requestsUsed < ProjectAssistant.maximumRequests && !isBusy }
    var canAdopt: Bool { proposal != nil && !isBusy && engine != nil }

    // MARK: Empfänger

    /// Empfänger des gewählten Wegs; nil beim Kopieren. Wirft bei unbrauchbarer Serveradresse.
    func destination() throws -> Destination? {
        switch route {
        case .claudeCode: return .program(.claudeCode, model: Self.cleanModel(claudeModel))
        case .codex: let c = codexChoice; return .program(.codex, model: c.model, effort: c.effort)
        case .mistral: return .program(.mistral)
        case .copy: return nil
        case .server:
            let endpoint = try AssistantEndpoint.parse(serverBase)
            let model = serverModel.trimmingCharacters(in: .whitespacesAndNewlines)
            guard AssistantCLIAdapter.isValidModel(model) else { throw AssistantError.invalidModel }
            return .server(endpoint, model: model, forceShape: serverForceShape)
        }
    }

    // MARK: Anfrage bauen

    /// Kanäle, die ein neues Projekt behält (v1.20.91): alle, oder nur der gewählte Drum-Kanal.
    func newProjectKeep(_ context: AssistantContext) -> Set<UUID>? {
        guard target == .newProject, !reuseChannels else { return nil }
        if drumChoice.hasPrefix("channel:") {
            let name = String(drumChoice.dropFirst("channel:".count))
            return Set(context.channels.filter { $0.name == name }.map(\.id))
        }
        return []
    }

    /// Der Satz zur Drum-Wahl für die KI (leer = sie entscheidet).
    static func drumsRule(_ choice: String, context: AssistantContext) -> String {
        if choice.hasPrefix("channel:") {
            let name = String(choice.dropFirst("channel:".count))
            guard let ch = context.channels.first(where: { $0.name == name }) else { return "" }
            return "Play every drum track on the instrument channel \"\(ch.name)\"" + (ch.plugin.map { " (\($0))" } ?? "")
                + ". It already holds the user's drum kit: do not load another instrument or preset into it."
        }
        if choice.hasPrefix("plugin:") {
            let label = String(choice.dropFirst("plugin:".count))
            guard context.installed.contains(where: { $0.label == label }) else { return "" }
            if let ch = context.channels.first(where: { $0.name == "Drums" }), ch.plugin != nil {
                return "Play every drum track on the instrument channel \"Drums\"."
            }
            return "Play every drum track on one new instrument channel \"Drums\" with \(label) (load it in \"instruments\")."
        }
        return ""
    }

    /// Auswahl für die Drums in den Einstellungen: vorhandene Instrumentenkanäle, dann installierte Instrumente.
    func drumOptions() -> [(tag: String, label: String)] {
        let c = contextProvider()
        var out: [(String, String)] = c.channels.map { ("channel:" + $0.name, $0.name + ($0.plugin.map { " · " + $0 } ?? "")) }
        out += c.installed.map { ("plugin:" + $0.label, $0.label) }
        if !drumChoice.isEmpty, !out.contains(where: { $0.0 == drumChoice }) {
            out.insert((drumChoice, String(drumChoice.drop { $0 != ":" }.dropFirst())), at: 0)
        }
        return out
    }

    private func buildRequest() -> String? {
        var context = contextProvider()
        context.drums = Self.drumsRule(drumChoice, context: context)
        let keep = newProjectKeep(context)
        context = context.keepingChannels(keep)
        frozenKeep = keep
        context.notes = notes
        if case .extendPattern(let slot) = target { context.existing = engine?.assistantExistingPattern(slot) }
        context.catalog = Self.catalogPicks(for: sessionWish, installed: context.installed, catalog: catalog)
        // Ein Rezept aus einem anderen Projekt ist keine Grundlage mehr (R26-06).
        if lastRecipeDocument != context.document { lastRecipe = nil }
        switch ProjectAssistant.request(wish: sessionWish, context: context, target: target, previous: lastRecipe) {
        case .success(let text):
            frozenRequest = text; frozenContext = context
            return text
        case .failure:
            finish(.wishInvalid)
            return nil
        }
    }

    /// Klänge aus dem Katalog, die zum Wunsch passen (v1.20.75), samt SysEx-Paket. Leer ohne Katalog.
    static func catalogPicks(for wish: String, installed: [AssistantContext.Installed],
                             catalog: SoundCatalog?) -> [AssistantContext.CatalogPick] {
        guard let catalog, catalog.isAvailable else { return [] }
        let keys = Set(installed.map(\.ref.componentKey))
        return catalog.assistantPicks(for: wish, installedKeys: keys).compactMap { s in
            catalog.loadData(for: s).map { AssistantContext.CatalogPick(sound: s, data: $0) }
        }
    }

    // MARK: Chat

    /// Ein Zustand, der im Chat stehen bleibt (Fehler, Hinweise, Ergebnis).
    private func finish(_ s: State) {
        state = s
        switch s {
        case .idle, .sending, .checking, .adopting, .proposal: break
        default: chat.append(ChatEntry(kind: .status(s)))
        }
    }

    /// Neuer Chat: Verlauf und Grundlage weg.
    func clearChat() {
        endSession()
        chat = []; lastRecipe = nil; lastRecipeDocument = nil; proposalEntry = nil; soundTokens = []
        state = .idle
    }

    /// Nimmt das Eingabefeld als neuen Wunsch (neue Sitzung).
    private func takeWish() -> Bool {
        let text = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        endSession()
        sessionWish = text
        wish = ""
        chat.append(ChatEntry(kind: .user(text)))
        return true
    }

    // MARK: Senden

    /// Return im Eingabefeld: senden bzw. beim Kopieren die Anfrage kopieren.
    func submit() { route.sends ? send() : copyRequest() }

    func send() {
        guard !isBusy, route.sends else { return }
        do { guard try destination() != nil else { return } }
        catch let e as AssistantError { finish(.failed(e)); return }
        catch { finish(.failed(.invalidAddress)); return }
        if openPlan != nil { revisePlan(); return }
        if proposal != nil, lastRecipe != nil { reviseProposal(); return }
        guard takeWish() else { return }
        requestsUsed = 0; conversation = []
        if effectiveWorkflow != .oneShot { startPlan(); return }
        guard let text = buildRequest() else { return }
        pending = .recipe
        dispatch([AssistantMessage(.user, text)])
    }

    // MARK: Plan (v1.20.92)

    /// Synths des Katalogs, die installiert sind (die KI beschreibt ihre Klänge in Worten).
    private func catalogSynths(_ installed: [AssistantContext.Installed]) -> [String] {
        guard let catalog, catalog.isAvailable else { return [] }
        let keys = Set(installed.map(\.ref.componentKey))
        return Array(Set(catalog.sounds.filter { keys.contains($0.componentKey ?? "") }.map(\.synth))).sorted()
    }

    private func startPlan() {
        guard sessionWish.count <= ProjectAssistant.maximumWishCharacters else { finish(.wishInvalid); return }
        var context = contextProvider()
        context.drums = Self.drumsRule(drumChoice, context: context)
        let keep = newProjectKeep(context)
        context = context.keepingChannels(keep)
        frozenKeep = keep
        context.notes = notes
        planContext = context
        pending = .plan
        dispatch([AssistantMessage(.user, AssistantPlan.request(wish: sessionWish, context: context,
                                                                 catalogSynths: catalogSynths(context.installed)))])
    }

    private func revisePlan() {
        let text = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !planConversation.isEmpty else { return }
        wish = ""
        chat.append(ChatEntry(kind: .user(text)))
        planEntry = nil
        requestsUsed = 0
        pending = .plan
        dispatch(planConversation + [AssistantMessage(.user, AssistantPlan.revision(text))])
    }

    /// Antwort auf einen offenen Vorschlag (Stephan 25.11.): kein neuer Anfang, sondern eine
    /// Änderung des letzten Rezepts — derselbe Wunsch plus die Änderung, das Rezept als Grundlage.
    /// Ohne Planung, auch wenn der Vorschlag aus einem Plan entstand.
    private func reviseProposal() {
        let text = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let base = sessionWish
        endSession()
        sessionWish = Self.revisedWish(base, change: text)
        wish = ""
        chat.append(ChatEntry(kind: .user(text)))
        requestsUsed = 0; conversation = []
        guard let request = buildRequest() else { return }
        pending = .recipe
        dispatch([AssistantMessage(.user, request)])
    }

    /// Wunsch einer Überarbeitung: ursprünglicher Wunsch, dann die Änderung ausdrücklich.
    static func revisedWish(_ base: String, change: String) -> String {
        base + "\n\nChange your previous recipe (keep everything else as it is): " + change
    }

    private func receivePlan(_ text: String) {
        switch AssistantPlan.read(text) {
        case .success(let plan):
            planConversation = conversation
            openPlan = plan
            (planCandidates, planPicks) = candidates(for: plan)
            let entry = ChatEntry(kind: .plan(plan, planCandidates))
            chat.append(entry); planEntry = entry.id
            state = .idle
        case .failure(let e):
            // Einmal nachfragen, dann aufgeben.
            if requestsUsed < ProjectAssistant.maximumRequests {
                pending = .plan
                dispatch(conversation + [AssistantMessage(.user, "Answer only with the plan: exactly one JSON object in the form given, nothing else.")])
            } else if case .unreadable(let a) = e { finish(.unreadable(a)) } else { finish(.unreadable(.notAnObject)) }
        }
    }

    /// Klangvorschläge je Spur aus dem Katalog: höchstens fünf, nur vom Instrument der Spur.
    func candidates(for plan: AssistantPlan) -> ([String: [String]], [AssistantContext.CatalogPick]) {
        guard let catalog, catalog.isAvailable, let context = planContext else { return ([:], []) }
        var names: [String: [String]] = [:], picks: [AssistantContext.CatalogPick] = [], seen = Set<String>()
        for t in plan.tracks where !t.sound.isEmpty {
            let wanted = t.instrument.lowercased()
            var keys = Set(context.installed.filter { $0.label.lowercased() == wanted || $0.ref.name.lowercased() == wanted }.map(\.ref.componentKey))
            if keys.isEmpty, let ch = context.channels.first(where: { $0.name.lowercased() == wanted }), let k = ch.componentKey { keys = [k] }
            guard !keys.isEmpty else { continue }
            let found = catalog.assistantPicks(for: t.sound + " " + t.role, installedKeys: keys, limit: 5, perSynth: 5)
            guard !found.isEmpty else { continue }
            names[t.name] = found.map { s in
                let label = context.installed.first { $0.ref.componentKey == s.componentKey }?.label ?? s.synth
                return "\"\(s.name)\" — plugin \(label)"
            }
            for s in found where seen.insert("\(s.synth)|\(s.name)").inserted {
                if let data = catalog.loadData(for: s) { picks.append(.init(sound: s, data: data)) }
            }
        }
        return (names, picks)
    }

    /// Plan verwerfen (der Eintrag bleibt im Chat stehen).
    func discardPlan() { endSession() }

    /// „Bauen“: nach dem Plan in einem Zug oder Pattern für Pattern.
    func buildFromPlan() {
        guard let plan = openPlan, var context = planContext, !isBusy, route.sends else { return }
        var seen = Set(planPicks.map { "\($0.sound.synth)|\($0.sound.name)" })
        context.catalog = planPicks + Self.catalogPicks(for: sessionWish, installed: context.installed, catalog: catalog)
            .filter { seen.insert("\($0.sound.synth)|\($0.sound.name)").inserted }
        frozenContext = context
        if lastRecipeDocument != context.document { lastRecipe = nil }
        buildPlan = plan
        buildPlanJSON = plan.json(candidates: planCandidates)
        openPlan = nil; planEntry = nil
        buildFirst = nil; buildPatterns = []
        if effectiveWorkflow == .stepwise, plan.patterns.count > 1 { startStep(0); return }
        switch ProjectAssistant.request(wish: sessionWish, context: context, target: .newProject, previous: lastRecipe, plan: buildPlanJSON) {
        case .success(let text):
            frozenRequest = text
            requestsUsed = 0; conversation = []
            pending = .recipe
            dispatch([AssistantMessage(.user, text)])
        case .failure: finish(.wishInvalid)
        }
    }

    private func startStep(_ k: Int) {
        guard let plan = buildPlan, let context = frozenContext else { return }
        requestsUsed = 0
        chat.append(ChatEntry(kind: .status(.buildingStep(k + 1, plan.patterns.count))))
        let made = ((buildFirst?["instruments"] as? [[String: Any]]) ?? []).compactMap { $0["channel"] as? String }
        let channels = context.channels.map(\.name) + made.filter { n in !context.channels.contains { $0.name == n } }
        switch ProjectAssistant.request(wish: sessionWish, context: context, target: .newProject, plan: buildPlanJSON,
                                        step: AssistantPlan.step(k, of: plan, channels: channels)) {
        case .success(let text):
            pending = .piece(k)
            dispatch([AssistantMessage(.user, text)])
        case .failure: finish(.wishInvalid)
        }
    }

    private func receivePiece(_ text: String, _ k: Int) {
        guard let plan = buildPlan, let context = frozenContext else { return }
        guard let piece = AssistantPlan.piece(text) else {
            retryPiece(["answer with exactly one JSON recipe object that has \"patterns\" with one pattern"], k)
            return
        }
        let first = k == 0 ? piece.object : (buildFirst ?? piece.object)
        let last = k == plan.patterns.count - 1
        let assembled = AssistantPlan.assemble(first: first, patterns: buildPatterns + [piece.patterns[0]],
                                               song: last ? plan.songRecipe : nil)
        generation += 1
        let mine = generation
        state = .checking
        task = Task { [weak self] in
            let outcome = await withCheckedContinuation { (c: CheckedContinuation<ProjectAssistant.Outcome, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    c.resume(returning: ProjectAssistant.check(answer: assembled, context: context, target: .newProject))
                }
            }
            guard let self, self.generation == mine else { return }
            switch outcome {
            case .proposal(let p):
                if k == 0 { self.buildFirst = piece.object }
                self.buildPatterns.append(piece.patterns[0])
                if last { self.present(p, context: context) }
                else { self.state = .idle; self.startStep(k + 1) }
            case .repair(let problems, _):
                self.chat.append(ChatEntry(kind: .repairing(problems)))
                self.state = .idle
                self.retryPiece(problems, k)
            case .unreadable(let e): self.finish(.unreadable(e))
            }
        }
    }

    private func retryPiece(_ problems: [String], _ k: Int) {
        guard requestsUsed < ProjectAssistant.maximumRequests, conversation.last?.role == .assistant else {
            finish(.repair(problems)); return
        }
        pending = .piece(k)
        dispatch(conversation + [AssistantMessage(.user, AssistantPlan.stepRepair(problems: problems, index: k))])
    }

    func sendRepair() {
        guard canRepair, let repairText, route.sends, conversation.last?.role == .assistant else { return }
        pending = .recipe
        dispatch(conversation + [AssistantMessage(.user, repairText)])
    }

    /// Reserviert eine Anfrage und sendet. Lokale Ablehnungen geben sie zurück.
    private func dispatch(_ messages: [AssistantMessage]) {
        guard requestsUsed < ProjectAssistant.maximumRequests else { finish(.limitReached); return }
        let d: Destination
        do { guard let chosen = try destination() else { return }; d = chosen }
        catch let e as AssistantError { finish(.failed(e)); return }
        catch { finish(.failed(.invalidAddress)); return }
        requestsUsed += 1
        generation += 1
        let mine = generation, sender = self.sender
        state = .sending
        live.begin()
        let route = self.route
        let sink = AssistantLiveSink { [weak self] snap in
            MainActor.assumeIsolated {
                guard let self, self.generation == mine, self.state == .sending else { return }
                self.live.update(snap)
                if let m = snap.model, self.lastModels[route] != m { self.lastModels[route] = m }
            }
        }
        task = Task { [weak self] in
            let result: Result<String, AssistantError>
            do { result = .success(try await AssistantLive.$sink.withValue(sink) { try await sender(d, messages) }) }
            catch let e as AssistantError { result = .failure(e) }
            catch { result = .failure(.programFailed) }
            guard let self, self.generation == mine else { return }
            switch result {
            case .success(let text):
                self.conversation = messages + [AssistantMessage(.assistant, text)]
                switch self.pending {
                case .recipe:
                    self.settingAnswer = true; self.answer = text; self.settingAnswer = false
                    self.check(text)
                case .plan: self.receivePlan(text)
                case .piece(let k): self.receivePiece(text, k)
                }
            case .failure(let e):
                if e.isLocal { self.requestsUsed -= 1 }
                self.finish(.failed(e))
            }
        }
    }

    /// Hält ein laufendes Senden an; eine abgeschickte Anfrage zählt.
    func cancel() {
        guard state == .sending || state == .checking else { return }
        generation += 1
        task?.cancel()
        finish(.cancelled)
    }

    // MARK: Kopieren und Einfügen

    func copyRequest() {
        guard !isBusy, takeWish() else { return }
        requestsUsed = 0; conversation = []
        guard let text = buildRequest() else { return }
        copy(text)
        requestsUsed = 1
        finish(.copied(used: 1))
    }

    func copyRepair() {
        guard let repairText else { return }
        guard requestsUsed < ProjectAssistant.maximumRequests else { finish(.limitReached); return }
        requestsUsed += 1
        copy(repairText)
        finish(.repairCopied(used: requestsUsed))
    }

    /// Antwort aus der Zwischenablage einfügen und prüfen (Weg „Kopieren“).
    func pasteAnswer() {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        settingAnswer = true; answer = text; settingAnswer = false
        checkAnswer()
    }

    /// Prüft die eingefügte (oder von Hand geänderte) Antwort.
    func checkAnswer() {
        guard !isBusy else { return }
        guard requestsUsed > 0, frozenContext != nil else { finish(.needRequest); return }
        if conversation.last?.role == .assistant {
            conversation.removeLast()
            conversation.append(AssistantMessage(.assistant, answer))
        }
        check(answer)
    }

    // MARK: Prüfen

    /// Prüfen und Vorschau im Hintergrund aus unveränderlichen Werten (Codex R11-09); nur das
    /// Ergebnis der aktuellen Generation kommt auf Main an.
    private func check(_ text: String) {
        proposal = nil; proposalEntry = nil; repairText = nil
        guard let context = frozenContext else { state = .needRequest; return }
        generation += 1
        let mine = generation, target = self.target
        state = .checking
        task = Task { [weak self] in
            // Eigene GCD-Warteschlange statt Swift-Thread-Vorrat: blockierende Arbeit anderswo
            // (Plug-in-Hosting, Tests) kann den Vorrat belegen; die Prüfung bleibt davon unabhängig.
            let outcome = await withCheckedContinuation { (c: CheckedContinuation<ProjectAssistant.Outcome, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    c.resume(returning: ProjectAssistant.check(answer: text, context: context, target: target))
                }
            }
            guard let self, self.generation == mine else { return }
            switch outcome {
            case .proposal(let p):
                self.present(p, context: context)
            case .repair(let problems, let request):
                self.repairText = request
                // Selbsttätig korrigieren lassen, solange Anfragen übrig sind (keine Rückfrage).
                if self.route.sends, self.requestsUsed < ProjectAssistant.maximumRequests,
                   self.conversation.last?.role == .assistant {
                    self.chat.append(ChatEntry(kind: .repairing(problems)))
                    self.state = .idle            // Prüfung fertig: sonst wiese `canRepair` die Korrektur ab
                    self.sendRepair()
                } else {
                    self.finish(.repair(problems))
                }
            case .unreadable(let e): self.finish(.unreadable(e))
            }
        }
    }

    /// Geprüfter Vorschlag in den Chat (auch am Ende des Bauens Pattern für Pattern).
    private func present(_ proposal: ProjectAssistant.Proposal, context: AssistantContext) {
        var p = proposal
        p.keepChannels = frozenKeep
        self.proposal = p; state = .proposal
        lastRecipe = p.recipe
        lastRecipeDocument = context.document
        let entry = ChatEntry(kind: .proposal(p))
        chat.append(entry); proposalEntry = entry.id
    }

    // MARK: Übernehmen

    /// Übernahme als Transaktion (Codex R11-02): während sie läuft, ist alles andere gesperrt;
    /// ihr Ausgang gilt nur, solange Sitzung und Vorschlag noch dieselben sind.
    func adopt() {
        guard canAdopt, let proposal, let engine else { return }
        generation += 1
        let mine = generation
        state = .adopting
        soundTokens.formUnion(proposal.instruments.map(\.sound.token))
        let title = Self.versionTitle(wish: sessionWish, target: proposal.target,
                                      s: Str(defaults.string(forKey: "appLanguage") ?? "en"))
        let finish: (AssistantAdoptOutcome) -> Void = { [weak self] outcome in
            guard let self, self.generation == mine else { return }
            switch outcome {
            case .adopted: self.proposal = nil; self.proposalEntry = nil; self.finish(.adopted); self.refreshSlots()
            case .cancelled: self.state = .proposal
            case .changed: self.invalidateAfterChange()
            case .busy: self.state = .proposal; self.chat.append(ChatEntry(kind: .status(.adoptBusy)))
            case .meterWhilePlaying: self.state = .proposal; self.chat.append(ChatEntry(kind: .status(.adoptMeterWhilePlaying)))
            case .failed: self.finish(.adoptFailed)
            }
        }
        // Total Recall (v1.20.78): erst den ganzen Stand als Version sichern, dann übernehmen.
        engine.saveVersion(title: title) { [weak self, weak engine] ok in
            guard let self, let engine, self.generation == mine, self.state == .adopting else { return }
            guard ok else { self.state = .proposal; self.chat.append(ChatEntry(kind: .status(.versionFailed))); return }
            self.performAdopt(proposal, engine: engine, mine: mine, finish: finish)
        }
    }

    /// Titel der Version vor einer Übernahme: Ziel und Wunsch (gekürzt).
    static func versionTitle(wish: String, target: AssistantTarget, s: Str) -> String {
        let w = wish.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let short = w.count > 60 ? String(w.prefix(60)) + "…" : w
        return s.versionBeforeAI(short, target: target)
    }

    private func performAdopt(_ proposal: ProjectAssistant.Proposal, engine: SequencerEngine, mine: Int,
                              finish: @escaping (AssistantAdoptOutcome) -> Void) {
        switch proposal.target {
        case .newProject:
            engine.adoptAssistantProject(proposal.data, fingerprint: proposal.fingerprint, instruments: proposal.instruments,
                                         routing: proposal.routing, keep: proposal.keepChannels,
                                         isWanted: { [weak self] in self?.generation == mine && self?.state == .adopting },
                                         done: finish)
        case .pattern(let slot):
            finish(engine.adoptAssistantPattern(proposal.data, at: slot, fingerprint: proposal.fingerprint,
                                                instruments: proposal.instruments, routing: proposal.routing))
        case .extendPattern(let slot):
            finish(engine.adoptAssistantExtension(proposal.data, at: slot, fingerprint: proposal.fingerprint,
                                                  remove: proposal.removeTracks, instruments: proposal.instruments,
                                                  routing: proposal.routing))
        }
    }

    /// Projekt oder Kanäle haben sich geändert: die eingefrorene Anfrage passt nicht mehr, die
    /// nächste Anfrage wird neu gebaut (R11-06).
    private func invalidateAfterChange() {
        proposal = nil; proposalEntry = nil; repairText = nil; conversation = []; frozenRequest = nil; frozenContext = nil; requestsUsed = 0
        finish(.channelsChanged)
    }

    /// Verwirft den Vorschlag; eine laufende Übernahme ersetzt danach nichts mehr (R12-02).
    func discard() {
        if isBusy { task?.cancel() }
        generation += 1
        settingAnswer = true; answer = ""; settingAnswer = false
        proposal = nil; proposalEntry = nil; repairText = nil
        state = .idle
    }

    // MARK: Sitzung

    /// Neue Nachricht, Ziel oder Weg geändert: alles der alten Sitzung ist ungültig. Ein offener
    /// Vorschlag bleibt im Chat stehen, ist aber nicht mehr übernehmbar.
    private func endSession() {
        let wasBusy = isBusy
        if isBusy { task?.cancel() }
        generation += 1
        proposal = nil; proposalEntry = nil; repairText = nil; requestsUsed = 0; conversation = []; frozenRequest = nil; frozenContext = nil
        openPlan = nil; planEntry = nil; planConversation = []; planContext = nil; planCandidates = [:]; planPicks = []
        buildPlan = nil; buildFirst = nil; buildPatterns = []; pending = .recipe
        // Eine alte Antwort gehört zur alten Sitzung und darf nicht gegen die neue geprüft werden (R11-08).
        if !answer.isEmpty { settingAnswer = true; answer = ""; settingAnswer = false }
        if wasBusy { chat.append(ChatEntry(kind: .status(.sessionEnded))) }
        state = .idle
    }

    /// Antwort von Hand geändert: Vorschlag und Reparatur gelten nicht mehr.
    private func answerChanged() {
        if isBusy { generation += 1; task?.cancel(); state = .cancelled }
        guard proposal != nil || repairText != nil else { return }
        proposal = nil; repairText = nil
        state = .idle
    }
}

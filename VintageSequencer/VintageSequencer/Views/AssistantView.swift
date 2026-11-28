import SwiftUI
import AppKit

// MARK: - KI-Assistent: Chat neben den Kanalzügen (v1.20.70)
//
// Aufklappbare Spalte rechts im Mixer-Dock, wie ein gewöhnlicher Chat: Nachrichten oben, Eingabe
// unten, Return sendet (⇧Return = neue Zeile). Das Hauptfenster bleibt bedienbar, die Wiedergabe
// läuft weiter. Ein Modell je App-Lauf; der Verlauf bleibt beim Zuklappen erhalten.

@MainActor enum AssistantHub {
    private static var model: AssistantModel?
    static func model(for engine: SequencerEngine) -> AssistantModel {
        if let model { return model }
        let m = AssistantModel(engine: engine, catalog: .shared)
        model = m
        return m
    }
}

struct AssistantPanel: View {
    /// Breite des Chats, am linken Rand ziehbar und gemerkt (v1.20.84, Stephan: „und breiter.
    /// Wenn die Breite nicht reicht, müssen die Channelstrips scrollbar sein“ — sie scrollen schon).
    static let defaultWidth: CGFloat = 480
    static let widths: ClosedRange<CGFloat> = 320...1200
    @AppStorage("assistantWidth") private var width: Double = Double(AssistantPanel.defaultWidth)
    @State private var dragStart: Double?
    @ObservedObject var model: AssistantModel
    @AppStorage("appLanguage") private var lang: String = "en"
    @AppStorage("showAssistant") private var showAssistant = false
    @State private var showSettings = false
    @State private var showSetup = false
    private var s: Str { Str(lang) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            messages
            Divider()
            inputRow
        }
        .frame(width: CGFloat(min(max(width, Double(Self.widths.lowerBound)), Double(Self.widths.upperBound))))
        .background(VintageTheme.panelDark)
        .overlay(alignment: .leading) { widthGrip }
        .sheet(isPresented: $showSetup) { AssistantSetupView(model: model, s: s) { showSetup = false } }
        .onAppear {
            model.refreshSlots()
            model.refreshProgramStatus()
            model.refreshInstalled()
        }
    }

    /// Unsichtbarer Griff am linken Rand: nach links ziehen = breiter.
    private var widthGrip: some View {
        Color.clear.frame(width: 6).frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    let start = dragStart ?? width
                    dragStart = start
                    width = min(max(start - g.translation.width, Double(Self.widths.lowerBound)), Double(Self.widths.upperBound))
                }
                .onEnded { _ in dragStart = nil })
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .help(s.assistantResizeWidth)
    }

    // MARK: Kopf

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
            Text(s.assistantTitle).font(.headline).foregroundColor(VintageTheme.textPrimary)
            Picker("", selection: $model.target) {
                Text(s.assistantNewProject).tag(AssistantTarget.newProject)
                ForEach(Pattern.slotNames.indices, id: \.self) { i in
                    Text(s.assistantSlot(Pattern.slotNames[i], used: model.usedSlots.contains(i))).tag(AssistantTarget.pattern(i))
                }
                // Erweitern (v1.20.78): nur belegte Plätze.
                ForEach(Pattern.slotNames.indices.filter { model.usedSlots.contains($0) }, id: \.self) { i in
                    Text(s.assistantExtendSlot(Pattern.slotNames[i])).tag(AssistantTarget.extendPattern(i))
                }
            }
            .labelsHidden()
            .frame(maxWidth: 150)
            .help(model.target == .newProject ? s.assistantNewProjectHint : model.target.isExtension ? s.assistantExtendHint : s.assistantPatternHint)
            Spacer(minLength: 0)
            Button { showSettings.toggle() } label: { Image(systemName: "gearshape") }
                .buttonStyle(.borderless)
                .help(s.assistantSettings)
                .popover(isPresented: $showSettings, arrowEdge: .bottom) { settings }
            Button { model.clearChat() } label: { Image(systemName: "square.and.pencil") }
                .buttonStyle(.borderless)
                .help(s.assistantNewChat)
            Button { showAssistant = false } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .help(s.assistantClose)
        }
        .padding(.horizontal, 10)
        activeLine
        }
        .padding(.vertical, 6)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(s.assistantRoute, selection: $model.route) {
                Text(AssistantCLIAdapter.isSupported(.claudeCode) ? s.assistantRouteClaude : s.assistantRouteClaudeNeedsMac13)
                    .tag(AssistantModel.Route.claudeCode)
                Text(s.assistantRouteCodex).tag(AssistantModel.Route.codex)
                Text(s.assistantRouteMistral).tag(AssistantModel.Route.mistral)
                Text(s.assistantRouteServer).tag(AssistantModel.Route.server)
                Text(s.assistantRouteCopy).tag(AssistantModel.Route.copy)
            }
            .pickerStyle(.radioGroup)
            programStatus
            if model.route != .copy {
                Button(s.setupOpen) { showSettings = false; showSetup = true }
            }
            if model.route == .claudeCode {
                HStack {
                    Text(s.assistantServerModel).frame(width: 100, alignment: .leading)
                    TextField(s.assistantModelDefault, text: $model.claudeModel).textFieldStyle(.roundedBorder)
                }
                Text(s.assistantClaudeModelHint).font(.caption).foregroundColor(VintageTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.route == .codex {
                Toggle(s.assistantCodexOwn, isOn: $model.codexOwnSettings)
                if model.codexOwnSettings {
                    let c = model.codexChoice
                    Text(s.assistantCodexOwnValues(model: c.model, effort: c.effort))
                        .font(.caption).foregroundColor(VintageTheme.textSecondary)
                } else {
                    HStack {
                        Text(s.assistantServerModel).frame(width: 100, alignment: .leading)
                        TextField(s.assistantModelDefault, text: $model.codexModel).textFieldStyle(.roundedBorder)
                    }
                    Picker(s.assistantEffort, selection: $model.codexEffort) {
                        Text(s.assistantEffortLow).tag("low")
                        Text(s.assistantEffortMedium).tag("medium")
                        Text(s.assistantEffortHigh).tag("high")
                        Text(s.assistantEffortXHigh).tag("xhigh")
                    }
                    .pickerStyle(.segmented)
                }
                Text(s.assistantCodexModelHint).font(.caption).foregroundColor(VintageTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.route == .server {
                HStack {
                    Text(s.assistantServerAddress).frame(width: 100, alignment: .leading)
                    TextField("https://server:8443/v1", text: $model.serverBase).textFieldStyle(.roundedBorder)
                }
                HStack {
                    Text(s.assistantServerModel).frame(width: 100, alignment: .leading)
                    TextField("qwen3:32b", text: $model.serverModel).textFieldStyle(.roundedBorder)
                    if case .models(let list)? = model.serverCheck, !list.isEmpty {
                        Menu {
                            ForEach(list, id: \.self) { name in Button(name) { model.serverModel = name } }
                        } label: { Image(systemName: "chevron.down") }
                        .menuStyle(.borderlessButton)
                        .frame(width: 28)
                        .help(s.assistantPickModel)
                    }
                }
                Toggle(s.assistantForceShape, isOn: $model.serverForceShape)
                    .help(s.assistantForceShapeHelp)
                HStack(spacing: 8) {
                    Button(s.assistantCheckServer) { model.checkServer() }
                        .disabled(model.serverCheck == .checking)
                    switch model.serverCheck {
                    case .checking?: ProgressView().controlSize(.small)
                    case .models(let list)?:
                        Text(list.isEmpty ? s.assistantNoModels : s.assistantModelsFound(list.count))
                            .font(.caption).foregroundColor(list.isEmpty ? .orange : .green)
                    case .failed(let e)?:
                        Text(s.assistantError(e)).font(.caption).foregroundColor(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    case nil: EmptyView()
                    }
                }
                Text(s.assistantServerHint).font(.caption).foregroundColor(VintageTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Picker(s.assistantWorkflow, selection: $model.workflow) {
                Text(s.assistantWorkflowAuto).tag(AssistantModel.Workflow.auto)
                Text(s.assistantWorkflowOneShot).tag(AssistantModel.Workflow.oneShot)
                Text(s.assistantWorkflowPlan).tag(AssistantModel.Workflow.plan)
                Text(s.assistantWorkflowStepwise).tag(AssistantModel.Workflow.stepwise)
            }
            .help(s.assistantWorkflowHelp)
            Toggle(s.assistantReuseChannels, isOn: $model.reuseChannels)
                .help(s.assistantReuseChannelsHelp)
            Picker(s.assistantDrums, selection: $model.drumChoice) {
                Text(s.assistantDrumsAI).tag("")
                ForEach(model.drumOptions(), id: \.tag) { o in Text(o.label).tag(o.tag) }
            }
            .help(s.assistantDrumsHelp)
            Divider()
            Text(s.assistantNotes).font(.caption.weight(.semibold))
            TextEditor(text: $model.notes)
                .font(.system(size: 11))
                .frame(height: 90)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.4)))
            Text(s.assistantNotesHint).font(.caption).foregroundColor(VintageTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 360)
    }

    @ViewBuilder private var programStatus: some View {
        let title = model.route.program?.title ?? ""
        switch model.programStatus {
        case .checking?: Text(s.assistantChecking(title)).font(.caption).foregroundColor(VintageTheme.textSecondary)
        case .ready?: Text(s.assistantReady(title)).font(.caption).foregroundColor(.green)
        case .problem(let e)?: Text(s.assistantError(e, program: title)).font(.caption).foregroundColor(.orange)
                .fixedSize(horizontal: false, vertical: true)
        case nil: EmptyView()
        }
    }

    // MARK: Verlauf

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if model.chat.isEmpty {
                        if case .problem? = model.programStatus { setupCard }
                        Text(s.assistantIntro).font(.callout).foregroundColor(VintageTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(s.assistantWishExample).font(.caption).foregroundColor(VintageTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(model.chat) { entry in
                        AssistantBubble(entry: entry, model: model, s: s).id(entry.id)
                    }
                    if model.isBusy { busyRow.id("busy") }
                }
                .padding(10)
            }
            .onChange(of: model.chat.count) { _ in
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(model.chat.last?.id, anchor: .bottom) }
            }
            .onChange(of: model.isBusy) { busy in
                if busy { proxy.scrollTo("busy", anchor: .bottom) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// Hinweis im leeren Chat, solange der gewählte Weg nicht bereit ist (v1.20.145).
    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(s.setupNeeded).font(.callout).foregroundColor(VintageTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Button(s.setupOpen) { showSetup = true }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).stroke(Color.orange.opacity(0.7)))
    }

    private var busyRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                if model.state == .sending {
                    AssistantLiveLine(live: model.live, who: s.assistantRouteTitle(model.route), s: s)
                } else {
                    Text(model.state == .adopting ? s.assistantAdopting : s.assistantCheckingRecipe)
                        .font(.caption).foregroundColor(VintageTheme.textSecondary)
                }
                Spacer()
                if model.state == .sending {
                    Button(model.showLive ? s.assistantLiveHide : s.assistantLiveShow) { model.showLive.toggle() }
                        .controlSize(.small)
                        .help(s.assistantLiveHelp)
                }
                if model.state == .sending || model.state == .checking {
                    Button(s.assistantCancel) { model.cancel() }.controlSize(.small)
                }
            }
            if model.state == .sending, model.showLive {
                AssistantLiveText(live: model.live, s: s)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(VintageTheme.panel))
    }

    /// Wer gerade aktiv ist (v1.20.81): Weg und, soweit bekannt, Modell. Klick öffnet die Einstellungen.
    private var activeLine: some View {
        Button { showSettings.toggle() } label: {
            HStack(spacing: 4) {
                Circle().fill(model.route.sends ? Color.green : VintageTheme.textSecondary).frame(width: 6, height: 6)
                Text(s.assistantActive(s.assistantRouteTitle(model.route), model: model.activeModel))
                    .font(.caption).foregroundColor(VintageTheme.textSecondary).lineLimit(1).truncationMode(.middle)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .help(s.assistantSettings)
    }

    // MARK: Eingabe

    private var inputRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .bottom, spacing: 6) {
                ChatInputField(text: $model.wish, placeholder: s.assistantPlaceholder, onSubmit: { model.submit() })
                    .frame(minHeight: 22, maxHeight: 88)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(VintageTheme.background))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(VintageTheme.panelBorder))
                Button { model.submit() } label: {
                    Image(systemName: model.route.sends ? "arrow.up.circle.fill" : "doc.on.doc")
                        .font(.system(size: 20))
                        .foregroundColor(canSubmit ? VintageTheme.textAmber : VintageTheme.textSecondary)
                }
                .buttonStyle(.borderless)
                .disabled(!canSubmit)
                .help(model.route.sends ? s.assistantSend : s.assistantCopyRequest)
            }
            if model.route == .copy {
                Button(s.assistantPasteAnswer) { model.pasteAnswer() }
                    .controlSize(.small)
                    .disabled(model.isBusy)
            }
        }
        .padding(8)
    }

    private var canSubmit: Bool { !model.isBusy && !model.wish.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

// MARK: - Ein Eintrag

private struct AssistantBubble: View {
    let entry: AssistantModel.ChatEntry
    @ObservedObject var model: AssistantModel
    let s: Str

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    var body: some View {
        switch entry.kind {
        case .user(let text):
            HStack {
                Spacer(minLength: 40)
                Text(text).font(.callout).foregroundColor(.black)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 12).fill(VintageTheme.textAmber))
            }
        case .proposal(let p):
            left { proposal(p) }
        case .repairing(let problems):
            left {
                DisclosureGroup {
                    problemList(problems)
                } label: {
                    Text(s.assistantRepairing(problems.count)).font(.caption).foregroundColor(VintageTheme.textSecondary)
                }
            }
        case .sound(let r):
            left { sound(r) }
        case .status(let state):
            left { status(state) }
        case .plan(let plan, let candidates):
            left { planCard(plan, candidates) }
        }
    }

    // MARK: Plan (v1.20.92)

    @ViewBuilder private func planCard(_ p: AssistantPlan, _ candidates: [String: [String]]) -> some View {
        Text(s.assistantPlanTitle(p.name)).font(.headline).foregroundColor(VintageTheme.textPrimary)
        if !p.style.isEmpty { Text(p.style).font(.caption).foregroundColor(VintageTheme.textPrimary).fixedSize(horizontal: false, vertical: true) }
        Text(s.assistantPlanBasics(tempo: p.tempo, meter: p.timeSignature, swing: p.swing))
            .font(.caption).foregroundColor(VintageTheme.textSecondary)
        if !p.questions.isEmpty {
            Text(s.assistantPlanQuestions).font(.caption.bold()).foregroundColor(VintageTheme.textAmber)
            ForEach(Array(p.questions.enumerated()), id: \.offset) { _, q in
                Text("• " + q).font(.caption).foregroundColor(VintageTheme.textAmber).fixedSize(horizontal: false, vertical: true)
            }
        }
        ForEach(Array(p.patterns.enumerated()), id: \.offset) { i, pat in
            VStack(alignment: .leading, spacing: 1) {
                Text(s.assistantPlanPattern(slot: Pattern.slotNames[min(i, Pattern.slotNames.count - 1)], name: pat.name, bars: pat.bars))
                    .font(.caption.bold()).foregroundColor(VintageTheme.textPrimary)
                if !pat.idea.isEmpty { Text(pat.idea).font(.caption).foregroundColor(VintageTheme.textSecondary).fixedSize(horizontal: false, vertical: true) }
                if !pat.chords.isEmpty { Text(pat.chords).font(.system(size: 10, design: .monospaced)).foregroundColor(VintageTheme.textSecondary).fixedSize(horizontal: false, vertical: true) }
            }
        }
        if !p.song.isEmpty {
            Text(s.assistantPlanSong(p.song.map { (Pattern.slotNames[min($0.pattern - 1, Pattern.slotNames.count - 1)], $0.bars) }))
                .font(.caption).foregroundColor(VintageTheme.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(Array(p.tracks.enumerated()), id: \.offset) { _, t in
            VStack(alignment: .leading, spacing: 1) {
                Text(t.name + " · " + (t.instrument.isEmpty ? "—" : t.instrument) + (t.sound.isEmpty ? "" : " · " + t.sound))
                    .font(.caption).foregroundColor(VintageTheme.textPrimary).fixedSize(horizontal: false, vertical: true)
                if let c = candidates[t.name], !c.isEmpty {
                    Text(s.assistantPlanCandidates(c.map { $0.components(separatedBy: " — ").first ?? $0 }))
                        .font(.system(size: 10)).foregroundColor(VintageTheme.textSecondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        if model.planEntry == entry.id {
            Text(s.assistantPlanHint).font(.caption).foregroundColor(VintageTheme.textSecondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(s.assistantPlanBuild(stepwise: model.effectiveWorkflow == .stepwise && p.patterns.count > 1)) { model.buildFromPlan() }
                    .disabled(model.isBusy || p.patterns.isEmpty || p.tracks.isEmpty)
                Button(s.assistantPlanDiscard) { model.discardPlan() }
            }
            .controlSize(.small)
            .padding(.top, 2)
        }
    }

    private func left<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) { content() }
                .textSelection(.enabled)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 12).fill(VintageTheme.panel))
                .contextMenu {
                    if case .proposal(let p) = entry.kind {
                        Button(s.assistantCopyRecipe) { copy(String(decoding: p.recipe, as: UTF8.self)) }
                    }
                }
            Spacer(minLength: 24)
        }
    }

    private func problemList(_ problems: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(problems.prefix(20).enumerated()), id: \.offset) { _, line in
                Text("• " + line).font(.system(size: 10, design: .monospaced)).foregroundColor(VintageTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if problems.count > 20 { Text("…").font(.caption) }
        }
    }

    // MARK: Vorschlag

    @ViewBuilder private func proposal(_ p: ProjectAssistant.Proposal) -> some View {
        Text(p.name).font(.headline).foregroundColor(VintageTheme.textPrimary)
        if let tempo = p.preview.tempo {
            Text(s.assistantTempo(tempo, swing: p.preview.swing ?? 0)).font(.caption).foregroundColor(VintageTheme.textSecondary)
        }
        if let song = p.preview.song { Text(s.assistantSong(song)).font(.caption).foregroundColor(VintageTheme.textSecondary) }
        ForEach(Array(p.corrections.enumerated()), id: \.offset) { _, c in
            Text(s.assistantCorrection(c)).font(.caption).foregroundColor(VintageTheme.textAmber)
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(Array(p.preview.instruments.enumerated()), id: \.offset) { _, i in
            Text(s.assistantInstrumentLine(i)).font(.caption).foregroundColor(VintageTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(Array(p.preview.patterns.enumerated()), id: \.offset) { _, pattern in
            VStack(alignment: .leading, spacing: 3) {
                Text(pattern.title).font(.caption.bold()).foregroundColor(VintageTheme.textPrimary)
                ForEach(Array(pattern.tracks.enumerated()), id: \.offset) { _, track in
                    AssistantTrackPreview(track: track)
                }
            }
        }
        if model.proposalEntry == entry.id {
            if model.route.sends {
                Text(s.assistantProposalHint).font(.caption).foregroundColor(VintageTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button(s.assistantAdopt) { model.adopt() }.disabled(!model.canAdopt)
                Button(s.assistantDiscard) { model.discard() }
            }
            .controlSize(.small)
            .padding(.top, 2)
        }
    }

    @ViewBuilder private func sound(_ r: AssistantSoundReport) -> some View {
        Text(s.assistantSoundSet(r)).font(.caption).foregroundColor(r.isClean ? .green : .orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Zustand

    @ViewBuilder private func status(_ state: AssistantModel.State) -> some View {
        switch state {
        case .repair(let problems):
            Text(s.assistantRepairTitle).font(.caption).foregroundColor(.orange)
            problemList(problems)
            if !model.route.sends {
                Button(s.assistantCopyRepair) { model.copyRepair() }.controlSize(.small).disabled(!model.canRepair)
            }
        case .failed(let e): warn(s.assistantError(e, program: model.route.program?.title ?? ""))
        case .unreadable(let e): warn(s.assistantUnreadable(e))
        case .wishInvalid: warn(s.assistantWishInvalid)
        case .needRequest: note(s.assistantNeedRequest)
        case .limitReached: warn(s.assistantLimit)
        case .sessionEnded: note(s.assistantSessionEnded)
        case .cancelled: note(s.assistantCancelled)
        case .channelsChanged: warn(s.assistantChannelsChanged)
        case .adopted: Text(s.assistantAdopted).font(.caption).foregroundColor(.green)
        case .adoptFailed: warn(s.assistantAdoptFailed)
        case .versionFailed: warn(s.versionFailedBeforeAI)
        case .adoptBusy: warn(s.assistantAdoptBusy)
        case .adoptMeterWhilePlaying: warn(s.patternStopFirst)
        case .buildingStep(let k, let n): note(s.assistantBuildingStep(k, n))
        case .copied(let n): note(s.assistantCopied(n))
        case .repairCopied(let n): note(s.assistantRepairCopied(n))
        case .idle, .sending, .checking, .adopting, .proposal: EmptyView()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundColor(VintageTheme.textSecondary).fixedSize(horizontal: false, vertical: true)
    }
    private func warn(_ text: String) -> some View {
        Text(text).font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Eingabefeld: Return sendet, ⇧/⌥Return neue Zeile

struct ChatInputField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        guard let tv = scroll.documentView as? NSTextView else { return scroll }
        tv.delegate = context.coordinator
        tv.drawsBackground = false
        tv.isRichText = false
        tv.allowsUndo = true
        tv.font = .systemFont(ofSize: NSFont.systemFontSize)
        tv.textColor = .white
        tv.insertionPointColor = .white
        tv.textContainerInset = NSSize(width: 0, height: 2)
        tv.string = text
        context.coordinator.placeholder(in: tv, placeholder)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = scroll.documentView as? NSTextView else { return }
        if tv.string != text { tv.string = text }
        context.coordinator.placeholder(in: tv, placeholder)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ChatInputField
        init(_ parent: ChatInputField) { self.parent = parent }

        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            parent.text = tv.string
            placeholder(in: tv, parent.placeholder)
        }

        func textView(_ tv: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if flags.contains(.shift) || flags.contains(.option) {
                tv.insertNewlineIgnoringFieldEditor(nil)
                return true
            }
            parent.onSubmit()
            return true
        }

        /// Platzhalter als leicht lesbarer Hinweis, solange das Feld leer ist.
        func placeholder(in tv: NSTextView, _ text: String) {
            let tag = 0x464F46
            let existing = tv.viewWithTag(tag) as? NSTextField
            if tv.string.isEmpty {
                let label = existing ?? {
                    let l = NSTextField(labelWithString: text)
                    l.tag = tag
                    l.textColor = .secondaryLabelColor
                    l.font = tv.font
                    l.frame.origin = NSPoint(x: 5, y: 2)
                    tv.addSubview(l)
                    return l
                }()
                label.stringValue = text
                label.sizeToFit()
                label.isHidden = false
            } else {
                existing?.isHidden = true
            }
        }
    }
}

/// Eine Spur der Vorschau: Name, Ziel, Länge und ein Mini-Raster der Steps.
struct AssistantTrackPreview: View {
    let track: AssistantPreview.Track

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(track.name).font(.caption).foregroundColor(VintageTheme.textPrimary).lineLimit(1)
                Text("\(track.output) · \(track.detail)").font(.system(size: 9)).foregroundColor(VintageTheme.textSecondary).lineLimit(1)
            }
            .frame(width: 120, alignment: .leading)
            let color = VintageTheme.trackColors[((track.colorIndex % VintageTheme.trackColors.count) + VintageTheme.trackColors.count) % VintageTheme.trackColors.count]
            Canvas { ctx, size in
                let n = max(1, track.cells.count)
                let w = min(10, size.width / CGFloat(n))
                for (i, cell) in track.cells.enumerated() {
                    let r = CGRect(x: CGFloat(i) * w + 0.5, y: 1, width: max(1, w - 1.5), height: size.height - 2)
                    switch cell {
                    case .rest:
                        ctx.fill(Path(r), with: .color(Color.white.opacity(0.07)))
                    case .hit(let v):
                        ctx.fill(Path(r), with: .color(color.opacity(0.45 + 0.55 * Double(v) / 127)))
                    case .hold:
                        ctx.fill(Path(r.insetBy(dx: 0, dy: r.height * 0.3)), with: .color(color.opacity(0.6)))
                    case .value(let v):
                        ctx.fill(Path(r), with: .color(Color.white.opacity(0.05)))
                        let h = r.height * CGFloat(v) / 127
                        ctx.fill(Path(CGRect(x: r.minX, y: r.maxY - h, width: r.width, height: h)), with: .color(color.opacity(0.8)))
                    }
                }
            }
            .frame(height: 12)
        }
    }
}

// MARK: - Mitlesen (v1.20.79)

/// Eine Zeile: was gerade geschieht und seit wann. Nur sie beobachtet den laufenden Stand.
private struct AssistantLiveLine: View {
    @ObservedObject var live: AssistantLiveState
    let who: String
    let s: Str

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(s.assistantLivePhase(live.snapshot.phase, who: who, written: live.snapshot.written,
                                      seconds: Int(context.date.timeIntervalSince(live.started ?? context.date))))
                .font(.caption.monospacedDigit()).foregroundColor(VintageTheme.textSecondary)
                .lineLimit(1).truncationMode(.tail)
        }
    }
}

/// Der mitgelesene Text: Nachdenken grau, Antwort darunter, immer am Ende.
private struct AssistantLiveText: View {
    @ObservedObject var live: AssistantLiveState
    let s: Str
    /// Höhe des Fensters, mit dem Griff darunter ziehbar und gemerkt (v1.20.84, Stephan: „könnte
    /// doch etwas größer sein, der Bereich“).
    @AppStorage("assistantLiveHeight") private var height: Double = 260
    @State private var dragStart: Double?
    static let heights: ClosedRange<Double> = 120...1000

    var body: some View {
        let snap = live.snapshot
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if snap.thinking.isEmpty && snap.text.isEmpty {
                        Text(s.assistantLiveNothingYet).foregroundColor(VintageTheme.textSecondary)
                    }
                    if !snap.thinking.isEmpty {
                        Text(snap.thinking).foregroundColor(VintageTheme.textSecondary).italic()
                    }
                    if !snap.text.isEmpty {
                        Text(snap.text).foregroundColor(VintageTheme.textPrimary)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .font(.system(size: 10, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: min(max(height, Self.heights.lowerBound), Self.heights.upperBound))
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 6).fill(VintageTheme.background))
            .onChange(of: snap) { _ in proxy.scrollTo("end", anchor: .bottom) }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
        grip
    }

    private var grip: some View {
        Capsule().fill(VintageTheme.textSecondary.opacity(0.5)).frame(width: 36, height: 4)
            .frame(maxWidth: .infinity, minHeight: 12)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    let start = dragStart ?? height
                    dragStart = start
                    height = min(max(start + g.translation.height, Self.heights.lowerBound), Self.heights.upperBound)
                }
                .onEnded { _ in dragStart = nil })
            .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
            .help(s.assistantLiveResize)
    }
}

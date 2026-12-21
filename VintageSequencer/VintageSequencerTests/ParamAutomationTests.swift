import Testing
import Foundation
import Atomics
@testable import VintageSequencer

// v1.20.251/252 — Automation von Plug-in-Parametern: eigener Eingang je Plug-in (Abstimmung 19, Vertrag nach Codex 26).
@Suite struct ParamAutomationInputTests {
    /// 1000 Host-Ticks je Frame, Blöcke zu 100 Frames ab 1_000_000.
    let tpf = 1000.0
    let start: UInt64 = 1_000_000
    func block(_ i: Int) -> UInt64 { start + UInt64(i) * 100_000 }

    struct Call: Equatable { let offset: Int; let ramp: Int; let address: UInt64; let value: Float }
    func render(_ p: ParamAutomationInput, _ i: Int, epoch: UInt32 = 1, current: UInt32? = nil) -> [Call] {
        var out: [Call] = []
        p.render(epoch: epoch, current: { current ?? epoch }, advance: 0, hostStart: block(i), hostValid: true, frames: 100,
                 ticksPerFrame: tpf) { out.append(Call(offset: $0, ramp: $1, address: $2, value: $3)) }
        return out
    }
    /// Platz binden; Kante weit vor allen Testblöcken.
    @discardableResult
    func bind(_ p: ParamAutomationInput, slot: Int = 0, address: UInt64, hand: Float? = nil, epoch: UInt32 = 1,
              at: UInt64 = 1, now: Bool = false) -> UInt32 {
        let g = p.makeGeneration()
        #expect(p.bind(slot: slot, gen: g, epoch: epoch, address: address, hand: hand, at: at, applyNow: now))
        return g
    }

    @Test func interleavedSlotsWaitForValidHostTime() {
        let p = ParamAutomationInput()
        let a = bind(p, address: 1), b = bind(p, slot: 1, address: 2)
        p.push(slot: 0, host: start + 80_000, value: 1, session: 1, epoch: 1, gen: a)
        p.push(slot: 1, host: start + 20_000, value: 2, session: 1, epoch: 1, gen: b)
        p.render(epoch: 1, current: { 1 }, advance: 0, hostStart: 0, hostValid: false, frames: 100,
                 ticksPerFrame: tpf) { _, _, _, _ in Issue.record("invalid time") }
        #expect(p.pendingInRing == 2)
        #expect(render(p, 0).map(\.offset) == [20, 80])
    }

    @Test func stopAfterFirstRampBlockCutsTheContinuation() {
        let p = ParamAutomationInput()
        let (t, e) = running(p, 4)
        let g = bind(p, address: 1, hand: 0.2)
        p.push(slot: 0, host: start, value: 1, ramp: 400_000, from: 0, session: 4, epoch: 1, gen: g)
        #expect(render(p, 0).last == Call(offset: 0, ramp: 100, address: 1, value: 0.25))
        stop(t, e, session: 4, at: block(1) + 50_000)
        #expect(render(p, 1) == [Call(offset: 0, ramp: 0, address: 1, value: 0.25),
                                  Call(offset: 0, ramp: 50, address: 1, value: 0.375),
                                  Call(offset: 50, ramp: 0, address: 1, value: 0.2)])
        #expect(render(p, 2).isEmpty)
    }

    @Test func dueValuesKeepTheirOffsetsInTimeOrder() {
        let p = ParamAutomationInput()
        let g0 = bind(p, slot: 0, address: 10), g1 = bind(p, slot: 1, address: 20)
        p.push(slot: 1, host: block(0) + 50_000, value: 0.5, session: 1, epoch: 1, gen: g1)
        p.push(slot: 0, host: block(0) + 10_000, value: 0.1, session: 1, epoch: 1, gen: g0)
        p.push(slot: 0, host: block(0) + 30_000, value: 0.3, ramp: 20_000, session: 1, epoch: 1, gen: g0)
        p.push(slot: 0, host: block(1) + 10_000, value: 0.9, session: 1, epoch: 1, gen: g0)
        let c0 = render(p, 0)
        #expect(c0.filter { $0.address == 10 } == [Call(offset: 10, ramp: 0, address: 10, value: 0.1),
                                                    Call(offset: 30, ramp: 20, address: 10, value: 0.3)])
        #expect(c0.filter { $0.address == 20 } == [Call(offset: 50, ramp: 0, address: 20, value: 0.5)])
        #expect(render(p, 1) == [Call(offset: 10, ramp: 0, address: 10, value: 0.9)], "künftiger Wert im nächsten Block")
    }

    @Test func overdueValuesCollapseToTheNewest() {
        let p = ParamAutomationInput()
        let g = bind(p, address: 7)
        for k in 0..<5 { p.push(slot: 0, host: block(0) + UInt64(k) * 10_000, value: Float(k), session: 1, epoch: 1, gen: g) }
        #expect(render(p, 3) == [Call(offset: 0, ramp: 0, address: 7, value: 4)], "nur der jüngste, auf Offset 0")
        #expect(p.coalesced.load(ordering: .relaxed) == 4)
    }

    @Test func overdueRampStartsAtItsValueAtTheBlockStart() {
        let p = ParamAutomationInput()
        let g = bind(p, address: 7)
        // Rampe 0 → 1 über 4 Blöcke ab Block 0; erst Block 1 läuft: Wert 0,25 auf 0, nur bis Blockende vorplanen.
        p.push(slot: 0, host: block(0), value: 1, ramp: 400_000, from: 0, session: 1, epoch: 1, gen: g)
        #expect(render(p, 1) == [Call(offset: 0, ramp: 0, address: 7, value: 0.25), Call(offset: 0, ramp: 100, address: 7, value: 0.5)])
        #expect(render(p, 2).last == Call(offset: 0, ramp: 100, address: 7, value: 0.75))
        #expect(render(p, 3).last == Call(offset: 0, ramp: 100, address: 7, value: 1))
    }

    @Test func cutDropsTheOldPlanFromItsTime() {
        let p = ParamAutomationInput()
        let g = bind(p, address: 7)
        p.push(slot: 0, host: block(2), value: 0.2, session: 1, epoch: 1, gen: g)
        p.push(slot: 0, host: block(3), value: 0.3, session: 1, epoch: 1, gen: g)
        p.push(slot: 0, host: block(2) + 10_000, value: 0.8, flags: .cut, session: 1, epoch: 1, gen: g)
        _ = render(p, 0)
        #expect(render(p, 2) == [Call(offset: 0, ramp: 0, address: 7, value: 0.2), Call(offset: 10, ramp: 0, address: 7, value: 0.8)])
        #expect(render(p, 3).isEmpty, "alter Wert bei Block 3 verworfen")
    }

    @Test func endOfSessionReturnsTheHandWithoutMain() {
        let p = ParamAutomationInput()
        let transport = ManagedAtomic<UInt64>(TransportWord(phase: .running, session: 4).packed)
        let end = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))
        p.attachTransport(transport, end: end)
        let g = bind(p, address: 7, hand: 0.25)
        p.push(slot: 0, host: block(1), value: 0.6, session: 4, epoch: 1, gen: g)
        p.push(slot: 0, host: block(3), value: 0.7, session: 4, epoch: 1, gen: g)
        #expect(render(p, 1) == [Call(offset: 0, ramp: 0, address: 7, value: 0.6)])
        // Lokaler Stopp: Kante = Blockbeginn.
        transport.store(TransportWord(phase: .stopping, session: 4).packed, ordering: .sequentiallyConsistent)
        #expect(render(p, 2) == [Call(offset: 0, ramp: 0, address: 7, value: 0.25)], "Handwert, Plan danach weg")
        #expect(render(p, 3).isEmpty)
        // Ein spät gelieferter Wert der beendeten Sitzung wirkt nicht.
        p.push(slot: 0, host: block(4), value: 0.9, session: 4, epoch: 1, gen: g)
        #expect(render(p, 4).isEmpty)
    }

    @Test func externalStopEdgeKeepsThePlanBeforeIt() {
        let p = ParamAutomationInput()
        let transport = ManagedAtomic<UInt64>(TransportWord(phase: .running, source: .ext, session: 9).packed)
        let end = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))
        p.attachTransport(transport, end: end)
        let g = bind(p, address: 7, hand: 0.1)
        p.push(slot: 0, host: block(1) + 20_000, value: 0.5, session: 9, epoch: 1, gen: g)
        p.push(slot: 0, host: block(1) + 80_000, value: 0.6, session: 9, epoch: 1, gen: g)
        _ = render(p, 0)
        end.store(DoubleWord(first: UInt(block(1) + 50_000), second: UInt(9) | 1 << 32), ordering: .sequentiallyConsistent)
        transport.store(TransportWord(phase: .stopping, source: .ext, session: 9, extStop: true).packed,
                        ordering: .sequentiallyConsistent)
        #expect(render(p, 1) == [Call(offset: 20, ramp: 0, address: 7, value: 0.5), Call(offset: 50, ramp: 0, address: 7, value: 0.1)])
    }

    @Test func staleObserverTakesNothingAndForeignOccupancyIsDropped() {
        let p = ParamAutomationInput()
        let g = bind(p, address: 7, epoch: 2)
        p.push(slot: 0, host: block(0), value: 0.6, session: 1, epoch: 2, gen: g)
        // Alter Observer (Belegung 1, aktuell 2): entnimmt nichts.
        #expect(render(p, 0, epoch: 1, current: 2).isEmpty && p.pendingInRing == 1)
        #expect(render(p, 0, epoch: 2) == [Call(offset: 0, ramp: 0, address: 7, value: 0.6)])
        p.push(slot: 0, host: block(1), value: 0.4, session: 1, epoch: 1, gen: g)
        #expect(render(p, 1, epoch: 2).isEmpty && p.foreign.load(ordering: .relaxed) == 1)
        // Ohne gültige Hostzeit wird nichts entnommen.
        p.push(slot: 0, host: block(2), value: 0.4, session: 1, epoch: 2, gen: g)
        var calls = 0
        p.render(epoch: 2, current: { 2 }, advance: 0, hostStart: 0, hostValid: false, frames: 100, ticksPerFrame: tpf) { _, _, _, _ in calls += 1 }
        #expect(calls == 0 && p.pendingInRing == 1)
    }

    @Test func newInstanceDropsThePlansOfTheOldOne() {
        let p = ParamAutomationInput()
        let g = bind(p, address: 7, epoch: 1)
        p.push(slot: 0, host: block(3), value: 0.6, session: 1, epoch: 1, gen: g)
        _ = render(p, 0, epoch: 1)
        // Neue Instanz auf demselben Platz, gleiche Adresse, ohne neue Kurve: kein alter Wert.
        #expect(render(p, 3, epoch: 2).isEmpty)
    }

    @Test func rebindingEndsTheOldTargetAtItsEdge() {
        let p = ParamAutomationInput()
        let transport = ManagedAtomic<UInt64>(TransportWord(phase: .running, session: 1).packed)
        p.attachTransport(transport, end: ManagedAtomic(DoubleWord(first: 0, second: 0)))
        let g1 = bind(p, address: 7, hand: 0.3)
        p.push(slot: 0, host: block(1), value: 0.6, session: 1, epoch: 1, gen: g1)
        p.push(slot: 0, host: block(3), value: 0.7, session: 1, epoch: 1, gen: g1)
        _ = render(p, 0)
        // Neues Ziel auf Platz 0 ab Block 2: alter Plan davor bleibt, danach weg; alter Handwert auf der Kante.
        let g2 = bind(p, address: 9, at: block(2))
        // Ein alter Wert vor der Kante, noch im Ring, kommt an; einer danach nicht.
        p.push(slot: 0, host: block(1) + 50_000, value: 0.65, session: 1, epoch: 1, gen: g1)
        p.push(slot: 0, host: block(2) + 10_000, value: 0.66, session: 1, epoch: 1, gen: g1)
        p.push(slot: 0, host: block(2) + 20_000, value: 0.2, session: 1, epoch: 1, gen: g2)
        #expect(render(p, 1) == [Call(offset: 0, ramp: 0, address: 7, value: 0.6), Call(offset: 50, ramp: 0, address: 7, value: 0.65)])
        #expect(render(p, 2) == [Call(offset: 0, ramp: 0, address: 7, value: 0.3), Call(offset: 20, ramp: 0, address: 9, value: 0.2)])
        #expect(render(p, 3).isEmpty)
    }

    @Test func valueOfAnUnseenBindingWaitsInTheRing() {
        let p = ParamAutomationInput()
        let g1 = bind(p, address: 7)
        _ = render(p, 0)
        let g2 = p.makeGeneration()
        p.push(slot: 0, host: block(1), value: 0.5, session: 1, epoch: 1, gen: g2)
        #expect(render(p, 0).isEmpty && p.pendingInRing == 1, "wartet, verworfen wird nichts")
        #expect(p.bind(slot: 0, gen: g2, epoch: 1, address: 8, hand: nil, at: 1, applyNow: false))
        #expect(render(p, 1) == [Call(offset: 0, ramp: 0, address: 8, value: 0.5)])
        _ = g1
    }

    @Test func applyNowSetsTheHandOfANewBinding() {
        let p = ParamAutomationInput()
        bind(p, address: 7, hand: 0.4, now: true)
        #expect(render(p, 0) == [Call(offset: 0, ramp: 0, address: 7, value: 0.4)])
    }

    @Test func overflowingListReportsALoss() {
        let p = ParamAutomationInput()
        let g = bind(p, address: 1)
        for k in 0...ParamAutomationInput.perTarget {
            p.push(slot: 0, host: block(50) + UInt64(k), value: Float(k), session: 1, epoch: 1, gen: g)
        }
        #expect(p.lostCount(slot: 0) == 0)
        _ = render(p, 0)
        #expect(p.lostCount(slot: 0) == 1)
    }

    @Test func edgeStaysValidAfterMainMovesOnAndAppliesToAPlanReadInTheStopBlock() {
        let p = ParamAutomationInput()
        let transport = ManagedAtomic<UInt64>(TransportWord(phase: .running, session: 5).packed)
        let end = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))
        p.attachTransport(transport, end: end)
        let g = bind(p, address: 7, hand: 0.2)
        // Plan der Sitzung, erst im Stoppblock gelesen; Kante in Block 1 bei 40 Frames.
        p.push(slot: 0, host: block(1) + 20_000, value: 0.5, session: 5, epoch: 1, gen: g)
        p.push(slot: 0, host: block(1) + 60_000, value: 0.6, session: 5, epoch: 1, gen: g)
        end.store(DoubleWord(first: UInt(block(1) + 40_000), second: UInt(5) | 1 << 32), ordering: .sequentiallyConsistent)
        // Main ist schon weiter (Vorbereitung der nächsten Sitzung): die Kante gilt trotzdem.
        transport.store(TransportWord(phase: .mainBusy, session: 6).packed, ordering: .sequentiallyConsistent)
        #expect(render(p, 1) == [Call(offset: 20, ramp: 0, address: 7, value: 0.5), Call(offset: 40, ramp: 0, address: 7, value: 0.2)])
        #expect(render(p, 2).isEmpty, "keine zweite Rückgabe")
    }

    @Test func staleObserverLeavesCommandsAndValuesOfTheSuccessor() {
        let p = ParamAutomationInput()
        var current: UInt32 = 1
        func r(_ i: Int, _ epoch: UInt32) -> [Call] {
            var out: [Call] = []
            p.render(epoch: epoch, current: { current }, advance: 0, hostStart: block(i), hostValid: true, frames: 100,
                     ticksPerFrame: tpf) { out.append(Call(offset: $0, ramp: $1, address: $2, value: $3)) }
            return out
        }
        // Neue Belegung 2: Bindung und Wert stehen bereit, der alte Observer (1) läuft noch mit veralteter Sicht.
        let g = bind(p, address: 7, hand: 0.3, epoch: 2)
        p.push(slot: 0, host: block(1), value: 0.6, session: 1, epoch: 2, gen: g)
        current = 1                                        // alter Observer sieht noch sich selbst als aktuell
        #expect(r(0, 1).isEmpty)
        #expect(p.commandsInRing == 1 && p.pendingInRing == 1, "nichts des Nachfolgers verbraucht")
        current = 2
        #expect(r(1, 2) == [Call(offset: 0, ramp: 0, address: 7, value: 0.6)])
    }

    @Test func releaseThenNewBindingKeepsTheOldPlanBeforeTheRelease() {
        let p = ParamAutomationInput()
        let g1 = bind(p, address: 7, hand: 0.3)
        _ = render(p, 0)
        p.push(slot: 0, host: block(1) + 10_000, value: 0.6, session: 1, epoch: 1, gen: g1)
        // Freigabe bei Block 1 + 50, neue Bindung bei Block 1 + 70 — beide vor dem nächsten Render.
        _ = p.bind(slot: 0, gen: p.makeGeneration(), epoch: 1, address: nil, hand: nil, at: block(1) + 50_000, applyNow: false)
        let g3 = bind(p, address: 9, at: block(1) + 70_000)
        p.push(slot: 0, host: block(1) + 80_000, value: 0.1, session: 1, epoch: 1, gen: g3)
        #expect(render(p, 1) == [Call(offset: 10, ramp: 0, address: 7, value: 0.6), Call(offset: 50, ramp: 0, address: 7, value: 0.3),
                                 Call(offset: 80, ramp: 0, address: 9, value: 0.1)])
    }

    @Test func overdueValuesCollapsePerParameterNotPerSlot() {
        let p = ParamAutomationInput()
        let g1 = bind(p, address: 7, hand: 0.3)
        _ = render(p, 0)
        let g2 = bind(p, address: 9, at: block(1))
        p.push(slot: 0, host: block(1) + 10_000, value: 0.8, session: 1, epoch: 1, gen: g2)
        _ = g1
        // Erst Block 3: Rückgabe an 7 und Wert an 9 sind beide überfällig — beide kommen an.
        #expect(render(p, 3) == [Call(offset: 0, ramp: 0, address: 7, value: 0.3), Call(offset: 0, ramp: 0, address: 9, value: 0.8)])
    }

    @Test func returnFindsRoomInAFullList() {
        let p = ParamAutomationInput()
        let transport = ManagedAtomic<UInt64>(TransportWord(phase: .running, session: 2).packed)
        let end = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))
        p.attachTransport(transport, end: end)
        let g = bind(p, address: 7, hand: 0.5)
        for k in 0..<ParamAutomationInput.perTarget {
            p.push(slot: 0, host: block(40) + UInt64(k), value: Float(k), session: 2, epoch: 1, gen: g)
        }
        _ = render(p, 0)
        end.store(DoubleWord(first: UInt(block(60)), second: UInt(2) | 1 << 32), ordering: .sequentiallyConsistent)
        transport.store(TransportWord(phase: .stopping, session: 2).packed, ordering: .sequentiallyConsistent)
        _ = render(p, 1)
        let late = render(p, 60)
        #expect(late.last == Call(offset: 0, ramp: 0, address: 7, value: 0.5), "Rückgabe kam trotz voller Liste an")
    }

    @Test func songOffOnOffReturnsTwiceInTheSameSession() {
        let p = ParamAutomationInput()
        let transport = ManagedAtomic<UInt64>(TransportWord(phase: .running, session: 3).packed)
        p.attachTransport(transport, end: ManagedAtomic(DoubleWord(first: 0, second: 0)))
        let g = bind(p, address: 7, hand: 0.1)
        p.push(slot: 0, host: block(1), value: 0.5, session: 3, epoch: 1, gen: g, pass: 1)
        p.push(slot: 0, host: block(2), value: 0, flags: [.release, .cut], session: 3, epoch: 1, gen: g, pass: 1)
        p.push(slot: 0, host: block(3), value: 0.6, flags: .cut, session: 3, epoch: 1, gen: g, pass: 2)
        p.push(slot: 0, host: block(4), value: 0, flags: [.release, .cut], session: 3, epoch: 1, gen: g, pass: 2)
        _ = render(p, 0)
        #expect(render(p, 1) == [Call(offset: 0, ramp: 0, address: 7, value: 0.5)])
        #expect(render(p, 2) == [Call(offset: 0, ramp: 0, address: 7, value: 0.1)])
        #expect(render(p, 3) == [Call(offset: 0, ramp: 0, address: 7, value: 0.6)])
        #expect(render(p, 4) == [Call(offset: 0, ramp: 0, address: 7, value: 0.1)], "zweiter Durchgang gibt zurück")
    }

    @Test func firstValueOfAPreparedSessionIsKept() {
        let p = ParamAutomationInput()
        // Render sieht noch „vorbereitet“ (armed) für Sitzung 2; ihr erster Wert ist schon da.
        let transport = ManagedAtomic<UInt64>(TransportWord(phase: .armed, source: .ext, session: 2).packed)
        p.attachTransport(transport, end: ManagedAtomic(DoubleWord(first: 0, second: 0)))
        let g = bind(p, address: 7, hand: 0.1)
        p.push(slot: 0, host: block(1), value: 0.7, session: 2, epoch: 1, gen: g)
        _ = render(p, 0)
        #expect(render(p, 1) == [Call(offset: 0, ramp: 0, address: 7, value: 0.7)])
    }

    @Test func newSessionEndsTheOldPlanAtItsEdgeFirst() {
        let p = ParamAutomationInput()
        let transport = ManagedAtomic<UInt64>(TransportWord(phase: .running, session: 1).packed)
        let end = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))
        p.attachTransport(transport, end: end)
        let g = bind(p, address: 7, hand: 0.1)
        p.push(slot: 0, host: block(1), value: 0.5, session: 1, epoch: 1, gen: g)
        p.push(slot: 0, host: block(1) + 80_000, value: 0.55, session: 1, epoch: 1, gen: g)
        _ = render(p, 0)
        // A endet bei Block 1 + 40; B startet; ihr erster Wert kommt vor dem Abschluss von A.
        end.store(DoubleWord(first: UInt(block(1) + 40_000), second: UInt(1) | 1 << 32), ordering: .sequentiallyConsistent)
        transport.store(TransportWord(phase: .running, session: 2).packed, ordering: .sequentiallyConsistent)
        p.push(slot: 0, host: block(1) + 90_000, value: 0.9, flags: .cut, session: 2, epoch: 1, gen: g)
        #expect(render(p, 1) == [Call(offset: 0, ramp: 0, address: 7, value: 0.5), Call(offset: 40, ramp: 0, address: 7, value: 0.1),
                                 Call(offset: 90, ramp: 0, address: 7, value: 0.9)])
    }

    @Test func aReturnNeverDisplacesAnotherReturn() {
        let p = ParamAutomationInput()
        let gA = bind(p, address: 7, hand: 0.3)
        for k in 0..<ParamAutomationInput.perTarget {
            p.push(slot: 0, host: block(5) + UInt64(k) * 100, value: Float(k), session: 1, epoch: 1, gen: gA)
        }
        _ = render(p, 0)
        // A → B bei Block 6, B → C bei Block 7, beide vor dem nächsten Render: zwei Rückgaben bei voller Liste.
        let gB = bind(p, address: 8, hand: 0.4, at: block(6))
        _ = bind(p, address: 9, at: block(7))
        _ = gB
        _ = render(p, 1)
        let a = render(p, 6), b = render(p, 7)
        #expect(a.contains(Call(offset: 0, ramp: 0, address: 7, value: 0.3)), "Rückgabe an A")
        #expect(b.contains(Call(offset: 0, ramp: 0, address: 8, value: 0.4)), "Rückgabe an B")
    }

    @Test func earlierStopPullsAPlannedSongOffReturnForward() {
        let p = ParamAutomationInput()
        let transport = ManagedAtomic<UInt64>(TransportWord(phase: .running, session: 3).packed)
        let end = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))
        p.attachTransport(transport, end: end)
        let g = bind(p, address: 7, hand: 0.1)
        p.push(slot: 0, host: block(1) + 10_000, value: 0.5, session: 3, epoch: 1, gen: g, pass: 1)
        p.push(slot: 0, host: block(2) + 40_000, value: 0.8, session: 3, epoch: 1, gen: g, pass: 1)
        p.push(slot: 0, host: block(2) + 50_000, value: 0, flags: [.release, .cut], session: 3, epoch: 1, gen: g, pass: 1)
        _ = render(p, 0)
        #expect(render(p, 1) == [Call(offset: 10, ramp: 0, address: 7, value: 0.5)])
        // Lokaler Stopp gewinnt mit früherer Kante, nachdem Wert und Rückgabe schon entnommen sind.
        end.store(DoubleWord(first: UInt(block(2) + 30_000), second: UInt(3) | 1 << 32), ordering: .sequentiallyConsistent)
        transport.store(TransportWord(phase: .stopping, session: 3).packed, ordering: .sequentiallyConsistent)
        #expect(render(p, 2) == [Call(offset: 30, ramp: 0, address: 7, value: 0.1)], "genau ein Handwert an der Stoppkante")
        #expect(render(p, 3).isEmpty)
    }

    @Test func earlierStopBeforeANewSessionValueStillReturnsAtTheStopEdge() {
        let p = ParamAutomationInput()
        let transport = ManagedAtomic<UInt64>(TransportWord(phase: .running, session: 3).packed)
        let end = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))
        p.attachTransport(transport, end: end)
        let g = bind(p, address: 7, hand: 0.1)
        p.push(slot: 0, host: block(1) + 10_000, value: 0.5, session: 3, epoch: 1, gen: g, pass: 1)
        p.push(slot: 0, host: block(2) + 40_000, value: 0.8, session: 3, epoch: 1, gen: g, pass: 1)
        p.push(slot: 0, host: block(2) + 50_000, value: 0, flags: [.release, .cut], session: 3, epoch: 1, gen: g, pass: 1)
        _ = render(p, 0)
        _ = render(p, 1)
        // Stopp von 3 bei 30, gleich darauf Sitzung 4 mit Wert bei 60.
        end.store(DoubleWord(first: UInt(block(2) + 30_000), second: UInt(3) | 1 << 32), ordering: .sequentiallyConsistent)
        transport.store(TransportWord(phase: .running, session: 4).packed, ordering: .sequentiallyConsistent)
        p.push(slot: 0, host: block(2) + 60_000, value: 0.9, flags: .cut, session: 4, epoch: 1, gen: g, pass: 2)
        #expect(render(p, 2) == [Call(offset: 30, ramp: 0, address: 7, value: 0.1), Call(offset: 60, ramp: 0, address: 7, value: 0.9)])
    }

    private func running(_ p: ParamAutomationInput, _ session: UInt32) -> (ManagedAtomic<UInt64>, ManagedAtomic<DoubleWord>) {
        let transport = ManagedAtomic<UInt64>(TransportWord(phase: .running, session: session).packed)
        let end = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))
        p.attachTransport(transport, end: end)
        return (transport, end)
    }
    private func stop(_ t: ManagedAtomic<UInt64>, _ e: ManagedAtomic<DoubleWord>, session: UInt32, at host: UInt64) {
        e.store(DoubleWord(first: UInt(host), second: UInt(session) | 1 << 32), ordering: .sequentiallyConsistent)
        t.store(TransportWord(phase: .stopping, session: session).packed, ordering: .sequentiallyConsistent)
    }

    @Test func stopBeforeTwoPlannedPassesReturnsOnceForTheEffectivePass() {
        // Codex 31: A-Wert 140, A-Rückgabe 150, B-Wert 160, B-Rückgabe 170 schon entnommen; Stopp bei 130.
        let p = ParamAutomationInput()
        let (t, e) = running(p, 3)
        let g = bind(p, address: 7, hand: 0.1)
        p.push(slot: 0, host: block(1) + 10_000, value: 0.5, session: 3, epoch: 1, gen: g, pass: 1)
        p.push(slot: 0, host: block(2) + 40_000, value: 0.8, session: 3, epoch: 1, gen: g, pass: 1)
        p.push(slot: 0, host: block(2) + 50_000, value: 0, flags: [.release, .cut], session: 3, epoch: 1, gen: g, pass: 1)
        p.push(slot: 0, host: block(2) + 60_000, value: 0.9, flags: .cut, session: 3, epoch: 1, gen: g, pass: 2)
        p.push(slot: 0, host: block(2) + 70_000, value: 0, flags: [.release, .cut], session: 3, epoch: 1, gen: g, pass: 2)
        _ = render(p, 0)
        #expect(render(p, 1) == [Call(offset: 10, ramp: 0, address: 7, value: 0.5)])
        stop(t, e, session: 3, at: block(2) + 30_000)
        #expect(render(p, 2) == [Call(offset: 30, ramp: 0, address: 7, value: 0.1)])
        #expect(render(p, 3).isEmpty)
    }

    @Test func aPassThatNeverReachedTheStopEdgeGetsNoReturnOfItsOwn() {
        let p = ParamAutomationInput()
        let (t, e) = running(p, 3)
        let g = bind(p, address: 7, hand: 0.1)
        p.push(slot: 0, host: block(1) + 10_000, value: 0.5, session: 3, epoch: 1, gen: g, pass: 1)
        p.push(slot: 0, host: block(2) + 50_000, value: 0, flags: [.release, .cut], session: 3, epoch: 1, gen: g, pass: 1)
        p.push(slot: 0, host: block(2) + 60_000, value: 0.9, flags: .cut, session: 3, epoch: 1, gen: g, pass: 2)
        _ = render(p, 0)
        _ = render(p, 1)
        stop(t, e, session: 3, at: block(2) + 30_000)
        #expect(render(p, 2) == [Call(offset: 30, ramp: 0, address: 7, value: 0.1)], "genau eine Rückgabe")
    }

    @Test func bindingChangeBeforeTheStopLeavesNoSecondReturn() {
        let p = ParamAutomationInput()
        let (t, e) = running(p, 3)
        let g = bind(p, address: 7, hand: 0.1)
        p.push(slot: 0, host: block(1) + 10_000, value: 0.5, session: 3, epoch: 1, gen: g, pass: 1)
        p.push(slot: 0, host: block(2) + 50_000, value: 0, flags: [.release, .cut], session: 3, epoch: 1, gen: g, pass: 1)
        _ = render(p, 0)
        _ = render(p, 1)
        _ = bind(p, address: 8, hand: 0.4, at: block(2) + 40_000)          // A endet bei 40 mit Rückgabe
        stop(t, e, session: 3, at: block(2) + 45_000)
        #expect(render(p, 2) == [Call(offset: 40, ramp: 0, address: 7, value: 0.1)])
    }

    @Test func aRampCrossingTheStopEdgeEndsThere() {
        let p = ParamAutomationInput()
        let (t, e) = running(p, 3)
        let g = bind(p, address: 7, hand: 0.1)
        p.push(slot: 0, host: block(2) + 20_000, value: 1, ramp: 30_000, from: 0, session: 3, epoch: 1, gen: g, pass: 1)
        _ = render(p, 0)
        _ = render(p, 1)
        stop(t, e, session: 3, at: block(2) + 30_000)
        let calls = render(p, 2)
        #expect(calls.count == 3)
        #expect(calls.first == Call(offset: 20, ramp: 0, address: 7, value: 0))
        if calls.count == 3 {
            #expect(calls[1].offset == 20 && calls[1].ramp == 10 && abs(calls[1].value - 1.0 / 3) < 0.001)
            #expect(calls[2] == Call(offset: 30, ramp: 0, address: 7, value: 0.1))
        }
    }

    @Test func rebindingTheSameParameterKeepsAPlannedSongOffReturn() {
        // Codex 32: A setzt 0,6; Song aus bei 150 liegt im Vorrat bzw. noch im Ring; bei 140 dieselbe Adresse neu (0,25).
        for inRing in [false, true] {
            let p = ParamAutomationInput()
            _ = running(p, 3)
            let g1 = bind(p, address: 7, hand: 0.1)
            p.push(slot: 0, host: block(1) + 10_000, value: 0.6, session: 3, epoch: 1, gen: g1, pass: 1)
            if !inRing {
                p.push(slot: 0, host: block(2) + 50_000, value: 0, flags: [.release, .cut], session: 3, epoch: 1, gen: g1, pass: 1)
            }
            _ = render(p, 0)
            #expect(render(p, 1) == [Call(offset: 10, ramp: 0, address: 7, value: 0.6)])
            _ = bind(p, address: 7, hand: 0.25, at: block(2) + 40_000)
            if inRing {
                p.push(slot: 0, host: block(2) + 50_000, value: 0, flags: [.release, .cut], session: 3, epoch: 1, gen: g1, pass: 1)
            }
            #expect(render(p, 2) == [Call(offset: 50, ramp: 0, address: 7, value: 0.25)], "inRing \(inRing)")
            #expect(render(p, 3).isEmpty)
        }
    }

    @Test func rebindingWithoutAKnownHandDropsThePlannedReturn() {
        // Codex 33 (R33-09): Neubindung ohne Handwert: weder Vorrat noch Ring schicken den alten Handwert.
        for inRing in [false, true] {
            let p = ParamAutomationInput()
            _ = running(p, 3)
            let g1 = bind(p, address: 7, hand: 0.1)
            p.push(slot: 0, host: block(1) + 10_000, value: 0.6, session: 3, epoch: 1, gen: g1, pass: 1)
            if !inRing {
                p.push(slot: 0, host: block(2) + 50_000, value: 0, flags: [.release, .cut], session: 3, epoch: 1, gen: g1, pass: 1)
            }
            _ = render(p, 0)
            _ = render(p, 1)
            _ = bind(p, address: 7, at: block(2) + 40_000)
            if inRing {
                p.push(slot: 0, host: block(2) + 50_000, value: 0, flags: [.release, .cut], session: 3, epoch: 1, gen: g1, pass: 1)
            }
            #expect(render(p, 2).isEmpty, "inRing \(inRing)")
        }
    }

    @Test func aLateOldValueIsClosedByTheSameAddressBindingReturn() {
        // Codex 33 (R33-08): 0,6 bei 30 noch nicht ausgegeben; g2 dieselbe Adresse bei 40 (0,25), g3 Adresse 8 bei 50;
        // ab 60 wieder Adresse 7 ohne Wert; Stopp bei 70: keine zweite Rückgabe an 7.
        let p = ParamAutomationInput()
        let (t, e) = running(p, 3)
        let g1 = bind(p, address: 7, hand: 0.1)
        _ = render(p, 0)
        _ = render(p, 1)
        p.push(slot: 0, host: block(2) + 30_000, value: 0.6, session: 3, epoch: 1, gen: g1, pass: 1)
        _ = bind(p, address: 7, hand: 0.25, at: block(2) + 40_000)
        _ = bind(p, address: 8, hand: 0.5, at: block(2) + 50_000)
        _ = bind(p, address: 7, hand: 0.25, at: block(2) + 60_000)
        stop(t, e, session: 3, at: block(2) + 70_000)
        let calls = render(p, 2)
        #expect(calls == [Call(offset: 30, ramp: 0, address: 7, value: 0.6), Call(offset: 50, ramp: 0, address: 7, value: 0.25),
                          Call(offset: 60, ramp: 0, address: 8, value: 0.5)])
        #expect(render(p, 3).isEmpty)
    }

    @Test func anEmittedValueIsClosedByAPlannedSameAddressReturn() {
        // Codex 34 (R34-06): 0,6 schon im vorigen Block ausgegeben; Neubindung 7 bei 40 (0,25), 8 bei 50, 7 bei 60; Stopp 70.
        let p = ParamAutomationInput()
        let (t, e) = running(p, 3)
        let g1 = bind(p, address: 7, hand: 0.1)
        p.push(slot: 0, host: block(1) + 30_000, value: 0.6, session: 3, epoch: 1, gen: g1, pass: 1)
        _ = render(p, 0)
        #expect(render(p, 1) == [Call(offset: 30, ramp: 0, address: 7, value: 0.6)])
        _ = bind(p, address: 7, hand: 0.25, at: block(2) + 40_000)
        _ = bind(p, address: 8, hand: 0.5, at: block(2) + 50_000)
        _ = bind(p, address: 7, hand: 0.25, at: block(2) + 60_000)
        stop(t, e, session: 3, at: block(2) + 70_000)
        #expect(render(p, 2) == [Call(offset: 50, ramp: 0, address: 7, value: 0.25), Call(offset: 60, ramp: 0, address: 8, value: 0.5)])
        #expect(render(p, 3).isEmpty)
    }

    @Test func returnUsesTheHandKnownAtItsEdgeInRingAndStore() {
        // Codex 34 (R34-07): g2 ohne Handwert bei 40, g3 mit 0,3 bei 45, Song aus bei 50 — beide Wege gleich.
        for inRing in [false, true] {
            let p = ParamAutomationInput()
            _ = running(p, 3)
            let g1 = bind(p, address: 7, hand: 0.1)
            p.push(slot: 0, host: block(1) + 10_000, value: 0.6, session: 3, epoch: 1, gen: g1, pass: 1)
            if !inRing {
                p.push(slot: 0, host: block(2) + 50_000, value: 0, flags: [.release, .cut], session: 3, epoch: 1, gen: g1, pass: 1)
            }
            _ = render(p, 0)
            _ = render(p, 1)
            _ = bind(p, address: 7, at: block(2) + 40_000)
            _ = bind(p, address: 7, hand: 0.3, at: block(2) + 45_000)
            if inRing {
                p.push(slot: 0, host: block(2) + 50_000, value: 0, flags: [.release, .cut], session: 3, epoch: 1, gen: g1, pass: 1)
            }
            #expect(render(p, 2) == [Call(offset: 50, ramp: 0, address: 7, value: 0.3)], "inRing \(inRing)")
        }
    }

    @Test func aPlaceholderWithoutHandDoesNotHideAnOlderValueWhenOverdue() {
        // Codex 35 (R35-03): 0,6 bei 10 und Song aus bei 50 im Vorrat; Neubindung ohne Handwert bei 40; Render erst danach.
        let p = ParamAutomationInput()
        _ = running(p, 3)
        let g1 = bind(p, address: 7, hand: 0.1)
        p.push(slot: 0, host: block(2) + 10_000, value: 0.6, session: 3, epoch: 1, gen: g1, pass: 1)
        p.push(slot: 0, host: block(2) + 50_000, value: 0, flags: [.release, .cut], session: 3, epoch: 1, gen: g1, pass: 1)
        _ = render(p, 0)
        _ = render(p, 1)
        _ = bind(p, address: 7, at: block(2) + 40_000)
        #expect(render(p, 3) == [Call(offset: 0, ramp: 0, address: 7, value: 0.6)])
    }

    @Test func fullRingCountsAndRefuses() {
        let p = ParamAutomationInput()
        for k in 0..<ParamAutomationInput.ringCapacity {
            #expect(p.push(slot: 0, host: block(9) + UInt64(k), value: 0, session: 1, epoch: 1, gen: 1))
        }
        #expect(!p.push(slot: 0, host: block(9), value: 0, session: 1, epoch: 1, gen: 1))
        #expect(p.dropped.load(ordering: .relaxed) == 1)
    }
}

@Suite struct ParamAutomationModelTests {
    let ref = ParameterRef(address: 42, name: "Cutoff", component: "aumu-test-test")

    @Test func handValueSurvivesSaveAndLoad() throws {
        var lane = AutomationLane(target: .parameter(ref), points: [.init(pulse: 0, value: 0.3), .init(pulse: 96, value: 0.9)])
        lane.hand = 0.42
        let back = try JSONDecoder().decode(AutomationLane.self, from: JSONEncoder().encode(lane))
        #expect(back == lane && back.hand == 0.42)
        // Ohne Handwert kein Schlüssel und keine erfundene Rückgabe.
        var plain = lane; plain.hand = nil
        let data = try JSONEncoder().encode(plain)
        #expect(!String(decoding: data, as: UTF8.self).contains("\"hand\""))
        #expect(try JSONDecoder().decode(AutomationLane.self, from: data).hand == nil)
    }

    @Test func handOutsideTheRangeIsRejectedOnLoadAndClampedInMemory() throws {
        let json = #"{"target":{"kind":"parameter","parameter":{"address":42,"name":"Cutoff"}},"points":[],"hand":1.5}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(AutomationLane.self, from: Data(json.utf8)) }
        var lane = AutomationLane(target: .parameter(ref))
        lane.hand = 3; #expect(lane.hand == 1)
        lane.hand = .nan; #expect(lane.hand == nil)
    }

    @Test func parameterLanesPlayReadWhateverTheFileSays() throws {
        var lane = AutomationLane(target: .parameter(ref), points: [.init(pulse: 0, value: 0.5)])
        lane.mode = .latch
        let back = try JSONDecoder().decode(AutomationLane.self, from: JSONEncoder().encode(lane))
        #expect(back.mode == .read)
    }

    @Test func parameterValuesAreNormalized() {
        let lane = AutomationLane(target: .parameter(ref), points: [.init(pulse: 0, value: 4), .init(pulse: 6, value: -1)])
        #expect(lane.points.map(\.value) == [1, 0])
    }

    @Test func snapshotScalesIntoTheParameterRange() {
        let a = ParamAutomationSnapshot(curve: AutomationSnapshot(slot: 0, lane: 0, epoch: 1, revision: 0, pulses: [0], values: [0.5], hold: [false]),
                                        queue: -1, route: 0, epoch: 1, target: 0, address: 42, min: 20, max: 220,
                                        rampable: false, hand: nil)
        #expect(a.scaled(0.5) == 120 && a.scaled(2) == 220 && a.scaled(-1) == 20)
    }
}

extension ParamAutomationInputTests {
    @Test func fullReadInputDoesNotConsumeNoteSpaceAndStaleCCIsSuppressed() {
        let q = AUEventQueue(ringCapacity: 8, pendingCapacity: 8)
        q.setActive(true)
        let epoch = q.occupancyEpoch
        let g = bind(q.paramAuto, address: 0, epoch: epoch)
        for k in 0..<ParamAutomationInput.ringCapacity {
            #expect(q.pushAutomation(slot: 0, value: 1, at: start + UInt64(k), ramp: 0, from: .nan,
                                     flags: [], session: 1, epoch: epoch, gen: g, pass: 1))
        }
        #expect(!q.pushAutomation(slot: 0, value: 1, at: start, ramp: 0, from: .nan,
                                  flags: [], session: 1, epoch: epoch, gen: g, pass: 1))
        #expect(q.pushParameterFromTick(address: 0, value: 4, at: start))
        #expect(q.pushParameterFromTick(address: 1, value: 5, at: start))
        #expect(q.pushFromTick(0x90, 60, 100, at: start))
        #expect(q.pushFromTick(0x80, 60, 0, at: start + 40_000))
        _ = render(q.paramAuto, 0, epoch: epoch)
        var notes: [UInt32] = [], times: [Int] = [], addresses: [UInt64] = []
        q.render(hostStart: start, hostValid: true, frames: 100, ticksPerFrame: tpf,
                 emit: { times.append($0); notes.append($1) }, emitParameter: { _, a, _ in addresses.append(a) })
        #expect(notes == [AUEvent.pack(0x90, 60, 100), AUEvent.pack(0x80, 60, 0)])
        #expect(times == [0, 40])
        #expect(addresses == [1])
    }

    @Test func concurrentOwnershipAndReturn() {
        let p = ParamAutomationInput()
        let g = bind(p, address: 7, hand: 0.125)
        let host = start
        DispatchQueue.concurrentPerform(iterations: 3) { worker in
            for i in 0..<512 {
                let t = host + UInt64(i * 100)
                switch worker {
                case 0:
                    p.push(slot: 0, host: t, value: 1, session: 1, epoch: 1, gen: g)
                case 1:
                    p.render(epoch: 1, current: { 1 }, advance: 0, hostStart: t, hostValid: true, frames: 100,
                             ticksPerFrame: 1) { _, _, _, _ in }
                default:
                    _ = p.owns(address: 7, epoch: 1)
                    _ = p.returned(through: g)
                }
            }
        }
        let release = p.makeGeneration()
        #expect(p.bind(slot: 0, gen: release, epoch: 1, address: nil, hand: nil, at: block(2), applyNow: false))
        _ = render(p, 1)
        #expect(render(p, 2).last?.value == 0.125)
        _ = render(p, 3)
        #expect(p.returned(through: release))
        #expect(!p.owns(address: 7, epoch: 1))
    }
}

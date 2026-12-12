import Foundation
import Metal

private nonisolated struct GPUSimCard {
    var level: UInt8
    var cost: UInt8
    var flags: UInt8
    var padding0: UInt8
    var padding1: UInt32
    var unitLinkMask: UInt64
    var pilotLinkMask: UInt64
}

private nonisolated struct GPUSimParams {
    var deckSize: UInt32
    var iterations: UInt32
    var goingFirst: UInt32
    var mulliganStrategy: UInt32
    var baseSeed: UInt64
}

private nonisolated enum SimCardFlag {
    static let unit: UInt8 = 1 << 0
    static let pilot: UInt8 = 1 << 1
    static let command: UInt8 = 1 << 2
    static let base: UInt8 = 1 << 3
    static let burst: UInt8 = 1 << 4
    static let proactive: UInt8 = 1 << 5
}

private nonisolated struct MetalPipelineBundle: Sendable {
    let device: any MTLDevice
    let commandQueue: any MTLCommandQueue
    let pipelineState: any MTLComputePipelineState
}

private actor MetalPipelineStore {
    private var hasAttemptedInit = false
    private var cached: MetalPipelineBundle?

    func getPipeline() -> MetalPipelineBundle? {
        if hasAttemptedInit { return cached }
        hasAttemptedInit = true

        // Verify Swift/MSL struct alignment invariants once before dispatching to GPU
        guard MemoryLayout<GPUSimCard>.stride == 24,
              MemoryLayout<GPUSimCard>.offset(of: \.unitLinkMask) == 8,
              MemoryLayout<GPUSimCard>.offset(of: \.pilotLinkMask) == 16,
              MemoryLayout<GPUSimParams>.stride == 24,
              MemoryLayout<GPUSimParams>.offset(of: \.baseSeed) == 16
        else {
            return nil
        }

        guard let dev = MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue(),
              let library = try? dev.makeLibrary(source: MetalMonteCarloEngine.mslKernelSource, options: nil),
              let fn = library.makeFunction(name: "simulate_gundam_hands"),
              let pipeline = try? dev.makeComputePipelineState(function: fn)
        else {
            cached = nil
            return nil
        }

        cached = MetalPipelineBundle(device: dev, commandQueue: queue, pipelineState: pipeline)
        return cached
    }
}

nonisolated final class MetalMonteCarloEngine: Sendable {
    static let shared = MetalMonteCarloEngine()

    static let defaultGPUIterations = 100_000
    static let defaultCPUIterations = 25_000

    private let pipelineStore = MetalPipelineStore()

    @concurrent
    func simulate(
        entries: [ResolvedDeckEntry],
        goingFirst: Bool,
        mulliganStrategy: MulliganStrategy,
        iterations: Int? = nil,
        seed: UInt64? = nil
    ) async -> MonteCarloReport {
        let encoded = Self.encodeDeck(entries: entries)
        return await simulateEncoded(
            encoded: encoded,
            goingFirst: goingFirst,
            mulliganStrategy: mulliganStrategy,
            iterations: iterations,
            seed: seed
        )
    }

    @concurrent
    private func simulateEncoded(
        encoded: [GPUSimCard],
        goingFirst: Bool,
        mulliganStrategy: MulliganStrategy,
        iterations: Int?,
        seed: UInt64?
    ) async -> MonteCarloReport {
        guard !encoded.isEmpty else {
            return Self.emptyReport(goingFirst: goingFirst, mulliganStrategy: mulliganStrategy)
        }
        if let requested = iterations, requested <= 0 {
            return Self.emptyReport(goingFirst: goingFirst, mulliganStrategy: mulliganStrategy)
        }

        let chosenSeed = seed ?? UInt64.random(in: 1...UInt64.max)
        let start = CFAbsoluteTimeGetCurrent()

        if let bundle = await pipelineStore.getPipeline() {
            let count = max(1, iterations ?? Self.defaultGPUIterations)
            if let counters = await Self.runMetal(
                cards: encoded,
                goingFirst: goingFirst,
                mulliganStrategy: mulliganStrategy,
                iterations: count,
                baseSeed: chosenSeed,
                bundle: bundle
            ) {
                let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                return Self.buildReport(
                    counters: counters,
                    deckSize: encoded.count,
                    iterations: count,
                    backendLabel: "Metal GPU",
                    elapsedMs: elapsedMs,
                    goingFirst: goingFirst,
                    mulliganStrategy: mulliganStrategy
                )
            }
        }

        // Deterministic CPU fallback with bit-exact Gundam TCG rules
        let cpuCount = max(1, iterations ?? Self.defaultCPUIterations)
        let counters = Self.runCPU(
            cards: encoded,
            goingFirst: goingFirst,
            mulliganStrategy: mulliganStrategy,
            iterations: cpuCount,
            baseSeed: chosenSeed
        )
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return Self.buildReport(
            counters: counters,
            deckSize: encoded.count,
            iterations: cpuCount,
            backendLabel: "CPU Engine",
            elapsedMs: elapsedMs,
            goingFirst: goingFirst,
            mulliganStrategy: mulliganStrategy
        )
    }

    /// Common Random Numbers (CRN) What-If Card Swap:
    /// Reuses the exact same random seed and swaps cut indices in-place so every simulated shuffle is paired.
    @concurrent
    func simulateSwap(
        entries: [ResolvedDeckEntry],
        cutCard: Card,
        addCard: Card,
        swapCount: Int,
        goingFirst: Bool,
        mulliganStrategy: MulliganStrategy
    ) async -> WhatIfSwapReport {
        let clampedSwap = max(0, swapCount)
        let hasGPU = (await pipelineStore.getPipeline()) != nil
        let iterCount = hasGPU ? 60_000 : 25_000
        let sharedSeed = UInt64.random(in: 1...UInt64.max)

        let (baselineEncoded, candidateEncoded, actualCut) = Self.encodeSwapPair(
            entries: entries,
            cutCard: cutCard,
            addCard: addCard,
            swapCount: clampedSwap
        )

        if actualCut == 0 || cutCard.code == addCard.code {
            let base = await simulateEncoded(
                encoded: baselineEncoded,
                goingFirst: goingFirst,
                mulliganStrategy: mulliganStrategy,
                iterations: iterCount,
                seed: sharedSeed
            )
            return WhatIfSwapReport(
                cutCard: cutCard,
                addCard: addCard,
                swapCount: 0,
                baseline: base,
                candidate: base
            )
        }

        async let baseTask = simulateEncoded(
            encoded: baselineEncoded,
            goingFirst: goingFirst,
            mulliganStrategy: mulliganStrategy,
            iterations: iterCount,
            seed: sharedSeed
        )
        async let candTask = simulateEncoded(
            encoded: candidateEncoded,
            goingFirst: goingFirst,
            mulliganStrategy: mulliganStrategy,
            iterations: iterCount,
            seed: sharedSeed
        )

        let (baseline, candidate) = await (baseTask, candTask)
        return WhatIfSwapReport(
            cutCard: cutCard,
            addCard: addCard,
            swapCount: actualCut,
            baseline: baseline,
            candidate: candidate
        )
    }

    /// Synchronous pure CPU helper for automated verification suites.
    static func simulateSyncCPU(
        entries: [ResolvedDeckEntry],
        goingFirst: Bool,
        mulliganStrategy: MulliganStrategy,
        iterations: Int = 25_000,
        seed: UInt64 = 0x51A7_2026_CAFE_BABE
    ) -> MonteCarloReport {
        let encoded = encodeDeck(entries: entries)
        guard !encoded.isEmpty, iterations > 0 else {
            return emptyReport(goingFirst: goingFirst, mulliganStrategy: mulliganStrategy)
        }
        let start = CFAbsoluteTimeGetCurrent()
        let counters = runCPU(
            cards: encoded,
            goingFirst: goingFirst,
            mulliganStrategy: mulliganStrategy,
            iterations: iterations,
            baseSeed: seed
        )
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return buildReport(
            counters: counters,
            deckSize: encoded.count,
            iterations: iterations,
            backendLabel: "CPU Engine",
            elapsedMs: elapsedMs,
            goingFirst: goingFirst,
            mulliganStrategy: mulliganStrategy
        )
    }

    // MARK: - Deck Bitmask Encoding (UInt64 — lossless for up to 64 unique Link Units)

    private static func makeSimCard(
        _ card: Card,
        linkUnitOrder: [Card],
        linkBitByUnitCode: [String: UInt64]
    ) -> GPUSimCard {
        var flags: UInt8 = 0
        if card.isUnit { flags |= SimCardFlag.unit }
        if card.isPilot { flags |= SimCardFlag.pilot }
        if card.isCommand { flags |= SimCardFlag.command }
        if card.isBase { flags |= SimCardFlag.base }
        if card.hasBurst { flags |= SimCardFlag.burst }

        // Proactive play = Unit, Base, or Main Command that doesn't purely depend on an existing board Unit
        let isProactive = card.isUnit
            || card.isBase
            || (card.isCommand && (card.triggers.contains("Main") || card.triggers.isEmpty))
        if isProactive {
            flags |= SimCardFlag.proactive
        }

        let uMask = linkBitByUnitCode[card.code] ?? 0
        var pMask: UInt64 = 0
        if card.isPilot {
            for (bitIdx, linkedUnit) in linkUnitOrder.enumerated() {
                if linkedUnit.matchesLink(with: card) {
                    pMask |= (UInt64(1) << UInt64(bitIdx))
                }
            }
        }

        return GPUSimCard(
            level: UInt8(clamping: card.level),
            cost: UInt8(clamping: card.cost),
            flags: flags,
            padding0: 0,
            padding1: 0,
            unitLinkMask: uMask,
            pilotLinkMask: pMask
        )
    }

    private static func buildLinkRegistry(from cards: [Card]) -> ([Card], [String: UInt64]) {
        var linkUnitOrder: [Card] = []
        var linkBitByUnitCode: [String: UInt64] = [:]
        for card in cards where card.isUnit && card.hasLinkRequirements {
            if linkBitByUnitCode[card.code] == nil && linkUnitOrder.count < 64 {
                linkBitByUnitCode[card.code] = UInt64(1) << UInt64(linkUnitOrder.count)
                linkUnitOrder.append(card)
            }
        }
        return (linkUnitOrder, linkBitByUnitCode)
    }

    private static func encodeDeck(entries: [ResolvedDeckEntry]) -> [GPUSimCard] {
        let mainEntries = entries.filter { $0.section == .main && $0.quantity > 0 }
        guard !mainEntries.isEmpty else { return [] }

        let (linkUnitOrder, linkBitByUnitCode) = buildLinkRegistry(from: mainEntries.map(\.card))

        var encoded: [GPUSimCard] = []
        encoded.reserveCapacity(64)

        outer: for entry in mainEntries {
            let simCard = makeSimCard(entry.card, linkUnitOrder: linkUnitOrder, linkBitByUnitCode: linkBitByUnitCode)
            for _ in 0..<entry.quantity {
                if encoded.count >= 64 { break outer }
                encoded.append(simCard)
            }
        }
        return encoded
    }

    /// Encodes baseline & candidate with shared Link bitmask registry and in-place card replacement for CRN pairing.
    private static func encodeSwapPair(
        entries: [ResolvedDeckEntry],
        cutCard: Card,
        addCard: Card,
        swapCount: Int
    ) -> (baseline: [GPUSimCard], candidate: [GPUSimCard], actualCut: Int) {
        let mainEntries = entries.filter { $0.section == .main && $0.quantity > 0 }
        guard !mainEntries.isEmpty else { return ([], [], 0) }

        var allCards = mainEntries.map(\.card)
        allCards.append(addCard)
        let (linkUnitOrder, linkBitByUnitCode) = buildLinkRegistry(from: allCards)

        let addSimCard = makeSimCard(addCard, linkUnitOrder: linkUnitOrder, linkBitByUnitCode: linkBitByUnitCode)

        var baseline: [GPUSimCard] = []
        var candidate: [GPUSimCard] = []
        baseline.reserveCapacity(64)
        candidate.reserveCapacity(64)

        var remainingToCut = swapCount
        var actualCut = 0

        outer: for entry in mainEntries {
            let simCard = makeSimCard(entry.card, linkUnitOrder: linkUnitOrder, linkBitByUnitCode: linkBitByUnitCode)
            for _ in 0..<entry.quantity {
                if baseline.count >= 64 { break outer }
                baseline.append(simCard)
                if entry.card.code == cutCard.code && remainingToCut > 0 {
                    candidate.append(addSimCard)
                    remainingToCut -= 1
                    actualCut += 1
                } else {
                    candidate.append(simCard)
                }
            }
        }

        return (baseline, candidate, actualCut)
    }

    // MARK: - Non-Blocking Metal Dispatch

    private static func runMetal(
        cards: [GPUSimCard],
        goingFirst: Bool,
        mulliganStrategy: MulliganStrategy,
        iterations: Int,
        baseSeed: UInt64,
        bundle: MetalPipelineBundle
    ) async -> [UInt32]? {
        guard iterations > 0, !cards.isEmpty else { return nil }

        let cardByteLen = cards.count * MemoryLayout<GPUSimCard>.stride
        guard let cardBuffer = bundle.device.makeBuffer(bytes: cards, length: cardByteLen, options: .storageModeShared) else {
            return nil
        }

        var params = GPUSimParams(
            deckSize: UInt32(cards.count),
            iterations: UInt32(iterations),
            goingFirst: goingFirst ? 1 : 0,
            mulliganStrategy: mulliganStrategy.gpuCode,
            baseSeed: baseSeed
        )
        guard let paramBuffer = bundle.device.makeBuffer(bytes: &params, length: MemoryLayout<GPUSimParams>.stride, options: .storageModeShared) else {
            return nil
        }

        let counterCount = 28
        var zeroCounters = [UInt32](repeating: 0, count: counterCount)
        guard let counterBuffer = bundle.device.makeBuffer(
            bytes: &zeroCounters,
            length: counterCount * MemoryLayout<UInt32>.stride,
            options: .storageModeShared
        ) else {
            return nil
        }

        guard let cmdBuffer = bundle.commandQueue.makeCommandBuffer(),
              let encoder = cmdBuffer.makeComputeCommandEncoder()
        else {
            return nil
        }

        encoder.setComputePipelineState(bundle.pipelineState)
        encoder.setBuffer(cardBuffer, offset: 0, index: 0)
        encoder.setBuffer(paramBuffer, offset: 0, index: 1)
        encoder.setBuffer(counterBuffer, offset: 0, index: 2)

        let tgWidth = max(32, min(bundle.pipelineState.maxTotalThreadsPerThreadgroup, 256))
        let groupCount = (iterations + tgWidth - 1) / tgWidth
        let threadgroupsPerGrid = MTLSize(width: groupCount, height: 1, depth: 1)
        let threadsPerGroup = MTLSize(width: tgWidth, height: 1, depth: 1)
        encoder.dispatchThreadgroups(threadgroupsPerGrid, threadsPerThreadgroup: threadsPerGroup)
        encoder.endEncoding()

        let succeeded: Bool = await withCheckedContinuation { continuation in
            cmdBuffer.addCompletedHandler { completedBuffer in
                continuation.resume(returning: completedBuffer.status == .completed)
            }
            cmdBuffer.commit()
        }

        guard succeeded else { return nil }
        let ptr = counterBuffer.contents().bindMemory(to: UInt32.self, capacity: counterCount)
        return Array(UnsafeBufferPointer(start: ptr, count: counterCount))
    }

    // MARK: - CPU Fallback (Bit-Exact Parity with MSL Compute Kernel)

    private static func runCPU(
        cards: [GPUSimCard],
        goingFirst: Bool,
        mulliganStrategy: MulliganStrategy,
        iterations: Int,
        baseSeed: UInt64 = UInt64.random(in: 1...UInt64.max)
    ) -> [UInt32] {
        var counters = [UInt32](repeating: 0, count: 28)
        let N = min(cards.count, 64)
        let handCount = min(5, N)
        let t1Level: UInt8 = goingFirst ? 1 : 2
        let t1Cost: UInt8 = goingFirst ? 1 : 2
        let t2Level: UInt8 = goingFirst ? 2 : 3
        let t2Cost: UInt8 = goingFirst ? 2 : 3
        let strat = mulliganStrategy.gpuCode

        var order = [Int](repeating: 0, count: N)
        var seenIndices = [Int](repeating: 0, count: 10)

        @inline(__always)
        func splitMixNext(_ state: inout UInt64) -> UInt32 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return UInt32(truncatingIfNeeded: z ^ (z >> 31))
        }

        @inline(__always)
        func evalOpening() -> (proT1: Bool, unitT1: Bool, proT2: Bool, unitT2: Bool, hasLink: Bool) {
            var proT1 = false
            var uT1 = false
            var proT2 = false
            var uT2 = false
            var uMask: UInt64 = 0
            var pMask: UInt64 = 0
            for i in 0..<handCount {
                let c = cards[order[i]]
                if (c.flags & SimCardFlag.proactive) != 0 {
                    if c.level <= t1Level && c.cost <= t1Cost {
                        proT1 = true
                        if (c.flags & SimCardFlag.unit) != 0 { uT1 = true }
                    }
                    if c.level <= t2Level && c.cost <= t2Cost {
                        proT2 = true
                        if (c.flags & SimCardFlag.unit) != 0 { uT2 = true }
                    }
                }
                uMask |= c.unitLinkMask
                pMask |= c.pilotLinkMask
            }
            return (proT1, uT1, proT2, uT2, (uMask & pMask) != 0)
        }

        @inline(__always)
        func satisfiesGoal(_ res: (proT1: Bool, unitT1: Bool, proT2: Bool, unitT2: Bool, hasLink: Bool)) -> Bool {
            switch strat {
            case 1: return res.proT2
            case 2: return res.unitT2
            case 3: return res.hasLink || res.proT2
            case 4: return res.proT1
            case 5: return res.unitT1
            default: return res.proT2
            }
        }

        for gid in 0..<iterations {
            var state = baseSeed ^ (UInt64(gid) &* 0x9E37_79B9_7F4A_7C15 &+ 0xBF58_476D_1CE4_E5B9)
            _ = splitMixNext(&state)

            for i in 0..<N { order[i] = i }
            if N > 1 {
                for i in stride(from: N - 1, through: 1, by: -1) {
                    let j = Int(splitMixNext(&state) % UInt32(i + 1))
                    order.swapAt(i, j)
                }
            }

            let raw = evalOpening()
            let rawMissed = !satisfiesGoal(raw)
            if rawMissed { counters[0] &+= 1 }

            let shouldMulligan = (strat != 0) && rawMissed

            var finalMissed = rawMissed
            if shouldMulligan && N >= 5 {
                counters[2] &+= 1
                if N >= 10 {
                    // Official Gundam TCG bottom-5 mulligan:
                    // 1) Draw 5 fresh cards from untouched top (indices 5..<10) into hand (0..<5)
                    for i in 0..<5 {
                        order.swapAt(i, 5 + i)
                    }
                    // 2) Shuffle remaining N-5 cards (including the 5 returned cards) before setting 6 Shields
                    for i in stride(from: N - 1, through: 6, by: -1) {
                        let span = UInt32(i - 5 + 1)
                        let j = 5 + Int(splitMixNext(&state) % span)
                        order.swapAt(i, j)
                    }
                } else {
                    // Partial deck (5-9 cards under construction): reshuffle all N cards
                    for i in stride(from: N - 1, through: 1, by: -1) {
                        let j = Int(splitMixNext(&state) % UInt32(i + 1))
                        order.swapAt(i, j)
                    }
                }
                finalMissed = !satisfiesGoal(evalOpening())
            }
            if finalMissed { counters[1] &+= 1 }

            let shieldStart = handCount
            let shieldCount = min(6, max(0, N - shieldStart))
            var shieldBursts: UInt32 = 0
            for i in 0..<shieldCount {
                if (cards[order[shieldStart + i]].flags & SimCardFlag.burst) != 0 {
                    shieldBursts &+= 1
                }
            }
            counters[3] &+= shieldBursts
            if shieldBursts >= 1 { counters[4] &+= 1 }
            if shieldBursts >= 2 { counters[5] &+= 1 }

            let libraryStart = shieldStart + shieldCount
            // Single-use EX Resource for Going 2nd
            var exAvailable = !goingFirst
            var prevEffLevel: UInt8 = 0
            var prevEffCost: UInt8 = 0

            for t in 1...5 {
                let effLevel = UInt8(t + (exAvailable ? 1 : 0))
                let effCost = UInt8(t + (exAvailable ? 1 : 0))

                var seenCount = 0
                for i in 0..<handCount {
                    seenIndices[seenCount] = order[i]
                    seenCount += 1
                }
                for d in 0..<t {
                    let idx = libraryStart + d
                    if idx >= N { break }
                    seenIndices[seenCount] = order[idx]
                    seenCount += 1
                }

                var playableCount: UInt32 = 0
                var hasUnitPlay = false
                var exNeededForPlay = false

                for i in 0..<seenCount {
                    let c = cards[seenIndices[i]]
                    if (c.flags & SimCardFlag.proactive) != 0 && c.level <= effLevel && c.cost <= effCost {
                        playableCount &+= 1
                        if (c.flags & SimCardFlag.unit) != 0 {
                            hasUnitPlay = true
                        }
                        if exAvailable && (Int(c.level) > t || Int(c.cost) > t) {
                            exNeededForPlay = true
                        }
                    }
                }

                // Legal on-curve Link check:
                // Same-turn deploy+pair (u.cost + p.cost <= effCost) OR staggered (u deployed on t-1 + p paired on t).
                var hasLegalLink = false
                linkCheck: for i in 0..<seenCount {
                    let u = cards[seenIndices[i]]
                    if u.unitLinkMask == 0 || u.level > effLevel { continue }
                    let uStaggered = (t >= 2) && (u.level <= prevEffLevel) && (u.cost <= prevEffCost)
                    for j in 0..<seenCount {
                        if i == j { continue }
                        let p = cards[seenIndices[j]]
                        if (u.unitLinkMask & p.pilotLinkMask) == 0 { continue }
                        if p.level > effLevel { continue }
                        let sameTurnCostOK = (UInt16(u.cost) + UInt16(p.cost)) <= UInt16(effCost)
                        let staggeredOK = uStaggered && (p.cost <= effCost)
                        if sameTurnCostOK || staggeredOK {
                            hasLegalLink = true
                            break linkCheck
                        }
                    }
                }

                let baseIdx = 8 + (t - 1) * 4
                if playableCount > 0 { counters[baseIdx + 0] &+= 1 }
                if hasUnitPlay { counters[baseIdx + 1] &+= 1 }
                if hasLegalLink { counters[baseIdx + 2] &+= 1 }
                counters[baseIdx + 3] &+= playableCount

                prevEffLevel = effLevel
                prevEffCost = effCost
                if exAvailable && exNeededForPlay {
                    exAvailable = false
                }
            }
        }

        return counters
    }

    // MARK: - Report Assembly

    private static func buildReport(
        counters: [UInt32],
        deckSize: Int,
        iterations: Int,
        backendLabel: String,
        elapsedMs: Double,
        goingFirst: Bool,
        mulliganStrategy: MulliganStrategy
    ) -> MonteCarloReport {
        let denom = Double(max(iterations, 1))
        let handCount = min(5, deckSize)
        let shieldCount = min(6, max(0, deckSize - handCount))
        let libraryAvailable = max(0, deckSize - handCount - shieldCount)

        let turns: [TurnTempoMetrics] = (1...5).map { t in
            let baseIdx = 8 + (t - 1) * 4
            let draws = min(t, libraryAvailable)
            return TurnTempoMetrics(
                turn: t,
                effectiveLevel: goingFirst ? t : (t + 1),
                cardsSeen: handCount + draws,
                anyPlayableRate: Double(counters[baseIdx + 0]) / denom,
                unitPlayableRate: Double(counters[baseIdx + 1]) / denom,
                onCurveLinkRate: Double(counters[baseIdx + 2]) / denom,
                averagePlayableOptions: Double(counters[baseIdx + 3]) / denom
            )
        }

        return MonteCarloReport(
            iterations: iterations,
            backendLabel: backendLabel,
            elapsedMilliseconds: elapsedMs,
            goingFirst: goingFirst,
            mulliganStrategy: mulliganStrategy,
            rawBrickRate: Double(counters[0]) / denom,
            postMulliganBrickRate: Double(counters[1]) / denom,
            mulliganTriggerRate: Double(counters[2]) / denom,
            turns: turns,
            empiricalShieldBurstAvg: Double(counters[3]) / denom,
            empiricalAtLeastOneBurst: Double(counters[4]) / denom,
            empiricalAtLeastTwoBurst: Double(counters[5]) / denom
        )
    }

    private static func emptyReport(goingFirst: Bool, mulliganStrategy: MulliganStrategy) -> MonteCarloReport {
        MonteCarloReport(
            iterations: 0,
            backendLabel: "No Cards",
            elapsedMilliseconds: 0,
            goingFirst: goingFirst,
            mulliganStrategy: mulliganStrategy,
            rawBrickRate: 0,
            postMulliganBrickRate: 0,
            mulliganTriggerRate: 0,
            turns: [],
            empiricalShieldBurstAvg: 0,
            empiricalAtLeastOneBurst: 0,
            empiricalAtLeastTwoBurst: 0
        )
    }

    // MARK: - Metal Shading Language (MSL) Compute Kernel (Runtime Compiled)

    fileprivate static let mslKernelSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct GPUSimCard {
        uchar level;
        uchar cost;
        uchar flags;
        uchar padding0;
        uint padding1;
        ulong unitLinkMask;
        ulong pilotLinkMask;
    };

    struct GPUSimParams {
        uint deckSize;
        uint iterations;
        uint goingFirst;
        uint mulliganStrategy;
        ulong baseSeed;
    };

    constant uchar FLAG_UNIT      = 1 << 0;
    constant uchar FLAG_PILOT     = 1 << 1;
    constant uchar FLAG_BURST     = 1 << 4;
    constant uchar FLAG_PROACTIVE = 1 << 5;

    inline uint splitmix_next(thread ulong &state) {
        state += 0x9E3779B97F4A7C15ul;
        ulong z = state;
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ul;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBul;
        return uint(z ^ (z >> 31));
    }

    inline bool is_playable(const GPUSimCard card, uint effLevel, uint effCost) {
        return (uint(card.level) <= effLevel) && (uint(card.cost) <= effCost);
    }

    inline void evaluate_opening_hand(
        device const GPUSimCard *cards,
        thread const uchar *order,
        uint handCount,
        uint t1Level,
        uint t1Cost,
        uint t2Level,
        uint t2Cost,
        thread bool &hasProactiveT1,
        thread bool &hasUnitT1,
        thread bool &hasProactiveT2,
        thread bool &hasUnitT2,
        thread bool &hasOpeningLink
    ) {
        hasProactiveT1 = false;
        hasUnitT1 = false;
        hasProactiveT2 = false;
        hasUnitT2 = false;
        ulong unitLinkMask = 0ul;
        ulong pilotLinkMask = 0ul;

        for (uint i = 0; i < handCount; ++i) {
            GPUSimCard c = cards[order[i]];
            bool proactive = (c.flags & FLAG_PROACTIVE) != 0;
            bool isUnit = (c.flags & FLAG_UNIT) != 0;
            if (proactive) {
                if (is_playable(c, t1Level, t1Cost)) {
                    hasProactiveT1 = true;
                    if (isUnit) { hasUnitT1 = true; }
                }
                if (is_playable(c, t2Level, t2Cost)) {
                    hasProactiveT2 = true;
                    if (isUnit) { hasUnitT2 = true; }
                }
            }
            unitLinkMask |= c.unitLinkMask;
            pilotLinkMask |= c.pilotLinkMask;
        }
        hasOpeningLink = (unitLinkMask & pilotLinkMask) != 0ul;
    }

    inline bool satisfies_goal(
        uint strategy,
        bool proT1,
        bool unitT1,
        bool proT2,
        bool unitT2,
        bool hasLink
    ) {
        if (strategy == 1u) return proT2;
        if (strategy == 2u) return unitT2;
        if (strategy == 3u) return (hasLink || proT2);
        if (strategy == 4u) return proT1;
        if (strategy == 5u) return unitT1;
        return proT2;
    }

    kernel void simulate_gundam_hands(
        device const GPUSimCard *cards [[buffer(0)]],
        constant GPUSimParams &params [[buffer(1)]],
        device atomic_uint *counters [[buffer(2)]],
        uint gid [[thread_position_in_grid]],
        uint lid [[thread_position_in_threadgroup]],
        uint tgSize [[threads_per_threadgroup]]
    ) {
        threadgroup atomic_uint localCounters[28];
        for (uint i = lid; i < 28u; i += tgSize) {
            atomic_store_explicit(&localCounters[i], 0u, memory_order_relaxed);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        if (gid < params.iterations && params.deckSize > 0u) {
            uint N = min(params.deckSize, 64u);
            ulong state = params.baseSeed ^ (ulong(gid) * 0x9E3779B97F4A7C15ul + 0xBF58476D1CE4E5B9ul);
            (void)splitmix_next(state);

            uchar order[64];
            for (uint i = 0; i < N; ++i) {
                order[i] = uchar(i);
            }

            if (N > 1u) {
                for (uint i = N - 1u; i > 0u; --i) {
                    uint j = splitmix_next(state) % (i + 1u);
                    uchar tmp = order[i];
                    order[i] = order[j];
                    order[j] = tmp;
                }
            }

            uint handCount = min(5u, N);
            uint t1Level = (params.goingFirst != 0u) ? 1u : 2u;
            uint t1Cost  = (params.goingFirst != 0u) ? 1u : 2u;
            uint t2Level = (params.goingFirst != 0u) ? 2u : 3u;
            uint t2Cost  = (params.goingFirst != 0u) ? 2u : 3u;

            bool rawProT1 = false, rawUnitT1 = false, rawProT2 = false, rawUnitT2 = false, rawLink = false;
            evaluate_opening_hand(cards, order, handCount, t1Level, t1Cost, t2Level, t2Cost, rawProT1, rawUnitT1, rawProT2, rawUnitT2, rawLink);

            bool rawMissed = !satisfies_goal(params.mulliganStrategy, rawProT1, rawUnitT1, rawProT2, rawUnitT2, rawLink);
            if (rawMissed) {
                atomic_fetch_add_explicit(&localCounters[0], 1u, memory_order_relaxed);
            }

            bool shouldMulligan = (params.mulliganStrategy != 0u) && rawMissed;

            bool finalMissed = rawMissed;
            if (shouldMulligan && N >= 5u) {
                atomic_fetch_add_explicit(&localCounters[2], 1u, memory_order_relaxed);

                if (N >= 10u) {
                    // Official Gundam TCG bottom-5 mulligan:
                    // 1) Draw 5 fresh cards from untouched indices 5..<10 into hand (0..<5)
                    for (uint i = 0u; i < 5u; ++i) {
                        uchar tmp = order[i];
                        order[i] = order[5u + i];
                        order[5u + i] = tmp;
                    }
                    // 2) Shuffle remaining N-5 cards (including returned 5) before dealing 6 Shields
                    for (uint i = N - 1u; i >= 6u; --i) {
                        uint span = i - 5u + 1u;
                        uint j = 5u + (splitmix_next(state) % span);
                        uchar tmp = order[i];
                        order[i] = order[j];
                        order[j] = tmp;
                    }
                } else {
                    // Partial deck (5-9 cards under construction): reshuffle all N cards
                    for (uint i = N - 1u; i > 0u; --i) {
                        uint j = splitmix_next(state) % (i + 1u);
                        uchar tmp = order[i];
                        order[i] = order[j];
                        order[j] = tmp;
                    }
                }

                bool postProT1 = false, postUnitT1 = false, postProT2 = false, postUnitT2 = false, postLink = false;
                evaluate_opening_hand(cards, order, handCount, t1Level, t1Cost, t2Level, t2Cost, postProT1, postUnitT1, postProT2, postUnitT2, postLink);
                finalMissed = !satisfies_goal(params.mulliganStrategy, postProT1, postUnitT1, postProT2, postUnitT2, postLink);
            }

            if (finalMissed) {
                atomic_fetch_add_explicit(&localCounters[1], 1u, memory_order_relaxed);
            }

            uint shieldStart = handCount;
            uint shieldCount = min(6u, N > shieldStart ? N - shieldStart : 0u);
            uint shieldBursts = 0u;
            for (uint i = 0; i < shieldCount; ++i) {
                if ((cards[order[shieldStart + i]].flags & FLAG_BURST) != 0) {
                    shieldBursts += 1u;
                }
            }
            atomic_fetch_add_explicit(&localCounters[3], shieldBursts, memory_order_relaxed);
            if (shieldBursts >= 1u) {
                atomic_fetch_add_explicit(&localCounters[4], 1u, memory_order_relaxed);
            }
            if (shieldBursts >= 2u) {
                atomic_fetch_add_explicit(&localCounters[5], 1u, memory_order_relaxed);
            }

            uint libraryStart = shieldStart + shieldCount;
            bool exAvailable = (params.goingFirst == 0u);
            uint prevEffLevel = 0u;
            uint prevEffCost = 0u;

            uchar seenIndices[10];

            for (uint t = 1u; t <= 5u; ++t) {
                uint effLevel = t + (exAvailable ? 1u : 0u);
                uint effCost  = t + (exAvailable ? 1u : 0u);

                uint seenCount = 0u;
                for (uint i = 0u; i < handCount; ++i) {
                    seenIndices[seenCount++] = order[i];
                }
                for (uint d = 0u; d < t; ++d) {
                    uint idx = libraryStart + d;
                    if (idx >= N) break;
                    seenIndices[seenCount++] = order[idx];
                }

                uint playableCount = 0u;
                bool hasUnitPlay = false;
                bool exNeededForPlay = false;

                for (uint i = 0u; i < seenCount; ++i) {
                    GPUSimCard c = cards[seenIndices[i]];
                    if ((c.flags & FLAG_PROACTIVE) != 0 && is_playable(c, effLevel, effCost)) {
                        playableCount += 1u;
                        if ((c.flags & FLAG_UNIT) != 0) {
                            hasUnitPlay = true;
                        }
                        if (exAvailable && (uint(c.level) > t || uint(c.cost) > t)) {
                            exNeededForPlay = true;
                        }
                    }
                }

                bool hasLegalLink = false;
                for (uint i = 0u; i < seenCount && !hasLegalLink; ++i) {
                    GPUSimCard u = cards[seenIndices[i]];
                    if (u.unitLinkMask == 0ul || uint(u.level) > effLevel) continue;
                    bool uStaggered = (t >= 2u) && (uint(u.level) <= prevEffLevel) && (uint(u.cost) <= prevEffCost);
                    for (uint j = 0u; j < seenCount; ++j) {
                        if (i == j) continue;
                        GPUSimCard p = cards[seenIndices[j]];
                        if ((u.unitLinkMask & p.pilotLinkMask) == 0ul) continue;
                        if (uint(p.level) > effLevel) continue;
                        bool sameTurnOK = (uint(u.cost) + uint(p.cost)) <= effCost;
                        bool staggeredOK = uStaggered && (uint(p.cost) <= effCost);
                        if (sameTurnOK || staggeredOK) {
                            hasLegalLink = true;
                            break;
                        }
                    }
                }

                uint baseIdx = 8u + (t - 1u) * 4u;
                if (playableCount > 0u) {
                    atomic_fetch_add_explicit(&localCounters[baseIdx + 0u], 1u, memory_order_relaxed);
                }
                if (hasUnitPlay) {
                    atomic_fetch_add_explicit(&localCounters[baseIdx + 1u], 1u, memory_order_relaxed);
                }
                if (hasLegalLink) {
                    atomic_fetch_add_explicit(&localCounters[baseIdx + 2u], 1u, memory_order_relaxed);
                }
                atomic_fetch_add_explicit(&localCounters[baseIdx + 3u], playableCount, memory_order_relaxed);

                prevEffLevel = effLevel;
                prevEffCost = effCost;
                if (exAvailable && exNeededForPlay) {
                    exAvailable = false;
                }
            }
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint i = lid; i < 28u; i += tgSize) {
            uint val = atomic_load_explicit(&localCounters[i], memory_order_relaxed);
            if (val > 0u) {
                atomic_fetch_add_explicit(&counters[i], val, memory_order_relaxed);
            }
        }
    }
    """
}

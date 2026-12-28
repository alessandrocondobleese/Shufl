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
    let swapPipelineState: (any MTLComputePipelineState)?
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

        let swapPipeline: (any MTLComputePipelineState)? = {
            guard let swapFn = library.makeFunction(name: "simulate_gundam_swap") else { return nil }
            return try? dev.makeComputePipelineState(function: swapFn)
        }()

        cached = MetalPipelineBundle(
            device: dev,
            commandQueue: queue,
            pipelineState: pipeline,
            swapPipelineState: swapPipeline
        )
        return cached
    }
}

private nonisolated struct MonteCarloCacheKey: Hashable, Sendable {
    let deckSignature: String
    let goingFirst: Bool
    let mulliganStrategy: MulliganStrategy
    let iterations: Int
}

private actor MonteCarloReportCache {
    private let maxEntries = 24
    private var storage: [MonteCarloCacheKey: MonteCarloReport] = [:]
    private var order: [MonteCarloCacheKey] = []

    func get(_ key: MonteCarloCacheKey) -> MonteCarloReport? {
        guard let report = storage[key] else { return nil }
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
            order.append(key)
        }
        return report
    }

    func set(_ report: MonteCarloReport, for key: MonteCarloCacheKey) {
        storage[key] = report
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
        }
        order.append(key)
        while order.count > maxEntries {
            let oldest = order.removeFirst()
            storage.removeValue(forKey: oldest)
        }
    }
}

nonisolated final class MetalMonteCarloEngine: Sendable {
    static let shared = MetalMonteCarloEngine()

    static let defaultGPUIterations = 100_000
    static let defaultCPUIterations = 25_000

    private let pipelineStore = MetalPipelineStore()
    private let reportCache = MonteCarloReportCache()

    static func canonicalSignature(for entries: [ResolvedDeckEntry]) -> String {
        var counts: [String: Int] = [:]
        for entry in entries where entry.section == .main && entry.quantity > 0 {
            counts[entry.card.code, default: 0] += entry.quantity
        }
        return counts.keys.sorted().map { "\($0):\(counts[$0] ?? 0)" }.joined(separator: "|")
    }

    @concurrent
    func simulate(
        entries: [ResolvedDeckEntry],
        goingFirst: Bool,
        mulliganStrategy: MulliganStrategy,
        iterations: Int? = nil,
        seed: UInt64? = nil,
        bypassCache: Bool = false
    ) async -> MonteCarloReport {
        let encoded = Self.encodeDeck(entries: entries)
        guard !encoded.isEmpty else {
            return Self.emptyReport(goingFirst: goingFirst, mulliganStrategy: mulliganStrategy)
        }
        if let requested = iterations, requested <= 0 {
            return Self.emptyReport(goingFirst: goingFirst, mulliganStrategy: mulliganStrategy)
        }

        let bundle = await pipelineStore.getPipeline()
        let effectiveIterations = max(1, iterations ?? (bundle != nil ? Self.defaultGPUIterations : Self.defaultCPUIterations))

        let cacheKey: MonteCarloCacheKey? = (seed == nil && !bypassCache)
            ? MonteCarloCacheKey(
                deckSignature: Self.canonicalSignature(for: entries),
                goingFirst: goingFirst,
                mulliganStrategy: mulliganStrategy,
                iterations: effectiveIterations
            )
            : nil

        if let cacheKey, let cached = await reportCache.get(cacheKey) {
            return cached
        }

        let report = await simulateEncoded(
            encoded: encoded,
            goingFirst: goingFirst,
            mulliganStrategy: mulliganStrategy,
            iterations: effectiveIterations,
            seed: seed
        )
        if let cacheKey {
            await reportCache.set(report, for: cacheKey)
        }
        return report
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

        let start = CFAbsoluteTimeGetCurrent()
        if let bundle = await pipelineStore.getPipeline(),
           let swapPipeline = bundle.swapPipelineState,
           let swapCounters = await Self.runMetalSwap(
               baselineCards: baselineEncoded,
               candidateCards: candidateEncoded,
               goingFirst: goingFirst,
               mulliganStrategy: mulliganStrategy,
               iterations: iterCount,
               baseSeed: sharedSeed,
               bundle: bundle,
               swapPipeline: swapPipeline
           ) {
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            return Self.assembleSwapReport(
                counters: swapCounters,
                deckSize: baselineEncoded.count,
                iterations: iterCount,
                backendLabel: "Metal GPU",
                elapsedMs: elapsedMs,
                cutCard: cutCard,
                addCard: addCard,
                swapCount: actualCut,
                goingFirst: goingFirst,
                mulliganStrategy: mulliganStrategy
            )
        }

        let cpuCounters = Self.runCPUSwap(
            baselineCards: baselineEncoded,
            candidateCards: candidateEncoded,
            goingFirst: goingFirst,
            mulliganStrategy: mulliganStrategy,
            iterations: iterCount,
            baseSeed: sharedSeed
        )
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return Self.assembleSwapReport(
            counters: cpuCounters,
            deckSize: baselineEncoded.count,
            iterations: iterCount,
            backendLabel: "CPU Engine",
            elapsedMs: elapsedMs,
            cutCard: cutCard,
            addCard: addCard,
            swapCount: actualCut,
            goingFirst: goingFirst,
            mulliganStrategy: mulliganStrategy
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

        // Single source of truth for empty-board proactive opening plays
        if card.isProactiveEarlyPlay {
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

    private static func runMetalSwap(
        baselineCards: [GPUSimCard],
        candidateCards: [GPUSimCard],
        goingFirst: Bool,
        mulliganStrategy: MulliganStrategy,
        iterations: Int,
        baseSeed: UInt64,
        bundle: MetalPipelineBundle,
        swapPipeline: any MTLComputePipelineState
    ) async -> [UInt32]? {
        guard iterations > 0, !baselineCards.isEmpty, baselineCards.count == candidateCards.count else { return nil }

        let cardByteLen = baselineCards.count * MemoryLayout<GPUSimCard>.stride
        guard let baseBuf = bundle.device.makeBuffer(bytes: baselineCards, length: cardByteLen, options: .storageModeShared),
              let candBuf = bundle.device.makeBuffer(bytes: candidateCards, length: cardByteLen, options: .storageModeShared)
        else {
            return nil
        }

        var params = GPUSimParams(
            deckSize: UInt32(baselineCards.count),
            iterations: UInt32(iterations),
            goingFirst: goingFirst ? 1 : 0,
            mulliganStrategy: mulliganStrategy.gpuCode,
            baseSeed: baseSeed
        )
        guard let paramBuffer = bundle.device.makeBuffer(bytes: &params, length: MemoryLayout<GPUSimParams>.stride, options: .storageModeShared) else {
            return nil
        }

        let counterCount = 66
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

        encoder.setComputePipelineState(swapPipeline)
        encoder.setBuffer(baseBuf, offset: 0, index: 0)
        encoder.setBuffer(candBuf, offset: 0, index: 1)
        encoder.setBuffer(paramBuffer, offset: 0, index: 2)
        encoder.setBuffer(counterBuffer, offset: 0, index: 3)

        let tgWidth = max(32, min(swapPipeline.maxTotalThreadsPerThreadgroup, 256))
        let groupCount = (iterations + tgWidth - 1) / tgWidth
        encoder.dispatchThreadgroups(
            MTLSize(width: groupCount, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: tgWidth, height: 1, depth: 1)
        )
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

    private static func assembleSwapReport(
        counters: [UInt32],
        deckSize: Int,
        iterations: Int,
        backendLabel: String,
        elapsedMs: Double,
        cutCard: Card,
        addCard: Card,
        swapCount: Int,
        goingFirst: Bool,
        mulliganStrategy: MulliganStrategy
    ) -> WhatIfSwapReport {
        let baseCounters = Array(counters[0..<28])
        let candCounters = Array(counters[28..<56])
        let baseline = buildReport(
            counters: baseCounters,
            deckSize: deckSize,
            iterations: iterations,
            backendLabel: backendLabel,
            elapsedMs: elapsedMs,
            goingFirst: goingFirst,
            mulliganStrategy: mulliganStrategy
        )
        let candidate = buildReport(
            counters: candCounters,
            deckSize: deckSize,
            iterations: iterations,
            backendLabel: backendLabel,
            elapsedMs: elapsedMs,
            goingFirst: goingFirst,
            mulliganStrategy: mulliganStrategy
        )
        func sig(offset: Int) -> PairedSwapSignificance {
            PairedSwapSignificance(
                discordantBaselineOnly: Int(counters[56 + offset]),
                discordantCandidateOnly: Int(counters[56 + offset + 1]),
                iterations: iterations
            )
        }
        return WhatIfSwapReport(
            cutCard: cutCard,
            addCard: addCard,
            swapCount: swapCount,
            baseline: baseline,
            candidate: candidate,
            brickSig: sig(offset: 0),
            t2PlayableSig: sig(offset: 2),
            t3PlayableSig: sig(offset: 4),
            t3LinkSig: sig(offset: 6),
            mulliganSig: sig(offset: 8)
        )
    }

    // MARK: - CPU Fallback (Bit-Exact Parity with MSL Compute Kernel)

    @inline(__always)
    private static func splitMix64Mix(_ x: UInt64) -> UInt64 {
        var z = x &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    @inline(__always)
    private static func splitMixNext(_ state: inout UInt64) -> UInt32 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return UInt32(truncatingIfNeeded: z ^ (z >> 31))
    }

    private struct SingleHandFlags {
        var finalMissed: Bool
        var mulliganed: Bool
        var t2Playable: Bool
        var t3Playable: Bool
        var t3Link: Bool
    }

    private static func simulateOneHandCPU(
        cards: [GPUSimCard],
        initialOrder: [Int],
        N: Int,
        handCount: Int,
        goingFirst: Bool,
        strat: UInt32,
        rngState: UInt64,
        counters: inout [UInt32],
        counterOffset: Int
    ) -> SingleHandFlags {
        var order = initialOrder
        var state = rngState
        var seenIndices = [Int](repeating: 0, count: 10)
        let t1Level: UInt8 = goingFirst ? 1 : 2
        let t1Cost: UInt8 = goingFirst ? 1 : 2
        let t2Level: UInt8 = goingFirst ? 2 : 3
        let t2Cost: UInt8 = goingFirst ? 2 : 3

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

        let raw = evalOpening()
        let rawMissed = !satisfiesGoal(raw)
        if rawMissed { counters[counterOffset + 0] &+= 1 }

        let shouldMulligan = (strat != 0) && rawMissed
        var finalMissed = rawMissed
        if shouldMulligan && N >= 5 {
            counters[counterOffset + 2] &+= 1
            if N >= 10 {
                for i in 0..<5 {
                    order.swapAt(i, 5 + i)
                }
                for i in stride(from: N - 1, through: 6, by: -1) {
                    let span = UInt32(i - 5 + 1)
                    let j = 5 + Int(splitMixNext(&state) % span)
                    order.swapAt(i, j)
                }
            } else {
                for i in stride(from: N - 1, through: 1, by: -1) {
                    let j = Int(splitMixNext(&state) % UInt32(i + 1))
                    order.swapAt(i, j)
                }
            }
            finalMissed = !satisfiesGoal(evalOpening())
        }
        if finalMissed { counters[counterOffset + 1] &+= 1 }

        let shieldStart = handCount
        let shieldCount = min(6, max(0, N - shieldStart))
        var shieldBursts: UInt32 = 0
        for i in 0..<shieldCount {
            if (cards[order[shieldStart + i]].flags & SimCardFlag.burst) != 0 {
                shieldBursts &+= 1
            }
        }
        counters[counterOffset + 3] &+= shieldBursts
        if shieldBursts >= 1 { counters[counterOffset + 4] &+= 1 }
        if shieldBursts >= 2 { counters[counterOffset + 5] &+= 1 }

        let libraryStart = shieldStart + shieldCount
        var exAvailable = !goingFirst
        var prevEffLevel: UInt8 = 0
        var prevEffCost: UInt8 = 0

        var t2Play = false
        var t3Play = false
        var t3Link = false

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
            let prevSeenCount = handCount + min(t - 1, max(0, N - libraryStart))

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

            // Legal on-curve Link check (NO lookahead: staggered Unit MUST have been seen before turn t)
            var hasLegalLink = false
            var linkNeededEX = false
            linkCheck: for i in 0..<seenCount {
                let u = cards[seenIndices[i]]
                if u.unitLinkMask == 0 || u.level > effLevel { continue }
                let uStaggered = (t >= 2) && (i < prevSeenCount) && (u.level <= prevEffLevel) && (u.cost <= prevEffCost)
                for j in 0..<seenCount {
                    if i == j { continue }
                    let p = cards[seenIndices[j]]
                    if (u.unitLinkMask & p.pilotLinkMask) == 0 { continue }
                    if p.level > effLevel { continue }
                    let sameTurnCostOK = (UInt16(u.cost) + UInt16(p.cost)) <= UInt16(effCost)
                    let staggeredOK = uStaggered && (p.cost <= effCost)
                    if sameTurnCostOK || staggeredOK {
                        hasLegalLink = true
                        if exAvailable {
                            let legalWithoutEX: Bool = {
                                if Int(u.level) > t || Int(p.level) > t { return false }
                                let sameWithout = (Int(u.cost) + Int(p.cost)) <= t
                                let stagWithout = uStaggered && Int(p.cost) <= t
                                return sameWithout || stagWithout
                            }()
                            if !legalWithoutEX { linkNeededEX = true }
                        }
                        break linkCheck
                    }
                }
            }
            if linkNeededEX { exNeededForPlay = true }

            let baseIdx = counterOffset + 8 + (t - 1) * 4
            if playableCount > 0 { counters[baseIdx + 0] &+= 1 }
            if hasUnitPlay { counters[baseIdx + 1] &+= 1 }
            if hasLegalLink { counters[baseIdx + 2] &+= 1 }
            counters[baseIdx + 3] &+= playableCount

            if t == 2 && playableCount > 0 { t2Play = true }
            if t == 3 && playableCount > 0 { t3Play = true }
            if t == 3 && hasLegalLink { t3Link = true }

            prevEffLevel = effLevel
            prevEffCost = effCost
            if exAvailable && exNeededForPlay {
                exAvailable = false
            }
        }

        return SingleHandFlags(
            finalMissed: finalMissed,
            mulliganed: shouldMulligan && N >= 5,
            t2Playable: t2Play,
            t3Playable: t3Play,
            t3Link: t3Link
        )
    }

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
        let strat = mulliganStrategy.gpuCode
        var order = [Int](repeating: 0, count: N)

        for gid in 0..<iterations {
            var state = splitMix64Mix(baseSeed ^ (UInt64(gid) &* 0xD1B5_4A32_D192_ED03 &+ 0x94D0_49BB_1331_11EB))
            for i in 0..<N { order[i] = i }
            if N > 1 {
                for i in stride(from: N - 1, through: 1, by: -1) {
                    let j = Int(splitMixNext(&state) % UInt32(i + 1))
                    order.swapAt(i, j)
                }
            }
            _ = simulateOneHandCPU(
                cards: cards,
                initialOrder: order,
                N: N,
                handCount: handCount,
                goingFirst: goingFirst,
                strat: strat,
                rngState: state,
                counters: &counters,
                counterOffset: 0
            )
        }
        return counters
    }

    private static func runCPUSwap(
        baselineCards: [GPUSimCard],
        candidateCards: [GPUSimCard],
        goingFirst: Bool,
        mulliganStrategy: MulliganStrategy,
        iterations: Int,
        baseSeed: UInt64
    ) -> [UInt32] {
        var counters = [UInt32](repeating: 0, count: 66)
        let N = min(baselineCards.count, 64)
        let handCount = min(5, N)
        let strat = mulliganStrategy.gpuCode
        var order = [Int](repeating: 0, count: N)

        for gid in 0..<iterations {
            var state = splitMix64Mix(baseSeed ^ (UInt64(gid) &* 0xD1B5_4A32_D192_ED03 &+ 0x94D0_49BB_1331_11EB))
            for i in 0..<N { order[i] = i }
            if N > 1 {
                for i in stride(from: N - 1, through: 1, by: -1) {
                    let j = Int(splitMixNext(&state) % UInt32(i + 1))
                    order.swapAt(i, j)
                }
            }
            let baseRes = simulateOneHandCPU(
                cards: baselineCards,
                initialOrder: order,
                N: N,
                handCount: handCount,
                goingFirst: goingFirst,
                strat: strat,
                rngState: state,
                counters: &counters,
                counterOffset: 0
            )
            let candRes = simulateOneHandCPU(
                cards: candidateCards,
                initialOrder: order,
                N: N,
                handCount: handCount,
                goingFirst: goingFirst,
                strat: strat,
                rngState: state,
                counters: &counters,
                counterOffset: 28
            )
            if baseRes.finalMissed && !candRes.finalMissed { counters[56] &+= 1 }
            if !baseRes.finalMissed && candRes.finalMissed { counters[57] &+= 1 }
            if baseRes.t2Playable && !candRes.t2Playable { counters[58] &+= 1 }
            if !baseRes.t2Playable && candRes.t2Playable { counters[59] &+= 1 }
            if baseRes.t3Playable && !candRes.t3Playable { counters[60] &+= 1 }
            if !baseRes.t3Playable && candRes.t3Playable { counters[61] &+= 1 }
            if baseRes.t3Link && !candRes.t3Link { counters[62] &+= 1 }
            if !baseRes.t3Link && candRes.t3Link { counters[63] &+= 1 }
            if baseRes.mulliganed && !candRes.mulliganed { counters[64] &+= 1 }
            if !baseRes.mulliganed && candRes.mulliganed { counters[65] &+= 1 }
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

    inline ulong splitmix64_mix(ulong x) {
        ulong z = x + 0x9E3779B97F4A7C15ul;
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ul;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBul;
        return z ^ (z >> 31);
    }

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

    struct SingleHandFlags {
        bool finalMissed;
        bool mulliganed;
        bool t2Playable;
        bool t3Playable;
        bool t3Link;
    };

    inline SingleHandFlags simulate_one_hand_gpu(
        device const GPUSimCard *cards,
        thread const uchar *initialOrder,
        uint N,
        constant GPUSimParams &params,
        ulong rngState,
        threadgroup atomic_uint *localCounters,
        uint counterOffset
    ) {
        uchar order[64];
        for (uint i = 0u; i < N; ++i) {
            order[i] = initialOrder[i];
        }
        ulong state = rngState;

        uint handCount = min(5u, N);
        uint t1Level = (params.goingFirst != 0u) ? 1u : 2u;
        uint t1Cost  = (params.goingFirst != 0u) ? 1u : 2u;
        uint t2Level = (params.goingFirst != 0u) ? 2u : 3u;
        uint t2Cost  = (params.goingFirst != 0u) ? 2u : 3u;

        bool rawProT1 = false, rawUnitT1 = false, rawProT2 = false, rawUnitT2 = false, rawLink = false;
        evaluate_opening_hand(cards, order, handCount, t1Level, t1Cost, t2Level, t2Cost, rawProT1, rawUnitT1, rawProT2, rawUnitT2, rawLink);

        bool rawMissed = !satisfies_goal(params.mulliganStrategy, rawProT1, rawUnitT1, rawProT2, rawUnitT2, rawLink);
        if (rawMissed) {
            atomic_fetch_add_explicit(&localCounters[counterOffset + 0u], 1u, memory_order_relaxed);
        }

        bool shouldMulligan = (params.mulliganStrategy != 0u) && rawMissed;
        bool finalMissed = rawMissed;
        if (shouldMulligan && N >= 5u) {
            atomic_fetch_add_explicit(&localCounters[counterOffset + 2u], 1u, memory_order_relaxed);

            if (N >= 10u) {
                for (uint i = 0u; i < 5u; ++i) {
                    uchar tmp = order[i];
                    order[i] = order[5u + i];
                    order[5u + i] = tmp;
                }
                for (uint i = N - 1u; i >= 6u; --i) {
                    uint span = i - 5u + 1u;
                    uint j = 5u + (splitmix_next(state) % span);
                    uchar tmp = order[i];
                    order[i] = order[j];
                    order[j] = tmp;
                }
            } else {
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
            atomic_fetch_add_explicit(&localCounters[counterOffset + 1u], 1u, memory_order_relaxed);
        }

        uint shieldStart = handCount;
        uint shieldCount = min(6u, N > shieldStart ? N - shieldStart : 0u);
        uint shieldBursts = 0u;
        for (uint i = 0u; i < shieldCount; ++i) {
            if ((cards[order[shieldStart + i]].flags & FLAG_BURST) != 0) {
                shieldBursts += 1u;
            }
        }
        atomic_fetch_add_explicit(&localCounters[counterOffset + 3u], shieldBursts, memory_order_relaxed);
        if (shieldBursts >= 1u) {
            atomic_fetch_add_explicit(&localCounters[counterOffset + 4u], 1u, memory_order_relaxed);
        }
        if (shieldBursts >= 2u) {
            atomic_fetch_add_explicit(&localCounters[counterOffset + 5u], 1u, memory_order_relaxed);
        }

        uint libraryStart = shieldStart + shieldCount;
        bool exAvailable = (params.goingFirst == 0u);
        uint prevEffLevel = 0u;
        uint prevEffCost = 0u;

        uchar seenIndices[10];
        bool t2Play = false;
        bool t3Play = false;
        bool t3Link = false;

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
            uint availLib = (N > libraryStart) ? (N - libraryStart) : 0u;
            uint prevSeenCount = handCount + min(t - 1u, availLib);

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
            bool linkNeededEX = false;
            for (uint i = 0u; i < seenCount && !hasLegalLink; ++i) {
                GPUSimCard u = cards[seenIndices[i]];
                if (u.unitLinkMask == 0ul || uint(u.level) > effLevel) continue;
                bool uStaggered = (t >= 2u) && (i < prevSeenCount) && (uint(u.level) <= prevEffLevel) && (uint(u.cost) <= prevEffCost);
                for (uint j = 0u; j < seenCount; ++j) {
                    if (i == j) continue;
                    GPUSimCard p = cards[seenIndices[j]];
                    if ((u.unitLinkMask & p.pilotLinkMask) == 0ul) continue;
                    if (uint(p.level) > effLevel) continue;
                    bool sameTurnOK = (uint(u.cost) + uint(p.cost)) <= effCost;
                    bool staggeredOK = uStaggered && (uint(p.cost) <= effCost);
                    if (sameTurnOK || staggeredOK) {
                        hasLegalLink = true;
                        if (exAvailable) {
                            bool legalWithoutEX = (uint(u.level) <= t) && (uint(p.level) <= t)
                                && (((uint(u.cost) + uint(p.cost)) <= t) || (uStaggered && uint(p.cost) <= t));
                            if (!legalWithoutEX) { linkNeededEX = true; }
                        }
                        break;
                    }
                }
            }
            if (linkNeededEX) { exNeededForPlay = true; }

            uint baseIdx = counterOffset + 8u + (t - 1u) * 4u;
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

            if (t == 2u && playableCount > 0u) { t2Play = true; }
            if (t == 3u && playableCount > 0u) { t3Play = true; }
            if (t == 3u && hasLegalLink) { t3Link = true; }

            prevEffLevel = effLevel;
            prevEffCost = effCost;
            if (exAvailable && exNeededForPlay) {
                exAvailable = false;
            }
        }

        SingleHandFlags flags;
        flags.finalMissed = finalMissed;
        flags.mulliganed = shouldMulligan && (N >= 5u);
        flags.t2Playable = t2Play;
        flags.t3Playable = t3Play;
        flags.t3Link = t3Link;
        return flags;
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
            ulong state = splitmix64_mix(params.baseSeed ^ (ulong(gid) * 0xD1B54A32D192ED03ul + 0x94D049BB133111EBul));

            uchar order[64];
            for (uint i = 0u; i < N; ++i) {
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
            (void)simulate_one_hand_gpu(cards, order, N, params, state, localCounters, 0u);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint i = lid; i < 28u; i += tgSize) {
            uint val = atomic_load_explicit(&localCounters[i], memory_order_relaxed);
            if (val > 0u) {
                atomic_fetch_add_explicit(&counters[i], val, memory_order_relaxed);
            }
        }
    }

    kernel void simulate_gundam_swap(
        device const GPUSimCard *baselineCards [[buffer(0)]],
        device const GPUSimCard *candidateCards [[buffer(1)]],
        constant GPUSimParams &params [[buffer(2)]],
        device atomic_uint *counters [[buffer(3)]],
        uint gid [[thread_position_in_grid]],
        uint lid [[thread_position_in_threadgroup]],
        uint tgSize [[threads_per_threadgroup]]
    ) {
        threadgroup atomic_uint localCounters[66];
        for (uint i = lid; i < 66u; i += tgSize) {
            atomic_store_explicit(&localCounters[i], 0u, memory_order_relaxed);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        if (gid < params.iterations && params.deckSize > 0u) {
            uint N = min(params.deckSize, 64u);
            ulong state = splitmix64_mix(params.baseSeed ^ (ulong(gid) * 0xD1B54A32D192ED03ul + 0x94D049BB133111EBul));

            uchar order[64];
            for (uint i = 0u; i < N; ++i) {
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

            SingleHandFlags b = simulate_one_hand_gpu(baselineCards, order, N, params, state, localCounters, 0u);
            SingleHandFlags c = simulate_one_hand_gpu(candidateCards, order, N, params, state, localCounters, 28u);

            if (b.finalMissed && !c.finalMissed) { atomic_fetch_add_explicit(&localCounters[56], 1u, memory_order_relaxed); }
            if (!b.finalMissed && c.finalMissed) { atomic_fetch_add_explicit(&localCounters[57], 1u, memory_order_relaxed); }
            if (b.t2Playable && !c.t2Playable)   { atomic_fetch_add_explicit(&localCounters[58], 1u, memory_order_relaxed); }
            if (!b.t2Playable && c.t2Playable)   { atomic_fetch_add_explicit(&localCounters[59], 1u, memory_order_relaxed); }
            if (b.t3Playable && !c.t3Playable)   { atomic_fetch_add_explicit(&localCounters[60], 1u, memory_order_relaxed); }
            if (!b.t3Playable && c.t3Playable)   { atomic_fetch_add_explicit(&localCounters[61], 1u, memory_order_relaxed); }
            if (b.t3Link && !c.t3Link)           { atomic_fetch_add_explicit(&localCounters[62], 1u, memory_order_relaxed); }
            if (!b.t3Link && c.t3Link)           { atomic_fetch_add_explicit(&localCounters[63], 1u, memory_order_relaxed); }
            if (b.mulliganed && !c.mulliganed)   { atomic_fetch_add_explicit(&localCounters[64], 1u, memory_order_relaxed); }
            if (!b.mulliganed && c.mulliganed)   { atomic_fetch_add_explicit(&localCounters[65], 1u, memory_order_relaxed); }
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint i = lid; i < 66u; i += tgSize) {
            uint val = atomic_load_explicit(&localCounters[i], memory_order_relaxed);
            if (val > 0u) {
                atomic_fetch_add_explicit(&counters[i], val, memory_order_relaxed);
            }
        }
    }
    """
}

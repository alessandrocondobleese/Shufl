import Foundation
import Metal

private nonisolated struct GPUSimCard {
    var level: UInt8
    var cost: UInt8
    var flags: UInt8
    var padding: UInt8
    var unitLinkMask: UInt32
    var pilotLinkMask: UInt32
    var reserved: UInt32
}

private nonisolated struct GPUSimParams {
    var deckSize: UInt32
    var iterations: UInt32
    var goingFirst: UInt32
    var mulliganStrategy: UInt32
    var baseSeed: UInt32
    var reserved: UInt32
}

private nonisolated enum SimCardFlag {
    static let unit: UInt8 = 1 << 0
    static let pilot: UInt8 = 1 << 1
    static let command: UInt8 = 1 << 2
    static let base: UInt8 = 1 << 3
    static let burst: UInt8 = 1 << 4
    static let proactive: UInt8 = 1 << 5
}

nonisolated final class MetalMonteCarloEngine: Sendable {
    static let shared = MetalMonteCarloEngine()

    static let defaultGPUIterations = 100_000
    static let defaultCPUIterations = 25_000

    private let device: (any MTLDevice)?
    private let commandQueue: (any MTLCommandQueue)?
    private let pipelineState: (any MTLComputePipelineState)?

    var isMetalAvailable: Bool {
        device != nil && commandQueue != nil && pipelineState != nil
    }

    init() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue(),
              let library = try? dev.makeLibrary(source: Self.mslKernelSource, options: nil),
              let fn = library.makeFunction(name: "simulate_gundam_hands"),
              let pipeline = try? dev.makeComputePipelineState(function: fn)
        else {
            self.device = nil
            self.commandQueue = nil
            self.pipelineState = nil
            return
        }
        self.device = dev
        self.commandQueue = queue
        self.pipelineState = pipeline
    }

    @concurrent
    func simulate(
        entries: [ResolvedDeckEntry],
        goingFirst: Bool,
        mulliganStrategy: MulliganStrategy,
        iterations: Int? = nil
    ) async -> MonteCarloReport {
        let encoded = Self.encodeDeck(entries: entries)
        guard !encoded.isEmpty else {
            return Self.emptyReport(goingFirst: goingFirst, mulliganStrategy: mulliganStrategy)
        }

        let start = CFAbsoluteTimeGetCurrent()
        if let device, let commandQueue, let pipelineState {
            let count = iterations ?? Self.defaultGPUIterations
            if let counters = Self.runMetal(
                cards: encoded,
                goingFirst: goingFirst,
                mulliganStrategy: mulliganStrategy,
                iterations: count,
                device: device,
                queue: commandQueue,
                pipeline: pipelineState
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

        // Deterministic CPU fallback with identical Gundam TCG rules
        let cpuCount = iterations.map { min($0, 30_000) } ?? Self.defaultCPUIterations
        let counters = Self.runCPU(
            cards: encoded,
            goingFirst: goingFirst,
            mulliganStrategy: mulliganStrategy,
            iterations: cpuCount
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

    @concurrent
    func simulateSwap(
        entries: [ResolvedDeckEntry],
        cutCard: Card,
        addCard: Card,
        swapCount: Int,
        goingFirst: Bool,
        mulliganStrategy: MulliganStrategy
    ) async -> WhatIfSwapReport {
        let baseline = await simulate(
            entries: entries,
            goingFirst: goingFirst,
            mulliganStrategy: mulliganStrategy,
            iterations: isMetalAvailable ? 60_000 : 20_000
        )

        // Build candidate deck entries applying -swapCount cutCard and +swapCount addCard
        var remainingToCut = swapCount
        var modified: [ResolvedDeckEntry] = []
        for entry in entries {
            guard entry.section == .main else { continue }
            if entry.card.code == cutCard.code && remainingToCut > 0 {
                let take = min(entry.quantity, remainingToCut)
                remainingToCut -= take
                let left = entry.quantity - take
                if left > 0 {
                    modified.append(
                        ResolvedDeckEntry(
                            id: entry.id,
                            card: entry.card,
                            variant: entry.variant,
                            quantity: left,
                            section: .main
                        )
                    )
                }
            } else {
                modified.append(entry)
            }
        }

        let actualCut = swapCount - remainingToCut
        if actualCut > 0 {
            modified.append(
                ResolvedDeckEntry(
                    id: "whatif-add-\(addCard.code)",
                    card: addCard,
                    variant: addCard.defaultVariant,
                    quantity: actualCut,
                    section: .main
                )
            )
        }

        let candidate = await simulate(
            entries: modified,
            goingFirst: goingFirst,
            mulliganStrategy: mulliganStrategy,
            iterations: isMetalAvailable ? 60_000 : 20_000
        )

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
        seed: UInt32 = 0x51A7_2026
    ) -> MonteCarloReport {
        let encoded = encodeDeck(entries: entries)
        guard !encoded.isEmpty else {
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

    // MARK: - Deck Bitmask Encoding

    private static func encodeDeck(entries: [ResolvedDeckEntry]) -> [GPUSimCard] {
        let mainEntries = entries.filter { $0.section == .main && $0.quantity > 0 }
        guard !mainEntries.isEmpty else { return [] }

        // Assign up to 32 unique Link Unit codes to bit positions 0..<32
        var linkUnitOrder: [Card] = []
        var linkBitByUnitCode: [String: UInt32] = [:]
        for entry in mainEntries where entry.card.isUnit && entry.card.hasLinkRequirements {
            if linkBitByUnitCode[entry.card.code] == nil && linkUnitOrder.count < 32 {
                let bit = UInt32(1) << UInt32(linkUnitOrder.count)
                linkBitByUnitCode[entry.card.code] = bit
                linkUnitOrder.append(entry.card)
            }
        }

        // Expand entries into individual card copies (capped at 64 for GPU stack array)
        var encoded: [GPUSimCard] = []
        encoded.reserveCapacity(64)

        for entry in mainEntries {
            let card = entry.card
            var flags: UInt8 = 0
            if card.isUnit { flags |= SimCardFlag.unit }
            if card.isPilot { flags |= SimCardFlag.pilot }
            if card.isCommand { flags |= SimCardFlag.command }
            if card.isBase { flags |= SimCardFlag.base }
            if card.hasBurst { flags |= SimCardFlag.burst }

            // Proactive play = Unit, Base, or Command with Main trigger (pure Pilots require a Unit on board)
            let isProactive = card.isUnit
                || card.isBase
                || (card.isCommand && (card.triggers.contains("Main") || card.triggers.isEmpty))
            if isProactive {
                flags |= SimCardFlag.proactive
            }

            let uMask = linkBitByUnitCode[card.code] ?? 0
            var pMask: UInt32 = 0
            if card.isPilot {
                for (bitIdx, linkedUnit) in linkUnitOrder.enumerated() {
                    if linkedUnit.matchesLink(with: card) {
                        pMask |= (UInt32(1) << UInt32(bitIdx))
                    }
                }
            }

            let simCard = GPUSimCard(
                level: UInt8(clamping: card.level),
                cost: UInt8(clamping: card.cost),
                flags: flags,
                padding: 0,
                unitLinkMask: uMask,
                pilotLinkMask: pMask,
                reserved: 0
            )

            for _ in 0..<entry.quantity {
                if encoded.count >= 64 { break }
                encoded.append(simCard)
            }
        }

        return encoded
    }

    // MARK: - Metal Dispatch

    private static func runMetal(
        cards: [GPUSimCard],
        goingFirst: Bool,
        mulliganStrategy: MulliganStrategy,
        iterations: Int,
        device: any MTLDevice,
        queue: any MTLCommandQueue,
        pipeline: any MTLComputePipelineState
    ) -> [UInt32]? {
        let cardByteLen = cards.count * MemoryLayout<GPUSimCard>.stride
        guard let cardBuffer = device.makeBuffer(bytes: cards, length: cardByteLen, options: .storageModeShared) else {
            return nil
        }

        var params = GPUSimParams(
            deckSize: UInt32(cards.count),
            iterations: UInt32(iterations),
            goingFirst: goingFirst ? 1 : 0,
            mulliganStrategy: mulliganStrategy.gpuCode,
            baseSeed: UInt32.random(in: 1...UInt32.max),
            reserved: 0
        )
        guard let paramBuffer = device.makeBuffer(bytes: &params, length: MemoryLayout<GPUSimParams>.stride, options: .storageModeShared) else {
            return nil
        }

        let counterCount = 28
        var zeroCounters = [UInt32](repeating: 0, count: counterCount)
        guard let counterBuffer = device.makeBuffer(
            bytes: &zeroCounters,
            length: counterCount * MemoryLayout<UInt32>.stride,
            options: .storageModeShared
        ) else {
            return nil
        }

        guard let cmdBuffer = queue.makeCommandBuffer(),
              let encoder = cmdBuffer.makeComputeCommandEncoder()
        else {
            return nil
        }

        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(cardBuffer, offset: 0, index: 0)
        encoder.setBuffer(paramBuffer, offset: 0, index: 1)
        encoder.setBuffer(counterBuffer, offset: 0, index: 2)

        let tgWidth = min(pipeline.maxTotalThreadsPerThreadgroup, 256)
        let threadsPerGrid = MTLSize(width: iterations, height: 1, depth: 1)
        let threadsPerGroup = MTLSize(width: tgWidth, height: 1, depth: 1)
        encoder.dispatchThreads(threadsPerGrid, threadsPerThreadgroup: threadsPerGroup)
        encoder.endEncoding()

        cmdBuffer.commit()
        cmdBuffer.waitUntilCompleted()

        if cmdBuffer.status != .completed {
            return nil
        }

        let ptr = counterBuffer.contents().bindMemory(to: UInt32.self, capacity: counterCount)
        return Array(UnsafeBufferPointer(start: ptr, count: counterCount))
    }

    // MARK: - CPU Fallback (Identical Rules)

    private static func runCPU(
        cards: [GPUSimCard],
        goingFirst: Bool,
        mulliganStrategy: MulliganStrategy,
        iterations: Int,
        baseSeed: UInt32 = UInt32.random(in: 1...UInt32.max)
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

        @inline(__always)
        func pcgNext(_ state: inout UInt32) -> UInt32 {
            state = state &* 747_796_405 &+ 2_891_336_453
            let shifted = (state >> ((state >> 28) &+ 4)) ^ state
            let word = shifted &* 277_803_737
            return (word >> 22) ^ word
        }

        @inline(__always)
        func evalOpening() -> (proT1: Bool, unitT1: Bool, proT2: Bool, unitT2: Bool, hasLink: Bool) {
            var proT1 = false
            var uT1 = false
            var proT2 = false
            var uT2 = false
            var uMask: UInt32 = 0
            var pMask: UInt32 = 0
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
            var state = baseSeed ^ (UInt32(gid) &* 1_664_525 &+ 1_013_904_223)
            _ = pcgNext(&state)

            for i in 0..<N { order[i] = i }
            if N > 1 {
                for i in stride(from: N - 1, through: 1, by: -1) {
                    let j = Int(pcgNext(&state) % UInt32(i + 1))
                    order.swapAt(i, j)
                }
            }

            let raw = evalOpening()
            let rawMissed = !satisfiesGoal(raw)
            if rawMissed { counters[0] &+= 1 }

            let shouldMulligan = (strat != 0) && rawMissed

            var finalMissed = rawMissed
            if shouldMulligan && N >= 10 {
                counters[2] &+= 1
                for i in 0..<N { order[i] = i }
                for i in stride(from: N - 1, through: 1, by: -1) {
                    let j = Int(pcgNext(&state) % UInt32(i + 1))
                    order.swapAt(i, j)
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
            for t in 1...5 {
                let effLevel = UInt8(goingFirst ? t : (t + 1))
                let effCost = UInt8(goingFirst ? t : (t + 1))

                var playableCount: UInt32 = 0
                var hasUnitPlay = false
                var playableUnitLinkMask: UInt32 = 0
                var availablePilotLinkMask: UInt32 = 0

                for i in 0..<handCount {
                    let c = cards[order[i]]
                    if (c.flags & SimCardFlag.proactive) != 0 && c.level <= effLevel && c.cost <= effCost {
                        playableCount &+= 1
                        if (c.flags & SimCardFlag.unit) != 0 {
                            hasUnitPlay = true
                            playableUnitLinkMask |= c.unitLinkMask
                        }
                    }
                    if (c.flags & SimCardFlag.pilot) != 0 && c.level <= effLevel {
                        availablePilotLinkMask |= c.pilotLinkMask
                    }
                }

                for d in 0..<t {
                    let idx = libraryStart + d
                    if idx >= N { break }
                    let c = cards[order[idx]]
                    if (c.flags & SimCardFlag.proactive) != 0 && c.level <= effLevel && c.cost <= effCost {
                        playableCount &+= 1
                        if (c.flags & SimCardFlag.unit) != 0 {
                            hasUnitPlay = true
                            playableUnitLinkMask |= c.unitLinkMask
                        }
                    }
                    if (c.flags & SimCardFlag.pilot) != 0 && c.level <= effLevel {
                        availablePilotLinkMask |= c.pilotLinkMask
                    }
                }

                let baseIdx = 8 + (t - 1) * 4
                if playableCount > 0 { counters[baseIdx + 0] &+= 1 }
                if hasUnitPlay { counters[baseIdx + 1] &+= 1 }
                if (playableUnitLinkMask & availablePilotLinkMask) != 0 { counters[baseIdx + 2] &+= 1 }
                counters[baseIdx + 3] &+= playableCount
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
        let turns: [TurnTempoMetrics] = (1...5).map { t in
            let baseIdx = 8 + (t - 1) * 4
            return TurnTempoMetrics(
                turn: t,
                effectiveLevel: goingFirst ? t : (t + 1),
                cardsSeen: min(5 + t, deckSize),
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

    // MARK: - Metal Shading Language (MSL) Compute Kernel

    private static let mslKernelSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct GPUSimCard {
        uchar level;
        uchar cost;
        uchar flags;
        uchar padding;
        uint unitLinkMask;
        uint pilotLinkMask;
        uint reserved;
    };

    struct GPUSimParams {
        uint deckSize;
        uint iterations;
        uint goingFirst;
        uint mulliganStrategy;
        uint baseSeed;
        uint reserved;
    };

    constant uchar FLAG_UNIT      = 1 << 0;
    constant uchar FLAG_PILOT     = 1 << 1;
    constant uchar FLAG_BURST     = 1 << 4;
    constant uchar FLAG_PROACTIVE = 1 << 5;

    inline uint pcg_next(thread uint &state) {
        state = state * 747796405u + 2891336453u;
        uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
        return (word >> 22u) ^ word;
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
        uint unitLinkMask = 0;
        uint pilotLinkMask = 0;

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
        hasOpeningLink = (unitLinkMask & pilotLinkMask) != 0;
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
            uint state = params.baseSeed ^ (gid * 1664525u + 1013904223u);
            (void)pcg_next(state);

            uchar order[64];
            for (uint i = 0; i < N; ++i) {
                order[i] = uchar(i);
            }

            for (uint i = N - 1u; i > 0u; --i) {
                uint j = pcg_next(state) % (i + 1u);
                uchar tmp = order[i];
                order[i] = order[j];
                order[j] = tmp;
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
            if (shouldMulligan && N >= 10u) {
                atomic_fetch_add_explicit(&localCounters[2], 1u, memory_order_relaxed);

                for (uint i = 0; i < N; ++i) {
                    order[i] = uchar(i);
                }
                for (uint i = N - 1u; i > 0u; --i) {
                    uint j = pcg_next(state) % (i + 1u);
                    uchar tmp = order[i];
                    order[i] = order[j];
                    order[j] = tmp;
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

            for (uint t = 1u; t <= 5u; ++t) {
                uint effLevel = (params.goingFirst != 0u) ? t : (t + 1u);
                uint effCost  = (params.goingFirst != 0u) ? t : (t + 1u);

                uint playableCount = 0u;
                bool hasUnitPlay = false;
                uint playableUnitLinkMask = 0u;
                uint availablePilotLinkMask = 0u;

                for (uint i = 0; i < handCount; ++i) {
                    GPUSimCard c = cards[order[i]];
                    if ((c.flags & FLAG_PROACTIVE) != 0 && is_playable(c, effLevel, effCost)) {
                        playableCount += 1u;
                        if ((c.flags & FLAG_UNIT) != 0) {
                            hasUnitPlay = true;
                            playableUnitLinkMask |= c.unitLinkMask;
                        }
                    }
                    if ((c.flags & FLAG_PILOT) != 0 && uint(c.level) <= effLevel) {
                        availablePilotLinkMask |= c.pilotLinkMask;
                    }
                }

                for (uint d = 0; d < t; ++d) {
                    uint idx = libraryStart + d;
                    if (idx >= N) break;
                    GPUSimCard c = cards[order[idx]];
                    if ((c.flags & FLAG_PROACTIVE) != 0 && is_playable(c, effLevel, effCost)) {
                        playableCount += 1u;
                        if ((c.flags & FLAG_UNIT) != 0) {
                            hasUnitPlay = true;
                            playableUnitLinkMask |= c.unitLinkMask;
                        }
                    }
                    if ((c.flags & FLAG_PILOT) != 0 && uint(c.level) <= effLevel) {
                        availablePilotLinkMask |= c.pilotLinkMask;
                    }
                }

                uint baseIdx = 8u + (t - 1u) * 4u;
                if (playableCount > 0u) {
                    atomic_fetch_add_explicit(&localCounters[baseIdx + 0u], 1u, memory_order_relaxed);
                }
                if (hasUnitPlay) {
                    atomic_fetch_add_explicit(&localCounters[baseIdx + 1u], 1u, memory_order_relaxed);
                }
                if ((playableUnitLinkMask & availablePilotLinkMask) != 0u) {
                    atomic_fetch_add_explicit(&localCounters[baseIdx + 2u], 1u, memory_order_relaxed);
                }
                atomic_fetch_add_explicit(&localCounters[baseIdx + 3u], playableCount, memory_order_relaxed);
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

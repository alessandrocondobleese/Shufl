import SwiftData
import SwiftUI

struct HandSimulatorView: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Query(sort: \MulliganTrainingSample.createdAt, order: .reverse)
    private var allTrainingSamples: [MulliganTrainingSample]

    let deck: Deck
    var onOpenBuilder: (() -> Void)? = nil

    @State private var simulator = HandSimulator()
    @State private var detailCard: Card?
    @State private var hapticCount = 0
    @State private var quizSuccessHaptic = 0
    @State private var quizMismatchHaptic = 0

    // Keep / Mulligan Advisor & Quiz Mode state
    @State private var advisorContext: HandAdvisorContext?
    @State private var currentEvaluation: HandEvaluation?
    @State private var showScoreBreakdown = false

    // Personal On-Device Advisor state
    @State private var personalModelStatus: PersonalModelStatus = .warmingUp(
        deckCount: 0,
        globalCount: 0,
        needed: PersonalMulliganTrainer.minimumSamples,
        keepCount: 0,
        mulliganCount: 0,
        minimumPerClass: PersonalMulliganTrainer.minimumPerClass
    )
    @State private var currentHandFeatures: [Double] = []
    @State private var recordedSampleForCurrentHand = false
    @State private var lastRecordedSampleID: UUID? = nil
    @State private var trainingFeedbackNote: String? = nil
    @State private var smartPickTag: String? = nil
    @State private var showPersonalInsights = false
    @State private var showingSavedHandsSheet = false
    @State private var showingResetDeckConfirm = false
    @State private var showingResetAllConfirm = false

    @State private var isQuizMode = false
    @State private var smartPracticeEnabled = false
    @State private var quizChoice: MulliganQuizChoice? = nil
    @State private var preMulliganEvaluation: HandEvaluation? = nil
    @State private var preMulliganQuizChoice: MulliganQuizChoice? = nil
    @State private var preMulliganHand: [SimulatedCardInstance] = []
    @State private var quizTotal = 0
    @State private var quizCorrect = 0
    @State private var quizStreak = 0

    private var resolvedMain: [ResolvedDeckEntry] {
        deck.resolvedEntries(using: catalog, section: .main)
    }

    private var validSchemaSamples: [MulliganTrainingSample] {
        allTrainingSamples.filter {
            $0.featureSchemaVersion == HandFeatureVector.schemaVersion
                && $0.featureValues.count == HandFeatureVector.featureCount
        }
    }

    private var deckTrainingSamples: [MulliganTrainingSample] {
        validSchemaSamples.filter { $0.deck?.id == deck.id }
    }

    private var personalPrediction: PersonalModelPrediction? {
        guard let model = personalModelStatus.model,
              currentHandFeatures.count == HandFeatureVector.featureCount else {
            return nil
        }
        return model.predict(features: currentHandFeatures)
    }

    private var deckSignature: String {
        deck.canonicalMainDeckSignature
    }

    private var contextKey: String {
        "\(deck.id.uuidString)|\(deckSignature)|\(deck.safeMatches.count)|\(catalog.isLoaded)"
    }

    private var retrainKey: String {
        "\(deck.id.uuidString)|\(validSchemaSamples.count)|\(advisorContext?.speedProfile.rawValue ?? "mid")"
    }

    private var handEvalKey: String {
        let ids = simulator.hand.map(\.id.uuidString).joined(separator: ",")
        return "\(ids)|\(simulator.goingFirst)|\(simulator.hasMulliganed)|\(simulator.turnNumber)|\(advisorContext != nil)|\(advisorContext?.tempoFirst != nil)"
    }

    private let handColumns = [
        GridItem(.adaptive(minimum: 98, maximum: 138), spacing: 10)
    ]

    var body: some View {
        ScrollView {
            if resolvedMain.isEmpty {
                ContentUnavailableView {
                    Label("No Main Deck Cards", systemImage: "hand.raised.fingers.spread")
                } description: {
                    Text("Add cards to your Main Deck to test opening hands, mulligans, and 6-Shield Burst setups.")
                } actions: {
                    if let onOpenBuilder {
                        Button("Go to Builder", action: onOpenBuilder)
                            .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.top, 48)
            } else if horizontalSizeClass == .regular {
                // iPad / Expanded 2-Column Layout: Cards + Shields left, Advisors + Draw Odds right
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 16) {
                        turnOrderAndQuizBar
                        if !isQuizMode {
                            controlsBar
                        }
                        openingHandSection
                        if !simulator.handLinkedPairs.isEmpty {
                            liveLinkBanner
                        }
                        statusSummaryStrip
                        shieldsSection
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)

                    VStack(alignment: .leading, spacing: 16) {
                        if simulator.turnNumber == 0, let evaluation = currentEvaluation {
                            mulliganAdvisorCard(evaluation)
                        }
                        remainingOddsSection
                    }
                    .frame(width: 390, alignment: .topLeading)
                }
                .padding()
                .frame(maxWidth: 1120)
                .frame(maxWidth: .infinity)
            } else {
                // iPhone Compact Layout: Opening 5 Cards ABOVE THE FOLD before Advisor / Quiz controls!
                VStack(alignment: .leading, spacing: 14) {
                    turnOrderAndQuizBar
                    if !isQuizMode {
                        controlsBar
                    }
                    openingHandSection
                    if !simulator.handLinkedPairs.isEmpty {
                        liveLinkBanner
                    }
                    if simulator.turnNumber == 0, let evaluation = currentEvaluation {
                        mulliganAdvisorCard(evaluation)
                    }
                    statusSummaryStrip
                    shieldsSection
                    remainingOddsSection
                }
                .padding()
                .frame(maxWidth: 840)
                .frame(maxWidth: .infinity)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if horizontalSizeClass != .regular && !resolvedMain.isEmpty {
                compactBottomActionBar
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: hapticCount)
        .sensoryFeedback(.success, trigger: quizSuccessHaptic)
        .sensoryFeedback(.warning, trigger: quizMismatchHaptic)
        .onAppear {
            if catalog.isLoaded && simulator.totalDeckCount == 0 && !resolvedMain.isEmpty {
                simulator.load(entries: resolvedMain)
            }
        }
        .onChange(of: retrainKey) {
            retrainPersonalModel()
        }
        .onChange(of: catalog.isLoaded) {
            if catalog.isLoaded && !resolvedMain.isEmpty {
                simulator.load(entries: resolvedMain)
                resetHandSessionState()
            }
        }
        .onChange(of: deckSignature) {
            if catalog.isLoaded {
                simulator.load(entries: resolvedMain)
                resetHandSessionState()
            }
        }
        .onChange(of: simulator.goingFirst) {
            if !simulator.hasMulliganed {
                resetHandSessionState()
            }
        }
        .onChange(of: handEvalKey) {
            recomputeEvaluation()
        }
        .task(id: contextKey) {
            await loadAdvisorContext()
        }
        .sheet(item: $detailCard) { card in
            CardDetailSheet(card: card)
        }
        .sheet(isPresented: $showingSavedHandsSheet) {
            SavedTrainingSamplesSheet(
                deckName: deck.name,
                samples: deckTrainingSamples,
                onDeleteSample: { sample in
                    modelContext.delete(sample)
                    try? modelContext.save()
                }
            )
        }
        .confirmationDialog(
            "Reset Your Model for \(deck.name)?",
            isPresented: $showingResetDeckConfirm,
            titleVisibility: .visible
        ) {
            Button("Reset Deck Training (\(deckTrainingSamples.count) hands)", role: .destructive) {
                resetDeckTraining()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes training hands saved for this deck. Training from other decks will remain.")
        }
        .confirmationDialog(
            "Reset Your Model for All Decks?",
            isPresented: $showingResetAllConfirm,
            titleVisibility: .visible
        ) {
            Button("Reset All Training (\(validSchemaSamples.count) hands)", role: .destructive) {
                resetAllTraining()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes all saved Keep/Mulligan training hands across every deck.")
        }
    }

    // MARK: - Advisor Context & Evaluation

    private func loadAdvisorContext() async {
        guard catalog.isLoaded else {
            advisorContext = nil
            currentEvaluation = nil
            return
        }
        let entries = deck.resolvedEntries(using: catalog)
        guard entries.contains(where: { $0.section == .main && $0.quantity > 0 }) else {
            advisorContext = nil
            currentEvaluation = nil
            return
        }

        let analytics = DeckAnalytics.analyze(entries: entries)
        let synergy = SynergyAnalytics.analyze(entries: entries, baseline: catalog.formatCombatBaseline)
        let matchSnapshots = deck.safeMatches.map(\.analyticsSnapshot)
        let matchReport = matchSnapshots.isEmpty ? nil : MatchAnalytics.analyze(matches: matchSnapshots, includeIrregular: false)

        advisorContext = HandAdvisorContext(
            analytics: analytics,
            synergy: synergy,
            tempoFirst: nil,
            tempoSecond: nil,
            matches: matchReport
        )
        retrainPersonalModel()

        async let simFirst = MetalMonteCarloEngine.shared.simulate(
            entries: entries,
            goingFirst: true,
            mulliganStrategy: .standardEarlyPlay,
            iterations: 40_000
        )
        async let simSecond = MetalMonteCarloEngine.shared.simulate(
            entries: entries,
            goingFirst: false,
            mulliganStrategy: .standardEarlyPlay,
            iterations: 40_000
        )
        let (r1, r2) = await (simFirst, simSecond)
        guard !Task.isCancelled else { return }

        advisorContext = HandAdvisorContext(
            analytics: analytics,
            synergy: synergy,
            tempoFirst: r1,
            tempoSecond: r2,
            matches: matchReport
        )
        recomputeEvaluation()
    }

    private func recomputeEvaluation() {
        guard simulator.turnNumber == 0,
              !simulator.hand.isEmpty,
              let ctx = advisorContext else {
            currentEvaluation = nil
            currentHandFeatures = []
            return
        }
        let handCards = simulator.hand.map(\.card)
        let unseenCards = (simulator.library + simulator.shields).map(\.card)
        currentHandFeatures = HandFeatureVector.extract(
            hand: handCards,
            goingFirst: simulator.goingFirst,
            context: ctx
        )
        currentEvaluation = HandMulliganAdvisor.evaluate(
            hand: handCards,
            unseenPool: unseenCards,
            goingFirst: simulator.goingFirst,
            hasMulliganed: simulator.hasMulliganed,
            context: ctx
        )
    }

    private func retrainPersonalModel() {
        let snapshots = validSchemaSamples.map(\.snapshot)
        personalModelStatus = PersonalMulliganTrainer.resolveAndTrain(
            deckID: deck.id,
            deckVersionNumber: deck.currentVersionNumber,
            deckSpeed: advisorContext?.speedProfile ?? .midrange,
            allSamples: snapshots
        )
    }

    private func recordTrainingSample(
        keptHand: Bool,
        source: MulliganTrainingSource,
        features: [Double],
        note: String
    ) {
        guard !recordedSampleForCurrentHand,
              features.count == HandFeatureVector.featureCount else { return }
        let sample = MulliganTrainingSample(
            deck: deck,
            keptHand: keptHand,
            goingFirst: simulator.goingFirst,
            source: source,
            featureValues: features,
            handCardCodes: simulator.hand.map(\.card.code),
            deckVersionNumber: deck.currentVersionNumber,
            deckSpeed: advisorContext?.speedProfile ?? .midrange
        )
        modelContext.insert(sample)
        try? modelContext.save()
        lastRecordedSampleID = sample.id
        recordedSampleForCurrentHand = true
        trainingFeedbackNote = note
    }

    private func undoLastTrainingSample() {
        guard let targetID = lastRecordedSampleID,
              let sample = allTrainingSamples.first(where: { $0.id == targetID })
        else { return }
        modelContext.delete(sample)
        try? modelContext.save()
        lastRecordedSampleID = nil
        recordedSampleForCurrentHand = false
        trainingFeedbackNote = nil
        hapticCount += 1
    }

    private func resetDeckTraining() {
        for sample in allTrainingSamples where sample.deck?.id == deck.id {
            modelContext.delete(sample)
        }
        try? modelContext.save()
        lastRecordedSampleID = nil
        trainingFeedbackNote = nil
        recordedSampleForCurrentHand = false
    }

    private func resetAllTraining() {
        for sample in allTrainingSamples {
            modelContext.delete(sample)
        }
        try? modelContext.save()
        lastRecordedSampleID = nil
        trainingFeedbackNote = nil
        recordedSampleForCurrentHand = false
    }

    private func resetHandSessionState() {
        quizChoice = nil
        preMulliganEvaluation = nil
        preMulliganQuizChoice = nil
        preMulliganHand = []
        recordedSampleForCurrentHand = false
        lastRecordedSampleID = nil
        trainingFeedbackNote = nil
        smartPickTag = nil
    }

    private func dealNewHand() {
        withReducedMotionAwareAnimation(reduceMotion, .snappy(duration: 0.25)) {
            if isQuizMode && smartPracticeEnabled, let model = personalModelStatus.model, let ctx = advisorContext {
                // Fast single-pass Active Learning Smart Practice (zero MainActor redraw stutter)
                var bestScore = -1.0
                var chosenSim: HandSimulator? = nil
                var chosenReason: String? = nil
                for _ in 0..<12 {
                    let cand = HandSimulator()
                    cand.goingFirst = simulator.goingFirst
                    cand.load(entries: resolvedMain)
                    let handCards = cand.hand.map(\.card)
                    let unseen = (cand.library + cand.shields).map(\.card)
                    let feats = HandFeatureVector.extract(hand: handCards, goingFirst: cand.goingFirst, context: ctx)
                    let quickScore = HandMulliganAdvisor.quickScreeningScore(
                        hand: handCards,
                        unseenPool: unseen,
                        goingFirst: cand.goingFirst,
                        context: ctx
                    )
                    let quickVerdict: MulliganVerdict = quickScore >= 68 ? .keep : (quickScore <= 46 ? .mulligan : .closeCall)
                    let pred = model.predict(features: feats)
                    let acq = model.activeLearningScore(features: feats, advisorVerdict: quickVerdict)
                    if acq > bestScore {
                        bestScore = acq
                        chosenSim = cand
                        let disagrees = (quickVerdict == .keep && pred.verdict == .mulligan)
                            || (quickVerdict == .mulligan && (pred.verdict == .keep || pred.verdict == .strongKeep))
                        chosenReason = disagrees
                            ? String(localized: "Smart Pick · Advisors Disagree")
                            : String(localized: "Smart Pick · Borderline")
                    }
                }
                if let chosen = chosenSim {
                    simulator = chosen
                    resetHandSessionState()
                    smartPickTag = chosenReason
                } else {
                    simulator.load(entries: resolvedMain)
                    resetHandSessionState()
                }
            } else {
                simulator.load(entries: resolvedMain)
                resetHandSessionState()
            }
            showScoreBreakdown = false
        }
        hapticCount += 1
    }

    private func performMulliganAndCompare() {
        guard simulator.canMulligan else { return }
        let snapshotEval = currentEvaluation
        let snapshotChoice = quizChoice
        let snapshotHand = simulator.hand
        withReducedMotionAwareAnimation(reduceMotion, .snappy(duration: 0.25)) {
            preMulliganEvaluation = snapshotEval
            preMulliganQuizChoice = snapshotChoice
            preMulliganHand = snapshotHand
            simulator.performMulligan()
            showScoreBreakdown = false
        }
        hapticCount += 1
    }

    private func submitQuizChoice(_ choice: MulliganQuizChoice, evaluation: HandEvaluation) {
        let outcome = evaluation.evaluateQuizChoice(choice)
        withReducedMotionAwareAnimation(reduceMotion, .snappy(duration: 0.22)) {
            quizChoice = choice
            quizTotal += 1
            if outcome.isCorrect {
                quizCorrect += 1
                quizStreak += 1
            } else {
                quizStreak = 0
            }
        }
        // Only auto-record when matching Shufl Advisor (or Close Call).
        if outcome.isCorrect {
            recordTrainingSample(
                keptHand: choice == .keep,
                source: .quizMatch,
                features: currentHandFeatures,
                note: String(localized: "Added to Your Model (\(choice.localizedName))")
            )
            quizSuccessHaptic += 1
        } else {
            quizMismatchHaptic += 1
        }
    }

    // MARK: - Top Controls

    private var turnOrderAndQuizBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Turn Order", selection: Bindable(simulator).goingFirst) {
                Text("Going 1st").tag(true)
                Text("Going 2nd (EX)").tag(false)
            }
            .pickerStyle(.segmented)

            Toggle(isOn: $isQuizMode) {
                VStack(alignment: .leading, spacing: 1) {
                    Label("Quiz Mode", systemImage: "brain.head.profile")
                        .font(.subheadline.weight(.semibold))
                    Text("Hide advice first to practice Keep vs. Mulligan")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: isQuizMode) {
                resetHandSessionState()
                showScoreBreakdown = false
            }

            if isQuizMode {
                HStack(spacing: 10) {
                    if quizTotal > 0 {
                        let accuracy = Double(quizCorrect) / Double(quizTotal)
                        HStack(spacing: 6) {
                            Text("\(quizCorrect)/\(quizTotal) (\(accuracy.percentFormatted))")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(accuracy >= 0.7 ? .green : .orange)
                            if quizStreak >= 2 {
                                Text("🔥\(quizStreak)")
                                    .font(.caption.weight(.bold).monospacedDigit())
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.secondary.opacity(0.12), in: Capsule())

                        Button("Reset") {
                            quizTotal = 0
                            quizCorrect = 0
                            quizStreak = 0
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Spacer(minLength: 4)

                    if personalModelStatus.isReady {
                        HStack(spacing: 4) {
                            Toggle(isOn: $smartPracticeEnabled) {
                                Label("Smart Hands", systemImage: "sparkles")
                                    .font(.caption.weight(.semibold))
                            }
                            .toggleStyle(.button)
                            .buttonStyle(.bordered)
                            .tint(smartPracticeEnabled ? .purple : .secondary)
                            .controlSize(.small)

                            InfoPopoverButton(
                                title: "Smart Hands",
                                message: "Picks borderline hands or hands where Shufl Advisor and Your Model disagree so every practice hand teaches you more."
                            )
                        }
                    }
                }

                if let tag = smartPickTag {
                    Label(tag, systemImage: "sparkles")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.purple)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.purple.opacity(0.12), in: Capsule())
                }
            }
        }
    }

    private var compactBottomActionBar: some View {
        HStack(spacing: 8) {
            if isQuizMode && simulator.turnNumber == 0 && quizChoice == nil, let evaluation = currentEvaluation {
                Button {
                    submitQuizChoice(.keep, evaluation: evaluation)
                } label: {
                    Label("Keep", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.bold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)

                Button {
                    submitQuizChoice(.mulligan, evaluation: evaluation)
                } label: {
                    Label("Mulligan", systemImage: "arrow.uturn.backward.circle.fill")
                        .font(.caption.weight(.bold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
            } else {
                Button {
                    dealNewHand()
                } label: {
                    Label(isQuizMode ? "Next Quiz" : "New Hand", systemImage: isQuizMode ? "forward.fill" : "shuffle")
                        .font(.caption.weight(.bold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                if simulator.canMulligan && (!isQuizMode || quizChoice != nil) {
                    Button {
                        performMulliganAndCompare()
                    } label: {
                        Label("Mulligan", systemImage: "arrow.uturn.backward")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                if !isQuizMode || simulator.turnNumber > 0 || quizChoice != nil {
                    Button {
                        withReducedMotionAwareAnimation(reduceMotion, .snappy(duration: 0.25)) {
                            simulator.drawNextCard()
                        }
                        hapticCount += 1
                    } label: {
                        Label("Draw (T\(simulator.turnNumber + 1))", systemImage: "plus.rectangle.on.rectangle")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!simulator.canDraw)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var controlsBar: some View {
        HStack(spacing: 10) {
            Button {
                dealNewHand()
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "shuffle")
                        .font(.subheadline.weight(.semibold))
                    Text("New Hand")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)

            Button {
                performMulliganAndCompare()
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.subheadline.weight(.semibold))
                    Text("Mulligan")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.bordered)
            .disabled(!simulator.canMulligan)

            Button {
                withReducedMotionAwareAnimation(reduceMotion, .snappy(duration: 0.25)) {
                    simulator.drawNextCard()
                }
                hapticCount += 1
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "plus.rectangle.on.rectangle")
                        .font(.subheadline.weight(.semibold))
                    Text("Draw (T\(simulator.turnNumber + 1))")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.bordered)
            .disabled(!simulator.canDraw)

            if simulator.canReplayOpeningHand {
                Button {
                    withReducedMotionAwareAnimation(reduceMotion, .snappy(duration: 0.2)) {
                        simulator.replayOpeningHand()
                        resetHandSessionState()
                    }
                    hapticCount += 1
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.subheadline.weight(.semibold))
                        Text("Replay")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .frame(minWidth: 58)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Replay same opening hand")
            }
        }
    }

    // MARK: - Keep / Mulligan Advisor & Quiz Card

    private func mulliganAdvisorCard(_ evaluation: HandEvaluation) -> some View {
        let awaitingQuizAnswer = isQuizMode && !evaluation.isPostMulligan && quizChoice == nil
        let verdictTint = tint(for: evaluation.verdict)

        return VStack(alignment: .leading, spacing: 10) {
            if awaitingQuizAnswer {
                HStack(spacing: 6) {
                    Label("Make Your Call", systemImage: "questionmark.diamond.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                    Spacer()
                    Text(evaluation.goingFirst ? "Going 1st" : "Going 2nd (EX)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Text("Check your opening 5 above. Keep or Mulligan?")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Button {
                        submitQuizChoice(.keep, evaluation: evaluation)
                    } label: {
                        Label("Keep", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .controlSize(.large)

                    Button {
                        submitQuizChoice(.mulligan, evaluation: evaluation)
                    } label: {
                        Label("Mulligan", systemImage: "arrow.uturn.backward.circle.fill")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.large)
                }
            } else {
                if evaluation.isPostMulligan, let before = preMulliganEvaluation {
                    mulliganComparisonBanner(
                        before: before,
                        after: evaluation,
                        userQuizChoice: preMulliganQuizChoice,
                        previousHand: preMulliganHand
                    )
                } else if let choice = quizChoice, !evaluation.isPostMulligan {
                    quizResultBanner(choice: choice, evaluation: evaluation)
                }

                if let note = trainingFeedbackNote {
                    HStack(spacing: 8) {
                        Label(note, systemImage: "sparkles")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.purple)
                        if lastRecordedSampleID != nil {
                            Button("Undo") {
                                undoLastTrainingSample()
                            }
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.purple.opacity(0.11), in: Capsule())
                }

                // Shared header keeps BOTH Dual Advisor cards perfectly aligned vertically
                HStack(spacing: 6) {
                    Text(evaluation.isPostMulligan ? "Final Hand Rating" : "Opening Hand Advisors")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    InfoPopoverButton(
                        title: "Dual Keep / Mulligan Advisors",
                        message: "Shufl Advisor scores your opening 5 using your deck's curve, simulated starts, Link/Trait combos, draw odds, and match history — without peeking at Shields.\n\nYour Model learns your Keep vs. Mulligan preferences on-device from your Quiz Mode decisions and style overrides. It unlocks after 10 hands (at least 2 Keeps and 2 Mulligans), using this deck first or your speed-matched style across decks."
                    )
                }

                dualAdvisorComparisonStrip(evaluation)

                Text(evaluation.headline)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                if !evaluation.isPostMulligan {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            Label(
                                "\(evaluation.chanceToImprove.percentFormatted) chance mulligan improves",
                                systemImage: "arrow.triangle.2.circlepath"
                            )
                            .foregroundStyle(evaluation.chanceToImprove >= 0.6 ? .orange : .secondary)

                            Spacer(minLength: 4)

                            Text("Avg mulligan: \(evaluation.expectedMulliganScore)/100")
                                .foregroundStyle(.secondary)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Label(
                                "\(evaluation.chanceToImprove.percentFormatted) chance mulligan improves",
                                systemImage: "arrow.triangle.2.circlepath"
                            )
                            .foregroundStyle(evaluation.chanceToImprove >= 0.6 ? .orange : .secondary)
                            Text("Avg mulligan: \(evaluation.expectedMulliganScore)/100")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption2.weight(.semibold).monospacedDigit())
                }

                if !evaluation.reasons.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(evaluation.reasons) { reason in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: reason.tone == .positive ? "checkmark.circle.fill" : (reason.tone == .warning ? "exclamationmark.triangle.fill" : "circle.fill"))
                                    .font(.caption2)
                                    .foregroundStyle(reason.tone == .positive ? .green : (reason.tone == .warning ? .orange : .secondary))
                                    .padding(.top, 2)
                                Text(reason.text)
                                    .font(.caption)
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }

                if !evaluation.breakdown.isEmpty {
                    DisclosureGroup("Score Breakdown", isExpanded: $showScoreBreakdown) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(evaluation.breakdown) { row in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(row.category)
                                            .font(.caption.weight(.semibold))
                                        CardBadgePill(label: row.sourceTab, tint: .secondary)
                                        Spacer()
                                        let ptsSign = row.impactPoints > 0 ? "+\(row.impactPoints)" : "\(row.impactPoints)"
                                        let ptsTint: Color = row.impactPoints > 0 ? .green : (row.impactPoints < 0 ? .orange : .secondary)
                                        Text("\(ptsSign) pts")
                                            .font(.caption2.weight(.bold).monospacedDigit())
                                            .foregroundStyle(ptsTint)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(ptsTint.opacity(0.12), in: Capsule())
                                    }
                                    Text(row.summary)
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.primary)
                                    Text(row.detail)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                        .padding(.top, 6)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                }

                if !validSchemaSamples.isEmpty {
                    personalModelInsightsDisclosure
                }

                if isQuizMode, let choice = quizChoice, !evaluation.isPostMulligan {
                    let outcome = evaluation.evaluateQuizChoice(choice)
                    VStack(spacing: 8) {
                        if outcome == .mismatch && !recordedSampleForCurrentHand {
                            Button {
                                recordTrainingSample(
                                    keptHand: choice == .keep,
                                    source: .playerStyle,
                                    features: currentHandFeatures,
                                    note: String(localized: "Taught Your Model: \(choice.localizedName)")
                                )
                                hapticCount += 1
                            } label: {
                                Label("Teach Your Model: \(choice.localizedName)", systemImage: "person.badge.plus")
                                    .font(.caption.weight(.bold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(.purple)
                            .controlSize(.regular)
                        }

                        HStack(spacing: 8) {
                            if simulator.canMulligan {
                                Button {
                                    performMulliganAndCompare()
                                } label: {
                                    Label("Test Mulligan", systemImage: "arrow.uturn.backward")
                                        .font(.caption.weight(.bold))
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                                .tint(.orange)
                                .controlSize(.regular)
                            }

                            if simulator.canDraw {
                                Button {
                                    withReducedMotionAwareAnimation(reduceMotion, .snappy(duration: 0.25)) {
                                        simulator.drawNextCard()
                                    }
                                    hapticCount += 1
                                } label: {
                                    Label("Play Out (T1)", systemImage: "play.fill")
                                        .font(.caption.weight(.bold))
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.regular)
                            }

                            Button {
                                dealNewHand()
                            } label: {
                                Label("Next Quiz Hand", systemImage: "forward.fill")
                                    .font(.caption.weight(.bold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.regular)
                        }
                    }
                } else if isQuizMode && evaluation.isPostMulligan {
                    HStack(spacing: 8) {
                        if simulator.canDraw {
                            Button {
                                withReducedMotionAwareAnimation(reduceMotion, .snappy(duration: 0.25)) {
                                    simulator.drawNextCard()
                                }
                                hapticCount += 1
                            } label: {
                                Label("Play Out (T1)", systemImage: "play.fill")
                                    .font(.caption.weight(.bold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                        }
                        Button {
                            dealNewHand()
                        } label: {
                            Label("Next Quiz Hand", systemImage: "forward.fill")
                                .font(.caption.weight(.bold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(awaitingQuizAnswer ? Color.accentColor.opacity(0.35) : verdictTint.opacity(0.3), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func dualAdvisorComparisonStrip(_ evaluation: HandEvaluation) -> some View {
        let stackVertically = dynamicTypeSize.isAccessibilitySize
        if stackVertically {
            VStack(spacing: 8) {
                shuflAdvisorBox(evaluation)
                personalAdvisorBox(evaluation: evaluation)
            }
        } else {
            HStack(alignment: .top, spacing: 8) {
                shuflAdvisorBox(evaluation)
                personalAdvisorBox(evaluation: evaluation)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func shuflAdvisorBox(_ evaluation: HandEvaluation) -> some View {
        let shuflTint = tint(for: evaluation.verdict)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("Shufl Advisor")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text("\(evaluation.score)/100")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(shuflTint)
                    .lineLimit(1)
            }

            Label(
                evaluation.isPostMulligan ? String(localized: "Final Hand") : evaluation.verdict.localizedName,
                systemImage: evaluation.isPostMulligan ? "checkmark.seal.fill" : icon(for: evaluation.verdict)
            )
            .font(.caption.weight(.bold))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(.white)
            .background(shuflTint, in: Capsule())

            if let topRankText = rankBadgeText(percentile: evaluation.deckPercentile) {
                Text(topRankText)
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(shuflTint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(shuflTint.opacity(0.22), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func personalAdvisorBox(evaluation: HandEvaluation) -> some View {
        switch personalModelStatus {
        case .ready(let model):
            if let pred = personalPrediction {
                let myTint = tint(for: pred.verdict)
                let agrees = pred.agrees(with: evaluation.verdict)
                let scopeTint: Color = model.scope == .thisDeck ? .purple : .indigo
                let statusColor: Color = agrees ? .secondary : .purple

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Text("Your Model")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.purple)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Text(evaluation.isPostMulligan ? "\(pred.keepPercentInt)% Keep" : pred.confidenceLabel)
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(myTint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }

                    if evaluation.isPostMulligan {
                        Label(
                            pred.keepPercentInt >= 55 ? "Stronger Fit" : "Tougher Fit",
                            systemImage: pred.keepPercentInt >= 55 ? "hand.thumbsup.fill" : "exclamationmark.circle.fill"
                        )
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .foregroundStyle(.white)
                        .background(myTint, in: Capsule())
                    } else {
                        Label(pred.verdict.localizedName, systemImage: icon(for: pred.verdict))
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .foregroundStyle(.white)
                            .background(myTint, in: Capsule())
                    }

                    HStack(spacing: 4) {
                        if !evaluation.isPostMulligan {
                            Image(systemName: agrees ? "checkmark.circle.fill" : "sparkles")
                                .font(.caption2)
                            Text(agrees ? "Matches · \(model.scope.localizedLabel)" : "Differs · \(model.scope.localizedLabel)")
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        } else {
                            Text("\(model.scope.localizedLabel) · \(model.sampleCount) hands")
                                .lineLimit(1)
                        }
                    }
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(evaluation.isPostMulligan ? scopeTint : statusColor)

                    // Local Linear SHAP drivers explaining WHY Your Model chose this verdict on THIS hand
                    if !evaluation.isPostMulligan, !pred.topDrivers.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(pred.topDrivers) { driver in
                                Text("\(driver.favorsKeep ? "+" : "−") \(driver.shortLabel)")
                                    .font(.caption2)
                                    .foregroundStyle(driver.favorsKeep ? .green : .orange)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.purple.opacity(agrees ? 0.2 : 0.45), lineWidth: 1)
                )
            }

        case .warmingUp(let deckCount, let globalCount, let needed, let keepCount, let mulliganCount, let minimumPerClass):
            let activeCount = max(deckCount, globalCount)
            let clamped = min(activeCount, needed)
            let needsClassBalance = activeCount >= needed && (keepCount < minimumPerClass || mulliganCount < minimumPerClass)

            Button {
                if !isQuizMode {
                    withReducedMotionAwareAnimation(reduceMotion, .snappy(duration: 0.2)) {
                        isQuizMode = true
                        resetHandSessionState()
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Text("Your Model")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.purple)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Text(needsClassBalance ? "Needs both" : "\(activeCount)/\(needed)")
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(needsClassBalance ? .orange : .secondary)
                            .lineLimit(1)
                    }

                    if needsClassBalance {
                        HStack(spacing: 6) {
                            Text("K \(keepCount)/\(minimumPerClass)")
                                .foregroundStyle(keepCount >= minimumPerClass ? .green : .orange)
                            Text("·")
                                .foregroundStyle(.secondary)
                            Text("M \(mulliganCount)/\(minimumPerClass)")
                                .foregroundStyle(mulliganCount >= minimumPerClass ? .green : .orange)
                        }
                        .font(.caption2.weight(.bold).monospacedDigit())
                    } else {
                        ProgressView(value: Double(clamped), total: Double(needed))
                            .tint(.purple)
                    }

                    let balancePrompt: String = {
                        let missingK = max(0, minimumPerClass - keepCount)
                        let missingM = max(0, minimumPerClass - mulliganCount)
                        if missingM > 0 && missingK == 0 {
                            return missingM == 1
                                ? String(localized: "Log 1 Mulligan to unlock")
                                : String(localized: "Log \(missingM) Mulligans to unlock")
                        } else if missingK > 0 && missingM == 0 {
                            return missingK == 1
                                ? String(localized: "Log 1 Keep to unlock")
                                : String(localized: "Log \(missingK) Keeps to unlock")
                        }
                        return String(localized: "Need \(minimumPerClass)+ Keeps & Mulligans")
                    }()

                    Text(
                        needsClassBalance
                            ? balancePrompt
                            : (isQuizMode ? String(localized: "Keep answering Quiz hands") : String(localized: "Tap to train in Quiz Mode"))
                    )
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                }
                .padding(9)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.purple.opacity(0.22), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var personalModelInsightsDisclosure: some View {
        let deckCount = deckTrainingSamples.count
        let globalCount = validSchemaSamples.count

        return DisclosureGroup(
            "What Your Model Learned (\(deckCount) this deck · \(globalCount) total hands)",
            isExpanded: $showPersonalInsights
        ) {
            VStack(alignment: .leading, spacing: 8) {
                switch personalModelStatus {
                case .ready(let model):
                    VStack(alignment: .leading, spacing: 4) {
                        CardBadgePill(
                            label: model.scope == .thisDeck ? String(localized: "This Deck Model") : String(localized: "Global Style Fallback"),
                            tint: model.scope == .thisDeck ? .purple : .indigo
                        )
                        Text("\(model.keepCount) Keeps · \(model.mulliganCount) Mulligans · \(model.looAccuracy.percentFormatted) accuracy")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    if model.scope == .globalFallback {
                        let remainingForDeck = max(0, PersonalMulliganTrainer.minimumSamples - model.deckSampleCount)
                        let deckNeedsBalance = model.deckSampleCount >= PersonalMulliganTrainer.minimumSamples
                            && (model.deckKeepCount < PersonalMulliganTrainer.minimumPerClass || model.deckMulliganCount < PersonalMulliganTrainer.minimumPerClass)
                        let fallbackMessage: String = deckNeedsBalance
                            ? String(localized: "Using your global style until this deck has at least \(PersonalMulliganTrainer.minimumPerClass) Keeps and \(PersonalMulliganTrainer.minimumPerClass) Mulligans (currently \(model.deckKeepCount) Keeps, \(model.deckMulliganCount) Mulligans).")
                            : String(localized: "Using your global style across decks until this deck reaches \(PersonalMulliganTrainer.minimumSamples) hands (\(remainingForDeck) more needed).")
                        VStack(alignment: .leading, spacing: 4) {
                            ProgressView(value: Double(min(model.deckSampleCount, PersonalMulliganTrainer.minimumSamples)), total: Double(PersonalMulliganTrainer.minimumSamples))
                                .tint(.indigo)
                            Text(fallbackMessage)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    if !model.learnedInsights.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(model.learnedInsights) { insight in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(alignment: .top, spacing: 6) {
                                        Image(systemName: insight.isPositiveForKeep ? "hand.thumbsup.fill" : "arrow.uturn.backward.circle.fill")
                                            .font(.caption2)
                                            .foregroundStyle(insight.isPositiveForKeep ? .green : .orange)
                                            .padding(.top, 2)
                                        Text(insight.label)
                                            .font(.caption)
                                            .foregroundStyle(.primary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    ProgressView(value: insight.strength, total: 1.0)
                                        .tint(insight.isPositiveForKeep ? .green : .orange)
                                }
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.purple.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        Text("Train on a few more varied hands so clear Keep vs Mulligan preferences emerge.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                case .warmingUp(_, let global, let needed, let keeps, let mulls, let minPerClass):
                    let remaining = max(0, needed - global)
                    Text(
                        remaining > 0
                            ? (remaining == 1
                                ? "Log 1 more hand in Quiz Mode to unlock Your Model (currently \(keeps) Keeps, \(mulls) Mulligans)."
                                : "Log \(remaining) more hands in Quiz Mode to unlock Your Model (currently \(keeps) Keeps, \(mulls) Mulligans).")
                            : "Almost ready — Your Model needs at least \(minPerClass) Keeps and \(minPerClass) Mulligans to learn both sides (currently \(keeps) Keeps, \(mulls) Mulligans)."
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                    if deckCount > 0 {
                        Button {
                            showingSavedHandsSheet = true
                        } label: {
                            Label("Review Saved Hands (\(deckCount))", systemImage: "list.bullet.rectangle")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Menu {
                        if deckCount > 0 {
                            Button(role: .destructive) {
                                showingResetDeckConfirm = true
                            } label: {
                                Label("Reset This Deck (\(deckCount) hands)", systemImage: "trash")
                            }
                        }
                        if globalCount > 0 {
                            Button(role: .destructive) {
                                showingResetAllConfirm = true
                            } label: {
                                Label("Reset All Decks (\(globalCount) hands)", systemImage: "trash.fill")
                            }
                        }
                    } label: {
                        Label("Reset", systemImage: "trash")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .controlSize(.small)
                }
            }
            .padding(.top, 6)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
    }

    private func mulliganComparisonBanner(
        before: HandEvaluation,
        after: HandEvaluation,
        userQuizChoice: MulliganQuizChoice?,
        previousHand: [SimulatedCardInstance]
    ) -> some View {
        let delta = after.score - before.score
        let signedDelta = delta > 0 ? "+\(delta)" : "\(delta)"

        let outcomeTag: (label: String, tint: Color, icon: String) = {
            if delta >= 15 { return (String(localized: "Much Better"), .green, "arrow.up.circle.fill") }
            if delta >= 4 { return (String(localized: "Better"), .green, "arrow.up.right.circle.fill") }
            if delta <= -15 { return (String(localized: "Much Worse"), .red, "arrow.down.circle.fill") }
            if delta <= -4 { return (String(localized: "Worse"), .orange, "arrow.down.right.circle.fill") }
            return (String(localized: "About Even"), .secondary, "equal.circle.fill")
        }()

        let advisorPreferredKeep = before.verdict == .strongKeep || before.verdict == .keep
        let advisorPreferredMull = before.verdict == .mulligan

        let commentary: String = {
            let prefix: String
            if let choice = userQuizChoice {
                prefix = String(localized: "You called \(choice.localizedName) · Shufl said \(before.verdict.localizedName). ")
            } else {
                prefix = String(localized: "Shufl said \(before.verdict.localizedName). ")
            }

            if advisorPreferredKeep && delta <= -4 {
                return prefix + String(localized: "Redraw dropped \(abs(delta)) pts — keeping the opening 5 was stronger.")
            }
            if advisorPreferredKeep && delta >= 4 {
                return prefix + String(localized: "Redraw spiked +\(delta) pts! Lucky high-roll (only \(before.chanceToImprove.percentFormatted) of redraws beat your original hand).")
            }
            if advisorPreferredMull && delta >= 4 {
                return prefix + String(localized: "Mulligan paid off (+\(delta) pts) — the right call both mathematically and in practice.")
            }
            if advisorPreferredMull && delta <= -4 {
                return prefix + String(localized: "Unlucky redraw (\(signedDelta) pts) — still the right mulligan long-term (\(before.chanceToImprove.percentFormatted) chance to improve).")
            }
            if delta == 0 {
                return prefix + String(localized: "New hand landed at the exact same score.")
            }
            return prefix + String(localized: "New hand landed \(signedDelta) pts from your original 5.")
        }()

        return VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    Label("Mulligan Result: \(outcomeTag.label)", systemImage: outcomeTag.icon)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(outcomeTag.tint)
                    Spacer()
                    Text("\(before.score) → \(after.score) (\(signedDelta))")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(outcomeTag.tint)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Label("Mulligan Result: \(outcomeTag.label)", systemImage: outcomeTag.icon)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(outcomeTag.tint)
                    Text("\(before.score) → \(after.score) (\(signedDelta) pts)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(outcomeTag.tint)
                }
            }

            // 0–100 Visual Before → After Track with Expected Redraw marker
            GeometryReader { geo in
                let w = geo.size.width
                let beforeX = w * CGFloat(max(0, min(100, before.score))) / 100.0
                let afterX = w * CGFloat(max(0, min(100, after.score))) / 100.0
                let avgX = w * CGFloat(max(0, min(100, before.expectedMulliganScore))) / 100.0
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.secondary.opacity(0.18))
                        .frame(height: 6)
                    Capsule()
                        .fill(outcomeTag.tint.opacity(0.65))
                        .frame(width: max(4, abs(afterX - beforeX)), height: 6)
                        .offset(x: min(beforeX, afterX))
                    // Average redraw tick
                    Rectangle()
                        .fill(Color.secondary)
                        .frame(width: 2, height: 12)
                        .offset(x: max(0, min(w - 2, avgX - 1)))
                    // Before dot
                    Circle()
                        .fill(Color.secondary)
                        .frame(width: 8, height: 8)
                        .offset(x: max(0, min(w - 8, beforeX - 4)))
                    // After dot
                    Circle()
                        .fill(outcomeTag.tint)
                        .frame(width: 10, height: 10)
                        .offset(x: max(0, min(w - 10, afterX - 5)))
                }
            }
            .frame(height: 14)

            if !previousHand.isEmpty {
                HStack(spacing: 6) {
                    Text("Returned:")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(previousHand) { item in
                        CardArtworkView(imageName: item.variant.imageName, size: .thumbnail, cornerRadius: 4)
                            .frame(width: 28)
                            .opacity(0.85)
                    }
                    Spacer(minLength: 0)
                }
            }

            Text(commentary)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(outcomeTag.tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func quizResultBanner(choice: MulliganQuizChoice, evaluation: HandEvaluation) -> some View {
        let outcome = evaluation.evaluateQuizChoice(choice)
        let title: String
        let tintColor: Color
        let symbol: String
        switch outcome {
        case .exactMatch:
            title = String(localized: "Spot On! You chose \(choice.localizedName)")
            tintColor = .green
            symbol = "checkmark.seal.fill"
        case .closeCallGood:
            title = String(localized: "Close Call — \(choice.localizedName) works too")
            tintColor = .orange
            symbol = "scale.3d"
        case .mismatch:
            title = String(localized: "You called \(choice.localizedName) · Shufl prefers \(evaluation.verdict.localizedName)")
            tintColor = .indigo
            symbol = "arrow.left.arrow.right.circle.fill"
        }

        return Label(title, systemImage: symbol)
            .font(.caption.weight(.bold))
            .foregroundStyle(tintColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tintColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func tint(for verdict: MulliganVerdict) -> Color {
        switch verdict {
        case .strongKeep: .green
        case .keep: .blue
        case .closeCall: .orange
        case .mulligan: .red
        }
    }

    private func icon(for verdict: MulliganVerdict) -> String {
        switch verdict {
        case .strongKeep: "hand.thumbsup.fill"
        case .keep: "checkmark.circle.fill"
        case .closeCall: "scale.3d"
        case .mulligan: "arrow.uturn.backward.circle.fill"
        }
    }

    private func rankBadgeText(percentile: Double) -> String? {
        let topPct = max(1, min(99, Int(((1.0 - percentile) * 100).rounded())))
        if percentile >= 0.5 {
            return String(localized: "Top \(topPct)% of deck hands")
        } else {
            let bottomPct = max(1, min(99, Int((percentile * 100).rounded())))
            return String(localized: "Bottom \(bottomPct)% of deck hands")
        }
    }

    // MARK: - Status Strip & Existing Simulator Sections

    private var statusSummaryStrip: some View {
        let turnTitle: String = {
            if simulator.turnNumber == 0 {
                return simulator.goingFirst ? String(localized: "Opening") : String(localized: "Opening (EX)")
            }
            return "T\(simulator.turnNumber)·Lv.\(simulator.simulatedEffectiveLevel)"
        }()

        let turnSubtitle: String = {
            let stateWord: String
            if simulator.hasMulliganed {
                stateWord = String(localized: "Mulliganed")
            } else if simulator.turnNumber == 0 {
                stateWord = String(localized: "Opening")
            } else {
                stateWord = String(localized: "Kept")
            }
            let exStr = simulator.hasSimulatedEXResource ? "+EX" : ""
            return String(localized: "\(stateWord) · \(simulator.simulatedResources) Res\(exStr)")
        }()

        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                StatMetricTile(
                    title: "Turn & Level",
                    value: turnTitle,
                    subtitle: turnSubtitle
                )
                StatMetricTile(
                    title: "Hand",
                    value: "\(simulator.hand.count)",
                    subtitle: String(localized: "\(simulator.library.count) in deck")
                )
                StatMetricTile(
                    title: "Shields",
                    value: "\(simulator.shields.count)",
                    subtitle: simulator.revealShields
                        ? String(localized: "\(simulator.shieldBurstCount) Burst")
                        : String(localized: "~\(String(format: "%.1f", simulator.estimatedHiddenShieldBursts)) Burst est."),
                    tint: simulator.revealShields && simulator.shieldBurstCount > 0 ? .pink : .primary
                )
            }

            // Interactive EX Resource spend toggle when Going 2nd on Turn 1+
            if !simulator.goingFirst && simulator.turnNumber > 0 {
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        simulator.exResourceSpent.toggle()
                    }
                    hapticCount += 1
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: simulator.exResourceSpent ? "bolt.slash.fill" : "bolt.fill")
                        Text(simulator.exResourceSpent ? "EX Resource Spent (Tap to Restore)" : "EX Resource Ready (+1 Lv/Cost · Tap to Spend)")
                            .font(.caption.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(simulator.exResourceSpent ? .secondary : .teal)
                .controlSize(.small)
            }
        }
    }

    private var liveLinkBanner: some View {
        let isPlayableNow = simulator.hasPlayableLinkNow
        let onlineLevel = simulator.earliestHandLinkLevel ?? 0
        let bannerTint: Color = isPlayableNow ? .green : .orange

        return VStack(alignment: .leading, spacing: 4) {
            Label(
                isPlayableNow
                    ? "Link Playable Now! (Lv.\(simulator.simulatedEffectiveLevel))"
                    : "Link Pair in Hand — Online at Lv.\(onlineLevel)",
                systemImage: "link.circle.fill"
            )
            .font(.caption.weight(.bold))
            .foregroundStyle(bannerTint)

            ForEach(Array(simulator.handLinkedPairs.enumerated()), id: \.offset) { _, pair in
                let linkLv = max(pair.unit.level, pair.pilot.level)
                let combinedCost = pair.unit.cost + pair.pilot.cost
                Text("\(pair.unit.name) + \(pair.pilot.pilotName ?? pair.pilot.name) (Lv.\(linkLv) · Cost \(combinedCost))")
                    .font(.caption)
                    .foregroundStyle(.primary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(bannerTint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var openingHandSection: some View {
        let linkedCodes = simulator.handLinkedCardCodes

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Hand (\(simulator.hand.count))")
                    .font(.headline)
                Spacer()
                Text(
                    simulator.turnNumber == 0
                        ? (simulator.goingFirst
                            ? "Opening 5 · Tap card for details"
                            : "Opp's T1 ([Action] only) · Tap Draw (T1) for your turn")
                        : "Green = playable · Hold card to play (Res: \(simulator.simulatedSpendableCost))"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }

            LazyVGrid(columns: handColumns, spacing: 10) {
                ForEach(simulator.hand) { instance in
                    let playable = simulator.isPlayableNow(instance.card)
                    let isLinked = linkedCodes.contains(instance.card.code)
                    Button {
                        detailCard = instance.card
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            ZStack(alignment: .topLeading) {
                                CardArtworkView(imageName: instance.variant.imageName, size: .medium, cornerRadius: 8)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(
                                                playable ? Color.green : (isLinked ? Color.purple : Color.clear),
                                                lineWidth: 2
                                            )
                                    )
                                VStack(alignment: .leading, spacing: 3) {
                                    if playable {
                                        Text("PLAY")
                                            .font(.caption2.weight(.black))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .foregroundStyle(.white)
                                            .background(Color.green, in: Capsule())
                                    }
                                    if isLinked {
                                        Text("LINK")
                                            .font(.caption2.weight(.black))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .foregroundStyle(.white)
                                            .background(Color.purple, in: Capsule())
                                    }
                                }
                                .padding(4)

                                // Bottom-right quick tags for Burst / Blocker
                                VStack {
                                    Spacer()
                                    HStack(spacing: 3) {
                                        Spacer()
                                        if instance.card.isBlocker {
                                            Text("BLK")
                                                .font(.caption2.weight(.black))
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .foregroundStyle(.white)
                                                .background(Color.blue.opacity(0.9), in: Capsule())
                                        }
                                        if instance.card.hasBurst {
                                            Text("BURST")
                                                .font(.caption2.weight(.black))
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .foregroundStyle(.white)
                                                .background(Color.pink.opacity(0.92), in: Capsule())
                                        }
                                    }
                                    .padding(4)
                                }
                            }
                            Text(instance.card.name)
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                                .foregroundStyle(.primary)
                            HStack(spacing: 4) {
                                Text("Lv.\(instance.card.level)·C\(instance.card.cost)")
                                    .foregroundStyle(.secondary)
                                if let stat = instance.card.compactStatLabel {
                                    Text(stat)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(instance.card.isBaseLike ? .teal : .orange)
                                }
                                if instance.card.isDualPilotCommand {
                                    Text("Pilot/Cmd")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(.purple)
                                }
                            }
                            .font(.caption2.monospacedDigit())
                            .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            detailCard = instance.card
                        } label: {
                            Label("Inspect Card", systemImage: "info.circle")
                        }
                        if simulator.turnNumber > 0 && playable {
                            Button {
                                withReducedMotionAwareAnimation(reduceMotion, .snappy(duration: 0.2)) {
                                    simulator.playCardFromHand(instance)
                                }
                                hapticCount += 1
                            } label: {
                                Label("Play Card (Cost \(instance.card.cost))", systemImage: "play.circle")
                            }
                        }
                    }
                }
            }

            if !simulator.playedCards.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Played (\(simulator.playedCards.count)) · Tap to return to hand")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(simulator.playedCards) { played in
                                Button {
                                    withReducedMotionAwareAnimation(reduceMotion, .snappy(duration: 0.2)) {
                                        simulator.returnPlayedCardToHand(played)
                                    }
                                    hapticCount += 1
                                } label: {
                                    HStack(spacing: 5) {
                                        CardArtworkView(imageName: played.variant.imageName, size: .thumbnail, cornerRadius: 4)
                                            .frame(width: 24)
                                        Text(played.card.name)
                                            .font(.caption2.weight(.medium))
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(.secondary.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private var shieldsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Shields (\(simulator.shields.count))", systemImage: "shield.fill")
                    .font(.headline)
                Spacer()
                if !simulator.shields.isEmpty {
                    Button("Break Top Shield") {
                        withAnimation(.snappy(duration: 0.25)) {
                            _ = simulator.breakTopShield()
                        }
                        hapticCount += 1
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            Toggle("Reveal Face-Down Shields", isOn: $simulator.revealShields)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(simulator.shields.enumerated()), id: \.element.id) { idx, instance in
                        if simulator.revealShields {
                            Button {
                                detailCard = instance.card
                            } label: {
                                VStack(spacing: 4) {
                                    ZStack(alignment: .topTrailing) {
                                        CardArtworkView(imageName: instance.variant.imageName, size: .thumbnail, cornerRadius: 7)
                                            .frame(width: 72)
                                        if instance.card.hasBurst {
                                            Text("BURST")
                                                .font(.caption2.weight(.black))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .foregroundStyle(.white)
                                                .background(.pink, in: Capsule())
                                                .padding(3)
                                        }
                                    }
                                    Text("S\(idx + 1)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        } else {
                            VStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                                    .overlay(
                                        VStack(spacing: 4) {
                                            Image(systemName: "shield.lefthalf.filled")
                                                .font(.title3)
                                                .foregroundStyle(.secondary)
                                            Text("#\(idx + 1)")
                                                .font(.caption2.weight(.bold).monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(.secondary.opacity(0.28), lineWidth: 1)
                                    )
                                    .aspectRatio(63.0 / 88.0, contentMode: .fit)
                                    .frame(width: 72)
                                Text("Shield")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var remainingOddsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(
                    simulator.revealShields
                        ? "Next Draw Chances (\(simulator.remainingOddsPoolCount) in deck)"
                        : "Next Draw Chances (\(simulator.remainingOddsPoolCount) unseen)"
                )
                .font(.headline)
                Spacer()
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 95), spacing: 8)], spacing: 8) {
                ForEach(simulator.remainingCategoryOdds) { item in
                    StatMetricTile(
                        title: LocalizedStringKey(item.label),
                        value: item.nextDrawProbability.precisePercentFormatted,
                        subtitle: String(localized: "\(item.remainingCopies) left")
                    )
                }
            }
        }
    }
}

private struct SavedTrainingSamplesSheet: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss

    let deckName: String
    let samples: [MulliganTrainingSample]
    let onDeleteSample: (MulliganTrainingSample) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if samples.isEmpty {
                    ContentUnavailableView(
                        "No Saved Hands",
                        systemImage: "hand.raised",
                        description: Text("Practice in Quiz Mode to train Your Model on this deck.")
                    )
                } else {
                    List {
                        Section {
                            ForEach(samples) { sample in
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 6) {
                                        Text(sample.keptHand ? "Keep" : "Mulligan")
                                            .font(.caption2.weight(.bold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .foregroundStyle(.white)
                                            .background(sample.keptHand ? Color.green : Color.orange, in: Capsule())

                                        Text(sample.goingFirst ? "Going 1st" : "Going 2nd (EX)")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.secondary)

                                        Text("· \(sample.source == .playerStyle ? String(localized: "Override") : String(localized: "Quiz"))")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)

                                        Spacer()

                                        Text(sample.createdAt, format: .dateTime.month().day().hour().minute())
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }

                                    HStack(spacing: 6) {
                                        ForEach(Array(sample.handCardCodes.prefix(5).enumerated()), id: \.offset) { _, code in
                                            if let card = catalog.card(for: code) {
                                                CardArtworkView(imageName: card.defaultVariant.imageName, size: .thumbnail, cornerRadius: 5)
                                                    .frame(width: 44)
                                            } else {
                                                Text(code)
                                                    .font(.caption2.monospaced())
                                                    .padding(4)
                                                    .background(.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                                            }
                                        }
                                    }
                                }
                                .padding(.vertical, 4)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        onDeleteSample(sample)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                            }
                        } header: {
                            Text("\(deckName) · \(samples.count) saved hands")
                        } footer: {
                            Text("Swipe left on any hand to remove it from Your Model's training data.")
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("Saved Training Hands")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }
}

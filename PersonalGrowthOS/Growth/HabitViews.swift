import SwiftData
import SwiftUI
import UIKit

enum GrowthModule: String, CaseIterable {
    case habits, weight, sleep, investment, quietWins, netWorth, goals, days

    var title: String {
        switch self {
        case .habits: String(localized: "Habits")
        case .weight: String(localized: "Weight")
        case .sleep: String(localized: "Sleep and Routine")
        case .investment: String(localized: "Time investment")
        case .quietWins: String(localized: "Quiet Wins")
        case .netWorth: String(localized: "Household net worth")
        case .goals: String(localized: "Goals and Flags")
        case .days: String(localized: "Important Days")
        }
    }

    static func order(_ stored: String) -> [Self] {
        var seen = Set<Self>()
        let saved = stored.split(separator: ",").compactMap { Self(rawValue: String($0)) }
        return (saved + allCases).filter { seen.insert($0).inserted }
    }
}

struct GrowthView: View {
    @AppStorage("growthModuleOrder") private var moduleOrder = ""
    @State private var arranging = false

    let mediaStore: MediaStore
    let thumbnailStore: ThumbnailStore
    var countClock: () -> (Date,TimeZone) = {(Date(),.current)}

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @State private var counts: GrowthEntryCounts?
    @State private var countsFailed = false
    @State private var netWorthFailed = false
    @State private var netWorthCount: Int?

    var body: some View {
        List {
            if countsFailed || netWorthFailed {
                Section {
                    Text("Could not load growth counts").foregroundStyle(.secondary)
                    Button("Retry") { refreshCounts() }
                }
            }
            if moduleOrder.isEmpty {
                Section("Daily tracking") {
                    module(.habits)
                    module(.weight)
                    module(.sleep)
                    module(.investment)
                }
                Section("Reviews and snapshots") {
                    module(.quietWins)
                    module(.netWorth)
                }
                Section("Goals and milestones") {
                    module(.goals)
                    module(.days)
                }
            } else {
                ForEach(GrowthModule.order(moduleOrder), id: \.self) { module($0) }
            }
        }
        .listSectionSpacing(.compact)
        .navigationTitle("Growth").accessibilityIdentifier("growth-view")
        .toolbar {
            Button { arranging = true } label: {
                Label("Reorder modules", systemImage: "arrow.up.arrow.down")
            }.accessibilityIdentifier("growth-reorder")
        }
        .sheet(isPresented: $arranging) {
            NavigationStack {
                List {
                    ForEach(GrowthModule.order(moduleOrder), id: \.self) { item in
                        Text(item.title).accessibilityIdentifier("growth-sort-" + item.rawValue)
                    }
                    .onMove { source, destination in
                        var modules = GrowthModule.order(moduleOrder)
                        modules.move(fromOffsets: source, toOffset: destination)
                        moduleOrder = modules.map(\.rawValue).joined(separator: ",")
                    }
                    Button("Restore default groups") { moduleOrder = "" }
                        .disabled(moduleOrder.isEmpty)
                }
                .environment(\.editMode, .constant(.active))
                .navigationTitle("Reorder modules")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { arranging = false } }
            }
        }
        .onAppear { refreshCounts() }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: RunLoop.main)) { notification in
            refreshCounts(changes: GrowthEntryCounts.changedEntities(notification))
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in refreshCounts() }
        .onChange(of: phase) { _, value in if value == .active { refreshCounts() } }
    }

    @ViewBuilder private func module(_ item: GrowthModule) -> some View {
        switch item {
        case .habits:
            NavigationLink {
                HabitsView(mediaStore: mediaStore, thumbnailStore: thumbnailStore)
            } label: {
                ModuleEntryRow(title: String(localized: "Habits"), subtitle: String(localized: "Small habits, day by day"),
                    systemImage: "repeat", value: counts.map { String(localized: "\($0.habits) active habits") })
            }.accessibilityIdentifier("growth-habits")
        case .weight:
            NavigationLink { WeightHistoryView() } label: {
                ModuleEntryRow(title: String(localized: "Weight"), subtitle: String(localized: "Record weight, see the trend"),
                    systemImage: "scalemass", value: counts.map { String(localized: "\($0.weightDays) recorded days") })
            }.accessibilityIdentifier("growth-weight")
        case .sleep:
            NavigationLink {
                SleepHubView(mediaStore: mediaStore, thumbnailStore: thumbnailStore)
            } label: {
                ModuleEntryRow(title: String(localized: "Sleep and Routine"), subtitle: String(localized: "Recall last night, understand your routine"),
                    systemImage: "moon.zzz", value: counts.map { String(localized: "\($0.sleepNights) recorded nights") })
            }.accessibilityIdentifier("growth-sleep")
        case .investment:
            NavigationLink { InvestmentHubView() } label: {
                ModuleEntryRow(title: String(localized: "Time investment"), subtitle: String(localized: "Record effort, see it add up"),
                    systemImage: "timer", value: counts.map { String(localized: "\($0.activities) activities") })
            }.accessibilityIdentifier("growth-investment")
        case .quietWins:
            NavigationLink {
                QuietWinsView(mediaStore: mediaStore, thumbnailStore: thumbnailStore)
            } label: {
                ModuleEntryRow(title: String(localized: "Quiet Wins"), subtitle: String(localized: "Look at all you've done"), systemImage: "leaf")
            }.accessibilityIdentifier("growth-quiet-wins")
        case .netWorth:
            NavigationLink { NetWorthHubView() } label: {
                ModuleEntryRow(title: String(localized: "Household net worth"), subtitle: String(localized: "Regular snapshots of your family's finances"),
                    systemImage: "chart.line.uptrend.xyaxis", value: netWorthCount.map { $0 == 0 ? String(localized: "No snapshots yet") : String(localized: "\($0) snapshots") })
            }.accessibilityIdentifier("growth-net-worth")
        case .goals:
            NavigationLink {
                GoalsView(mediaStore: mediaStore, thumbnailStore: thumbnailStore)
            } label: {
                ModuleEntryRow(title: String(localized: "Goals and Flags"), subtitle: String(localized: "Make room for what matters"),
                    systemImage: "target", value: counts.map { String(localized: "\($0.goals) active goals") })
            }.accessibilityIdentifier("growth-goals")
        case .days:
            NavigationLink {
                ImportantDaysView(mediaStore: mediaStore, thumbnailStore: thumbnailStore)
            } label: {
                ModuleEntryRow(title: String(localized: "Important Days"), subtitle: String(localized: "Remember anticipation and milestones"),
                    systemImage: "calendar", value: counts.map { String(localized: "\($0.importantDays) days") })
            }.accessibilityIdentifier("growth-important-days")
        }
    }

    private func refreshCounts(changes: Set<String>? = nil) {
        if changes?.isDisjoint(with: GrowthEntryCounts.sources) != true {
            do {
                let (now, zone) = countClock()
                counts = try GrowthEntryCounts(context: context, now: now, zone: zone)
                countsFailed = false
            } catch { counts = nil; countsFailed = true }
        }
        if changes?.isDisjoint(with: ["NetWorthItem", "NetWorthSnapshot"]) != true {
            do {
                netWorthCount = try NetWorthService(context: context).read().history.count
                netWorthFailed = false
            } catch { netWorthCount = nil; netWorthFailed = true }
        }
    }
}

/// Read-only entry statistics. No workspace bootstrap or default settings writes.
@MainActor struct GrowthEntryCounts {
    var habits: Int
    var goals: Int
    var weightDays: Int
    var sleepNights: Int
    var activities: Int
    var importantDays: Int
    static let sources: Set<String> = ["Habit", "Goal", "WeightRecord", "SleepRecord", "InvestmentParticipant",
                                       "InvestmentActivity", "ImportantDay"]

    // Delivery is deferred. Use only value identifiers, never the sending context.
    // A missing or bulk invalidation payload requests a full refresh.
    static func changedEntities(_ notification: Notification) -> Set<String>? {
        guard let info = notification.userInfo else { return nil }
        func value(_ key: ModelContext.NotificationKey) -> Any? { info[key] ?? info[key.rawValue] }
        if let invalidation = value(.invalidatedAllIdentifiers) {
            if let flag = invalidation as? Bool { if flag { return nil } }
            else if let ids = invalidation as? [PersistentIdentifier] { if !ids.isEmpty { return nil } }
            else if let ids = invalidation as? Set<PersistentIdentifier> { if !ids.isEmpty { return nil } }
            else { return nil }
        }
        var names: Set<String> = []
        for key in [ModelContext.NotificationKey.insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers] {
            guard let raw = value(key) else { continue }
            if let array = raw as? [PersistentIdentifier] { names.formUnion(array.map(\.entityName)) }
            else if let set = raw as? Set<PersistentIdentifier> { names.formUnion(set.map(\.entityName)) }
            else { return nil }
        }
        return names.isEmpty ? nil : names
    }
    init(context: ModelContext, now: Date = Date(), zone: TimeZone = .current) throws {
        let read = ModelContext(context.container)
        habits = try read.fetchCount(FetchDescriptor<Habit>(predicate: #Predicate { $0.statusRawValue == "active" }))
        goals = try read.fetchCount(FetchDescriptor<Goal>(predicate: #Predicate { $0.statusRawValue == "active" }))
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        var weightDates = FetchDescriptor<WeightRecord>(predicate: #Predicate { $0.recordedAt <= now })
        weightDates.propertiesToFetch = [\.recordedAt]
        var sleepDates = FetchDescriptor<SleepRecord>()
        sleepDates.propertiesToFetch = [\.wakeDay]
        let weights = try read.fetch(weightDates)
        let sleeps = try read.fetch(sleepDates)
        weightDays=Set(weights.map {calendar.startOfDay(for:$0.recordedAt)}).count
        sleepNights=Set(sleeps.map(\.wakeDay)).count
        var participants = FetchDescriptor<InvestmentParticipant>(predicate: #Predicate { $0.isDefault })
        participants.fetchLimit = 1
        if let me = try read.fetch(participants).first?.id {
            activities = try read.fetchCount(FetchDescriptor<InvestmentActivity>(predicate: #Predicate {
                $0.participantID == me && !$0.isArchived
            }))
        } else { activities = 0 }
        importantDays = try read.fetchCount(FetchDescriptor<ImportantDay>(predicate: #Predicate { !$0.isArchived }))
#if DEBUG
        GrowthCountReadProbe.reads.append((weights.count,sleeps.count))
        GrowthCountReadProbe.last=self
        GrowthCountReadProbe.didRead?()
#endif
    }
}

struct GrowthEmptyStateAddButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.titleAndIcon)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
                .contentShape(.rect)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }
}

struct RepeatableHabitCounter: View {
    let habitName: String
    let progress: HabitTodayProgress
    let accessibilityIdentifierPrefix: String
    var showsHabitName = true
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .subheadline) private var capsuleHeight: CGFloat = 30
    let decrease: () -> Void
    let increase: () -> Void

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize && showsHabitName {
                VStack(alignment: .leading, spacing: 4) {
                    ModuleEntryRow(title: habitName, systemImage: "repeat")
                    HStack { Spacer(); controls }
                }
            } else {
                HStack(spacing: 8) {
                    if showsHabitName { ModuleEntryRow(title: habitName, systemImage: "repeat") }
                    if showsHabitName { Spacer(minLength: 4) }
                    controls
                }
            }
        }.frame(minHeight: 44)
    }

    private var controls: some View {
        ZStack {
            Capsule()
                .fill(colorScheme == .dark
                    ? Color(.sRGB, red: 40/255, green: 55/255, blue: 68/255, opacity: 1)
                    : Color(.sRGB, red: 230/255, green: 236/255, blue: 242/255, opacity: 1))
                .frame(height: capsuleHeight)
            Capsule()
                .stroke(.separator.opacity(0.35), lineWidth: 0.5)
                .frame(height: capsuleHeight)
            HStack(spacing: 0) {
                Button(action: decrease) {
                    Image(systemName: "minus")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 44, height: 45)
                        .contentShape(.rect)
                }
                .buttonStyle(HabitCounterButtonStyle())
                .disabled(progress.count == 0)
                .accessibilityLabel("Decrease \(habitName)")
                .accessibilityValue("Current count: \(progress.count)")
                .accessibilityIdentifier("\(accessibilityIdentifierPrefix)-decrease")

                Text(countText)
                    .foregroundStyle(.primary)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 4)
                    .accessibilityLabel("Current count")
                    .accessibilityValue("\(progress.count)")
                    .accessibilityIdentifier("\(accessibilityIdentifierPrefix)-count")

                Button(action: increase) {
                    Image(systemName: "plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 44, height: 45)
                        .contentShape(.rect)
                }
                .buttonStyle(HabitCounterButtonStyle())
                .accessibilityLabel("Increase \(habitName)")
                .accessibilityValue("Current count: \(progress.count)")
                .accessibilityIdentifier("\(accessibilityIdentifierPrefix)-increase")
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var countText: String {
        if let target = progress.settings.dailyTargetCount {
            return "\(progress.count)/\(target)"
        }
        return "\(progress.count)"
    }
}

// Match the custom capsule with opaque icon colors in every interaction state.
// Keeping this on each button lets the zero-count decrement remain visibly disabled.
private struct HabitCounterButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(iconColor(pressed: configuration.isPressed))
    }

    private func iconColor(pressed: Bool) -> Color {
        if !isEnabled {
            return colorScheme == .dark
                ? Color(.sRGB, red: 105/255, green: 123/255, blue: 136/255, opacity: 1)
                : Color(.sRGB, red: 146/255, green: 154/255, blue: 161/255, opacity: 1)
        }
        if colorScheme == .dark {
            return pressed ? .white : Color(.sRGB, red: 213/255, green: 234/255, blue: 254/255, opacity: 1)
        }
        return pressed
            ? Color(.sRGB, red: 16/255, green: 59/255, blue: 93/255, opacity: 1)
            : Color(.sRGB, red: 23/255, green: 79/255, blue: 120/255, opacity: 1)
    }
}

struct HabitsView: View {
    let mediaStore: MediaStore
    let thumbnailStore: ThumbnailStore

    @Query(sort: [
        SortDescriptor(\Habit.normalizedName, order: .forward),
        SortDescriptor(\Habit.id, order: .forward)
    ]) private var habits: [Habit]
    @Query private var planRevisions: [HabitPlanRevision]
    @Query private var configurations: [HabitConfiguration]
    @Query private var allLogs: [HabitLog]
    @Query private var allLogDayMetadata: [HabitLogDayMetadata]
    @Query private var lifecycleEvents: [HabitLifecycleEvent]
    @State private var isCreatingHabit = false

    private var activeHabits: [Habit] {
        habits.filter { $0.status == .active }
    }

    private var inactiveHabits: [Habit] {
        habits.filter { $0.status == .paused || $0.status == .completed }
    }

    private var archivedHabits: [Habit] {
        habits.filter { $0.status == .archived }
    }

    private func section(for habit: Habit) -> HabitPlanPeriod {
        let plan = HabitPlanResolver.currentPlan(for: habit.id, plans: planRevisions)
        return switch plan?.period {
        case .week: .week
        case .month: .month
        case .trackingOnly: .trackingOnly
        default: .day
        }
    }

    private func sectionTitle(_ period: HabitPlanPeriod) -> String {
        switch period {
        case .day: String(localized: "Today")
        case .week: String(localized: "This Week")
        case .month: String(localized: "This Month")
        case .trackingOnly: String(localized: "Tracking Only")
        }
    }

    var body: some View {
        List {
            if activeHabits.isEmpty {
                Section {
                    VStack(spacing: 16) {
                        ContentUnavailableView {
                            Label("No Active Habits", systemImage: "repeat")
                        } description: {
                            Text("Add a habit to practice, or reopen a paused or completed habit below.")
                        }
                        GrowthEmptyStateAddButton(
                            title: "Add Habit",
                            systemImage: "plus",
                            action: { isCreatingHabit = true }
                        )
                        .accessibilityIdentifier("add-habit")
                    }
                } footer: {
                    Text("Use a specific, actionable name. You can change it later without losing check-ins.")
                }
            } else {
                ForEach(
                    [HabitPlanPeriod.day, .week, .month, .trackingOnly],
                    id: \.rawValue
                ) { period in
                    let grouped = activeHabits.filter { section(for: $0) == period }
                    if !grouped.isEmpty {
                        Section(sectionTitle(period)) {
                            ForEach(grouped) { habit in
                                HabitOverviewRow(
                                    habit: habit,
                                    plan: HabitPlanResolver.currentPlan(for: habit.id, plans: planRevisions),
                                    settings: HabitRuntimeResolver.settings(
                                        for: habit.id,
                                        plans: planRevisions,
                                        legacyConfigurations: configurations
                                    ),
                                    logs: allLogs.filter { $0.habitID == habit.id },
                                    dayMetadata: allLogDayMetadata,
                                    analytics: HabitAnalyticsSnapshotBuilder.summary(
                                        habit: habit,
                                        logs: allLogs,
                                        dayMetadata: allLogDayMetadata,
                                        plans: planRevisions,
                                        lifecycleEvents: lifecycleEvents,
                                        legacyConfigurations: configurations
                                    ),
                                    mediaStore: mediaStore,
                                    thumbnailStore: thumbnailStore
                                )
                            }
                        }
                    }
                }
            }
            ForEach([HabitStatus.paused, .completed], id: \.rawValue) { status in
                let grouped = inactiveHabits.filter { $0.status == status }
                if !grouped.isEmpty {
                    Section(status.localizedName) {
                        ForEach(grouped) { habit in
                            InactiveHabitRow(
                                habit: habit,
                                mediaStore: mediaStore,
                                thumbnailStore: thumbnailStore
                            )
                        }
                    }
                }
            }
            if !archivedHabits.isEmpty {
                Section {
                    NavigationLink {
                        ArchivedHabitsView(
                            mediaStore: mediaStore,
                            thumbnailStore: thumbnailStore
                        )
                    } label: {
                        LabeledContent("Archived", value: "\(archivedHabits.count)")
                    }
                    .accessibilityIdentifier("archived-habits")
                }
            }
        }
        .navigationTitle("Habits")
        .toolbar {
            if !activeHabits.isEmpty {
                Button {
                    isCreatingHabit = true
                } label: {
                    Label("Add Habit", systemImage: "plus")
                }
                .accessibilityIdentifier("add-habit")
            }
        }
        .sheet(isPresented: $isCreatingHabit) {
            HabitEditorView(
                habit: nil,
                settings: HabitSettings(recordingMode: .oncePerDay, dailyTargetCount: nil),
                plan: nil,
                pendingEffectiveDay: nil,
                didSave: { isCreatingHabit = false }
            )
        }
    }
}

struct HabitOverviewRow: View {
    let habit: Habit
    let plan: HabitPlan?
    let settings: HabitSettings
    let logs: [HabitLog]
    let dayMetadata: [HabitLogDayMetadata]
    let analytics: HabitAnalyticsSummary
    let mediaStore: MediaStore
    let thumbnailStore: ThumbnailStore

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var errorMessage: String?

    private var isScheduledToday: Bool {
        plan.map { HabitPlanResolver.isScheduled($0, on: Date()) } ?? true
    }

    private var checkedInToday: Bool {
        progress.isCompletedForOncePerDay
    }

    private var progress: HabitTodayProgress {
        HabitTodayProgress(
            habitID: habit.id,
            logs: logs,
            dayMetadata: dayMetadata,
            settings: settings
        )
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize && showsCheckInControl {
                VStack(alignment: .leading, spacing: 8) {
                    habitLink
                    HStack {
                        Spacer(minLength: 0)
                        checkInControl
                    }
                }
            } else {
                HStack(spacing: 12) {
                    habitLink
                    if showsCheckInControl {
                        checkInControl
                    }
                }
            }
        }
        .alert("Could Not Check In", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? String(localized: "Please try again."))
        }
    }

    private var showsCheckInControl: Bool {
        habit.status == .active && isScheduledToday
    }

    private var habitLink: some View {
        NavigationLink {
            HabitDetailView(
                habit: habit,
                mediaStore: mediaStore,
                thumbnailStore: thumbnailStore
            )
        } label: {
            // The section already identifies these as habits. Keep the remaining
            // width for the name beside the independently tappable counter.
            ModuleEntryRow(title:habit.name,subtitle:periodProgressText,systemImage:nil, titleID: "habit-title-\(habit.normalizedName)")
        }
        .accessibilityIdentifier("habit-\(habit.normalizedName)")
    }

    @ViewBuilder
    private var checkInControl: some View {
        if settings.recordingMode == .multiplePerDay {
            RepeatableHabitCounter(
                habitName: habit.name,
                progress: progress,
                accessibilityIdentifierPrefix: "habit-overview-\(habit.normalizedName)-counter",
                showsHabitName: false,
                decrease: decrement,
                increase: increment
            )
        } else {
            Button(action: checkIn) {
                Image(systemName: checkedInToday ? "checkmark.circle.fill" : "checkmark.circle")
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.borderless)
            .disabled(checkedInToday)
            .accessibilityLabel("Check in \(habit.name)")
            .accessibilityIdentifier("habit-overview-check-in")
        }
    }

    private var periodProgressText: String {
        guard let current = analytics.current else { return habit.status.localizedName }
        if current.period == .trackingOnly || current.target == nil {
            return recordedText(current.actual)
        }
        let scope: String = switch current.period {
        case .day: String(localized: "today")
        case .week: String(localized: "this week")
        case .month: String(localized: "this month")
        case .trackingOnly: ""
        }
        if current.outcome == .notEvaluated(.notScheduled) {
            return current.actual > 0
                ? String.localizedStringWithFormat(
                    String(localized: "%lld recorded · Rest day"), current.actual
                )
                : String(localized: "Rest day")
        }
        return String.localizedStringWithFormat(
            String(localized: "%lld/%lld %@"),
            current.actual, current.target ?? 0, scope
        )
    }

    private func recordedText(_ count: Int) -> String {
        count == 1
            ? String(localized: "1 recorded")
            : String.localizedStringWithFormat(String(localized: "%lld recorded"), count)
    }

    private func checkIn() {
        do {
            _ = try HabitCheckInService(
                context: modelContext,
                mediaStore: mediaStore
            ).checkIn(habit)
        } catch {
            errorMessage = String(localized: "The check-in was not saved.")
        }
    }

    private func increment() {
        do {
            _ = try HabitCheckInService(
                context: modelContext,
                mediaStore: mediaStore
            ).incrementCount(habit)
        } catch {
            errorMessage = String(localized: "The check-in was not saved.")
        }
    }

    private func decrement() {
        do {
            _ = try HabitCheckInService(
                context: modelContext,
                mediaStore: mediaStore
            ).removeLatestStructuredCheckIn(habitID: habit.id)
        } catch {
            errorMessage = String(localized: "The latest check-in could not be undone.")
        }
    }
}

private struct InactiveHabitRow: View {
    let habit: Habit
    let mediaStore: MediaStore
    let thumbnailStore: ThumbnailStore

    var body: some View {
        NavigationLink {
            HabitDetailView(
                habit: habit,
                mediaStore: mediaStore,
                thumbnailStore: thumbnailStore
            )
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(habit.name)
                Text(habit.status.localizedName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityValue(habit.status.localizedName)
                    .accessibilityIdentifier(
                        "habit-\(habit.status.rawValue)-\(habit.normalizedName)-status"
                    )
            }
        }
        .accessibilityIdentifier("habit-\(habit.status.rawValue)-\(habit.normalizedName)")
    }
}

private struct ArchivedHabitsView: View {
    let mediaStore: MediaStore
    let thumbnailStore: ThumbnailStore

    @Query(sort: [
        SortDescriptor(\Habit.normalizedName, order: .forward),
        SortDescriptor(\Habit.id, order: .forward)
    ]) private var habits: [Habit]

    private var archivedHabits: [Habit] {
        habits.filter { $0.status == .archived }
    }

    var body: some View {
        Group {
            if archivedHabits.isEmpty {
                ContentUnavailableView(
                    "No Archived Habits",
                    systemImage: "archivebox",
                    description: Text("Archived habits are hidden from Today and the main Habits list. Their history is kept and they can be restored.")
                )
            } else {
                List(archivedHabits) { habit in
                    NavigationLink {
                        HabitDetailView(
                            habit: habit,
                            mediaStore: mediaStore,
                            thumbnailStore: thumbnailStore
                        )
                    } label: {
                        LabeledContent(habit.name, value: habit.status.localizedName)
                    }
                    .accessibilityIdentifier("archived-habit-\(habit.normalizedName)")
                }
            }
        }
        .navigationTitle("Archived")
        .safeAreaInset(edge: .bottom) {
            Text("Archived habits are hidden from Today and the main Habits list. Their history is kept and they can be restored.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
        }
        .accessibilityIdentifier("archived-habits-view")
    }
}

struct HabitDetailNowPresentation: Equatable {
    let currentProgress: HabitPeriodEvaluation?
    let adherence: Double?
    let currentStreak: Int?
    let bestStreak: Int?
    let streakUnit: String?
    let showsCurrentExpectation: Bool

    init(status: HabitStatus, analytics: HabitAnalyticsSummary) {
        showsCurrentExpectation = status == .active
        if showsCurrentExpectation {
            currentProgress = analytics.current
            adherence = analytics.adherence
            currentStreak = analytics.currentStreak
            bestStreak = analytics.currentStreak == nil ? nil : analytics.bestStreak ?? 0
        } else {
            currentProgress = nil
            adherence = nil
            currentStreak = nil
            bestStreak = (analytics.bestStreak ?? 0) > 0 ? analytics.bestStreak : nil
        }
        streakUnit = analytics.streakUnit
    }
}

struct HabitDetailView: View {
    let habit: Habit
    let mediaStore: MediaStore
    let thumbnailStore: ThumbnailStore

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: [
        SortDescriptor(\HabitLog.occurredAt, order: .reverse),
        SortDescriptor(\HabitLog.createdAt, order: .reverse),
        SortDescriptor(\HabitLog.id, order: .forward)
    ]) private var allLogs: [HabitLog]
    @Query private var allLogDayMetadata: [HabitLogDayMetadata]
    @Query private var configurations: [HabitConfiguration]
    @Query private var planRevisions: [HabitPlanRevision]
    @Query private var lifecycleEvents: [HabitLifecycleEvent]
    @Query private var entries: [Entry]
    @Query private var links: [ObjectLink]
    @Query private var goals: [Goal]
    @State private var isAddingInsight = false
    @State private var isLoggingDetails = false
    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    @State private var isCoolingDown = false
    @State private var recentCheckIn: RecentHabitCheckIn?
    @State private var transientMessage: String?
    @State private var errorMessage: String?

    private var logs: [HabitLog] {
        allLogs.filter { $0.habitID == habit.id }
    }

    private var entriesByID: [UUID: Entry] {
        Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var settings: HabitSettings {
        HabitRuntimeResolver.settings(
            for: habit.id,
            plans: planRevisions,
            legacyConfigurations: configurations
        )
    }

    private var currentPlan: HabitPlan? {
        HabitPlanResolver.currentPlan(
            for: habit.id,
            plans: planRevisions
        )
    }

    private var pendingPlanRevision: HabitPlanRevision? {
        HabitPlanResolver.pendingPlanRevision(
            for: habit.id,
            plans: planRevisions
        )
    }

    private var checkedInToday: Bool {
        todayProgress.isCompletedForOncePerDay
    }

    private var todayProgress: HabitTodayProgress {
        HabitTodayProgress(
            habitID: habit.id,
            logs: logs,
            dayMetadata: allLogDayMetadata,
            settings: settings
        )
    }

    private var analytics: HabitAnalyticsSummary {
        HabitAnalyticsSnapshotBuilder.summary(
            habit: habit,
            logs: logs,
            dayMetadata: allLogDayMetadata,
            plans: planRevisions,
            lifecycleEvents: lifecycleEvents,
            legacyConfigurations: configurations
        )
    }

    private var nowPresentation: HabitDetailNowPresentation {
        HabitDetailNowPresentation(status: habit.status, analytics: analytics)
    }

    private var relatedInsights: [Entry] {
        let entryIDs = Set(links.compactMap { link -> UUID? in
            link.targetTypeRawValue == LinkObjectType.habit.rawValue && link.targetID == habit.id
                && link.sourceTypeRawValue == LinkObjectType.entry.rawValue ? link.sourceID : nil
        })
        return entries.filter { entryIDs.contains($0.id) }
    }

    private var relatedGoals: [Goal] {
        let goalIDs = Set(links.compactMap { link -> UUID? in
            link.sourceTypeRawValue == LinkObjectType.habit.rawValue && link.sourceID == habit.id
                && link.targetTypeRawValue == LinkObjectType.goal.rawValue ? link.targetID : nil
        })
        return goals.filter { goalIDs.contains($0.id) }
    }

    var body: some View {
        List {
            Section {
                if let current = nowPresentation.currentProgress {
                    LabeledContent("Progress", value: progressText(current))
                        .accessibilityIdentifier("habit-detail-current-progress")
                }
                LabeledContent("Status", value: habit.status.localizedName)
                    .accessibilityIdentifier("habit-detail-status")
                if nowPresentation.showsCurrentExpectation {
                    if settings.recordingMode == .multiplePerDay {
                        RepeatableHabitCounter(
                            habitName: habit.name,
                            progress: todayProgress,
                            accessibilityIdentifierPrefix: "habit-detail-counter",
                            decrease: decrementRepeatable,
                            increase: incrementRepeatable
                        )
                    } else {
                        Button {
                            simpleCheckIn()
                        } label: {
                            Label(
                                checkedInToday ? "Completed Today" : "Check In",
                                systemImage: checkedInToday
                                    ? "checkmark.circle.fill"
                                    : "checkmark.circle"
                            )
                        }
                        .disabled(isCoolingDown || checkedInToday)
                        .accessibilityIdentifier("habit-check-in")
                    }

                    Button {
                        isLoggingDetails = true
                    } label: {
                        Label("Log Details", systemImage: "list.bullet.clipboard")
                    }
                    .disabled(isCoolingDown || (settings.recordingMode == .oncePerDay && checkedInToday))
                    .accessibilityIdentifier("habit-log-details")

                    Button {
                        isAddingInsight = true
                    } label: {
                        Label("Check In with Insight", systemImage: "square.and.pencil")
                    }
                    .disabled(isCoolingDown || (settings.recordingMode == .oncePerDay && checkedInToday))
                    .accessibilityIdentifier("habit-check-in-insight")
                }
                if let adherence = nowPresentation.adherence {
                    LabeledContent("Adherence", value: adherence.formatted(.percent.precision(.fractionLength(0))))
                        .accessibilityIdentifier("habit-detail-current-adherence")
                }
                if let currentStreak = nowPresentation.currentStreak,
                   let unit = nowPresentation.streakUnit {
                    LabeledContent("Current Streak", value: streakText(currentStreak, unit: unit))
                        .accessibilityIdentifier("habit-detail-current-streak")
                }
                if let bestStreak = nowPresentation.bestStreak,
                   let unit = nowPresentation.streakUnit {
                    LabeledContent("Best Streak", value: streakText(bestStreak, unit: unit))
                        .accessibilityIdentifier("habit-detail-best-streak")
                }
            } header: {
                Text("Now")
            } footer: {
                if nowPresentation.showsCurrentExpectation {
                    Text("A simple check-in saves only a structured fact. Text and photos are saved in a linked Entry.")
                }
            }
            HabitAnalyticsDashboard(
                summary: analytics,
                habitName: habit.name,
                plans: planRevisions.filter { $0.habitID == habit.id },
                lifecycleEvents: lifecycleEvents.filter { $0.habitID == habit.id },
                insights: relatedInsights,
                goals: relatedGoals,
                mediaStore: mediaStore,
                thumbnailStore: thumbnailStore
            )
            Section("Recent Activity") {
                if logs.isEmpty {
                    Text("No check-ins yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(logs.prefix(5)) { log in
                        HabitActivityRow(
                            log: log,
                            entry: log.linkedEntryID.flatMap { entriesByID[$0] },
                            mediaStore: mediaStore,
                            thumbnailStore: thumbnailStore
                        )
                    }
                    NavigationLink("View All Activity") {
                        HabitHistoryView(
                            habitName: habit.name,
                            logs: logs,
                            entriesByID: entriesByID,
                            mediaStore: mediaStore,
                            thumbnailStore: thumbnailStore
                        )
                    }
                }
            }
        }
        .navigationTitle(habit.name)
        .toolbar {
            Button("Edit") {
                isEditing = true
            }
            .accessibilityIdentifier("habit-edit")
            Menu {
                lifecycleActions
                Divider()
                Button("Delete Permanently", systemImage: "trash", role: .destructive) {
                    isConfirmingDelete = true
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityIdentifier("habit-actions")
        }
        .sheet(isPresented: $isLoggingDetails) {
            DetailedHabitCheckInView { draft in
                let log = try HabitCheckInService(
                    context: modelContext,
                    mediaStore: mediaStore
                ).checkIn(habit, draft: draft)
                registerSuccessfulCheckIn(log)
            }
        }
        .sheet(isPresented: $isAddingInsight) {
            QuickCaptureView(
                mediaStore: mediaStore,
                navigationTitle: String(localized: "Habit Insight"),
                saveDraft: { draft in
                    let result = try HabitCheckInService(
                        context: modelContext,
                        mediaStore: mediaStore
                    ).checkInWithInsight(habit, entryDraft: draft)
                    registerSuccessfulCheckIn(result.log)
                    return result.entry
                },
                didSave: { _ in isAddingInsight = false }
            )
        }
        .sheet(isPresented: $isEditing) {
            HabitEditorView(
                habit: habit,
                settings: settings,
                plan: pendingPlanRevision?.plan ?? currentPlan,
                pendingEffectiveDay: pendingPlanRevision.flatMap {
                    HabitLocalDay($0.effectiveLocalDay)
                },
                didSave: { isEditing = false }
            )
        }
        .safeAreaInset(edge: .bottom) {
            if settings.recordingMode == .oncePerDay, let recentCheckIn {
                HabitCheckInUndoBar {
                    undo(recentCheckIn)
                }
            } else if let transientMessage {
                Text(transientMessage)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.regularMaterial)
            }
        }
        .alert("Delete this Habit permanently?", isPresented: $isConfirmingDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { permanentlyDelete() }
        } message: {
            Text("Its structured check-ins will be deleted. Linked Entries will remain.")
        }
        .alert("Could Not Update Habit", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? String(localized: "Please try again."))
        }
    }

    private func progressText(_ evaluation: HabitPeriodEvaluation) -> String {
        if evaluation.outcome == .notEvaluated(.notScheduled) {
            return evaluation.actual > 0
                ? String.localizedStringWithFormat(
                    String(localized: "Rest day · %lld recorded"), evaluation.actual
                )
                : String(localized: "Rest day")
        }
        guard let target = evaluation.target else {
            return evaluation.actual == 1
                ? String(localized: "1 recorded")
                : String.localizedStringWithFormat(
                    String(localized: "%lld recorded"), evaluation.actual
                )
        }
        let scope: String = switch evaluation.period {
        case .day: String(localized: "today")
        case .week: String(localized: "this week")
        case .month: String(localized: "this month")
        case .trackingOnly: ""
        }
        return String.localizedStringWithFormat(
            String(localized: "%lld/%lld %@"), evaluation.actual, target, scope
        )
    }

    private func streakText(_ count: Int, unit: String) -> String {
        let localizedUnit = switch unit {
        case "days": count == 1 ? String(localized: "day") : String(localized: "days")
        case "weeks": count == 1 ? String(localized: "week") : String(localized: "weeks")
        case "months": count == 1 ? String(localized: "month") : String(localized: "months")
        default: unit
        }
        return String.localizedStringWithFormat(
            String(localized: "%lld %@"), count, localizedUnit
        )
    }

    @ViewBuilder
    private var lifecycleActions: some View {
        switch habit.status {
        case .active:
            Button("Pause", systemImage: "pause") { transition(to: .paused) }
            Button("Complete", systemImage: "checkmark") { transition(to: .completed) }
            Button("Archive", systemImage: "archivebox") { transition(to: .archived) }
        case .paused:
            Button("Resume", systemImage: "play") { transition(to: .active) }
            Button("Complete", systemImage: "checkmark") { transition(to: .completed) }
            Button("Archive", systemImage: "archivebox") { transition(to: .archived) }
        case .completed:
            Button("Restart", systemImage: "arrow.clockwise") { transition(to: .active) }
            Button("Archive", systemImage: "archivebox") { transition(to: .archived) }
        case .archived:
            Button("Restore", systemImage: "arrow.uturn.backward") { transition(to: .active) }
        }
    }

    private func simpleCheckIn() {
        do {
            let log = try HabitCheckInService(
                context: modelContext,
                mediaStore: mediaStore
            ).checkIn(habit)
            registerSuccessfulCheckIn(log)
        } catch HabitCheckInError.alreadyCheckedInToday {
            showTransientMessage(String(localized: "This Habit is already completed today."))
        } catch HabitCheckInError.recentlyCheckedIn {
            showTransientMessage(String(localized: "Just checked in. Try again in a moment."))
        } catch {
            errorMessage = String(localized: "The check-in was not saved.")
        }
    }

    private func incrementRepeatable() {
        do {
            _ = try HabitCheckInService(
                context: modelContext,
                mediaStore: mediaStore
            ).incrementCount(habit)
            recentCheckIn = nil
            isCoolingDown = false
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            errorMessage = String(localized: "The check-in was not saved.")
        }
    }

    private func decrementRepeatable() {
        do {
            _ = try HabitCheckInService(
                context: modelContext,
                mediaStore: mediaStore
            ).removeLatestStructuredCheckIn(habitID: habit.id)
            recentCheckIn = nil
            isCoolingDown = false
        } catch {
            errorMessage = String(localized: "The latest check-in could not be undone.")
        }
    }

    private func registerSuccessfulCheckIn(_ log: HabitLog) {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        transientMessage = nil
        guard settings.recordingMode == .oncePerDay else {
            recentCheckIn = nil
            isCoolingDown = false
            return
        }
        recentCheckIn = RecentHabitCheckIn(habitID: habit.id, logID: log.id)
        isCoolingDown = true
        let logID = log.id
        Task {
            try? await Task.sleep(for: .seconds(HabitCheckInPolicy.duplicatePreventionInterval))
            isCoolingDown = false
            try? await Task.sleep(for: .seconds(
                HabitCheckInPolicy.undoPresentationInterval
                    - HabitCheckInPolicy.duplicatePreventionInterval
            ))
            if recentCheckIn?.logID == logID {
                recentCheckIn = nil
            }
        }
    }

    private func undo(_ checkIn: RecentHabitCheckIn) {
        do {
            try HabitCheckInService(
                context: modelContext,
                mediaStore: mediaStore
            ).undoLatestCheckIn(habitID: checkIn.habitID, logID: checkIn.logID)
            recentCheckIn = nil
            isCoolingDown = false
        } catch {
            errorMessage = String(localized: "The latest check-in could not be undone.")
        }
    }

    private func showTransientMessage(_ message: String) {
        transientMessage = message
        Task {
            try? await Task.sleep(for: .seconds(HabitCheckInPolicy.duplicatePreventionInterval))
            if transientMessage == message {
                transientMessage = nil
            }
        }
    }

    private func transition(to status: HabitStatus) {
        do {
            try HabitService(context: modelContext).transition(habit, to: status)
        } catch {
            errorMessage = String(localized: "The Habit status was not changed.")
        }
    }

    private func permanentlyDelete() {
        do {
            try HabitService(context: modelContext).permanentlyDelete(habit)
            dismiss()
        } catch {
            errorMessage = String(localized: "The Habit was not deleted. Its check-ins and links are unchanged.")
        }
    }
}

private struct HabitActivityRow: View {
    let log: HabitLog
    let entry: Entry?
    let mediaStore: MediaStore
    let thumbnailStore: ThumbnailStore

    var body: some View {
        if let entry {
            NavigationLink {
                EntryDetailView(
                    entry: entry,
                    mediaStore: mediaStore,
                    thumbnailStore: thumbnailStore
                )
            } label: {
                HabitLogRow(log: log, hasInsight: true)
            }
        } else {
            HabitLogRow(log: log, hasInsight: false)
        }
    }
}

private struct HabitHistoryView: View {
    let habitName: String
    let logs: [HabitLog]
    let entriesByID: [UUID: Entry]
    let mediaStore: MediaStore
    let thumbnailStore: ThumbnailStore

    var body: some View {
        List(logs) { log in
            HabitActivityRow(
                log: log,
                entry: log.linkedEntryID.flatMap { entriesByID[$0] },
                mediaStore: mediaStore,
                thumbnailStore: thumbnailStore
            )
        }
        .navigationTitle(String.localizedStringWithFormat(
            String(localized: "%@ Activity"), habitName
        ))
    }
}

private struct HabitEditorView: View {
    let habit: Habit?
    let initialPlan: HabitPlan
    let pendingEffectiveDay: HabitLocalDay?
    let didSave: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var syncBaseline: SyncEditorBaseline?
    @State private var name: String
    @State private var recordingMode: HabitRecordingMode
    @State private var dailyTarget = ""
    @State private var goalChoice: HabitGoalChoice
    @State private var selectedWeekdays: Set<Int> = [2, 3, 4, 5, 6]
    @State private var errorMessage: String?

    init(
        habit: Habit?,
        settings: HabitSettings,
        plan: HabitPlan?,
        pendingEffectiveDay: HabitLocalDay?,
        didSave: @escaping () -> Void
    ) {
        self.habit = habit
        self.didSave = didSave
        _syncBaseline = State(initialValue: habit.map { .capture($0, key: .init(kind: .habit, id: $0.id)) })
        _name = State(initialValue: habit?.name ?? "")
        let initialPlan = plan ?? HabitPlan.legacy(
            mode: settings.recordingMode,
            target: settings.dailyTargetCount
        )
        self.initialPlan = initialPlan
        self.pendingEffectiveDay = pendingEffectiveDay
        let initialChoice = HabitGoalChoice(plan: initialPlan)
        let initialMode = initialPlan.recordingMode
        _recordingMode = State(initialValue: initialMode)
        _dailyTarget = State(initialValue: initialChoice.requiresTarget(for: initialMode)
            ? String(initialPlan.targetCount ?? 1)
            : "")
        _goalChoice = State(initialValue: initialChoice)
        _selectedWeekdays = State(initialValue: initialPlan.weekdays.isEmpty
            ? [2, 3, 4, 5, 6]
            : initialPlan.weekdays)
    }

    @FocusState private var targetFocused: Bool
    private struct Input: Equatable {
        var name: String
        var mode: HabitRecordingMode
        var target: String
        var goal: HabitGoalChoice
        var days: Set<Int>
    }
    private var input: Input { Input(name: name, mode: recordingMode, target: dailyTarget, goal: goalChoice, days: selectedWeekdays) }
    @State private var originalInput: Input?
    @State private var confirmsDiscard = false
    private var hasEdits: Bool { originalInput.map { $0 != input } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Habit name", text: $name)
                        .accessibilityIdentifier("habit-editor-name")
                } header: {
                    Text("Habit Name")
                } footer: {
                    Text("Use a specific, actionable name, such as Drink 200 ml of water, Read for 20 minutes, or Sleep before 11 PM. You can change the name later without losing check-ins.")
                }

                Section {
                    Picker("Recording Mode", selection: $recordingMode) {
                        ForEach(HabitRecordingMode.allCases, id: \.self) { mode in
                            Text(mode.localizedName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("habit-recording-mode")

                    if needsTarget {
                        TextField(targetFieldLabel, text: $dailyTarget)
                            .keyboardType(.numberPad)
                            .focused($targetFocused)
                            .accessibilityIdentifier("habit-daily-target")
                            .accessibilityLabel(targetFieldLabel)
                    }
                    Picker("Goal", selection: $goalChoice) {
                        ForEach(HabitGoalChoice.allCases, id: \.self) { choice in
                            Text(choice.title).tag(choice)
                        }
                    }
                    .accessibilityIdentifier("habit-goal")

                    if goalChoice == .selectedDays {
                        ForEach(1...7, id: \.self) { weekday in
                            Toggle(weekdayName(weekday), isOn: Binding(
                                get: { selectedWeekdays.contains(weekday) },
                                set: { enabled in
                                    if enabled { selectedWeekdays.insert(weekday) }
                                    else { selectedWeekdays.remove(weekday) }
                                }
                            ))
                        }
                    }
                } header: {
                    Text("Check-In Frequency")
                } footer: {
                    Text(goalChoice == .noGoal
                        ? String(localized: "Tracking Only records activity without a target or missed days.")
                        : (recordingMode == .oncePerDay
                        ? String(localized: "Choose this when completing the Habit once is enough for the day.")
                        : String(localized: "Choose this for Habits you may record several times each day. Set a target you can exceed.")))
                }

                if habit != nil {
                    Section {
                        Text("Changing the name does not affect history. If the Habit itself has changed, consider archiving it and creating a new one.")
                            .foregroundStyle(.secondary)
                        if let pendingEffectiveDay {
                            LabeledContent(
                                "Pending Plan",
                                value: String.localizedStringWithFormat(
                                    String(localized: "Starts %@"),
                                    pendingEffectiveDay.description
                                )
                            )
                        }
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(
                habit == nil
                    ? String(localized: "New Habit")
                    : String(localized: "Edit Habit")
            )
            .onChange(of: recordingMode) { _, mode in
                if mode == .multiplePerDay,
                   dailyTarget.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    dailyTarget = "2"
                }
            }
            .onChange(of: goalChoice) { _, _ in
                if needsTarget,
                   dailyTarget.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    dailyTarget = recordingMode == .multiplePerDay ? "2" : "1"
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasEdits { confirmsDiscard = true } else { dismiss() } }
                }
                ToolbarItemGroup(placement: .confirmationAction) {
                    if targetFocused {
                        Button { targetFocused = false } label: {
                            Image(systemName: "keyboard.chevron.compact.down")
                        }.accessibilityLabel("Done")
                    }
                    Button("Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("habit-editor-save")
                }
            }
        }
        .onAppear { if originalInput == nil { originalInput = input } }
        .interactiveDismissDisabled(hasEdits)
        .alert("Discard unsaved changes?", isPresented: $confirmsDiscard) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
    }

    private func save() {
        let target: Int?
        let trimmedTarget = dailyTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        if needsTarget {
            guard let value = Int(trimmedTarget.folding(options: .widthInsensitive, locale: .current)), value > 0 else {
                targetFocused = true
                errorMessage = String(localized: "Daily target must be a positive whole number.")
                return
            }
            if let maximum = maximumOncePerDayTarget, value > maximum {
                targetFocused = true
                errorMessage = String.localizedStringWithFormat(
                    String(localized: "Target must be between 1 and %lld."),
                    maximum
                )
                return
            }
            target = value
        } else {
            target = nil
        }

        do {
            try syncBaseline?.validate(modelContext.container)
            let service = HabitService(context: modelContext)
            let plan = makePlan(target: target)
            if let habit {
                try service.update(
                    habit,
                    name: name,
                    planChange: plan == initialPlan ? nil : plan
                )
            } else {
                _ = try service.create(name: name, plan: plan)
            }
            didSave()
            dismiss()
        } catch let conflict as SyncEditorConflict {
            errorMessage = conflict.localizedDescription
        } catch HabitValidationError.emptyName {
            errorMessage = String(localized: "Habit name cannot be empty.")
        } catch HabitValidationError.invalidDailyTarget {
            errorMessage = String(localized: "Daily target must be a positive whole number.")
        } catch HabitValidationError.invalidPlan {
            errorMessage = String(localized: "The Habit plan is invalid.")
        } catch {
            errorMessage = String(localized: "The Habit was not saved.")
        }
    }

    private func makePlan(target: Int?) -> HabitPlan {
        switch goalChoice {
        case .noGoal: .trackingOnly(recordingMode: recordingMode)
        case .everyDay: HabitPlan(recordingMode: recordingMode, period: .day, goal: .everyDay, targetCount: recordingMode == .oncePerDay ? 1 : target, weekdays: [])
        case .selectedDays: HabitPlan(recordingMode: recordingMode, period: .day, goal: .selectedWeekdays, targetCount: recordingMode == .oncePerDay ? 1 : target, weekdays: selectedWeekdays)
        case .perWeek: HabitPlan(recordingMode: recordingMode, period: .week, goal: .count, targetCount: target ?? 1, weekdays: [])
        case .perMonth: HabitPlan(recordingMode: recordingMode, period: .month, goal: .count, targetCount: target ?? 1, weekdays: [])
        }
    }

    private var needsTarget: Bool {
        goalChoice.requiresTarget(for: recordingMode)
    }

    private var targetFieldLabel: String {
        switch goalChoice {
        case .everyDay, .selectedDays: String(localized: "Daily Target")
        case .perWeek: String(localized: "Weekly Target")
        case .perMonth: String(localized: "Monthly Target")
        case .noGoal: String(localized: "Target")
        }
    }

    private var maximumOncePerDayTarget: Int? {
        guard recordingMode == .oncePerDay else { return nil }
        return switch goalChoice {
        case .perWeek: 7
        case .perMonth: 28
        case .noGoal, .everyDay, .selectedDays: nil
        }
    }

    private func weekdayName(_ weekday: Int) -> String {
        let calendar = Calendar.current
        return calendar.weekdaySymbols[weekday - 1]
    }
}

private enum HabitGoalChoice: String, CaseIterable {
    case noGoal, everyDay, selectedDays, perWeek, perMonth
    var title: String {
        switch self {
        case .noGoal: String(localized: "No Goal")
        case .everyDay: String(localized: "Every Day")
        case .selectedDays: String(localized: "Selected Days")
        case .perWeek: String(localized: "Times per Week")
        case .perMonth: String(localized: "Times per Month")
        }
    }

    init(plan: HabitPlan) {
        switch plan.period {
        case .trackingOnly: self = .noGoal
        case .week: self = .perWeek
        case .month: self = .perMonth
        case .day: self = plan.goal == .selectedWeekdays ? .selectedDays : .everyDay
        }
    }

    func requiresTarget(for recordingMode: HabitRecordingMode) -> Bool {
        switch self {
        case .noGoal:
            false
        case .everyDay, .selectedDays:
            recordingMode == .multiplePerDay
        case .perWeek, .perMonth:
            true
        }
    }
}

struct RecentHabitCheckIn: Equatable {
    let habitID: UUID
    let logID: UUID
}

private struct HabitAnalyticsDashboard: View {
    let summary: HabitAnalyticsSummary
    let habitName: String
    let plans: [HabitPlanRevision]
    let lifecycleEvents: [HabitLifecycleEvent]
    let insights: [Entry]
    let goals: [Goal]
    let mediaStore: MediaStore
    let thumbnailStore: ThumbnailStore

    var body: some View {
        if let current = summary.current {
            Section("Progress") {
                if current.period == .day {
                    HabitMonthCalendar(
                        summary: summary,
                        asOf: HabitLocalDay(date: Date())
                    )
                } else {
                    PeriodActivityGrid(evaluation: current, activity: summary.activityByDay)
                }
                if let consistency = summary.consistency {
                    LabeledContent("Consistency", value: consistency.formatted(.percent.precision(.fractionLength(0))))
                }
            }
            Section("Year Activity") {
                let total = summary.activityByDay.values.reduce(0, +)
                LabeledContent("Completed check-ins", value: "\(total)")
                ActivityHeatmap(activity: summary.activityByDay)
                    .accessibilityLabel(String.localizedStringWithFormat(
                        String(localized: "Year activity for %@"), habitName
                    ))
            }
            Section("Trend") {
                let recent = summary.evaluations.suffix(6)
                ForEach(recent) { evaluation in
                    LabeledContent(evaluation.start.description, value: progressText(evaluation))
                }
            }
            Section("Weekday Pattern") {
                let pattern = HabitWeekdayPatternBuilder.make(
                    period: current.period,
                    evaluations: summary.evaluations,
                    activityByDay: summary.activityByDay
                )
                Text(pattern.metric == .scheduledDaySuccessRate
                    ? String(localized: "Success rate on scheduled days")
                    : String(localized: "Activity distribution by weekday"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                WeekdayPatternView(pattern: pattern)
            }
            Section("Journey") {
                let items = HabitJourneyBuilder.items(
                    plans: plans,
                    lifecycleEvents: lifecycleEvents
                )
                if items.isEmpty {
                    Text("No changes yet.").foregroundStyle(.secondary)
                } else {
                    ForEach(items) { item in
                        switch item.kind {
                        case .plan(let plan):
                            LabeledContent(item.day.description, value: planDescription(plan))
                        case .lifecycle(let kind):
                            LabeledContent(item.day.description, value: lifecycleDescription(kind))
                        }
                    }
                }
            }
            if !insights.isEmpty || !goals.isEmpty {
                Section("Context") {
                    ForEach(insights) { entry in
                        NavigationLink {
                            EntryDetailView(entry: entry, mediaStore: mediaStore, thumbnailStore: thumbnailStore)
                        } label: {
                            Label(
                                entry.title ?? entry.body ?? String(localized: "Insight"),
                                systemImage: "doc.text"
                            )
                        }
                    }
                    ForEach(goals) { goal in
                        NavigationLink {
                            GoalDetailView(goal: goal, mediaStore: mediaStore, thumbnailStore: thumbnailStore)
                        } label: {
                            Label(goal.title, systemImage: "target")
                        }
                    }
                }
            }
            if summary.hasIncompleteHistoricalCoverage {
                Section {
                    Text("Earlier activity remains visible. Strict adherence begins with trusted plan coverage.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func planDescription(_ plan: HabitPlan) -> String {
        if plan.isTrackingOnly { return String(localized: "Tracking Only") }
        switch plan.period {
        case .day:
            return plan.goal == .selectedWeekdays
                ? String(localized: "Selected Days")
                : String.localizedStringWithFormat(
                    String(localized: "Daily %lld"), plan.targetCount ?? 1
                )
        case .week:
            return String.localizedStringWithFormat(
                String(localized: "%lld per week"), plan.targetCount ?? 0
            )
        case .month:
            return String.localizedStringWithFormat(
                String(localized: "%lld per month"), plan.targetCount ?? 0
            )
        case .trackingOnly:
            return String(localized: "Tracking Only")
        }
    }

    private func progressText(_ evaluation: HabitPeriodEvaluation) -> String {
        guard let target = evaluation.target else {
            return evaluation.actual == 1
                ? String(localized: "1 recorded")
                : String.localizedStringWithFormat(
                    String(localized: "%lld recorded"), evaluation.actual
                )
        }
        return "\(evaluation.actual)/\(target)"
    }

    private func lifecycleDescription(_ kind: HabitLifecycleEventKind) -> String {
        switch kind {
        case .migrationBaseline: return String(localized: "Migration Baseline")
        case .created: return String(localized: "Created")
        case .paused: return String(localized: "Paused")
        case .resumed: return String(localized: "Resumed")
        case .completed: return String(localized: "Completed")
        case .archived: return String(localized: "Archived")
        case .restarted: return String(localized: "Restarted")
        case .restored: return String(localized: "Restored")
        }
    }
}

private struct HabitMonthCalendar: View {
    @Environment(\.locale) private var locale
    let summary: HabitAnalyticsSummary
    let asOf: HabitLocalDay

    private var cells: [HabitCalendarDayCell] {
        HabitMonthCalendarBuilder.cells(
            containing: asOf,
            evaluations: summary.evaluations,
            activityByDay: summary.activityByDay
        )
    }

    private var leadingPlaceholders: Int {
        guard let first = cells.first?.day else { return 0 }
        return HabitMonthCalendarPresentation.leadingPlaceholderCount(firstDay: first)
    }

    var body: some View {
        let calendar = HabitDisplayCalendar.calendar(locale: locale)
        let weekdaySymbols = HabitMonthCalendarPresentation.veryShortWeekdaySymbols(
            calendar: calendar
        )
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(weekdaySymbols.indices, id: \.self) { index in
                    Text(weekdaySymbols[index])
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7),
                spacing: 6
            ) {
                ForEach(0..<leadingPlaceholders, id: \.self) { _ in
                    Color.clear.frame(height: 28)
                }
                ForEach(cells) { cell in
                    VStack(spacing: 2) {
                        Text("\(cell.day.day)")
                        ZStack {
                            Circle()
                                .fill(color(for: cell.state))
                                .frame(width: 9, height: 9)
                            if cell.activityCount > 0 && cell.state != .achieved {
                                Circle()
                                    .stroke(Color.primary, lineWidth: 1.5)
                                    .frame(width: 13, height: 13)
                            }
                        }
                    }
                    .font(.caption2)
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(accessibilityLabel(for: cell))
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Month calendar"))
    }

    private func color(for state: HabitCalendarDayState) -> Color {
        switch state {
        case .achieved: .green
        case .missed: .red
        case .open: .accentColor
        case .rest: .secondary.opacity(0.2)
        case .neutral: .orange.opacity(0.35)
        case .beforeCoverage: .secondary.opacity(0.35)
        case .future: .secondary.opacity(0.1)
        }
    }

    private func accessibilityLabel(for cell: HabitCalendarDayCell) -> String {
        let state: String = switch cell.state {
        case .achieved: String(localized: "achieved")
        case .missed: String(localized: "missed")
        case .open: String(localized: "open")
        case .rest: String(localized: "rest day")
        case .neutral: String(localized: "neutral")
        case .beforeCoverage: String(localized: "before trusted coverage")
        case .future: String(localized: "future")
        }
        let format = cell.activityCount == 1
            ? String(localized: "%@, %@, %lld activity")
            : String(localized: "%@, %@, %lld activities")
        return String.localizedStringWithFormat(
            format, cell.day.description, state, cell.activityCount
        )
    }
}

private struct WeekdayPatternView: View {
    @Environment(\.locale) private var locale
    let pattern: HabitWeekdayPattern

    var body: some View {
        let calendar = HabitDisplayCalendar.calendar(locale: locale)
        HStack(spacing: 8) {
            ForEach(pattern.buckets) { bucket in
                VStack(spacing: 2) {
                    Text(calendar.veryShortWeekdaySymbols[bucket.weekday - 1])
                    Text(valueText(bucket)).monospacedDigit()
                }
                .font(.caption)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel(bucket, calendar: calendar))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(pattern.metric == .scheduledDaySuccessRate
            ? String(localized: "Weekday scheduled success rate")
            : String(localized: "Weekday activity distribution"))
    }

    private func valueText(_ bucket: HabitWeekdayPatternBucket) -> String {
        switch pattern.metric {
        case .scheduledDaySuccessRate:
            return bucket.successRate?.formatted(.percent.precision(.fractionLength(0))) ?? "—"
        case .activityDistribution:
            return "\(bucket.activityCount)"
        }
    }

    private func accessibilityLabel(_ bucket: HabitWeekdayPatternBucket, calendar: Calendar) -> String {
        let weekday = calendar.weekdaySymbols[bucket.weekday - 1]
        switch pattern.metric {
        case .scheduledDaySuccessRate:
            guard let rate = bucket.successRate else {
                return String.localizedStringWithFormat(
                    String(localized: "%@, no eligible days"), weekday
                )
            }
            let format = bucket.eligibleCount == 1
                ? String(localized: "%@, %@, %lld of %lld eligible day")
                : String(localized: "%@, %@, %lld of %lld eligible days")
            return String.localizedStringWithFormat(
                format,
                weekday,
                rate.formatted(.percent.precision(.fractionLength(0))),
                bucket.achievedCount,
                bucket.eligibleCount
            )
        case .activityDistribution:
            let format = bucket.activityCount == 1
                ? String(localized: "%@, %lld activity")
                : String(localized: "%@, %lld activities")
            return String.localizedStringWithFormat(format, weekday, bucket.activityCount)
        }
    }
}

private struct ActivityHeatmap: View {
    let activity: [HabitLocalDay: Int]

    private var days: [HabitLocalDay] {
        let end = HabitLocalDay(date: Date())
        return (-364...0).compactMap { end.adding(days: $0) }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHGrid(
                rows: Array(repeating: GridItem(.fixed(10), spacing: 3), count: 7),
                spacing: 3
            ) {
                ForEach(days) { day in
                    RoundedRectangle(cornerRadius: 2)
                        .fill((activity[day, default: 0] > 0 ? Color.accentColor : Color.secondary.opacity(0.15)))
                        .frame(width: 10, height: 10)
                        .accessibilityLabel(activityLabel(day))
                }
            }
        }
        .frame(height: 88)
    }

    private func activityLabel(_ day: HabitLocalDay) -> String {
        String.localizedStringWithFormat(
            String(localized: "%@: %lld"), day.description, activity[day, default: 0]
        )
    }
}

struct PeriodActivityGrid: View {
    @Environment(\.locale) private var locale
    let evaluation: HabitPeriodEvaluation
    let activity: [HabitLocalDay: Int]

    private var days: [HabitLocalDay] {
        var result: [HabitLocalDay] = []
        var day: HabitLocalDay? = evaluation.start
        while let current = day, current <= evaluation.end {
            result.append(current)
            day = current.adding(days: 1)
        }
        return result
    }

    var body: some View {
        if evaluation.period == .trackingOnly {
            Text("Activity is recorded without a goal.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: evaluation.period == .month ? 7 : days.count),
                spacing: 4
            ) {
                ForEach(days) { day in
                    VStack(spacing: 2) {
                        Text(dayLabel(day))
                        Circle()
                            .fill(activity[day, default: 0] > 0 ? Color.accentColor : Color.secondary.opacity(0.15))
                            .frame(width: 8, height: 8)
                    }
                    .font(.caption2)
                    .accessibilityLabel(activityLabel(day))
                }
            }
            .accessibilityLabel(String(localized: "Current period activity"))
        }
    }

    private func activityLabel(_ day: HabitLocalDay) -> String {
        String.localizedStringWithFormat(
            String(localized: "%@: %lld"), day.description, activity[day, default: 0]
        )
    }

    private func dayLabel(_ day: HabitLocalDay) -> String {
        switch evaluation.period {
        case .day: return String(localized: "Today")
        case .week:
            guard let date = day.date() else { return day.description }
            return HabitDisplayCalendar.calendar(locale: locale).veryShortWeekdaySymbols[
                WeeklyReviewCalendarPolicy.calendar().component(.weekday, from: date) - 1
            ]
        case .month: return "\(day.day)"
        case .trackingOnly: return ""
        }
    }
}

struct HabitCheckInUndoBar: View {
    let undo: () -> Void

    var body: some View {
        HStack {
            Label("Checked in", systemImage: "checkmark.circle.fill")
            Spacer()
            Button("Undo", action: undo)
                .accessibilityIdentifier("habit-check-in-undo")
        }
        .padding()
        .background(.regularMaterial)
        .accessibilityElement(children: .contain)
    }
}

extension HabitRecordingMode {
    var localizedName: String {
        switch self {
        case .oncePerDay:
            String(localized: "Once per day")
        case .multiplePerDay:
            String(localized: "Multiple times per day")
        }
    }
}

extension HabitStatus {
    var localizedName: String {
        switch self {
        case .active: String(localized: "Active")
        case .paused: String(localized: "Paused")
        case .completed: String(localized: "Completed")
        case .archived: String(localized: "Archived")
        }
    }
}

private struct HabitLogRow: View {
    let log: HabitLog
    let hasInsight: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(
                    log.isCompleted
                        ? String(localized: "Completed")
                        : String(localized: "Not Completed"),
                    systemImage: log.isCompleted ? "checkmark.circle.fill" : "circle"
                )
                Spacer()
                Text(log.occurredAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let quantity = log.quantity {
                Text("\(quantity.formatted())\(log.unit.map { " \($0)" } ?? "")")
                    .font(.subheadline)
            }
            if let result = log.result {
                Text(result)
                    .font(.subheadline)
            }
            if hasInsight {
                Label("Linked Entry", systemImage: "doc.text")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct DetailedHabitCheckInView: View {
    let save: (HabitLogDraft) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var occurredAt = Date()
    @State private var isCompleted = true
    @State private var quantity = ""
    @State private var unit = ""
    @State private var result = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Fact") {
                    Toggle("Completed", isOn: $isCompleted)
                    DatePicker("Occurred", selection: $occurredAt)
                    TextField("Quantity (optional)", text: $quantity)
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("habit-log-quantity")
                    TextField("Unit (optional)", text: $unit)
                    TextField("Simple result (optional)", text: $result)
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Habit Check-In")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { saveCheckIn() }
                        .accessibilityIdentifier("habit-log-save")
                }
            }
        }
    }

    private func saveCheckIn() {
        let parsedQuantity:Double?
        do {parsedQuantity=try HabitQuantityRules.parse(quantity)}
        catch {errorMessage=String(localized:"Quantity must be a finite number.");return}

        do {
            try save(HabitLogDraft(
                occurredAt: occurredAt,
                isCompleted: isCompleted,
                quantity: parsedQuantity,
                unit: unit,
                result: result
            ))
            dismiss()
        } catch {
            errorMessage = String(localized: "The check-in was not saved.")
        }
    }
}

#if DEBUG
/// Test-only observations at the actual database read, not notification counts.
@MainActor enum GrowthCountReadProbe {
    static var reads:[(Int,Int)]=[]
    static var last:GrowthEntryCounts?
    static var didRead:(() -> Void)?
}
#endif

/// Display symbols only; Gregorian dates and Monday-first business periods remain policy-owned.
enum HabitDisplayCalendar {
    static func calendar(locale: Locale, timeZone: TimeZone = .current) -> Calendar {
        var calendar = WeeklyReviewCalendarPolicy.calendar(timeZone: timeZone)
        calendar.locale = locale
        return calendar
    }
}

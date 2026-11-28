import SwiftUI
import SwiftData

struct GlobalSearchView: View {
    let mediaStore: MediaStore
    let thumbnailStore: ThumbnailStore

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var query = ""
    @State private var results = LocalSearchResults()
    @State private var session = LocalSearchSession()
    @State private var revision = 0
    @State private var displayedQuery: String?
    private struct Request: Equatable {
        let query: String
        let revision: Int
    }
    private var request: Request { Request(query: query, revision: revision) }
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack { content }
                .navigationTitle("Search")
                .searchable(text: $query, prompt: "Search by keyword")
                .onAppear { revision += 1 }
                .task(id: revision) {
                    // Warm the index while the user opens the keyboard. A real query retries any failure.
                    try? await session.prepare(container: modelContext.container, revision: revision)
                }
                .task(id: request) { await search(request) }
                .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: RunLoop.main)) { notification in
                    if (notification.object as? ModelContext)?.container === modelContext.container { revision += 1 }
                }
                .onReceive(NotificationCenter.default.publisher(for: .importantDaysChanged)) { notification in
                    if notification.object as? ModelContainer === modelContext.container { revision += 1 }
                }
                .onReceive(NotificationCenter.default.publisher(for: .todoTasksChanged)) { notification in
                    if notification.object as? ModelContainer === modelContext.container { revision += 1 }
                }
                .onReceive(NotificationCenter.default.publisher(for: .externalCaptureCommitted)
                    .receive(on: RunLoop.main)) { notification in
                    if notification.object as? URL == mediaStore.rootURL { revision += 1 }
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .alert("Search Unavailable", isPresented: searchErrorIsPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? String(localized: "Please try again."))
        }
    }

    @ViewBuilder
    private var content: some View {
        if TextSearchNormalizer.normalize(query).isEmpty {
            ContentUnavailableView(
                "Search Your Library",
                systemImage: "magnifyingglass",
                description: Text("Find entries, follow-ups, reviews, todos, tags, habits, goals, flags and important days on this device.")
            )
        } else if displayedQuery != query {
            ProgressView().accessibilityLabel("Search")
        } else if results.entries.isEmpty && results.tags.isEmpty
            && results.habits.isEmpty && results.goals.isEmpty
            && results.weeklyReviews.isEmpty && results.todos.isEmpty && results.importantDays.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            SearchResultsList(
                results: results,
                mediaStore: mediaStore,
                thumbnailStore: thumbnailStore
            )
        }
    }

    @MainActor private func search(_ input: Request) async {
        guard !TextSearchNormalizer.normalize(input.query).isEmpty else {
            results = LocalSearchResults()
            displayedQuery = nil
            errorMessage = nil
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(80))
            let hits = try await session.search(input.query, container: modelContext.container, revision: input.revision)
            try Task.checkCancellation()
            guard input == request else { return }
            results = try hits.resolve(in: modelContext)
            displayedQuery = input.query
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, input == request else { return }
            results = LocalSearchResults()
            displayedQuery = input.query
            errorMessage = String(localized: "Your local data could not be searched.")
        }
    }

    private var searchErrorIsPresented: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }
}

private struct SearchResultsList: View {
    let results: LocalSearchResults
    let mediaStore: MediaStore
    let thumbnailStore: ThumbnailStore

    var body: some View {
        List {
            if !results.importantDays.isEmpty {
                Section("Important Days") {
                    ForEach(results.importantDays) { day in
                        NavigationLink { ImportantDayDetailView(dayID: day.id, mediaStore: mediaStore, thumbnailStore: thumbnailStore) } label: { ImportantDayRow(day: day) }
                    }
                }
            }
            if !results.todos.isEmpty {
                Section("Todos") {
                    ForEach(results.todos) { task in
                        NavigationLink { TodoDetailView(taskID: task.id, mediaStore: mediaStore, thumbnailStore: thumbnailStore) } label: { TodoTaskRow(task: task) }
                    }
                }
            }

            if !results.entries.isEmpty {
                Section("Entries") {
                    ForEach(results.entries) { entry in
                        NavigationLink {
                            EntryDetailView(
                                entry: entry,
                                mediaStore: mediaStore,
                                thumbnailStore: thumbnailStore,
                                focusFollowUpID: results.followUpMatches[entry.id]?.id
                            )
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                TimelineRow(entry: entry, thumbnailStore: thumbnailStore)
                                if let thought = results.followUpMatches[entry.id] {
                                    Label("Matched Follow-up", systemImage: "text.bubble")
                                        .font(.caption).foregroundStyle(.secondary)
                                    Text(thought.snippet).lineLimit(4)
                                }
                            }
                        }
                    }
                }
            }
            if !results.weeklyReviews.isEmpty {
                Section("Weekly Reviews") {
                    ForEach(results.weeklyReviews) { review in
                        NavigationLink {
                            WeeklyReviewView(weekIdentifier: review.weekIdentifier)
                        } label: {
                            WeeklyReviewRow(review: review)
                        }
                        .accessibilityIdentifier("search-weekly-review-\(review.weekIdentifier)")
                    }
                }
            }
            if !results.tags.isEmpty {
                Section("Tags") {
                    ForEach(results.tags) { tag in
                        NavigationLink {
                            TagEntriesView(
                                tag: tag,
                                mediaStore: mediaStore,
                                thumbnailStore: thumbnailStore
                            )
                        } label: {
                            Label(tag.displayName, systemImage: "tag")
                        }
                    }
                }
            }
            if !results.habits.isEmpty {
                Section("Habits") {
                    ForEach(results.habits) { habit in
                        NavigationLink {
                            HabitDetailView(
                                habit: habit,
                                mediaStore: mediaStore,
                                thumbnailStore: thumbnailStore
                            )
                        } label: {
                            Label(habit.name, systemImage: "repeat")
                        }
                        .accessibilityIdentifier("search-habit-\(habit.normalizedName)")
                    }
                }
            }
            if !results.goals.isEmpty {
                Section("Goals and Flags") {
                    ForEach(results.goals) { goal in
                        NavigationLink {
                            GoalDetailView(
                                goal: goal,
                                mediaStore: mediaStore,
                                thumbnailStore: thumbnailStore
                            )
                        } label: {
                            Label(
                                goal.title,
                                systemImage: goal.kind == .flag ? "flag" : "target"
                            )
                        }
                        .accessibilityIdentifier("search-goal-\(goal.normalizedTitle)")
                    }
                }
            }
        }
    }
}

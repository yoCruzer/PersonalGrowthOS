import Foundation
import SwiftData

enum TextSearchNormalizer {
    static func normalize(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCompatibilityMapping
            .folding(
                options: [.caseInsensitive, .widthInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            )
    }
}

enum TagValidationError: Error, Equatable {
    case emptyName
    case duplicateName
    case missingEndpoint
}

@Model
final class Tag {
    @Attribute(.unique) var id: UUID
    var displayName: String
    @Attribute(.unique) var normalizedName: String
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        displayName: String,
        normalizedName: String,
        createdAt: Date,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.normalizedName = normalizedName
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }
}

enum LinkObjectType: String, Codable, Sendable {
    case entry
    case tag
    case habit
    case goal
}

enum ObjectLinkKind: String, Codable, Sendable {
    case entryUsesTag
    case entryRelatesHabit
    case entryRelatesGoal
    case habitSupportsGoal
    case reviewsEntry
    case reviewsHabit
    case reviewsGoal
}

@Model
final class ObjectLink {
    @Attribute(.unique) var id: UUID
    var sourceTypeRawValue: String
    var sourceID: UUID
    var targetTypeRawValue: String
    var targetID: UUID
    var kindRawValue: String
    @Attribute(.unique) var deduplicationKey: String
    var createdAt: Date

    var sourceType: LinkObjectType {
        LinkObjectType(rawValue: sourceTypeRawValue) ?? .entry
    }

    var targetType: LinkObjectType {
        LinkObjectType(rawValue: targetTypeRawValue) ?? .tag
    }

    var kind: ObjectLinkKind {
        ObjectLinkKind(rawValue: kindRawValue) ?? .entryUsesTag
    }

    init(
        id: UUID = UUID(),
        sourceType: LinkObjectType,
        sourceID: UUID,
        targetType: LinkObjectType,
        targetID: UUID,
        kind: ObjectLinkKind,
        createdAt: Date
    ) {
        self.id = id
        sourceTypeRawValue = sourceType.rawValue
        self.sourceID = sourceID
        targetTypeRawValue = targetType.rawValue
        self.targetID = targetID
        kindRawValue = kind.rawValue
        deduplicationKey = Self.makeDeduplicationKey(
            sourceType: sourceType,
            sourceID: sourceID,
            targetType: targetType,
            targetID: targetID,
            kind: kind
        )
        self.createdAt = createdAt
    }

    static func makeDeduplicationKey(
        sourceType: LinkObjectType,
        sourceID: UUID,
        targetType: LinkObjectType,
        targetID: UUID,
        kind: ObjectLinkKind
    ) -> String {
        [
            kind.rawValue,
            sourceType.rawValue,
            sourceID.uuidString.lowercased(),
            targetType.rawValue,
            targetID.uuidString.lowercased()
        ].joined(separator: "|")
    }
}

enum LinkIntegrityError: Error, Equatable {
    case danglingLinks([UUID])
    case danglingHabitLogs([UUID])
    case danglingGoalEvents([UUID])
}

enum LinkIntegrityService {
    static func validate(context: ModelContext) throws {
        try Task.checkCancellation()
        let links = try context.fetch(FetchDescriptor<ObjectLink>())
        try Task.checkCancellation()
        let entries = try context.fetch(FetchDescriptor<Entry>())
        let entryIDs = Set(try entries.map { entry in
            try Task.checkCancellation()
            return entry.id
        })
        let entryKinds = Dictionary(try entries.map { entry in
            try Task.checkCancellation()
            return (entry.id, entry.kind)
        }, uniquingKeysWith: { first, _ in first })
        let tagIDs = Set(try context.fetch(FetchDescriptor<Tag>()).map { tag in
            try Task.checkCancellation()
            return tag.id
        })
        let habitIDs = Set(try context.fetch(FetchDescriptor<Habit>()).map { habit in
            try Task.checkCancellation()
            return habit.id
        })
        let goalIDs = Set(try context.fetch(FetchDescriptor<Goal>()).map { goal in
            try Task.checkCancellation()
            return goal.id
        })
        var canonicalCounts: [String: Int] = [:]
        for link in links {
            try Task.checkCancellation()
            guard let sourceType = LinkObjectType(rawValue: link.sourceTypeRawValue),
                  let targetType = LinkObjectType(rawValue: link.targetTypeRawValue),
                  let kind = ObjectLinkKind(rawValue: link.kindRawValue) else {
                continue
            }
            let key = ObjectLink.makeDeduplicationKey(
                sourceType: sourceType,
                sourceID: link.sourceID,
                targetType: targetType,
                targetID: link.targetID,
                kind: kind
            )
            canonicalCounts[key, default: 0] += 1
        }
        let danglingIDs = try links.compactMap { link -> UUID? in
            try Task.checkCancellation()
            guard let sourceType = LinkObjectType(rawValue: link.sourceTypeRawValue),
                  let targetType = LinkObjectType(rawValue: link.targetTypeRawValue),
                  let kind = ObjectLinkKind(rawValue: link.kindRawValue) else {
                return link.id
            }
            let canonicalKey = ObjectLink.makeDeduplicationKey(
                sourceType: sourceType,
                sourceID: link.sourceID,
                targetType: targetType,
                targetID: link.targetID,
                kind: kind
            )
            guard link.deduplicationKey == canonicalKey,
                  canonicalCounts[canonicalKey] == 1 else {
                return link.id
            }
            switch kind {
            case .entryUsesTag:
                guard sourceType == .entry,
                      targetType == .tag,
                      entryIDs.contains(link.sourceID),
                      tagIDs.contains(link.targetID) else {
                    return link.id
                }
            case .entryRelatesHabit:
                guard sourceType == .entry,
                      targetType == .habit,
                      entryIDs.contains(link.sourceID),
                      habitIDs.contains(link.targetID) else {
                    return link.id
                }
            case .entryRelatesGoal:
                guard sourceType == .entry,
                      targetType == .goal,
                      entryIDs.contains(link.sourceID),
                      goalIDs.contains(link.targetID) else {
                    return link.id
                }
            case .habitSupportsGoal:
                guard sourceType == .habit,
                      targetType == .goal,
                      habitIDs.contains(link.sourceID),
                      goalIDs.contains(link.targetID) else {
                    return link.id
                }
            case .reviewsEntry:
                guard sourceType == .entry,
                      targetType == .entry,
                      link.sourceID != link.targetID,
                      entryKinds[link.sourceID] == .review,
                      entryIDs.contains(link.targetID) else {
                    return link.id
                }
            case .reviewsHabit:
                guard sourceType == .entry,
                      targetType == .habit,
                      entryKinds[link.sourceID] == .review,
                      habitIDs.contains(link.targetID) else {
                    return link.id
                }
            case .reviewsGoal:
                guard sourceType == .entry,
                      targetType == .goal,
                      entryKinds[link.sourceID] == .review,
                      goalIDs.contains(link.targetID) else {
                    return link.id
                }
            }
            return nil
        }
        guard danglingIDs.isEmpty else {
            throw LinkIntegrityError.danglingLinks(danglingIDs.sorted { $0.uuidString < $1.uuidString })
        }

        let danglingLogIDs = try context.fetch(FetchDescriptor<HabitLog>()).compactMap { log -> UUID? in
            try Task.checkCancellation()
            guard habitIDs.contains(log.habitID),
                  log.linkedEntryID.map(entryIDs.contains) ?? true else {
                return log.id
            }
            return nil
        }
        guard danglingLogIDs.isEmpty else {
            throw LinkIntegrityError.danglingHabitLogs(
                danglingLogIDs.sorted { $0.uuidString < $1.uuidString }
            )
        }

        let danglingEventIDs = try context.fetch(FetchDescriptor<GoalLifecycleEvent>())
            .compactMap { event -> UUID? in
                try Task.checkCancellation()
                return goalIDs.contains(event.goalID) ? nil : event.id
            }
        guard danglingEventIDs.isEmpty else {
            throw LinkIntegrityError.danglingGoalEvents(
                danglingEventIDs.sorted { $0.uuidString < $1.uuidString }
            )
        }
    }
}

@MainActor
final class TagLinkService {
    private let context: ModelContext
    private let now: () -> Date
    private let save: () throws -> Void

    init(
        context: ModelContext,
        now: @escaping () -> Date = Date.init,
        save: (() throws -> Void)? = nil
    ) {
        self.context = context
        self.now = now
        self.save = save ?? { try ProductSyncCommit.save(context) }
    }

    func createTag(displayName: String, attachingTo entry: Entry? = nil) throws -> Tag {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = TextSearchNormalizer.normalize(trimmed)
        guard !normalized.isEmpty else { throw TagValidationError.emptyName }
        var descriptor = FetchDescriptor<Tag>(
            predicate: #Predicate { $0.normalizedName == normalized }
        )
        descriptor.fetchLimit = 1
        if let existing = try context.fetch(descriptor).first {
            guard let entry else { throw TagValidationError.duplicateName }
            try attach(tag: existing, to: entry)
            return existing
        }
        if let entry, try !entryExists(entry.id) { throw TagValidationError.missingEndpoint }
        let timestamp = now()
        let tag = Tag(
            displayName: trimmed,
            normalizedName: normalized,
            createdAt: timestamp
        )
        context.insert(tag)
        if let entry {
            insertLink(from: entry, to: tag)
        }
        do {
            try save()
            return tag
        } catch {
            context.rollback()
            throw error
        }
    }

    func attach(tag: Tag, to entry: Entry) throws {
        guard try entryExists(entry.id), try tagExists(tag.id) else {
            throw TagValidationError.missingEndpoint
        }
        let key = ObjectLink.makeDeduplicationKey(
            sourceType: .entry,
            sourceID: entry.id,
            targetType: .tag,
            targetID: tag.id,
            kind: .entryUsesTag
        )
        var descriptor = FetchDescriptor<ObjectLink>(
            predicate: #Predicate { $0.deduplicationKey == key }
        )
        descriptor.fetchLimit = 1
        guard try context.fetch(descriptor).isEmpty else { return }
        insertLink(from: entry, to: tag)
        do {
            try save()
        } catch {
            context.rollback()
            throw error
        }
    }

    private func insertLink(from entry: Entry, to tag: Tag) {
        context.insert(ObjectLink(
            sourceType: .entry,
            sourceID: entry.id,
            targetType: .tag,
            targetID: tag.id,
            kind: .entryUsesTag,
            createdAt: now()
        ))
    }

    func detach(tag: Tag, from entry: Entry) throws {
        let key = ObjectLink.makeDeduplicationKey(
            sourceType: .entry,
            sourceID: entry.id,
            targetType: .tag,
            targetID: tag.id,
            kind: .entryUsesTag
        )
        let descriptor = FetchDescriptor<ObjectLink>(
            predicate: #Predicate { $0.deduplicationKey == key }
        )
        try context.fetch(descriptor).forEach(context.delete)
        do {
            try save()
        } catch {
            context.rollback()
            throw error
        }
    }

    func deleteTag(_ tag: Tag) throws {
        let tagID = tag.id
        let tagType = LinkObjectType.tag.rawValue
        let descriptor = FetchDescriptor<ObjectLink>(
            predicate: #Predicate {
                $0.targetTypeRawValue == tagType && $0.targetID == tagID
            }
        )
        try context.fetch(descriptor).forEach(context.delete)
        context.delete(tag)
        do {
            try save()
        } catch {
            context.rollback()
            throw error
        }
    }

    private func entryExists(_ id: UUID) throws -> Bool {
        var descriptor = FetchDescriptor<Entry>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try !context.fetch(descriptor).isEmpty
    }

    private func tagExists(_ id: UUID) throws -> Bool {
        var descriptor = FetchDescriptor<Tag>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try !context.fetch(descriptor).isEmpty
    }
}

struct EntryFollowUpMatch {
    let id: UUID
    let snippet: String

    init(followUp: EntryFollowUp, query: String) {
        id = followUp.id
        let text = followUp.body
        let range = text.range(of: query.trimmingCharacters(in: .whitespacesAndNewlines), options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive])
        let hit = range?.lowerBound ?? text.startIndex
        let start = text.index(hit, offsetBy: -45, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range?.upperBound ?? hit, offsetBy: 100, limitedBy: text.endIndex) ?? text.endIndex
        snippet = (start > text.startIndex ? "…" : "") + String(text[start..<end]) + (end < text.endIndex ? "…" : "")
    }
}

struct LocalSearchResults {
    let entries: [Entry]
    let tags: [Tag]
    let habits: [Habit]
    let goals: [Goal]
    let weeklyReviews: [WeeklyReview]
    let todos: [TodoTask]
    let importantDays: [ImportantDay]
    let followUpMatches: [UUID: EntryFollowUpMatch]

    init(
        entries: [Entry] = [],
        tags: [Tag] = [],
        habits: [Habit] = [],
        goals: [Goal] = [],
        weeklyReviews: [WeeklyReview] = [],
        todos: [TodoTask] = [],
        importantDays: [ImportantDay] = [],
        followUpMatches: [UUID: EntryFollowUpMatch] = [:]
    ) {
        self.entries = entries
        self.tags = tags
        self.habits = habits
        self.goals = goals
        self.weeklyReviews = weeklyReviews
        self.todos = todos
        self.importantDays = importantDays
        self.followUpMatches = followUpMatches
    }
}

@MainActor
final class LocalSearchService {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    func search(_ query: String) throws -> LocalSearchResults {
        let normalizedQuery = TextSearchNormalizer.normalize(query)
        guard !normalizedQuery.isEmpty else {
            return LocalSearchResults(entries: [], tags: [])
        }
        let matchingThoughts = try context.fetch(FetchDescriptor<EntryFollowUp>(sortBy: [
            SortDescriptor(\EntryFollowUp.createdAt), SortDescriptor(\EntryFollowUp.id)
        ])).filter { TextSearchNormalizer.normalize($0.body).contains(normalizedQuery) }
        let matches = Dictionary(matchingThoughts.map { ($0.entryID, EntryFollowUpMatch(followUp: $0, query: query)) }, uniquingKeysWith: { first, _ in first })
        let sourceMatches = Set(try context.fetch(FetchDescriptor<EntryExternalSource>()).compactMap { record -> UUID? in
            guard let source = record.source else { return nil }
            return [source.url, source.canonicalURL, source.title, source.siteName,
                    CaptureSource.webURL(source.url)?.host]
                .compactMap { $0 }
                .contains { TextSearchNormalizer.normalize($0).contains(normalizedQuery) } ? record.entryID : nil
        })
        let entries = try context.fetch(FetchDescriptor<Entry>(sortBy: [
            SortDescriptor(\Entry.occurredAt, order: .reverse),
            SortDescriptor(\Entry.createdAt, order: .reverse),
            SortDescriptor(\Entry.id, order: .forward)
        ])).filter { entry in
            [entry.title, entry.body]
                .compactMap { $0 }
                .contains { TextSearchNormalizer.normalize($0).contains(normalizedQuery) }
                || matches[entry.id] != nil
                || sourceMatches.contains(entry.id)
        }
        let tags = try context.fetch(FetchDescriptor<Tag>(sortBy: [
            SortDescriptor(\Tag.normalizedName, order: .forward),
            SortDescriptor(\Tag.id, order: .forward)
        ])).filter { tag in
            tag.normalizedName.contains(normalizedQuery)
                || TextSearchNormalizer.normalize(tag.displayName).contains(normalizedQuery)
        }
        let habits = try context.fetch(FetchDescriptor<Habit>(sortBy: [
            SortDescriptor(\Habit.normalizedName, order: .forward),
            SortDescriptor(\Habit.id, order: .forward)
        ])).filter { habit in
            habit.normalizedName.contains(normalizedQuery)
                || TextSearchNormalizer.normalize(habit.name).contains(normalizedQuery)
        }
        let goals = try context.fetch(FetchDescriptor<Goal>(sortBy: [
            SortDescriptor(\Goal.normalizedTitle, order: .forward),
            SortDescriptor(\Goal.id, order: .forward)
        ])).filter { goal in
            goal.normalizedTitle.contains(normalizedQuery)
                || TextSearchNormalizer.normalize(goal.title).contains(normalizedQuery)
        }
        let weeklyReviews = try context.fetch(FetchDescriptor<WeeklyReview>(sortBy: [
            SortDescriptor(\WeeklyReview.periodStart, order: .reverse),
            SortDescriptor(\WeeklyReview.id, order: .forward)
        ])).filter { review in
            [
                review.rememberedText,
                review.improvementText,
                review.nextStepText,
                review.focusText
            ]
            .compactMap { $0 }
            .contains { TextSearchNormalizer.normalize($0).contains(normalizedQuery) }
        }
        return LocalSearchResults(
            entries: entries,
            tags: tags,
            habits: habits,
            goals: goals,
            weeklyReviews: weeklyReviews,
            todos: TodoQuery.sorted(try context.fetch(FetchDescriptor<TodoTask>()).filter {
                TextSearchNormalizer.normalize($0.title + "\n" + $0.notes).contains(normalizedQuery)
            }),
            importantDays: try context.fetch(FetchDescriptor<ImportantDay>(sortBy: [SortDescriptor(\ImportantDay.title), SortDescriptor(\ImportantDay.id)])).filter {
                TextSearchNormalizer.normalize($0.title + "\n" + $0.notes).contains(normalizedQuery)
            },
            followUpMatches: matches
        )
    }
}

extension Tag: Identifiable {}

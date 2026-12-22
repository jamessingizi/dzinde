import Foundation

public enum Sex: Int, CaseIterable, Identifiable, Codable, Sendable {
    case male = 0
    case female = 1
    case unknown = 2

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .male: return "Male"
        case .female: return "Female"
        case .unknown: return "Unknown"
        }
    }

    public var symbol: String {
        switch self {
        case .male: return "figure.stand"
        case .female: return "figure.stand.dress"
        case .unknown: return "person.fill.questionmark"
        }
    }
}

public enum ProofLevel: Int, CaseIterable, Identifiable, Codable, Sendable {
    case none = 0
    case proven = 1
    case disproven = 2
    case disputed = 3

    public var id: Int { rawValue }
    public var label: String {
        switch self {
        case .none: return "Unassessed"
        case .proven: return "Proven"
        case .disproven: return "Disproven"
        case .disputed: return "Disputed"
        }
    }
}

public enum ChildRelationship: Int, CaseIterable, Identifiable, Codable, Sendable {
    case birth = 0
    case adopted = 1
    case step = 2
    case foster = 3
    case related = 4
    case guardian = 5
    case sealed = 6
    case unknown = 7

    public var id: Int { rawValue }
    public var label: String {
        switch self {
        case .birth: return "Birth"
        case .adopted: return "Adopted"
        case .step: return "Step"
        case .foster: return "Foster"
        case .related: return "Related"
        case .guardian: return "Guardian"
        case .sealed: return "Sealed"
        case .unknown: return "Unknown"
        }
    }
}

public enum NameKind: Int, CaseIterable, Identifiable, Codable, Sendable {
    case standard = 0
    case aka = 1
    case birth = 2
    case immigrant = 3
    case maiden = 4
    case married = 5
    case nickname = 6
    case otherSpelling = 7

    public var id: Int { rawValue }
    public var label: String {
        switch self {
        case .standard: return "Primary"
        case .aka: return "Also Known As"
        case .birth: return "Birth Name"
        case .immigrant: return "Immigrant"
        case .maiden: return "Maiden"
        case .married: return "Married"
        case .nickname: return "Nickname"
        case .otherSpelling: return "Other Spelling"
        }
    }
}

public enum TaskStatus: Int, CaseIterable, Identifiable, Codable, Sendable {
    case open = 0
    case inProgress = 1
    case completed = 2
    case cancelled = 3

    public var id: Int { rawValue }
    public var label: String {
        switch self {
        case .open: return "Open"
        case .inProgress: return "In Progress"
        case .completed: return "Completed"
        case .cancelled: return "Cancelled"
        }
    }
}

public enum TaskKind: Int, CaseIterable, Identifiable, Codable, Sendable {
    case todo = 0
    case researchLog = 1
    case correspondence = 2

    public var id: Int { rawValue }
    public var label: String {
        switch self {
        case .todo: return "To-Do"
        case .researchLog: return "Research Log"
        case .correspondence: return "Correspondence"
        }
    }
}

public enum MediaKind: Int, CaseIterable, Identifiable, Codable, Sendable {
    case image = 1
    case file = 2
    case sound = 3
    case video = 4

    public var id: Int { rawValue }
    public var label: String {
        switch self {
        case .image: return "Image"
        case .file: return "Document"
        case .sound: return "Audio"
        case .video: return "Video"
        }
    }
}

public struct PreparerInfo: Codable, Sendable, Equatable {
    public var name: String = ""
    public var address: String = ""
    public var email: String = ""
    public var phone: String = ""

    public init(name: String = "", address: String = "", email: String = "", phone: String = "") {
        self.name = name
        self.address = address
        self.email = email
        self.phone = phone
    }
}

public struct WebSearchProvider: Codable, Sendable, Equatable, Identifiable {
    public var id: String { name + "|" + url }
    public var name: String
    public var url: String

    public init(name: String, url: String) {
        self.name = name
        self.url = url
    }
}

public struct DzindeSettings: Codable, Sendable, Equatable {
    public var dateFormat: String = "dmy"
    public var surnameCaps: Bool = false
    public var nameFormat: String = "given_surname"
    public var showIds: Bool = true
    public var theme: String = "system"
    public var fontScale: Double = 1.0
    public var rootPersonId: Int = 0
    public var preparer: PreparerInfo = PreparerInfo()
    public var livingYears: Int = 110
    public var mediaFolder: String = ""
    public var backupFolder: String = ""
    public var exportFolder: String = ""
    public var activeColorSet: Int = 0
    public var showLds: Bool = false
    public var enabledDashboardWidgets: [String] = ["overview", "onThisDay", "recent", "tasks", "health", "sync"]
    public var webSearchProviders: [WebSearchProvider] = [
        WebSearchProvider(name: "FamilySearch", url: "https://www.familysearch.org/search/record/results?q.givenName={given}&q.surname={surname}&q.birthLikeDate.from={birthyear}"),
        WebSearchProvider(name: "Ancestry", url: "https://www.ancestry.com/search/?name={given}_{surname}&birth={birthyear}"),
        WebSearchProvider(name: "Find a Grave", url: "https://www.findagrave.com/memorial/search?firstname={given}&lastname={surname}&birthyear={birthyear}&deathyear={deathyear}"),
        WebSearchProvider(name: "Google", url: "https://www.google.com/search?q=%22{given}+{surname}%22+{birthyear}")
    ]

    public init() {}
}

public struct FactBrief: Sendable, Hashable, Codable {
    public let id: Int
    public let type: Int
    public let date: String
    public let place: String

    public init(id: Int, type: Int, date: String, place: String) {
        self.id = id
        self.type = type
        self.date = date
        self.place = place
    }
}

public struct PersonSummary: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let uniqueID: String
    public let name: String
    public let given: String
    public let surname: String
    public let suffix: String
    public let sex: Sex
    public let birth: FactBrief?
    public let death: FactBrief?
    public let birthYear: Int
    public let deathYear: Int
    public let living: Bool
    public let isPrivate: Bool
    public let color: Int
    public let bookmark: Bool
    public let parentFamilyID: Int
    public let spouseFamilyID: Int
    public let hasParents: Bool
    public let photoPath: String?

    public var lifespanText: String {
        if birthYear == 0 && deathYear == 0 { return living ? "Living" : "" }
        if birthYear > 0 && deathYear > 0 { return "\(birthYear)–\(deathYear)" }
        if birthYear > 0 { return living ? "b. \(birthYear)" : "\(birthYear)–" }
        return "–\(deathYear)"
    }

    public func publicName(privatize: Bool) -> String {
        privatize && living ? "Living \(surname)".trimmingCharacters(in: .whitespaces) : name.isEmpty ? "Unknown" : name
    }

    public func publicLifespan(privatize: Bool) -> String {
        privatize && living ? "" : lifespanText
    }

    public var initials: String {
        let g = given.first.map(String.init) ?? ""
        let s = surname.first.map(String.init) ?? ""
        let res = (g + s).uppercased()
        return res.isEmpty ? "?" : res
    }
}

public struct PersonNameRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let ownerID: Int
    public var given: String
    public var surname: String
    public var prefix: String
    public var suffix: String
    public var nickname: String
    public var nameType: NameKind
    public var dateText: String
    public var isPrimary: Bool
    public var isPrivate: Bool
    public var proof: ProofLevel
    public var note: String

    /// An unsaved extra name, such as a married name. `id` 0 means it isn't in the file yet.
    public static func additional(for personID: Int, given: String) -> PersonNameRecord {
        PersonNameRecord(id: 0, ownerID: personID, given: given, surname: "", prefix: "", suffix: "", nickname: "", nameType: .married,
                         dateText: "", isPrimary: false, isPrivate: false, proof: .none, note: "")
    }
}

public struct SharedFactInfo: Sendable, Hashable, Codable {
    public let witnessID: Int
    public let role: String
    public let principalName: String
    public let principalID: Int
}

public struct FactRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let typeID: Int
    public let typeName: String
    public let ownerType: Int
    public let ownerID: Int
    public let dateText: String
    public let dateRaw: String
    public let sortDate: Int64
    public let placeID: Int
    public let place: String
    public let placeDetails: String
    public let description: String
    public let note: String
    public let sentence: String
    public let renderedSentence: String
    public let isPrimary: Bool
    public let isPrivate: Bool
    public let proof: ProofLevel
    public let citationCount: Int
    public let mediaCount: Int
    public let witnessCount: Int
    public let shared: SharedFactInfo?
}

public struct FactTypeRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let ownerType: Int
    public let name: String
    public let abbrev: String
    public let gedcomTag: String
    public let useValue: Bool
    public let useDate: Bool
    public let usePlace: Bool
    public let sentence: String
}

public struct WitnessRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let eventID: Int
    public let personID: Int
    public let displayName: String
    public let roleID: Int
    public let roleName: String
    public let sentence: String
    public let note: String
}

public struct ParentFamilyLink: Identifiable, Sendable, Hashable, Codable {
    public var id: Int { familyID }
    public let familyID: Int
    public let father: PersonSummary?
    public let mother: PersonSummary?
    public let relFather: ChildRelationship
    public let relMother: ChildRelationship
    public let isPrimary: Bool
}

public struct ChildMember: Identifiable, Sendable, Hashable, Codable {
    public var id: Int { person.id }
    public let person: PersonSummary
    public let relFather: ChildRelationship
    public let relMother: ChildRelationship
    public let spouseCount: Int
}

public struct FamilyDetail: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let father: PersonSummary?
    public let mother: PersonSummary?
    public let spouse: PersonSummary?
    public let marriage: FactBrief?
    public let children: [ChildMember]
    public let facts: [FactRecord]
    public let isPrivate: Bool
    public let proof: ProofLevel
    public let note: String
}

public struct CoupleRow: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let fatherID: Int
    public let motherID: Int
    public let fatherName: String
    public let motherName: String
    public let marriageDate: String
    public let marriagePlace: String
    public let childCount: Int
}

public struct PlaceRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let name: String
    public let abbrev: String
    public let normalized: String
    public let reverseName: String
    public let latitude: Double // degrees (converted from RM integer * 1e-7)
    public let longitude: Double
    public let hasCoordinates: Bool
    public let masterID: Int
    public let placeType: Int
    public let note: String
    public let usageCount: Int
    // Gramps-style hierarchy enrichment
    public let parentPlaceID: Int
    public let category: String
    public let historicalNames: [String]
}

public struct MapPlacePoint: Identifiable, Sendable, Hashable, Codable {
    public var id: Int { placeID }
    public let placeID: Int
    public let name: String
    public let latitude: Double
    public let longitude: Double
    public let events: [MapPlaceEvent]
}

extension [MapPlacePoint] {
    /// Groups places that would overlap on a map, using a grid of `cell` degrees. The `apart` place always stands alone.
    public func clustered(cell: Double, apart: Int? = nil) -> [[MapPlacePoint]] {
        var order: [String] = [], groups: [String: [MapPlacePoint]] = [:]
        for p in self {
            let key = p.placeID == apart || cell <= 0 ? "place \(p.placeID)" : "\((p.latitude / cell).rounded(.down)) \((p.longitude / cell).rounded(.down))"
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(p)
        }
        return order.map { groups[$0]! }
    }
}

public struct MapPlaceEvent: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let factName: String
    public let dateText: String
    public let sortDate: Int64
    public let personID: Int
    public let personName: String
}

public struct SourceRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let name: String
    public let refNumber: String
    public let actualText: String
    public let comments: String
    public let isPrivate: Bool
    public let templateID: Int
    public let templateName: String
    public let fields: [String: String]
    public let citationCount: Int
}

public struct CitationUse: Identifiable, Sendable, Hashable {
    public let id: Int
    public let owner: String
    public let fact: String
    public let detail: String
    public let personID: Int
}

public struct SourceTemplateRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let name: String
    public let description: String
    public let category: String
    public let footnote: String
    public let shortFootnote: String
    public let bibliography: String
}

public struct SourceFieldDefinition: Identifiable, Sendable, Hashable {
    public var id: String { name }
    public let name: String
    public let label: String
    public let hint: String
    public let isCitationField: Bool
}

public struct CitationRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let linkID: Int
    public let sourceID: Int
    public let sourceName: String
    public let citationName: String
    public let refNumber: String
    public let quality: String
    public let footnoteHTML: String
    public let footnotePlain: String
    public let fields: [String: String]
    public let comments: String
    public let actualText: String
}

public struct MediaRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let linkID: Int
    public let mediaType: MediaKind
    public let mediaPath: String
    public let mediaFile: String
    public let fullPath: String
    public let url: String
    public let caption: String
    public let refNumber: String
    public let dateText: String
    public let description: String
    public let isPrimary: Bool
    public let fileExists: Bool
}

public struct TaskRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let taskType: TaskKind
    public let refNumber: String
    public let name: String
    public let status: TaskStatus
    public let priority: Int
    public let startDate: String
    public let editDate: String
    public let endDate: String
    public let details: String
    public let results: String
    public let linkedOwnerName: String
}

public struct AssociationRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let person1ID: Int
    public let person2ID: Int
    public let otherPerson: PersonSummary?
    public let typeID: Int
    public let typeName: String
    public let myRole: String
    public let theirRole: String
    public let dateText: String
    public let place: String
    public let description: String
    public let note: String
}

public struct DNAMatchRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let person1ID: Int
    public let person2ID: Int
    public let otherPerson: PersonSummary?
    public let provider: Int
    public let sharedCM: Double
    public let sharedPercent: Double
    public let largeSegment: Double
    public let sharedSegments: Int
    public let dateText: String
    public let predictedRelationship: String
    public let knownRelationship: String
    public let note: String
}

public struct HealthRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let ownerID: Int
    public let conditionIndex: Int
    public let conditionName: String
    public let subCondition: String
    public let note: String
}

public struct WebTagRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let name: String
    public let url: String
    public let note: String
}

public struct GroupRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int // GroupID (TagValue)
    public let tagID: Int
    public let name: String
    public let description: String
    public let memberCount: Int
}

public struct TagRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int // TagID
    public let name: String
    public let colorHex: String
    public let description: String
    public let usageCount: Int
}

public struct ReusableNoteRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let uuid: String
    public let title: String
    public let category: String
    public let body: String
    public let isPrivate: Bool
    public let linkCount: Int
    public let modifiedDate: Date
}

public struct AddressRecord: Identifiable, Sendable, Hashable, Codable {
    public let id: Int
    public let addressType: Int // 0 = Address, 1 = Repository
    public let name: String
    public let street1: String
    public let city: String
    public let state: String
    public let zip: String
    public let country: String
    public let phone: String
    public let email: String
    public let url: String
    public let note: String
}

public struct PersonDetail: Identifiable, Sendable, Hashable {
    public var id: Int { summary.id }
    public let summary: PersonSummary
    public let names: [PersonNameRecord]
    public let facts: [FactRecord]
    public let parents: [ParentFamilyLink]
    public let spouses: [FamilyDetail]
    public let siblings: [PersonSummary]
    public let citations: [CitationRecord]
    public let media: [MediaRecord]
    public let tasks: [TaskRecord]
    public let webTags: [WebTagRecord]
    public let groups: [GroupRecord]
    public let tags: [TagRecord]
    public let reusableNotes: [ReusableNoteRecord]
    public let associations: [AssociationRecord]
    public let dnaMatches: [DNAMatchRecord]
    public let healthRecords: [HealthRecord]
    public let note: String
    public let proof: ProofLevel
    public let relationshipToRoot: String
    public let narrativeSummary: String
}

public struct PedigreeData: Sendable {
    public let rootID: Int
    public let generations: Int
    public let people: [Int: PersonSummary] // Ahnentafel number -> PersonSummary
    public let spouses: [PersonSummary]
    public let children: [PersonSummary]
}

public final class DescendantNode: Identifiable, Sendable {
    public let id: Int
    public let person: PersonSummary
    public let families: [DescendantFamily]

    public init(person: PersonSummary, families: [DescendantFamily]) {
        self.id = person.id
        self.person = person
        self.families = families
    }
}

public struct DescendantFamily: Identifiable, Sendable {
    public let id: Int
    public let spouse: PersonSummary?
    public let marriageDate: String
    public let children: [DescendantNode]
    public let hiddenChildCount: Int
}

public struct TimelineSpan: Identifiable, Sendable, Hashable {
    public let id: Int
    public let person: PersonSummary
    public let startYear: Int
    public let endYear: Int
    public let isEstimatedEnd: Bool
    public let birthPlace: String
    public let events: [TimelineMilestone]
}

public struct TimelineMilestone: Identifiable, Sendable, Hashable {
    public let id: Int
    public let year: Int
    public let label: String
    public let place: String
}

public struct TreeStatistics: Sendable, Codable {
    public let people: Int
    public let families: Int
    public let events: Int
    public let places: Int
    public let sources: Int
    public let citations: Int
    public let media: Int
    public let repositories: Int
    public let tasks: Int
    public let openTasks: Int
    public let reusableNotes: Int
    public let tags: Int
    public let surnames: Int
    public let livingCount: Int
    public let earliestYear: Int
    public let latestYear: Int
    public let sourcedFactRatio: Double
    public let geocodedPlaceRatio: Double
    public let topSurnames: [SurnameStat]
}

public struct SurnameStat: Identifiable, Sendable, Codable, Hashable {
    public var id: String { surname }
    public let surname: String
    public let count: Int
}

public struct OnThisDayEvent: Identifiable, Sendable, Hashable {
    public let id: Int
    public let year: Int
    public let factName: String
    public let personID: Int
    public let who: String
    public let place: String
}

public struct HomeDashboardData: Sendable {
    public let fileName: String
    public let filePath: String
    public let fileSize: Int64
    public let stats: TreeStatistics
    public let onThisDay: [OnThisDayEvent]
    public let recentlyEdited: [PersonSummary]
    public let openTasks: [TaskRecord]
    public let rootPerson: PersonSummary?
    public let syncStatus: SyncStatusSummary
}

// MARK: - Sync-Ready Boundary (Prepared for future Web / Cloud Sync)

public struct SyncChangeEntry: Identifiable, Sendable, Codable, Hashable {
    public let id: Int64
    public let entityType: String
    public let entityUUID: String
    public let localID: Int
    public let operation: String // "create" | "update" | "delete"
    public let summary: String
    public let timestamp: Date
    public let syncedAt: Date?
}

public struct SyncStatusSummary: Sendable, Codable, Equatable {
    public let databaseUUID: String
    public let pendingChangeCount: Int
    public let totalLoggedChanges: Int
    public let lastSyncedAt: Date?
    public let remoteEndpointConfigured: Bool
    public let statusText: String
}

public protocol SyncTransportProtocol: Sendable {
    func push(changes: [SyncChangeEntry], databaseUUID: String) async throws -> Int
    func pull(since sequence: Int64, databaseUUID: String) async throws -> [SyncChangeEntry]
}

// MARK: - Search & Quality Tools Models

public struct SearchHit: Identifiable, Sendable, Hashable {
    public let id: String
    public let kind: String // person, place, source, media, task, note
    public let ownerID: Int
    public let whereFound: String
    public let title: String
    public let snippet: String
}

public struct ProblemItem: Identifiable, Sendable, Hashable {
    public let id: String
    public let ruleID: Int
    public let severity: String // "error" | "warning"
    public let person: PersonSummary
    public let message: String
}

public struct DuplicateCandidate: Identifiable, Sendable, Hashable {
    public var id: String { "\(personA.id)-\(personB.id)" }
    public let score: Int
    public let reasons: [String]
    public let personA: PersonSummary
    public let personB: PersonSummary
}

public struct CleanSuggestion: Identifiable, Sendable, Hashable {
    public let id: String
    public let kind: String // "name" | "place"
    public let recordID: Int
    public let before: String
    public let after: String
    public let issue: String
}

public struct RelationshipResult: Identifiable, Sendable, Hashable {
    public let id: String
    public let name: String
    public let generationsFromA: Int
    public let generationsFromB: Int
    public let isHalf: Bool
    public let commonAncestors: [PersonSummary]
}

public struct ImportReport: Sendable {
    public var people: Int = 0
    public var families: Int = 0
    public var events: Int = 0
    public var places: Int = 0
    public var sources: Int = 0
    public var citations: Int = 0
    public var media: Int = 0
    public var notes: Int = 0
    public var tags: Int = 0
    public var warnings: [String] = []
}

public struct ReportDefinition: Identifiable, Sendable, Hashable {
    public let id: String
    public let category: String
    public let title: String
    public let description: String
    public let symbol: String
    public let requiresPerson: Bool
}

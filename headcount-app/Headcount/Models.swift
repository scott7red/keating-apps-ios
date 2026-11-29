import Foundation
import SwiftData

enum RSVP: String, Codable, CaseIterable, Identifiable {
    case invited, attending, maybe, declined
    var id: String { rawValue }

    var label: String {
        switch self {
        case .invited: return "No reply yet"
        case .attending: return "Attending"
        case .maybe: return "Maybe"
        case .declined: return "Declined"
        }
    }

    var short: String {
        switch self {
        case .invited: return "Pending"
        case .attending: return "Yes"
        case .maybe: return "Maybe"
        case .declined: return "No"
        }
    }

    var symbol: String {
        switch self {
        case .invited: return "clock"
        case .attending: return "checkmark.circle.fill"
        case .maybe: return "questionmark.circle.fill"
        case .declined: return "xmark.circle.fill"
        }
    }
}

enum EventKind: String, Codable, CaseIterable, Identifiable {
    case wedding, mitzvah, gala, corporate, party, memorial, festival, other
    var id: String { rawValue }

    var label: String {
        switch self {
        case .wedding: return "Wedding"
        case .mitzvah: return "B'nai mitzvah"
        case .gala: return "Gala or donor evening"
        case .corporate: return "Corporate event"
        case .party: return "Private party"
        case .memorial: return "Memorial"
        case .festival: return "Festival or concert"
        case .other: return "Other event"
        }
    }

    var symbol: String {
        switch self {
        case .wedding: return "heart.circle.fill"
        case .mitzvah: return "star.circle.fill"
        case .gala: return "sparkles"
        case .corporate: return "briefcase.circle.fill"
        case .party: return "party.popper.fill"
        case .memorial: return "leaf.circle.fill"
        case .festival: return "music.note"
        case .other: return "calendar.circle.fill"
        }
    }

    var defaultMenu: [String] {
        switch self {
        case .wedding, .gala, .mitzvah:
            return ["Chicken", "Fish", "Vegetarian", "Plant-based", "Kids' meal"]
        case .corporate:
            return ["Chicken", "Beef", "Vegetarian", "Plant-based"]
        default:
            return ["Standard", "Vegetarian", "Plant-based", "Kids' meal"]
        }
    }
}

enum Dietary: String, Codable, CaseIterable, Identifiable {
    case vegetarian, vegan, kosher, halal, glutenFree, dairyFree, nutAllergy, shellfishAllergy
    var id: String { rawValue }

    var label: String {
        switch self {
        case .vegetarian: return "Vegetarian"
        case .vegan: return "Vegan / plant-based"
        case .kosher: return "Kosher"
        case .halal: return "Halal"
        case .glutenFree: return "Gluten-free"
        case .dairyFree: return "Dairy-free"
        case .nutAllergy: return "Nut allergy"
        case .shellfishAllergy: return "Shellfish allergy"
        }
    }

    var isAllergy: Bool { self == .nutAllergy || self == .shellfishAllergy }
}

struct TableSpec: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var capacity: Int
}

@Model
final class PlannedEvent {
    var id: UUID = UUID()
    var name: String = ""
    var kindRaw: String = EventKind.other.rawValue
    var date: Date = Date()
    var venue: String = ""
    var client: String = ""
    var notes: String = ""
    var rsvpDeadline: Date?
    var mealOptions: [String] = []
    var tables: [TableSpec] = []
    var bufferPercent: Int = 5
    var createdAt: Date = Date()
    @Relationship(deleteRule: .cascade, inverse: \Guest.event) var guests: [Guest]? = []

    init(name: String, kind: EventKind, date: Date, venue: String = "", client: String = "") {
        self.id = UUID()
        self.name = name
        self.kindRaw = kind.rawValue
        self.date = date
        self.venue = venue
        self.client = client
        self.mealOptions = kind.defaultMenu
        self.createdAt = Date()
    }

    var kind: EventKind {
        get { EventKind(rawValue: kindRaw) ?? .other }
        set { kindRaw = newValue.rawValue }
    }

    var allGuests: [Guest] { (guests ?? []).sorted { ($0.party, $0.name) < ($1.party, $1.name) } }
}

@Model
final class Guest {
    var id: UUID = UUID()
    var name: String = ""
    /// Household or party ("The Cohen family"); guests who came on one invitation share it.
    var party: String = ""
    var rsvpRaw: String = RSVP.invited.rawValue
    var meal: String = ""
    var isChild: Bool = false
    var dietaryRaw: [String] = []
    var allergyNotes: String = ""
    var table: String = ""
    var checkedIn: Bool = false
    var phone: String = ""
    var email: String = ""
    var notes: String = ""
    var addedAt: Date = Date()
    var event: PlannedEvent?

    init(name: String, party: String = "", rsvp: RSVP = .invited) {
        self.id = UUID()
        self.name = name
        self.party = party
        self.rsvpRaw = rsvp.rawValue
        self.addedAt = Date()
    }

    var rsvp: RSVP {
        get { RSVP(rawValue: rsvpRaw) ?? .invited }
        set { rsvpRaw = newValue.rawValue }
    }

    var dietary: Set<Dietary> {
        get { Set(dietaryRaw.compactMap { Dietary(rawValue: $0) }) }
        set { dietaryRaw = Dietary.allCases.filter { newValue.contains($0) }.map { $0.rawValue } }
    }

    var displayParty: String { party.isEmpty ? name : party }
}

/// All the numbers a planner and a caterer need, worked out from the guest list.
struct EventStats {
    let event: PlannedEvent
    let guests: [Guest]

    init(event: PlannedEvent) {
        self.event = event
        self.guests = event.allGuests
    }

    var attending: [Guest] { guests.filter { $0.rsvp == .attending } }
    var pending: [Guest] { guests.filter { $0.rsvp == .invited } }
    var maybe: [Guest] { guests.filter { $0.rsvp == .maybe } }
    var declined: [Guest] { guests.filter { $0.rsvp == .declined } }
    var adults: Int { attending.filter { !$0.isChild }.count }
    var children: Int { attending.filter { $0.isChild }.count }
    var checkedIn: Int { attending.filter { $0.checkedIn }.count }
    var parties: Int { Set(guests.map { $0.displayParty }).count }

    /// Meals for confirmed guests, in menu order, then any meal not on the menu, then "No choice yet".
    var mealCounts: [(meal: String, count: Int)] {
        var counts: [String: Int] = [:]
        for guest in attending { counts[guest.meal.isEmpty ? "" : guest.meal, default: 0] += 1 }
        var result: [(String, Int)] = []
        for option in event.mealOptions { result.append((option, counts.removeValue(forKey: option) ?? 0)) }
        let missing = counts.removeValue(forKey: "") ?? 0
        for (meal, count) in counts.sorted(by: { $0.key < $1.key }) { result.append((meal, count)) }
        if missing > 0 { result.append(("No choice yet", missing)) }
        return result
    }

    var missingMeal: [Guest] { attending.filter { $0.meal.isEmpty } }

    var dietaryCounts: [(need: Dietary, guests: [Guest])] {
        Dietary.allCases.compactMap { need in
            let list = attending.filter { $0.dietary.contains(need) }
            return list.isEmpty ? nil : (need, list)
        }
    }

    var allergyNotes: [Guest] { attending.filter { !$0.allergyNotes.trimmingCharacters(in: .whitespaces).isEmpty } }

    func withBuffer(_ count: Int) -> Int {
        guard count > 0 else { return 0 }
        return Int((Double(count) * (1 + Double(event.bufferPercent) / 100)).rounded(.up))
    }

    var unseated: [Guest] { attending.filter { $0.table.isEmpty } }

    func seated(at table: String) -> [Guest] { attending.filter { $0.table == table } }
}

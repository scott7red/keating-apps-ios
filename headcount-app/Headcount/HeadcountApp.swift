import SwiftData
import SwiftUI

@main
struct HeadcountApp: App {
    var body: some Scene {
        WindowGroup {
            EventsListView()
        }
        .modelContainer(for: [PlannedEvent.self, Guest.self])
    }
}

struct EventsListView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \PlannedEvent.date) private var events: [PlannedEvent]
    @State private var showNew = false
    @State private var showAbout = false

    private var upcoming: [PlannedEvent] { events.filter { $0.date >= Calendar.current.startOfDay(for: Date()) } }
    private var past: [PlannedEvent] { events.filter { $0.date < Calendar.current.startOfDay(for: Date()) }.reversed() }

    var body: some View {
        NavigationStack {
            List {
                if events.isEmpty {
                    emptyState
                }
                if !upcoming.isEmpty {
                    Section("Upcoming") {
                        ForEach(upcoming) { event in
                            NavigationLink(value: event.id) { EventRow(event: event) }
                        }
                        .onDelete { delete(upcoming, at: $0) }
                    }
                }
                if !past.isEmpty {
                    Section("Past") {
                        ForEach(past) { event in
                            NavigationLink(value: event.id) { EventRow(event: event) }
                        }
                        .onDelete { delete(past, at: $0) }
                    }
                }
            }
            .navigationTitle("Headcount")
            .navigationDestination(for: UUID.self) { id in
                if let event = events.first(where: { $0.id == id }) {
                    EventDetailView(event: event)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showAbout = true } label: { Image(systemName: "info.circle") }
                        .accessibilityLabel("About Headcount")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showNew = true } label: { Label("New event", systemImage: "plus") }
                }
            }
            .sheet(isPresented: $showNew) { NewEventSheet() }
            .sheet(isPresented: $showAbout) { AboutView() }
        }
        .tint(Theme.accent)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.3.sequence.fill")
                .font(.system(size: 44))
                .foregroundStyle(Theme.accent)
            Text("Know exactly who's coming and what they'll eat.")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("Create an event, add the guest list, and Headcount keeps the counts: who's confirmed, who hasn't replied, how many of each meal, every allergy, and where everyone sits.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Create your first event") { showNew = true }
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)
            Button("Try a sample wedding") { SampleData.insert(into: context) }
                .font(.subheadline)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
        .listRowBackground(Color.clear)
    }

    private func delete(_ list: [PlannedEvent], at offsets: IndexSet) {
        for index in offsets { context.delete(list[index]) }
    }
}

private struct EventRow: View {
    let event: PlannedEvent

    var body: some View {
        let stats = EventStats(event: event)
        HStack(spacing: 12) {
            Image(systemName: event.kind.symbol)
                .font(.title2)
                .foregroundStyle(Theme.accent)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(event.name).font(.headline)
                Text(event.date.formatted(date: .abbreviated, time: .omitted) + (event.venue.isEmpty ? "" : " · \(event.venue)"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("\(stats.attending.count) coming · \(stats.pending.count + stats.maybe.count) waiting · \(stats.guests.count) invited")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct NewEventSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    var editing: PlannedEvent?

    @State private var name = ""
    @State private var kind: EventKind = .wedding
    @State private var date = Calendar.current.date(byAdding: .month, value: 3, to: Date()) ?? Date()
    @State private var venue = ""
    @State private var client = ""
    @State private var hasDeadline = true
    @State private var deadline = Calendar.current.date(byAdding: .month, value: 2, to: Date()) ?? Date()
    @State private var buffer = 5
    @State private var menu: [String] = EventKind.wedding.defaultMenu
    @State private var newMeal = ""
    @State private var notes = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Event") {
                    TextField("Event name (e.g. Sarah & Daniel's wedding)", text: $name)
                    Picker("Type", selection: $kind) {
                        ForEach(EventKind.allCases) { Text($0.label).tag($0) }
                    }
                    .onChange(of: kind) { _, newKind in
                        if editing == nil { menu = newKind.defaultMenu }
                    }
                    DatePicker("Date", selection: $date, displayedComponents: [.date, .hourAndMinute])
                    TextField("Venue", text: $venue)
                    TextField("Client", text: $client)
                }
                Section {
                    Toggle("RSVP deadline", isOn: $hasDeadline)
                    if hasDeadline {
                        DatePicker("Reply by", selection: $deadline, displayedComponents: .date)
                    }
                }
                Section {
                    ForEach(menu, id: \.self) { Text($0) }
                        .onDelete { menu.remove(atOffsets: $0) }
                        .onMove { menu.move(fromOffsets: $0, toOffset: $1) }
                    HStack {
                        TextField("Add a meal choice", text: $newMeal)
                            .onSubmit(addMeal)
                        Button("Add", action: addMeal)
                            .disabled(newMeal.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } header: {
                    Text("Menu choices")
                } footer: {
                    Text("Guests pick one of these. Swipe to remove one; Kosher, Halal and allergies are tracked separately for each guest.")
                }
                Section {
                    Stepper("Extra for the caterer: \(buffer)%", value: $buffer, in: 0...25)
                } footer: {
                    Text("Added on top of the confirmed count in the caterer report, for vendors, staff meals and late additions.")
                }
                Section("Notes") {
                    TextField("Anything to remember", text: $notes, axis: .vertical)
                        .lineLimit(2...6)
                }
            }
            .navigationTitle(editing == nil ? "New event" : "Edit event")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear(perform: load)
        }
    }

    private func addMeal() {
        let meal = newMeal.trimmingCharacters(in: .whitespaces)
        guard !meal.isEmpty, !menu.contains(meal) else { return }
        menu.append(meal)
        newMeal = ""
    }

    private func load() {
        guard !loaded, let event = editing else { loaded = true; return }
        loaded = true
        name = event.name
        kind = event.kind
        date = event.date
        venue = event.venue
        client = event.client
        hasDeadline = event.rsvpDeadline != nil
        deadline = event.rsvpDeadline ?? deadline
        buffer = event.bufferPercent
        menu = event.mealOptions
        notes = event.notes
    }

    private func save() {
        let event = editing ?? PlannedEvent(name: name, kind: kind, date: date)
        event.name = name.trimmingCharacters(in: .whitespaces)
        event.kind = kind
        event.date = date
        event.venue = venue
        event.client = client
        event.rsvpDeadline = hasDeadline ? deadline : nil
        event.bufferPercent = buffer
        event.mealOptions = menu
        event.notes = notes
        if editing == nil { context.insert(event) }
        dismiss()
    }
}

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Headcount keeps an event planner's guest list, RSVPs, meal counts, dietary needs, seating and day-of check-in in one place.")
                    Text("Everything you enter stays on this iPhone. Nothing is sent to us or anyone else unless you share a report or file yourself.")
                        .foregroundStyle(.secondary)
                }
                Section {
                    Link("Privacy policy", destination: URL(string: "https://keatingapps.com/privacy")!)
                    Link("Terms of use", destination: URL(string: "https://keatingapps.com/terms")!)
                    Link("Support", destination: URL(string: "https://keatingapps.com/support")!)
                } footer: {
                    Text("Headcount by Keating Apps LLC")
                }
            }
            .navigationTitle("About")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

enum Theme {
    static let accent = Color(red: 0.55, green: 0.27, blue: 0.42)
}

/// A filled-in wedding to explore the app with.
enum SampleData {
    static func insert(into context: ModelContext) {
        let date = Calendar.current.date(byAdding: .day, value: 60, to: Date()) ?? Date()
        let event = PlannedEvent(name: "Sample: Maya & Eli's wedding", kind: .wedding, date: date, venue: "Garden Pavilion", client: "Maya Levin")
        event.rsvpDeadline = Calendar.current.date(byAdding: .day, value: 30, to: Date())
        event.tables = (1...6).map { TableSpec(name: "Table \($0)", capacity: 8) }
        context.insert(event)
        let rows: [(String, String, RSVP, String, Bool, [Dietary], String)] = [
            ("Maya Levin", "Levin family", .attending, "Fish", false, [], "Table 1"),
            ("Eli Cohen", "Levin family", .attending, "Chicken", false, [.kosher], "Table 1"),
            ("Ruth Levin", "Levin family", .attending, "Vegetarian", false, [.vegetarian], "Table 1"),
            ("Noah Levin", "Levin family", .attending, "Kids' meal", true, [.nutAllergy], "Table 1"),
            ("David Park", "Park family", .attending, "Chicken", false, [], "Table 2"),
            ("Grace Park", "Park family", .attending, "Plant-based", false, [.vegan, .glutenFree], "Table 2"),
            ("Sam Rivera", "Rivera", .attending, "", false, [], ""),
            ("Lena Rivera", "Rivera", .maybe, "", false, [], ""),
            ("Omar Haddad", "Haddad", .attending, "Fish", false, [.halal, .shellfishAllergy], "Table 3"),
            ("Ana Souza", "Souza", .invited, "", false, [], ""),
            ("Ben Souza", "Souza", .invited, "", false, [], ""),
            ("Chris Wu", "Wu", .declined, "", false, [], ""),
        ]
        for row in rows {
            let guest = Guest(name: row.0, party: row.1, rsvp: row.2)
            guest.meal = row.3
            guest.isChild = row.4
            guest.dietary = Set(row.5)
            guest.table = row.6
            if row.0 == "Noah Levin" { guest.allergyNotes = "Tree nuts and peanuts" }
            guest.event = event
            context.insert(guest)
        }
    }
}

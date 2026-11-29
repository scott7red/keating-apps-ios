import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct GuestsView: View {
    @Environment(\.modelContext) private var context
    let event: PlannedEvent
    @State private var search = ""
    @State private var filter: RSVP? = nil
    @State private var showAdd = false
    @State private var showImport = false
    @State private var editing: Guest?

    private var filtered: [Guest] {
        event.allGuests.filter { guest in
            (filter == nil || guest.rsvp == filter) &&
            (search.isEmpty || guest.name.localizedCaseInsensitiveContains(search) || guest.party.localizedCaseInsensitiveContains(search))
        }
    }

    private var households: [(name: String, guests: [Guest])] {
        Dictionary(grouping: filtered, by: { $0.displayParty })
            .map { ($0.key, $0.value.sorted { $0.name < $1.name }) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip(nil, "All \(event.allGuests.count)")
                        ForEach(RSVP.allCases) { rsvp in
                            chip(rsvp, "\(rsvp.short) \(event.allGuests.filter { $0.rsvp == rsvp }.count)")
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            }
            if event.allGuests.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No guests yet").font(.headline)
                        Text("Add households one at a time, or import the whole list from a spreadsheet (CSV) or by pasting names.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
            }
            ForEach(households, id: \.name) { household in
                Section(household.name) {
                    ForEach(household.guests) { guest in
                        Button { editing = guest } label: { GuestRow(guest: guest) }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .leading) {
                                Button { guest.rsvp = .attending } label: { Label("Yes", systemImage: "checkmark") }.tint(.green)
                                Button { guest.rsvp = .declined } label: { Label("No", systemImage: "xmark") }.tint(.gray)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { context.delete(guest) } label: { Label("Delete", systemImage: "trash") }
                            }
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Search guests or households")
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                Button { showAdd = true } label: {
                    Label("Add household", systemImage: "person.badge.plus").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button { showImport = true } label: {
                    Label("Import", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.bar)
        }
        .sheet(isPresented: $showAdd) { AddHouseholdSheet(event: event) }
        .sheet(isPresented: $showImport) { ImportSheet(event: event) }
        .sheet(item: $editing) { guest in GuestEditor(guest: guest, event: event) }
    }

    private func chip(_ value: RSVP?, _ title: String) -> some View {
        Button { filter = value } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(filter == value ? Theme.accent : Color(.secondarySystemBackground), in: Capsule())
                .foregroundStyle(filter == value ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

struct GuestRow: View {
    let guest: Guest

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: guest.rsvp.symbol)
                .foregroundStyle(color)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(guest.name).font(.body.weight(.medium))
                    if guest.isChild {
                        Text("child").font(.caption2).padding(.horizontal, 5).background(Color(.tertiarySystemFill), in: Capsule())
                    }
                }
                let parts = [guest.meal, guest.table, guest.dietary.map { $0.label }.sorted().joined(separator: ", ")].filter { !$0.isEmpty }
                if !parts.isEmpty {
                    Text(parts.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if guest.dietary.contains(where: { $0.isAllergy }) || !guest.allergyNotes.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.caption)
            }
        }
        .contentShape(Rectangle())
    }

    private var color: Color {
        switch guest.rsvp {
        case .attending: return .green
        case .declined: return .secondary
        case .maybe: return .orange
        case .invited: return .orange
        }
    }
}

struct GuestEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Bindable var guest: Guest
    let event: PlannedEvent

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $guest.name)
                    TextField("Household / party", text: $guest.party)
                    Toggle("Child", isOn: $guest.isChild)
                }
                Section("RSVP") {
                    Picker("Reply", selection: Binding(get: { guest.rsvp }, set: { guest.rsvp = $0 })) {
                        ForEach(RSVP.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Meal") {
                    Picker("Meal", selection: $guest.meal) {
                        Text("Not chosen yet").tag("")
                        ForEach(event.mealOptions, id: \.self) { Text($0).tag($0) }
                        if !guest.meal.isEmpty && !event.mealOptions.contains(guest.meal) {
                            Text(guest.meal).tag(guest.meal)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section("Dietary needs and allergies") {
                    ForEach(Dietary.allCases) { need in
                        Toggle(need.label, isOn: Binding(
                            get: { guest.dietary.contains(need) },
                            set: { on in
                                var set = guest.dietary
                                if on { set.insert(need) } else { set.remove(need) }
                                guest.dietary = set
                            }))
                    }
                    TextField("Allergy details (e.g. tree nuts, sesame)", text: $guest.allergyNotes, axis: .vertical)
                }
                Section("Seating") {
                    Picker("Table", selection: $guest.table) {
                        Text("No table").tag("")
                        ForEach(event.tables) { Text($0.name).tag($0.name) }
                    }
                }
                Section("Contact") {
                    TextField("Phone", text: $guest.phone).keyboardType(.phonePad)
                    TextField("Email", text: $guest.email).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                    TextField("Notes", text: $guest.notes, axis: .vertical)
                }
                Section {
                    Button("Delete guest", role: .destructive) {
                        context.delete(guest)
                        dismiss()
                    }
                }
            }
            .navigationTitle(guest.name.isEmpty ? "Guest" : guest.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct AddHouseholdSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let event: PlannedEvent

    struct Draft: Identifiable {
        let id = UUID()
        var name = ""
        var isChild = false
        var meal = ""
    }

    @State private var household = ""
    @State private var rsvp: RSVP = .invited
    @State private var people: [Draft] = [Draft()]
    @State private var phone = ""
    @State private var email = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Household name (e.g. The Cohen family)", text: $household)
                    Picker("Reply", selection: $rsvp) {
                        ForEach(RSVP.allCases) { Text($0.label).tag($0) }
                    }
                }
                Section("People on this invitation") {
                    ForEach($people) { $person in
                        VStack(alignment: .leading) {
                            TextField("Full name", text: $person.name)
                            HStack {
                                Toggle("Child", isOn: $person.isChild).fixedSize()
                                Spacer()
                                Picker("Meal", selection: $person.meal) {
                                    Text("Meal later").tag("")
                                    ForEach(event.mealOptions, id: \.self) { Text($0).tag($0) }
                                }
                                .labelsHidden()
                            }
                        }
                    }
                    .onDelete { people.remove(atOffsets: $0) }
                    Button { people.append(Draft()) } label: { Label("Add another person", systemImage: "plus") }
                }
                Section("Contact (optional)") {
                    TextField("Phone", text: $phone).keyboardType(.phonePad)
                    TextField("Email", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                }
            }
            .navigationTitle("Add household")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: save)
                        .disabled(!people.contains { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty })
                }
            }
        }
    }

    private func save() {
        let named = people.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
        let party = household.trimmingCharacters(in: .whitespaces).isEmpty && named.count > 1 ? named[0].name : household
        for person in named {
            let guest = Guest(name: person.name.trimmingCharacters(in: .whitespaces), party: party, rsvp: rsvp)
            guest.isChild = person.isChild
            guest.meal = person.meal
            guest.phone = phone
            guest.email = email
            guest.event = event
            context.insert(guest)
        }
        dismiss()
    }
}

struct ImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let event: PlannedEvent
    @State private var pasted = ""
    @State private var showFile = false
    @State private var result: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { showFile = true } label: {
                        Label("Choose a spreadsheet (CSV) file", systemImage: "doc")
                    }
                } footer: {
                    Text("Export the guest list from Excel, Numbers or Google Sheets as CSV. Columns Headcount understands: Name, Household (or Party / Group), RSVP, Meal, Child, Dietary, Allergies, Table, Phone, Email, Notes. Only Name is required.")
                }
                Section {
                    TextEditor(text: $pasted)
                        .frame(minHeight: 160)
                        .font(.body.monospaced())
                    Button("Add these names", action: importPasted)
                        .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("Or paste names")
                } footer: {
                    Text("One person per line. To group a household, add a comma and the household: \"Ruth Levin, Levin family\".")
                }
                if let result {
                    Section { Text(result).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Import guests")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fileImporter(isPresented: $showFile, allowedContentTypes: [.commaSeparatedText, .plainText, .text]) { outcome in
                switch outcome {
                case .success(let url): importFile(url)
                case .failure(let error): result = "Couldn't open the file: \(error.localizedDescription)"
                }
            }
        }
    }

    private func importPasted() {
        var count = 0
        for line in pasted.components(separatedBy: .newlines) {
            let parts = line.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let name = parts.first, !name.isEmpty else { continue }
            add(Guest(name: name, party: parts.count > 1 ? parts[1] : ""))
            count += 1
        }
        pasted = ""
        result = "Added \(count) guests."
    }

    private func importFile(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count < 5_000_000,
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            result = "Couldn't read that file. Save it as CSV (UTF-8) and try again."
            return
        }
        let rows = CSV.parse(text)
        guard let header = rows.first else { result = "The file is empty."; return }
        let keys = header.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        func column(_ names: [String]) -> Int? { keys.firstIndex { key in names.contains { key.contains($0) } } }
        let nameCol = column(["name", "guest"]) ?? 0
        let partyCol = column(["household", "party", "group", "family"])
        let rsvpCol = column(["rsvp", "status", "attending", "reply"])
        let mealCol = column(["meal", "entree", "entrée", "food"])
        let childCol = column(["child", "kid"])
        let dietCol = column(["diet"])
        let allergyCol = column(["allerg"])
        let tableCol = column(["table"])
        let phoneCol = column(["phone", "mobile", "cell"])
        let emailCol = column(["email", "e-mail"])
        let notesCol = column(["note"])
        var count = 0
        for row in rows.dropFirst().prefix(5000) {
            func value(_ col: Int?) -> String { guard let col, col < row.count else { return "" }; return row[col].trimmingCharacters(in: .whitespaces) }
            let name = value(nameCol)
            guard !name.isEmpty else { continue }
            let guest = Guest(name: String(name.prefix(120)), party: String(value(partyCol).prefix(120)))
            let reply = value(rsvpCol).lowercased()
            if ["yes", "y", "attending", "accepted", "accept", "coming", "1", "true"].contains(reply) { guest.rsvp = .attending }
            else if ["no", "n", "declined", "decline", "regrets", "not attending", "0", "false"].contains(reply) { guest.rsvp = .declined }
            else if reply.contains("maybe") || reply.contains("tentative") { guest.rsvp = .maybe }
            let meal = value(mealCol)
            guest.meal = event.mealOptions.first { $0.caseInsensitiveCompare(meal) == .orderedSame } ?? String(meal.prefix(60))
            guest.isChild = ["yes", "y", "true", "1", "child", "kid"].contains(value(childCol).lowercased())
            let diet = (value(dietCol) + " " + value(allergyCol)).lowercased()
            var needs = Set<Dietary>()
            if diet.contains("vegetarian") { needs.insert(.vegetarian) }
            if diet.contains("vegan") || diet.contains("plant") { needs.insert(.vegan) }
            if diet.contains("kosher") { needs.insert(.kosher) }
            if diet.contains("halal") { needs.insert(.halal) }
            if diet.contains("gluten") || diet.contains("celiac") { needs.insert(.glutenFree) }
            if diet.contains("dairy") || diet.contains("lactose") { needs.insert(.dairyFree) }
            if diet.contains("nut") || diet.contains("peanut") { needs.insert(.nutAllergy) }
            if diet.contains("shellfish") || diet.contains("shrimp") { needs.insert(.shellfishAllergy) }
            guest.dietary = needs
            guest.allergyNotes = String(value(allergyCol).prefix(300))
            let table = value(tableCol)
            if !table.isEmpty {
                guest.table = table
                if !event.tables.contains(where: { $0.name == table }) { event.tables.append(TableSpec(name: table, capacity: 10)) }
            }
            guest.phone = String(value(phoneCol).prefix(40))
            guest.email = String(value(emailCol).prefix(120))
            guest.notes = String(value(notesCol).prefix(500))
            add(guest)
            count += 1
        }
        result = "Imported \(count) guests from \(url.lastPathComponent)."
    }

    private func add(_ guest: Guest) {
        guest.event = event
        context.insert(guest)
    }
}

/// A small, forgiving CSV reader (quoted fields, commas, semicolons or tabs).
enum CSV {
    static func parse(_ text: String) -> [[String]] {
        let firstLine = text.prefix { $0 != "\n" && $0 != "\r" }
        let candidates: [Character] = [",", ";", "\t"]
        let delimiter: Character = candidates.max { a, b in
            firstLine.filter { $0 == a }.count < firstLine.filter { $0 == b }.count
        } ?? ","
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { field.append("\""); i += 1 } else { inQuotes = false }
                } else {
                    field.append(c)
                }
            } else if c == "\"" {
                inQuotes = true
            } else if c == delimiter {
                row.append(field); field = ""
            } else if c == "\n" {
                row.append(field); field = ""
                if !row.allSatisfy({ $0.isEmpty }) { rows.append(row) }
                row = []
            } else {
                field.append(c)
            }
            i += 1
        }
        row.append(field)
        if !row.allSatisfy({ $0.isEmpty }) { rows.append(row) }
        return rows
    }
}

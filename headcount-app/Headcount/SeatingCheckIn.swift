import SwiftData
import SwiftUI
import UIKit

struct SeatingView: View {
    @Bindable var event: PlannedEvent
    @State private var showAddTables = false

    var body: some View {
        let stats = EventStats(event: event)
        List {
            if event.tables.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No tables yet").font(.headline)
                        Text("Add the tables from the floor plan, then give each confirmed guest a seat. The counts and the caterer report update as you go.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
            } else {
                Section {
                    HStack {
                        Text("Seated")
                        Spacer()
                        Text("\(stats.attending.count - stats.unseated.count) of \(stats.attending.count) confirmed")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Seats available")
                        Spacer()
                        Text("\(event.tables.reduce(0) { $0 + $1.capacity })").foregroundStyle(.secondary)
                    }
                }
            }
            ForEach(event.tables) { table in
                let seated = stats.seated(at: table.name)
                Section {
                    ForEach(seated) { guest in
                        GuestSeatRow(guest: guest, event: event)
                    }
                    if seated.isEmpty {
                        Text("Nobody seated yet").font(.subheadline).foregroundStyle(.secondary)
                    }
                } header: {
                    HStack {
                        Text(table.name)
                        Spacer()
                        Text("\(seated.count)/\(table.capacity)")
                            .foregroundStyle(seated.count > table.capacity ? Color.red : Color.secondary)
                        Menu {
                            Stepper("Seats: \(table.capacity)", value: capacityBinding(table), in: 1...40)
                            Button("Remove table", role: .destructive) { remove(table) }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
            }
            if !event.tables.isEmpty && !stats.unseated.isEmpty {
                Section("Not seated yet (\(stats.unseated.count))") {
                    ForEach(stats.unseated) { guest in
                        GuestSeatRow(guest: guest, event: event)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button { showAddTables = true } label: {
                Label("Add tables", systemImage: "plus.circle").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.bar)
        }
        .sheet(isPresented: $showAddTables) { AddTablesSheet(event: event) }
    }

    private func capacityBinding(_ table: TableSpec) -> Binding<Int> {
        Binding(
            get: { event.tables.first { $0.id == table.id }?.capacity ?? table.capacity },
            set: { value in
                if let i = event.tables.firstIndex(where: { $0.id == table.id }) { event.tables[i].capacity = value }
            })
    }

    private func remove(_ table: TableSpec) {
        for guest in event.allGuests where guest.table == table.name { guest.table = "" }
        event.tables.removeAll { $0.id == table.id }
    }
}

private struct GuestSeatRow: View {
    @Bindable var guest: Guest
    let event: PlannedEvent

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(guest.name)
                Text([guest.displayParty, guest.meal].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button("No table") { guest.table = "" }
                ForEach(event.tables) { table in
                    Button(table.name) { guest.table = table.name }
                }
            } label: {
                Text(guest.table.isEmpty ? "Seat" : guest.table)
                    .font(.subheadline.weight(.semibold))
            }
        }
    }
}

private struct AddTablesSheet: View {
    @Environment(\.dismiss) private var dismiss
    let event: PlannedEvent
    @State private var count = 10
    @State private var seats = 8
    @State private var prefix = "Table"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper("How many tables: \(count)", value: $count, in: 1...100)
                    Stepper("Seats at each: \(seats)", value: $seats, in: 1...40)
                    TextField("Name", text: $prefix)
                } footer: {
                    Text("They're numbered after the tables you already have, for example \"\(prefix) \(event.tables.count + 1)\". You can rename a table by removing and re-adding it, or change its seats from its menu.")
                }
            }
            .navigationTitle("Add tables")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let start = event.tables.count + 1
                        let base = prefix.trimmingCharacters(in: .whitespaces).isEmpty ? "Table" : prefix
                        for n in start..<(start + count) {
                            var name = "\(base) \(n)"
                            while event.tables.contains(where: { $0.name == name }) { name += "+" }
                            event.tables.append(TableSpec(name: name, capacity: seats))
                        }
                        dismiss()
                    }
                }
            }
        }
    }
}

struct CheckInView: View {
    let event: PlannedEvent
    @State private var search = ""
    @State private var showAll = false

    var body: some View {
        let stats = EventStats(event: event)
        let pool = showAll ? event.allGuests.filter { $0.rsvp != .declined } : stats.attending
        let list = pool.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.party.localizedCaseInsensitiveContains(search) }
        List {
            Section {
                VStack(spacing: 6) {
                    Text("\(stats.checkedIn) of \(stats.attending.count)")
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("confirmed guests have arrived")
                        .font(.subheadline).foregroundStyle(.secondary)
                    ProgressView(value: Double(stats.checkedIn), total: Double(max(stats.attending.count, 1)))
                        .tint(.green)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                Toggle("Also show guests who didn't confirm", isOn: $showAll)
            }
            Section {
                ForEach(list) { guest in
                    CheckInRow(guest: guest)
                }
            }
        }
        .searchable(text: $search, prompt: "Find a guest")
    }
}

private struct CheckInRow: View {
    @Bindable var guest: Guest

    var body: some View {
        Button {
            guest.checkedIn.toggle()
            if guest.checkedIn && guest.rsvp != .attending { guest.rsvp = .attending }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: guest.checkedIn ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(guest.checkedIn ? Color.green : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(guest.name).font(.body.weight(.medium))
                    Text([guest.table, guest.meal, guest.rsvp == .attending ? "" : guest.rsvp.label].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if guest.dietary.contains(where: { $0.isAllergy }) || !guest.allergyNotes.isEmpty {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

import SwiftData
import SwiftUI
import UIKit

struct EventDetailView: View {
    @Bindable var event: PlannedEvent
    @State private var pane: Pane = .overview
    @State private var showEdit = false

    enum Pane: String, CaseIterable, Identifiable {
        case overview = "Overview", guests = "Guests", seating = "Seating", checkIn = "Check-in"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $pane) {
                ForEach(Pane.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            switch pane {
            case .overview: OverviewView(event: event)
            case .guests: GuestsView(event: event)
            case .seating: SeatingView(event: event)
            case .checkIn: CheckInView(event: event)
            }
        }
        .navigationTitle(event.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { showEdit = true }
            }
        }
        .sheet(isPresented: $showEdit) { NewEventSheet(editing: event) }
    }
}

// MARK: Overview

struct OverviewView: View {
    let event: PlannedEvent

    var body: some View {
        let stats = EventStats(event: event)
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Label(event.date.formatted(date: .complete, time: .shortened), systemImage: "calendar")
                    if !event.venue.isEmpty { Label(event.venue, systemImage: "mappin.and.ellipse") }
                    if !event.client.isEmpty { Label(event.client, systemImage: "person") }
                    if let deadline = event.rsvpDeadline {
                        Label("RSVP by \(deadline.formatted(date: .abbreviated, time: .omitted))", systemImage: "envelope.badge")
                            .foregroundStyle(deadline < Date() && !stats.pending.isEmpty ? Color.red : Color.primary)
                    }
                }
                .font(.subheadline)
            }

            Section("Headcount") {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    Tile(value: stats.attending.count, label: "Coming", detail: "\(stats.adults) adults · \(stats.children) kids", color: .green)
                    Tile(value: stats.pending.count, label: "No reply yet", detail: stats.maybe.isEmpty ? "" : "+ \(stats.maybe.count) maybe", color: .orange)
                    Tile(value: stats.declined.count, label: "Declined", detail: "", color: .secondary)
                    Tile(value: stats.guests.count, label: "Invited", detail: "\(stats.parties) households", color: Theme.accent)
                }
                .padding(.vertical, 4)
            }

            Section {
                ForEach(stats.mealCounts, id: \.meal) { row in
                    HStack {
                        Text(row.meal)
                            .foregroundStyle(row.meal == "No choice yet" ? Color.red : Color.primary)
                        Spacer()
                        Text("\(row.count)").font(.headline).monospacedDigit()
                    }
                }
                HStack {
                    Text("Total plates to order")
                    Spacer()
                    Text("\(stats.withBuffer(stats.attending.count))").font(.headline).monospacedDigit()
                }
            } header: {
                Text("Meals (confirmed guests)")
            } footer: {
                Text("Includes \(event.bufferPercent)% extra over the \(stats.attending.count) confirmed guests. Change it under Edit.")
            }

            Section("Dietary needs and allergies") {
                if stats.dietaryCounts.isEmpty && stats.allergyNotes.isEmpty {
                    Text("None recorded for confirmed guests.").foregroundStyle(.secondary)
                }
                ForEach(stats.dietaryCounts, id: \.need) { row in
                    DisclosureGroup {
                        ForEach(row.guests) { guest in
                            Text(guest.name + (guest.table.isEmpty ? "" : " · \(guest.table)"))
                                .font(.subheadline)
                        }
                    } label: {
                        HStack {
                            if row.need.isAllergy {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                            }
                            Text(row.need.label)
                            Spacer()
                            Text("\(row.guests.count)").font(.headline).monospacedDigit()
                        }
                    }
                }
                ForEach(stats.allergyNotes) { guest in
                    VStack(alignment: .leading) {
                        Text(guest.name).font(.subheadline.weight(.semibold))
                        Text(guest.allergyNotes).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }

            Section("To do") {
                if stats.pending.isEmpty && stats.missingMeal.isEmpty && stats.unseated.isEmpty {
                    Label("Everyone has replied, chosen a meal and has a seat.", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                }
                if !stats.pending.isEmpty {
                    Label("\(stats.pending.count) guests haven't replied", systemImage: "envelope.open")
                }
                if !stats.missingMeal.isEmpty {
                    Label("\(stats.missingMeal.count) confirmed guests have no meal choice", systemImage: "fork.knife")
                }
                if !event.tables.isEmpty && !stats.unseated.isEmpty {
                    Label("\(stats.unseated.count) confirmed guests have no table", systemImage: "chair")
                }
                ShareLink(item: Reports.rsvpRequest(for: event)) {
                    Label("Send an RSVP request", systemImage: "paperplane")
                }
            }

            Section("Share") {
                ShareLink(item: Reports.catererReport(for: event)) {
                    Label("Share caterer report", systemImage: "doc.text")
                }
                Button {
                    Reports.print(Reports.catererReport(for: event), title: event.name)
                } label: {
                    Label("Print caterer report", systemImage: "printer")
                }
                if let csv = Reports.guestCSV(for: event) {
                    ShareLink(item: csv) {
                        Label("Export guest list (spreadsheet)", systemImage: "tablecells")
                    }
                }
            }
        }
    }
}

private struct Tile: View {
    let value: Int
    let label: String
    let detail: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)")
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .monospacedDigit()
            Text(label).font(.subheadline.weight(.semibold))
            Text(detail.isEmpty ? " " : detail).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: Reports

enum Reports {
    static func catererReport(for event: PlannedEvent) -> String {
        let stats = EventStats(event: event)
        var lines: [String] = []
        lines.append(event.name)
        lines.append(event.date.formatted(date: .complete, time: .shortened))
        if !event.venue.isEmpty { lines.append(event.venue) }
        lines.append("")
        lines.append("CONFIRMED GUESTS: \(stats.attending.count) (\(stats.adults) adults, \(stats.children) children)")
        lines.append("Plates to prepare with \(event.bufferPercent)% extra: \(stats.withBuffer(stats.attending.count))")
        if !stats.pending.isEmpty || !stats.maybe.isEmpty {
            lines.append("Still waiting on: \(stats.pending.count) no reply, \(stats.maybe.count) maybe")
        }
        lines.append("")
        lines.append("MEALS")
        for row in stats.mealCounts { lines.append("  \(row.meal): \(row.count)") }
        lines.append("")
        lines.append("DIETARY NEEDS AND ALLERGIES")
        if stats.dietaryCounts.isEmpty && stats.allergyNotes.isEmpty { lines.append("  None recorded") }
        for row in stats.dietaryCounts {
            let names = row.guests.map { $0.name + ($0.table.isEmpty ? "" : " (\($0.table))") }.joined(separator: ", ")
            lines.append("  \(row.need.label): \(row.guests.count) - \(names)")
        }
        for guest in stats.allergyNotes {
            lines.append("  Note for \(guest.name)\(guest.table.isEmpty ? "" : " (\(guest.table))"): \(guest.allergyNotes)")
        }
        if !event.tables.isEmpty {
            lines.append("")
            lines.append("TABLES")
            for table in event.tables {
                let seated = stats.seated(at: table.name)
                let meals = Dictionary(grouping: seated, by: { $0.meal.isEmpty ? "No choice" : $0.meal })
                    .map { "\($0.value.count) \($0.key)" }
                    .sorted()
                    .joined(separator: ", ")
                lines.append("  \(table.name): \(seated.count) of \(table.capacity) seats" + (meals.isEmpty ? "" : " - \(meals)"))
            }
            if !stats.unseated.isEmpty { lines.append("  Not seated yet: \(stats.unseated.count)") }
        }
        lines.append("")
        lines.append("Made with Headcount")
        return lines.joined(separator: "\n")
    }

    static func rsvpRequest(for event: PlannedEvent) -> String {
        var text = "You're invited to \(event.name) on \(event.date.formatted(date: .long, time: .shortened))"
        if !event.venue.isEmpty { text += " at \(event.venue)" }
        text += ".\n\nPlease reply"
        if let deadline = event.rsvpDeadline { text += " by \(deadline.formatted(date: .long, time: .omitted))" }
        text += " with:\n1. The name of each person attending\n"
        if !event.mealOptions.isEmpty {
            text += "2. Each person's meal: \(event.mealOptions.joined(separator: ", "))\n3. Any allergies or dietary needs (for example kosher, vegan, nut allergy)\n"
        } else {
            text += "2. Any allergies or dietary needs\n"
        }
        text += "\nThank you!"
        return text
    }

    static func guestCSV(for event: PlannedEvent) -> URL? {
        func cell(_ value: String) -> String {
            var v = value
            if let first = v.first, "=+-@\t\r".contains(first) { v = "'" + v }
            return "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var rows = ["Name,Household,RSVP,Meal,Child,Dietary,Allergy notes,Table,Checked in,Phone,Email,Notes"]
        for g in event.allGuests {
            rows.append([g.name, g.party, g.rsvp.label, g.meal, g.isChild ? "Yes" : "No",
                         g.dietary.map { $0.label }.sorted().joined(separator: "; "), g.allergyNotes, g.table,
                         g.checkedIn ? "Yes" : "No", g.phone, g.email, g.notes].map(cell).joined(separator: ","))
        }
        let safeName = event.name.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName.isEmpty ? "guests" : safeName)-guests.csv")
        do {
            try rows.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    @MainActor
    static func print(_ text: String, title: String) {
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = title
        info.outputType = .general
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        let formatter = UISimpleTextPrintFormatter(text: text)
        formatter.font = UIFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        formatter.perPageContentInsets = UIEdgeInsets(top: 48, left: 48, bottom: 48, right: 48)
        controller.printFormatter = formatter
        _ = controller.present(animated: true, completionHandler: nil)
    }
}

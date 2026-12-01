import SwiftUI
import SwiftData

struct EditAssignmentView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @Query private var all: [Assignment]
    let assignment: Assignment?

    @State private var title = ""
    @State private var course = ""
    @State private var hasDue = true
    @State private var due = Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: Date().addingTimeInterval(86400)) ?? Date()
    @State private var notes = ""
    @State private var missing = false

    private var courses: [String] { Array(Set(all.map(\.course).filter { !$0.isEmpty })).sorted() }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title)
                    TextField("Class", text: $course)
                    if !courses.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(courses, id: \.self) { c in Chip(c, on: course == c, dot: Orbit.color(for: c)) { course = c } }
                            }
                        }
                    }
                }
                Section {
                    Toggle("Has a due date", isOn: $hasDue)
                    if hasDue { DatePicker("Due", selection: $due) }
                    Toggle("Missing / late", isOn: $missing)
                }
                Section("Notes") { TextField("Optional", text: $notes, axis: .vertical).lineLimit(2...6) }
                if let a = assignment {
                    Section {
                        LabeledContent("Source", value: a.source.label)
                        if let u = a.url { Link("Open in \(a.source.label)", destination: u) }
                        Button(a.isDone ? "Mark not done" : "Mark done") { a.setDone(!a.isDone); try? ctx.save(); dismiss() }
                        if a.source == .manual {
                            Button("Delete", role: .destructive) { ctx.delete(a); try? ctx.save(); dismiss() }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(assignment == nil ? "New assignment" : "Edit assignment")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear(perform: load)
        }
        #if os(macOS)
        .frame(width: 460, height: 520)
        #endif
    }

    private func load() {
        guard let a = assignment else { return }
        title = a.title; course = a.course; notes = a.notes ?? ""; missing = a.isMissing
        if let d = a.due { due = d; hasDue = true } else { hasDue = false }
    }

    private func save() {
        let t = title.trimmingCharacters(in: .whitespaces)
        let c = course.trimmingCharacters(in: .whitespaces)
        if let a = assignment {
            a.title = t; a.course = c; a.due = hasDue ? due : nil
            a.notes = notes.isEmpty ? nil : notes; a.isMissing = missing; a.updatedAt = Date()
        } else {
            let a = Assignment(title: t, course: c.isEmpty ? "Personal" : c, due: hasDue ? due : nil, source: .manual, isMissing: missing)
            a.notes = notes.isEmpty ? nil : notes
            ctx.insert(a)
        }
        try? ctx.save()
        dismiss()
    }
}

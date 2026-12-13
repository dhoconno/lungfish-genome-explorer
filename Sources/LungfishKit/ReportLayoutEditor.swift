import SwiftUI
import LungfishWorkflow

/// Changes are local until the user saves a new, immutable copy.
struct ReportLayoutEditor: View {
    struct Draft {
        let name: String
        let columns: [ReportPreset.Column]
    }

    @Environment(\.dismiss) private var dismiss
    @State private var columns: [ReportPreset.Column]
    @State private var hidden: Set<String> = []
    @State private var name = ""
    let save: (Draft) -> Void

    init(columns: [ReportPreset.Column], save: @escaping (Draft) -> Void) {
        _columns = State(initialValue: columns)
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading) {
            Text("Save a layout copy").font(.headline)
            TextField("Layout name", text: $name)
            Text("Choose columns, edit headings and change workbook widths in characters.")
            List {
                ForEach($columns, id: \.field) { $column in
                    HStack {
                        Toggle(column.field, isOn: Binding(
                            get: { !hidden.contains(column.field) },
                            set: { visible in
                                if visible { hidden.remove(column.field) } else { hidden.insert(column.field) }
                            }
                        )).frame(width: 150, alignment: .leading)
                        TextField("Heading", text: $column.title)
                        TextField("Width", value: Binding(
                            get: { column.width ?? 16 },
                            set: { column.width = $0 }
                        ), format: .number).frame(width: 64)
                        Toggle("Number", isOn: $column.number)
                        Button("↑") { move(column.field, by: -1) }
                            .accessibilityLabel("Move \(column.field) up").disabled(column.field == columns.first?.field)
                        Button("↓") { move(column.field, by: 1) }
                            .accessibilityLabel("Move \(column.field) down").disabled(column.field == columns.last?.field)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Copy") {
                    save(Draft(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                               columns: columns.filter { !hidden.contains($0.field) }))
                    dismiss()
                }.keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hidden.count == columns.count)
            }
        }.padding(18).frame(width: 640, height: 440)
    }

    private func move(_ field: String, by delta: Int) {
        guard let i = columns.firstIndex(where: { $0.field == field }), columns.indices.contains(i + delta) else { return }
        columns.swapAt(i, i + delta)
    }
}

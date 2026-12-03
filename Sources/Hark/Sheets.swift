import HarkCore
import SwiftUI

/// ⌘K: pick a code by typing. Return applies the first match, or creates a code
/// with the typed name if nothing matches exactly.
struct CodePickerSheet: View {
    @Environment(ProjectModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let matches = model.pickerCodes(model.codeQuery)
        let query = model.codeQuery.trimmingCharacters(in: .whitespaces)
        let exact = matches.first { $0.name.caseInsensitiveCompare(query) == .orderedSame }

        VStack(alignment: .leading, spacing: 12) {
            Text(model.codeTargetPreview)
                .font(.callout)
                .italic()
                .lineLimit(3)
                .foregroundStyle(.secondary)

            TextField("Type a code name…", text: $model.codeQuery)
                .textFieldStyle(.roundedBorder)
                .font(.title3)
                .onSubmit {
                    if let exact { model.commitCodePicker(exact.id) }
                    else if !query.isEmpty, matches.count == 1, query.count >= 3 { model.commitCodePicker(matches[0].id) }
                    else { model.commitCodePicker(nil) }
                }

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if !query.isEmpty, exact == nil {
                        PickerRow(color: Code.palette[model.codes.count % Code.palette.count],
                                  title: "Create “\(query)”",
                                  detail: model.pickerGroupID.flatMap(model.group).map { "in \($0.name)" } ?? "",
                                  systemImage: "plus.circle.fill") {
                            model.commitCodePicker(nil)
                        }
                    }
                    if query.isEmpty {
                        ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                            PickerHeader(title: section.title)
                            ForEach(section.codes) { code in row(code) }
                        }
                    } else {
                        ForEach(matches) { code in row(code, showGroup: true) }
                    }
                    if matches.isEmpty && query.isEmpty {
                        Text("No codes yet. Type a name to create your first one.")
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    }
                }
            }
            .frame(height: 220)

            HStack(spacing: 10) {
                Text("Return applies · Esc cancels").font(.caption).foregroundStyle(.tertiary).lineLimit(1).fixedSize()
                Spacer()
                if !model.groups.isEmpty {
                    Picker("New codes go in:", selection: $model.pickerGroupID) {
                        Text("No group").tag(UUID?.none)
                        Divider()
                        ForEach(model.groups) { g in Text(g.name).tag(Optional(g.id)) }
                    }
                    .font(.caption)
                    .controlSize(.small)
                    .fixedSize()
                    .help("The group a newly created code is filed under")
                }
                Button("Cancel") { model.codeTarget = nil }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .frame(width: 460)
    }

    /// Recent codes first, then the codebook by group.
    private var sections: [(title: String, codes: [Code])] {
        let recent = model.recentCodeIDs.compactMap(model.code)
        let byName: ([Code]) -> [Code] = { $0.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }
        var out: [(String, [Code])] = []
        if !recent.isEmpty && model.codes.count > 6 { out.append(("Recent", recent)) }
        for g in model.groups {
            let cs = model.codes(inGroup: g.id)
            if !cs.isEmpty { out.append((g.name, byName(cs))) }
        }
        let loose = model.codes(inGroup: nil)
        if !loose.isEmpty { out.append((model.groups.isEmpty ? (out.isEmpty ? "" : "All codes") : "No group", byName(loose))) }
        return out
    }

    private func row(_ code: Code, showGroup: Bool = false) -> some View {
        let group = showGroup ? code.groupID.flatMap(model.group)?.name : nil
        return PickerRow(color: code.color, title: code.name,
                         detail: [group, "\(model.count(of: code))"].compactMap { $0 }.joined(separator: " · "),
                         isRecent: model.recentCodeIDs.first == code.id) {
            model.commitCodePicker(code.id)
        }
    }
}

private struct PickerHeader: View {
    let title: String

    var body: some View {
        if !title.isEmpty {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.top, 8)
                .padding(.bottom, 2)
        }
    }
}

private struct PickerRow: View {
    let color: Color
    let title: String
    var detail = ""
    var systemImage: String?
    var isRecent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage).foregroundStyle(color)
                } else {
                    Circle().fill(color).frame(width: 10, height: 10)
                }
                Text(title)
                if isRecent { Text("last used").font(.caption2).foregroundStyle(.tertiary) }
                Spacer()
                Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Color.primary.opacity(0.0001))
    }
}

/// Review on-device AI code suggestions before anything is applied.
struct SuggestionsSheet: View {
    @Environment(ProjectModel.self) private var model

    var body: some View {
        if let review = model.suggestionReview {
            VStack(alignment: .leading, spacing: 12) {
                Text("Suggested codes").font(.title2.weight(.semibold))
                Text("From Apple's on-device model. Nothing leaves this Mac. Untick anything that doesn't fit; only ticked suggestions are applied.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                if review.isRunning {
                    HStack {
                        ProgressView(value: review.progress).frame(width: 200)
                        Text("Reading the document…").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 200)
                } else if let error = review.error {
                    Text(error).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    List {
                        let groups = Dictionary(grouping: review.suggestions, by: \.codeName)
                        ForEach(groups.keys.sorted(), id: \.self) { name in
                            Section {
                                ForEach(groups[name] ?? []) { s in
                                    Toggle(isOn: Binding(
                                        get: { model.suggestionReview?.accepted.contains(s.id) ?? false },
                                        set: { on in
                                            if on { model.suggestionReview?.accepted.insert(s.id) }
                                            else { model.suggestionReview?.accepted.remove(s.id) }
                                        }
                                    )) {
                                        Text("“\(s.quote)”").font(.callout)
                                    }
                                }
                            } header: {
                                HStack {
                                    Text(name)
                                    if model.codes.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                                        Text("existing code").font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    .frame(minHeight: 300)
                }

                HStack {
                    Spacer()
                    Button("Cancel") { model.suggestionReview = nil }
                        .keyboardShortcut(.cancelAction)
                    Button("Apply \(review.accepted.count)") { model.applySuggestions() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(review.isRunning || review.accepted.isEmpty)
                }
            }
            .padding(20)
            .frame(width: 560)
        }
    }
}

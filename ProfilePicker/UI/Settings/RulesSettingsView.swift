import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct RulesSettingsView: View {
    @Bindable var state: AppState
    @State private var selection: Rule.ID?
    @State private var editing: Rule?
    @State private var isNewRule = false
    @State private var testURL = ""
    @State private var testSource: String?
    @State private var useCustomTestDate = false
    @State private var testDate = Date()
    @State private var showingTimePopover = false
    @State private var useCustomTestLocation = false
    @State private var testLatitude = ""
    @State private var testLongitude = ""
    @State private var showingLocationPopover = false

    var body: some View {
        // A finite frame keeps the List from claiming an enormous ideal height; without it the
        // pane grows past the window and the buttons below the list end up off-screen.
        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: 12) {
                Text("Rules are checked from top to bottom; the first match wins. Drag to reorder. "
                     + "When nothing matches: \(state.describe(state.config.fallback)) (change this in General).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                List(selection: $selection) {
                    ForEach($state.config.rules) { $rule in
                        RuleRow(rule: $rule, summary: summary(of: rule))
                            .tag(rule.id)
                    }
                    .onMove { state.config.rules.move(fromOffsets: $0, toOffset: $1) }
                }
                .listStyle(.bordered)
                .alternatingRowBackgrounds()
                .frame(minHeight: 100)
                .overlay {
                    if state.config.rules.isEmpty {
                        Text("No rules yet. Add one with +, or choose “Always…” in the picker.")
                            .foregroundStyle(.secondary)
                    }
                }
                .contextMenu(forSelectionType: Rule.ID.self) { ids in
                    if let id = ids.first, let rule = rule(id) {
                        Button("Edit…") { edit(rule) }
                        Button("Duplicate") { duplicate(rule) }
                        Divider()
                        Button("Delete", role: .destructive) { delete(id) }
                    }
                } primaryAction: { ids in
                    if let id = ids.first, let rule = rule(id) { edit(rule) }
                }

                HStack(spacing: 6) {
                    Button { addRule() } label: { Image(systemName: "plus").frame(width: 16) }
                        .help("Add a rule")
                    Button {
                        if let selection { delete(selection) }
                    } label: { Image(systemName: "minus").frame(width: 16) }
                        .help("Delete the selected rule")
                        .disabled(selection == nil)
                    Spacer()
                    Button("Edit…") {
                        if let selection, let rule = rule(selection) { edit(rule) }
                    }
                    .disabled(selection == nil)
                }

                GroupBox("Test a link") {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        GridRow {
                            Text("Link").gridColumnAlignment(.trailing)
                            TextField("Link", text: $testURL, prompt: Text("https://example.com/page"))
                                .labelsHidden()
                        }
                        GridRow {
                            Text("Clicked in")
                            HStack(spacing: 8) {
                                SourceAppField(title: nil, bundleID: $testSource, catalog: state.catalog, allowsAny: true)
                                    .fixedSize()
                                if state.config.hasScheduleRules {
                                    testTimeButton
                                }
                                if state.config.hasLocationRules {
                                    testLocationButton
                                }
                            }
                        }
                        GridRow {
                            Text("Result")
                            testResult
                        }
                    }
                    .padding(6)
                }
            }
            .padding(20)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .navigationTitle("Rules")
        .sheet(item: $editing) { rule in
            RuleEditorView(rule: rule, state: state, isNew: isNewRule) { saved in
                if let index = state.config.rules.firstIndex(where: { $0.id == saved.id }) {
                    state.config.rules[index] = saved
                } else {
                    state.config.rules.append(saved)
                }
                selection = saved.id
            }
        }
    }

    private var testContext: RuleContext {
        let date = useCustomTestDate ? testDate : Date()
        let location: GeoCoordinate?
        if useCustomTestLocation {
            if let lat = parseCoordinate(testLatitude),
               let lon = parseCoordinate(testLongitude) {
                let coord = GeoCoordinate(latitude: lat, longitude: lon)
                location = coord.isValid ? coord : nil
            } else {
                location = nil
            }
        } else {
            location = state.locationMonitor.currentLocation
        }
        return RuleContext(date: date, calendar: .current, location: location)
    }

    private var testTimeButton: some View {
        Button {
            showingTimePopover.toggle()
        } label: {
            Label(
                useCustomTestDate ? Self.shortDateFormatter.string(from: testDate) : "Now",
                systemImage: "clock"
            )
        }
        .controlSize(.small)
        .popover(isPresented: $showingTimePopover) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Test at custom time", isOn: $useCustomTestDate)
                DatePicker("Time", selection: $testDate, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .disabled(!useCustomTestDate)
                HStack(spacing: 6) {
                    Button("Weekday 10:00") {
                        setTestTime(weekday: .wednesday, hour: 10, minute: 0)
                    }
                    Button("Evening 20:00") {
                        setTestTime(weekday: .wednesday, hour: 20, minute: 0)
                    }
                    Button("Weekend 14:00") {
                        setTestTime(weekday: .saturday, hour: 14, minute: 0)
                    }
                }
                .controlSize(.small)
            }
            .padding(12)
            .frame(width: 280)
        }
    }

    private var testLocationButton: some View {
        let label: String
        if useCustomTestLocation {
            label = "Custom location"
        } else if state.locationMonitor.currentLocation != nil {
            label = "Current location"
        } else {
            label = "No location"
        }
        return Button {
            showingLocationPopover.toggle()
        } label: {
            Label(label, systemImage: "location")
        }
        .controlSize(.small)
        .popover(isPresented: $showingLocationPopover) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Test at custom coordinates", isOn: $useCustomTestLocation)
                HStack(spacing: 8) {
                    TextField("Lat", text: $testLatitude, prompt: Text("50.0755"))
                        .frame(width: 100)
                    TextField("Lon", text: $testLongitude, prompt: Text("14.4378"))
                        .frame(width: 100)
                }
                .disabled(!useCustomTestLocation)

                let presets = savedRuleLocations
                if !presets.isEmpty {
                    Divider()
                    Text("Use coordinates from a rule:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(Array(presets.enumerated()), id: \.offset) { _, region in
                        if let coord = region.coordinate {
                            Button(region.name.isEmpty ? String(format: "%.4f, %.4f", coord.latitude, coord.longitude) : region.name) {
                                useCustomTestLocation = true
                                testLatitude = String(format: "%.6f", coord.latitude)
                                testLongitude = String(format: "%.6f", coord.longitude)
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
            .padding(12)
            .frame(width: 240)
        }
    }

    private var savedRuleLocations: [LocationRegion] {
        var seen = Set<GeoCoordinate>()
        var result: [LocationRegion] = []
        for rule in state.config.rules {
            for condition in rule.conditions where condition.field == .location {
                guard let region = condition.location,
                      let coord = region.coordinate,
                      region.isValid,
                      seen.insert(coord).inserted
                else { continue }
                result.append(region)
            }
        }
        return result
    }

    private func setTestTime(weekday: Weekday, hour: Int, minute: Int) {
        let calendar = Calendar.current
        var components = DateComponents()
        components.weekday = weekday.rawValue
        components.hour = hour
        components.minute = minute
        if let match = calendar.nextDate(after: Date(), matching: components, matchingPolicy: .nextTime) {
            testDate = match
            useCustomTestDate = true
        }
    }

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE HH:mm"
        return f
    }()

    @ViewBuilder
    private var testResult: some View {
        let trimmed = testURL.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, let url = URL(string: trimmed.contains("://") ? trimmed : "https://\(trimmed)") {
            let globalTransformed = URLTransformEngine.apply(
                state.config.urlTransforms,
                to: url,
                sourceBundleID: testSource
            )
            let decision = RuleEngine.decide(
                url: globalTransformed.url,
                sourceBundleID: testSource,
                config: state.config,
                context: testContext
            )
            let ruleTransformed: URLTransformEngine.PipelineResult? = decision.rule.flatMap { matched in
                guard !matched.urlTransforms.isEmpty else { return nil }
                return URLTransformEngine.applyRuleTransforms(
                    matched.urlTransforms,
                    library: state.config.urlTransforms,
                    to: globalTransformed.url,
                    sourceBundleID: testSource
                )
            }
            let finalURL = ruleTransformed?.url ?? globalTransformed.url
            let appliedNames = globalTransformed.appliedTransforms + (ruleTransformed?.appliedTransforms ?? [])
            let firstError = globalTransformed.errors.first ?? ruleTransformed?.errors.first

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(state.describe(decision.action)).fontWeight(.medium)
                    Text(decision.rule.map { "(rule “\($0.name)”)" } ?? "(no rule matches)")
                        .foregroundStyle(.secondary)
                }
                if finalURL.absoluteString != url.absoluteString {
                    Text("URL rewritten by \(appliedNames.joined(separator: " → ")): \(finalURL.absoluteString)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let firstError {
                    Text("\(firstError.pluginName): \(firstError.message)")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(1)
                }
            }
        } else {
            Text("Type a link to see where it would open.")
                .foregroundStyle(.secondary)
        }
    }

    private func rule(_ id: Rule.ID) -> Rule? {
        state.config.rules.first { $0.id == id }
    }

    private func summary(of rule: Rule) -> String {
        let conditions = rule.conditions.map { condition -> String in
            switch condition.field {
            case .sourceApp:
                let names = condition.pattern.split(separator: ",").map {
                    state.catalog.appName(for: $0.trimmingCharacters(in: .whitespaces))
                }
                return "from \(names.joined(separator: " or "))"
            case .host:
                return "host \(condition.pattern)"
            case .url:
                return "URL \(condition.pattern)"
            case .urlRegex:
                return "URL /\(condition.pattern)/"
            case .schedule:
                return condition.schedule?.summary ?? "invalid schedule"
            case .location:
                return condition.location?.summary ?? "invalid location"
            }
        }
        let when = conditions.isEmpty ? "No conditions (never matches)" : conditions.joined(separator: " and ")
        let mutatorNames = rule.urlTransforms.compactMap { item -> String? in
            let name = item.resolve(in: state.config.urlTransforms)?.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return (name?.isEmpty == false) ? name : nil
        }
        if mutatorNames.isEmpty {
            return "\(when) → \(state.describe(rule.action))"
        }
        return "\(when) → [\(mutatorNames.joined(separator: ", "))] → \(state.describe(rule.action))"
    }

    private func addRule() {
        isNewRule = true
        let target: LinkAction = state.catalog.browsers.first.map { .open(target: Target(bundleID: $0.bundleID)) } ?? .showPicker
        editing = Rule(name: "", conditions: [Condition(field: .host, pattern: "")], action: target)
    }

    private func edit(_ rule: Rule) {
        isNewRule = false
        editing = rule
    }

    private func duplicate(_ rule: Rule) {
        var copy = rule
        copy.id = UUID()
        copy.name += " copy"
        copy.conditions = copy.conditions.map {
            Condition(field: $0.field, pattern: $0.pattern, schedule: $0.schedule, location: $0.location)
        }
        copy.urlTransforms = copy.urlTransforms.map { item in
            var duplicated = item
            duplicated.id = UUID()
            if var inline = duplicated.inlineTransform {
                inline.id = UUID()
                duplicated.inlineTransform = inline
            }
            return duplicated
        }
        if let index = state.config.rules.firstIndex(where: { $0.id == rule.id }) {
            state.config.rules.insert(copy, at: index + 1)
        }
    }

    private func delete(_ id: Rule.ID) {
        state.config.rules.removeAll { $0.id == id }
        if selection == id { selection = nil }
    }
}

private struct RuleRow: View {
    @Binding var rule: Rule
    let summary: String

    var body: some View {
        HStack(spacing: 10) {
            Toggle("Enabled", isOn: $rule.isEnabled)
                .labelsHidden()
                .toggleStyle(.checkbox)
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.name.isEmpty ? "Untitled rule" : rule.name)
                    .fontWeight(.medium)
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .opacity(rule.isEnabled ? 1 : 0.5)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Editor

struct RuleEditorView: View {
    private struct InlineEditorTarget: Identifiable {
        let id = UUID()
        var ruleTransformID: RuleTransform.ID?
        var transform: URLTransform
        var isNew: Bool
    }

    @State var rule: Rule
    let state: AppState
    let isNew: Bool
    let onSave: (Rule) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var inlineEditor: InlineEditorTarget?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $rule.name, prompt: Text("e.g. Work links"))
                }

                Section {
                    ForEach($rule.conditions) { $condition in
                        ConditionRow(
                            condition: $condition,
                            catalog: state.catalog,
                            locationMonitor: state.locationMonitor
                        ) {
                            rule.conditions.removeAll { $0.id == condition.id }
                        }
                    }
                    Button {
                        rule.conditions.append(Condition(field: .host, pattern: ""))
                    } label: {
                        Label("Add Condition", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                } header: {
                    Text("When all of these match")
                } footer: {
                    Text("Wildcard fields use * and commas for alternatives (e.g. *.example.com, *.example.org). "
                         + "URL (regex) matches the full URL. Combine conditions with schedules or locations.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Section {
                    ForEach(Array(rule.urlTransforms.enumerated()), id: \.element.id) { index, item in
                        ruleTransformRow(item, index: index)
                    }

                    HStack(spacing: 12) {
                        Menu {
                            ForEach(availableLibraryPlugins) { plugin in
                                Button {
                                    rule.urlTransforms.append(.plugin(plugin))
                                } label: {
                                    Text(plugin.isEnabled ? "\(plugin.name) (also global)" : plugin.name)
                                }
                            }
                        } label: {
                            Label("Add Plugin", systemImage: "wand.and.stars")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .disabled(availableLibraryPlugins.isEmpty)

                        Button {
                            inlineEditor = InlineEditorTarget(
                                ruleTransformID: nil,
                                transform: URLTransform(
                                    name: "",
                                    summary: "",
                                    isEnabled: true,
                                    script: URLTransform.starterTemplateScript
                                ),
                                isNew: true
                            )
                        } label: {
                            Label("Add Custom JavaScript…", systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                        .buttonStyle(.borderless)
                    }
                } header: {
                    Text("URL mutators (when matched)")
                } footer: {
                    Text("Optional: transform the link only when this rule matches, in top-to-bottom order. "
                         + "Library plugins attached here run for this rule even when disabled globally.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Section("Then") {
                    ActionPicker(
                        title: "Open with",
                        selection: $rule.action,
                        catalog: state.catalog,
                        customApps: state.config.customApps
                    )
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add Rule" : "Save") {
                    if rule.name.trimmingCharacters(in: .whitespaces).isEmpty {
                        rule.name = defaultName
                    }
                    rule.conditions = rule.conditions.map(Self.sanitized)
                    onSave(rule)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(!isValid)
            }
            .padding()
        }
        .frame(width: 620, height: 580)
        .sheet(item: $inlineEditor) { target in
            URLTransformEditorView(transform: target.transform, isNew: target.isNew) { saved in
                if let existingID = target.ruleTransformID,
                   let idx = rule.urlTransforms.firstIndex(where: { $0.id == existingID }) {
                    rule.urlTransforms[idx].inlineTransform = saved
                } else {
                    rule.urlTransforms.append(.inline(saved))
                }
            }
        }
    }

    private var availableLibraryPlugins: [URLTransform] {
        var result = state.config.urlTransforms
        let presentBuiltIns = Set(result.compactMap(\.builtInID))
        for builtIn in URLTransform.defaults {
            if let id = builtIn.builtInID, !presentBuiltIns.contains(id) {
                result.append(builtIn)
            }
        }
        return result
    }

    private func ruleTransformRow(_ item: RuleTransform, index: Int) -> some View {
        let resolved = item.resolve(in: state.config.urlTransforms)
        return HStack(spacing: 8) {
            Image(systemName: item.isInline ? "chevron.left.forwardslash.chevron.right" : "wand.and.stars")
                .foregroundStyle(.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(resolved?.name.isEmpty == false ? resolved!.name : (resolved == nil ? "Missing plugin" : "Untitled plugin"))
                        .foregroundStyle(resolved == nil ? .orange : .primary)
                    Text(item.isInline ? "Custom JS" : "Plugin")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: .capsule)
                }
                if let summary = resolved?.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            if item.isInline, let inline = item.inlineTransform {
                Button("Edit…") {
                    inlineEditor = InlineEditorTarget(
                        ruleTransformID: item.id,
                        transform: inline,
                        isNew: false
                    )
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
            }

            if rule.urlTransforms.count > 1 {
                Button {
                    guard index > 0 else { return }
                    rule.urlTransforms.swapAt(index, index - 1)
                } label: {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(.borderless)
                .disabled(index == 0)
                .help("Move up")

                Button {
                    guard index + 1 < rule.urlTransforms.count else { return }
                    rule.urlTransforms.swapAt(index, index + 1)
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(.borderless)
                .disabled(index + 1 == rule.urlTransforms.count)
                .help("Move down")
            }

            Button {
                rule.urlTransforms.removeAll { $0.id == item.id }
            } label: {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Remove URL mutator")
        }
        .padding(.vertical, 2)
    }

    private var isValid: Bool {
        !rule.conditions.isEmpty && rule.conditions.allSatisfy(Self.isConditionValid)
    }

    static func isConditionValid(_ condition: Condition) -> Bool {
        switch condition.field {
        case .sourceApp, .host, .url:
            return !condition.pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .urlRegex:
            let trimmed = condition.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && RuleEngine.validateRegex(trimmed) == nil
        case .schedule:
            return condition.schedule?.isValid == true
        case .location:
            return condition.location?.isValid == true
        }
    }

    static func sanitized(_ condition: Condition) -> Condition {
        var copy = condition
        switch copy.field {
        case .sourceApp, .host, .url, .urlRegex:
            copy.pattern = copy.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.schedule = nil
            copy.location = nil
        case .schedule:
            copy.pattern = ""
            copy.location = nil
        case .location:
            copy.pattern = ""
            copy.schedule = nil
            if var location = copy.location {
                location.name = location.name.trimmingCharacters(in: .whitespacesAndNewlines)
                copy.location = location
            }
        }
        return copy
    }

    private var defaultName: String {
        guard let first = rule.conditions.first else { return "Rule" }
        switch first.field {
        case .sourceApp:
            return "Links from \(state.catalog.appName(for: first.pattern))"
        case .host, .url, .urlRegex:
            return first.pattern
        case .schedule:
            return first.schedule?.summary ?? "Scheduled rule"
        case .location:
            if let location = first.location {
                let trimmed = location.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return location.matchInside ? "At \(trimmed)" : "Away from \(trimmed)"
                }
                return location.summary
            }
            return "Location rule"
        }
    }
}

private struct ConditionRow: View {
    @Binding var condition: Condition
    let catalog: BrowserCatalog
    let locationMonitor: LocationMonitor
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Picker("Field", selection: $condition.field) {
                    Text("Clicked in app").tag(Condition.Field.sourceApp)
                    Text("Host").tag(Condition.Field.host)
                    Text("URL (wildcard)").tag(Condition.Field.url)
                    Text("URL (regex)").tag(Condition.Field.urlRegex)
                    Text("Schedule").tag(Condition.Field.schedule)
                    Text("Location").tag(Condition.Field.location)
                }
                .labelsHidden()
                .fixedSize()

                switch condition.field {
                case .sourceApp:
                    SourceAppField(title: nil, bundleID: Binding(
                        get: { condition.pattern.isEmpty ? nil : condition.pattern },
                        set: { condition.pattern = $0 ?? "" }
                    ), catalog: catalog, allowsAny: false)
                case .host, .url:
                    TextField("Pattern", text: $condition.pattern, prompt: Text(placeholder))
                        .labelsHidden()
                case .urlRegex:
                    TextField("Regex", text: $condition.pattern, prompt: Text(#"^https://github\.com/.+/pull/\d+"#))
                        .labelsHidden()
                        .font(.system(.body, design: .monospaced))
                case .schedule:
                    Spacer(minLength: 0)
                    Menu("Presets") {
                        Button("Weekdays 09:00–17:00") { condition.schedule = .workingHours }
                        Button("Weekends (all day)") { condition.schedule = .weekends }
                        Button("Every day (all day)") { condition.schedule = .everyDay }
                    }
                    .controlSize(.small)
                    .fixedSize()
                case .location:
                    Picker("Area", selection: matchInsideBinding) {
                        Text("Within radius").tag(true)
                        Text("Outside radius").tag(false)
                    }
                    .labelsHidden()
                    .fixedSize()
                    Spacer(minLength: 0)
                }

                Button(action: remove) {
                    Image(systemName: "minus.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Remove condition")
            }

            if condition.field == .urlRegex {
                let trimmed = condition.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, let error = RuleEngine.validateRegex(trimmed) {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            if condition.field == .schedule {
                ScheduleConditionEditor(schedule: scheduleBinding)
                    .padding(.leading, 4)
            }

            if condition.field == .location {
                LocationConditionEditor(region: locationBinding, locationMonitor: locationMonitor)
                    .padding(.leading, 4)
            }
        }
        .padding(.vertical, 2)
        .onChange(of: condition.field) { _, newField in
            switch newField {
            case .schedule:
                if condition.schedule == nil {
                    condition.schedule = .workingHours
                }
            case .location:
                if condition.location == nil {
                    let current = locationMonitor.currentLocation
                    condition.location = LocationRegion(
                        latitude: current?.latitude,
                        longitude: current?.longitude,
                        radiusMeters: 250
                    )
                }
            case .sourceApp, .host, .url, .urlRegex:
                break
            }
        }
    }

    private var scheduleBinding: Binding<TimeSchedule> {
        Binding(
            get: { condition.schedule ?? .workingHours },
            set: { condition.schedule = $0 }
        )
    }

    private var locationBinding: Binding<LocationRegion> {
        Binding(
            get: { condition.location ?? LocationRegion() },
            set: { condition.location = $0 }
        )
    }

    private var matchInsideBinding: Binding<Bool> {
        Binding(
            get: { condition.location?.matchInside ?? true },
            set: { newValue in
                var current = condition.location ?? LocationRegion()
                current.matchInside = newValue
                condition.location = current
            }
        )
    }

    private var placeholder: String {
        switch condition.field {
        case .host: "*.example.com"
        case .url: "github.com/my-org/*"
        case .sourceApp, .urlRegex, .schedule, .location: ""
        }
    }
}

private struct ScheduleConditionEditor: View {
    @Binding var schedule: TimeSchedule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(Weekday.orderedMondayFirst) { day in
                    let selected = schedule.weekdays.contains(day)
                    Button {
                        if selected {
                            schedule.weekdays.remove(day)
                        } else {
                            schedule.weekdays.insert(day)
                        }
                    } label: {
                        Text(day.shortName)
                            .font(.caption.weight(.medium))
                            .frame(minWidth: 34, minHeight: 24)
                            .background(
                                selected ? Color.accentColor : Color.secondary.opacity(0.15),
                                in: .rect(cornerRadius: 6)
                            )
                            .foregroundStyle(selected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 12) {
                Toggle("All day", isOn: $schedule.allDay)
                    .toggleStyle(.checkbox)

                if !schedule.allDay {
                    HStack(spacing: 6) {
                        Text("From")
                            .foregroundStyle(.secondary)
                        DatePicker("From", selection: startTimeBinding, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .frame(width: 82)
                        Text("to")
                            .foregroundStyle(.secondary)
                        DatePicker("To", selection: endTimeBinding, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .frame(width: 82)
                        if schedule.isOvernight {
                            Text("(next day)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if schedule.weekdays.isEmpty {
                Text("Select at least one day of the week.")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private var startTimeBinding: Binding<Date> {
        Binding(
            get: { Self.date(forMinute: schedule.startMinute) },
            set: { schedule.startMinute = Self.minute(for: $0) }
        )
    }

    private var endTimeBinding: Binding<Date> {
        Binding(
            get: { Self.date(forMinute: schedule.endMinute) },
            set: { schedule.endMinute = Self.minute(for: $0) }
        )
    }

    private static func date(forMinute minute: Int) -> Date {
        let clamped = TimeSchedule.clampMinute(minute)
        let startOfDay = Calendar.current.startOfDay(for: Date())
        return Calendar.current.date(bySettingHour: clamped / 60, minute: clamped % 60, second: 0, of: startOfDay) ?? startOfDay
    }

    private static func minute(for date: Date) -> Int {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        return TimeSchedule.clampMinute((components.hour ?? 0) * 60 + (components.minute ?? 0))
    }
}

private struct LocationConditionEditor: View {
    enum RadiusUnit: String, CaseIterable {
        case meters = "m"
        case kilometers = "km"
    }

    @Binding var region: LocationRegion
    let locationMonitor: LocationMonitor

    @State private var latText = ""
    @State private var lonText = ""
    @State private var radiusText = ""
    @State private var radiusUnit: RadiusUnit = .meters
    @State private var isFetchingHere = false
    @State private var initialized = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("Label", text: $region.name, prompt: Text("Label (e.g. Office, Home)"))
                    .labelsHidden()

                Button {
                    fetchCurrentLocation()
                } label: {
                    HStack(spacing: 4) {
                        if isFetchingHere {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "location.fill")
                        }
                        Text("Use Current")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isFetchingHere)
            }

            HStack(spacing: 8) {
                Text("Lat")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Latitude", text: $latText, prompt: Text("50.0755"))
                    .labelsHidden()
                    .frame(width: 96)
                    .onChange(of: latText) { _, value in
                        region.latitude = parseCoordinate(value)
                    }

                Text("Lon")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Longitude", text: $lonText, prompt: Text("14.4378"))
                    .labelsHidden()
                    .frame(width: 96)
                    .onChange(of: lonText) { _, value in
                        region.longitude = parseCoordinate(value)
                    }

                Text("Radius")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Radius", text: $radiusText, prompt: Text("250"))
                    .labelsHidden()
                    .frame(width: 68)
                    .onChange(of: radiusText) { _, value in
                        applyRadius(text: value, unit: radiusUnit)
                    }

                Picker("Unit", selection: $radiusUnit) {
                    Text("m").tag(RadiusUnit.meters)
                    Text("km").tag(RadiusUnit.kilometers)
                }
                .labelsHidden()
                .fixedSize()
                .onChange(of: radiusUnit) { oldUnit, newUnit in
                    guard oldUnit != newUnit else { return }
                    let meters = region.radiusMeters
                    if meters > 0 {
                        radiusText = Self.formatRadiusValue(meters, unit: newUnit)
                    }
                }
            }

            if !region.isValid {
                Text(validationMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if locationMonitor.authorizationState == .denied || locationMonitor.authorizationState == .restricted {
                HStack(spacing: 6) {
                    Text("Location access is disabled in System Settings.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Button("Open Location Settings…") {
                        locationMonitor.openLocationSettings()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            } else if let error = locationMonitor.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .onAppear {
            locationMonitor.refreshAuthorizationStatus()
            guard !initialized else { return }
            initialized = true
            if let lat = region.latitude {
                latText = String(format: "%.6f", lat)
            }
            if let lon = region.longitude {
                lonText = String(format: "%.6f", lon)
            }
            if region.radiusMeters >= 1000, region.radiusMeters.truncatingRemainder(dividingBy: 100) == 0 {
                radiusUnit = .kilometers
            } else {
                radiusUnit = .meters
            }
            radiusText = Self.formatRadiusValue(region.radiusMeters, unit: radiusUnit)
        }
    }

    private var validationMessage: String {
        guard let lat = region.latitude, let lon = region.longitude else {
            return "Enter latitude and longitude, or click “Use Current”."
        }
        if !(-90.0...90.0).contains(lat) {
            return "Latitude must be between -90 and 90."
        }
        if !(-180.0...180.0).contains(lon) {
            return "Longitude must be between -180 and 180."
        }
        if !(region.radiusMeters.isFinite && region.radiusMeters > 0) {
            return "Radius must be greater than 0."
        }
        return "Invalid location."
    }

    private func fetchCurrentLocation() {
        Task {
            isFetchingHere = true
            defer { isFetchingHere = false }
            if let coordinate = await locationMonitor.fetchCurrentLocation() {
                region.latitude = coordinate.latitude
                region.longitude = coordinate.longitude
                latText = String(format: "%.6f", coordinate.latitude)
                lonText = String(format: "%.6f", coordinate.longitude)
            }
        }
    }

    private func applyRadius(text: String, unit: RadiusUnit) {
        guard let parsed = parseCoordinate(text), parsed > 0 else {
            region.radiusMeters = 0
            return
        }
        region.radiusMeters = unit == .kilometers ? parsed * 1000.0 : parsed
    }

    private static func formatRadiusValue(_ meters: Double, unit: RadiusUnit) -> String {
        let value = unit == .kilometers ? meters / 1000.0 : meters
        if value.truncatingRemainder(dividingBy: 1) == 0 {
            return String(Int(value))
        }
        var formatted = String(format: "%.3f", value)
        while formatted.hasSuffix("0") { formatted.removeLast() }
        if formatted.hasSuffix(".") { formatted.removeLast() }
        return formatted
    }
}

private func parseCoordinate(_ text: String) -> Double? {
    let normalized = text
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: ",", with: ".")
    guard !normalized.isEmpty, let value = Double(normalized), value.isFinite else { return nil }
    return value
}

/// Choose an app: from the running apps, or any app via an open panel.
struct SourceAppField: View {
    let title: String?
    @Binding var bundleID: String?
    let catalog: BrowserCatalog
    let allowsAny: Bool

    var body: some View {
        let menu = Menu {
            if allowsAny {
                Button("Any app") { bundleID = nil }
                Divider()
            }
            ForEach(runningApps, id: \.bundleID) { app in
                Button {
                    bundleID = app.bundleID
                } label: {
                    Label { Text(app.name) } icon: { Image(nsImage: catalog.icon(for: app.bundleID)) }
                }
            }
            Divider()
            Button("Choose Application…") { chooseApplication() }
        } label: {
            if let bundleID {
                Label { Text(catalog.appName(for: bundleID)) } icon: { Image(nsImage: catalog.icon(for: bundleID)) }
            } else {
                Text(allowsAny ? "Any app" : "Choose an app")
            }
        }

        if let title {
            LabeledContent(title) { menu.fixedSize() }
        } else {
            menu
        }
    }

    private var runningApps: [SourceApp] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0 != .current }
            .compactMap { app in app.bundleIdentifier.map { SourceApp(bundleID: $0, name: app.localizedName ?? $0) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier {
            bundleID = id
        }
    }
}

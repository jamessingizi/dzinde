import SwiftUI
import DzindeCore

public struct HomeDashboardView: View {
    @Environment(AppState.self) private var state
    @State private var showCustomize = false

    private static let widgets = [("overview", "At a Glance"), ("recent", "Recently Edited"), ("tasks", "Open Tasks"),
                                  ("health", "Still to Do"), ("onThisDay", "On This Day"), ("sync", "Your File")]

    public init() {}

    public var body: some View {
        if let d = state.dashboard, d.stats.people > 0 {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    masthead(d)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 20) {
                            VStack(spacing: 20) { mainColumn(d) }.frame(minWidth: 440)
                            VStack(spacing: 20) { sideColumn(d) }.frame(width: 320)
                        }
                        VStack(spacing: 20) { mainColumn(d); sideColumn(d) }
                    }
                }
                .padding(28)
                .frame(maxWidth: 1120, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(DzindeTheme.canvas)
        } else {
            EmptyStudioState(symbol: "tree", title: "Who comes first?", message: "Start with yourself, a parent or a grandparent. You can add everyone else from there.",
                             actionTitle: "Add the First Person") { state.addRelativeSheet = .individual }
                .background(DzindeTheme.canvas)
        }
    }

    @ViewBuilder private func mainColumn(_ d: HomeDashboardData) -> some View {
        if shows("overview") { overview(d) }
        if shows("recent") { recent(d) }
        if shows("tasks") { tasks(d) }
    }

    @ViewBuilder private func sideColumn(_ d: HomeDashboardData) -> some View {
        if shows("health") { toDo(d) }
        if shows("onThisDay") { onThisDay(d) }
        if shows("sync") { file }
    }

    private func shows(_ id: String) -> Bool { state.settings.enabledDashboardWidgets.contains(id) }

    // MARK: Heading

    private func masthead(_ d: HomeDashboardData) -> some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text((d.fileName as NSString).deletingPathExtension).font(DzindeTheme.editorialTitle(30)).lineLimit(2)
                Text(summary(d)).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Customize", systemImage: "slider.horizontal.3") { showCustomize = true }
                .popover(isPresented: $showCustomize, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Self.widgets, id: \.0) { id, title in Toggle(title, isOn: binding(id)) }
                    }
                    .padding(16)
                }
            Button("Open Tree") { state.selectedSection = .tree }.buttonStyle(.borderedProminent)
        }
    }

    private func summary(_ d: HomeDashboardData) -> String {
        let people = d.stats.people == 1 ? "1 person" : "\(d.stats.people.formatted()) people"
        let families = d.stats.families == 1 ? "1 family" : "\(d.stats.families.formatted()) families"
        let span = d.stats.latestYear > d.stats.earliestYear ? "\(d.stats.earliestYear)–\(d.stats.latestYear)" : "\(d.stats.earliestYear)"
        let years = d.stats.earliestYear > 0 ? ", \(span)" : ""
        return d.stats.families == 0 ? "\(people)\(years)" : "\(people) in \(families)\(years)"
    }

    private func binding(_ id: String) -> Binding<Bool> {
        Binding(get: { shows(id) }, set: { on in
            var updated = state.settings
            updated.enabledDashboardWidgets.removeAll { $0 == id }
            if on { updated.enabledDashboardWidgets.append(id) }
            state.saveSettings(updated)
        })
    }

    // MARK: Cards

    private func card<Content: View>(_ title: String, link: (String, SidebarSection)? = nil, @ViewBuilder content: () -> Content) -> some View {
        ArchivalCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if let link { Button(link.0) { state.selectedSection = link.1 }.buttonStyle(.borderless) }
                }
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func overview(_ d: HomeDashboardData) -> some View {
        card("At a Glance") {
            HStack(alignment: .top) {
                figure(d.stats.people, "People", .people)
                figure(d.stats.places, "Places", .places)
                figure(d.stats.sources, "Sources", .sources)
                figure(d.stats.media, "Photos and files", .media)
            }
            if d.stats.topSurnames.count > 1 {
                let most = max(1, d.stats.topSurnames.map(\.count).max() ?? 1)
                Text("Most common surnames").font(.callout).foregroundStyle(.secondary).padding(.top, 4)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
                    ForEach(d.stats.topSurnames.prefix(5)) { s in
                        GridRow {
                            Text(s.surname)
                            GeometryReader { geo in
                                Capsule().fill(DzindeTheme.rootAccent)
                                    .frame(width: max(8, geo.size.width * CGFloat(s.count) / CGFloat(most)), height: 7)
                                    .frame(maxHeight: .infinity)
                            }
                            Text(s.count.formatted()).monospacedDigit().foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func figure(_ count: Int, _ title: String, _ section: SidebarSection) -> some View {
        Button { state.selectedSection = section } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(count.formatted()).font(.title.weight(.medium)).monospacedDigit()
                Text(title).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func recent(_ d: HomeDashboardData) -> some View {
        card("Recently Edited", link: ("All People", .people)) {
            rows(Array(d.recentlyEdited.prefix(6))) { p in
                Button { state.selectPerson(p.id, openTree: true) } label: { PersonRow(person: p, detail: p.birth?.place) }.buttonStyle(.plain)
            }
        }
    }

    private func tasks(_ d: HomeDashboardData) -> some View {
        card("Open Tasks", link: ("All Tasks", .tasks)) {
            if d.openTasks.isEmpty {
                Text("Nothing to follow up. Add a task when you spot something to look for.").foregroundStyle(.secondary)
            } else {
                rows(Array(d.openTasks.prefix(5))) { task in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        TaskCheckbox(task: task)
                        Button { state.revealID = task.id; state.selectedSection = .tasks } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(task.name)
                                if !task.linkedOwnerName.isEmpty { Text(task.linkedOwnerName).font(.callout).foregroundStyle(.secondary) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func rows<Item: Identifiable, Row: View>(_ items: [Item], @ViewBuilder row: @escaping (Item) -> Row) -> some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                row(item).padding(.vertical, 7)
                if item.id != items.last?.id { Divider() }
            }
        }
    }

    private func toDo(_ d: HomeDashboardData) -> some View {
        card("Still to Do") {
            progress("Facts with a source", d.stats.sourcedFactRatio, of: d.stats.events)
            progress("Places on the map", d.stats.geocodedPlaceRatio, of: d.stats.places)
            Button("Check for Problems") { state.selectedSection = .tools }
        }
    }

    /// A 0% bar over nothing reads as failure, so an empty count says so instead.
    @ViewBuilder private func progress(_ title: String, _ ratio: Double, of total: Int) -> some View {
        if total == 0 {
            HStack { Text(title); Spacer(); Text("None yet").foregroundStyle(.secondary) }
        } else {
            ProgressView(value: min(1, max(0, ratio))) {
                HStack { Text(title); Spacer(); Text(ratio.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().foregroundStyle(.secondary) }
            }
            .tint(DzindeTheme.rootAccent)
        }
    }

    private func onThisDay(_ d: HomeDashboardData) -> some View {
        card("On This Day") {
            if d.onThisDay.isEmpty {
                Text("No birthdays or anniversaries on \(Date().formatted(.dateTime.day().month(.wide))).").foregroundStyle(.secondary)
            } else {
                rows(Array(d.onThisDay.prefix(5))) { event in
                    Button { if event.personID > 0 { state.selectPerson(event.personID, openTree: true) } } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(event.who)
                            Text([String(event.year), event.factName, event.place].filter { !$0.isEmpty }.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var file: some View {
        card("Your File") {
            Text("Changes are saved on this Mac as you make them. Keep a copy somewhere else too.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Back Up…") { state.presentBackupPanel() }
        }
    }
}

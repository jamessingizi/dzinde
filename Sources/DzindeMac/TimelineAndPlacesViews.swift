import SwiftUI
import MapKit
import DzindeCore

// MARK: - Timeline

struct LifespanTimelineView: View {
    @Environment(AppState.self) private var state
    @State private var wholeTree = false

    private static let nameWidth: CGFloat = 190
    private static let rowHeight: CGFloat = 32

    var body: some View {
        let ids: Set<Int>? = wholeTree ? nil : closeFamily
        LoadedView(id: AnyHashable([AnyHashable(ids), AnyHashable(state.revision)]), message: "Reading dates…") { db in
            try db.timelineSpans(of: ids)
        } content: { spans in
            if spans.isEmpty {
                EmptyStudioState(symbol: "chart.bar.xaxis", title: "No dates to show", message: "Lives appear here once people have a birth date or another dated event.")
            } else {
                chart(spans)
            }
        }
        .background(DzindeTheme.canvas)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Show", selection: $wholeTree) {
                    Text("Close Family").tag(false)
                    Text("Whole Tree").tag(true)
                }
                .pickerStyle(.segmented)
                .help("Close Family shows the selected person's ancestors, siblings, spouses and children. Whole Tree shows the 200 earliest people.")
            }
        }
    }

    private var closeFamily: Set<Int> {
        var ids: Set<Int> = [state.selectedPersonID]
        if let ped = state.pedigreeData { ids.formUnion((Array(ped.people.values) + ped.spouses + ped.children).map(\.id)) }
        if let detail = state.selectedPersonDetail { ids.formUnion(detail.siblings.map(\.id)) }
        return ids
    }

    private func chart(_ spans: [TimelineSpan]) -> some View {
        let scale = YearScale(first: spans.map(\.startYear).min() ?? 1800, last: spans.map(\.endYear).max() ?? 1900)
        return ScrollView {
            LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                Section {
                    ForEach(spans) { row($0, scale: scale) }
                } header: {
                    axis(scale)
                }
            }
            .padding(.bottom, 24)
        }
    }

    private func axis(_ scale: YearScale) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: Self.nameWidth)
            GeometryReader { geo in
                ForEach(scale.ticks, id: \.self) { year in
                    Text(verbatim: "\(year)")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        .position(x: scale.x(year, in: geo.size.width), y: geo.size.height / 2)
                }
            }
        }
        .frame(height: 30)
        .padding(.trailing, 28)
        .background(DzindeTheme.surface)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityHidden(true)
    }

    private func row(_ span: TimelineSpan, scale: YearScale) -> some View {
        let isSelected = span.id == state.selectedPersonID
        let color = DzindeTheme.lineageColor(for: span.person.sex)
        return Button {
            state.selectPerson(span.id)
        } label: {
            HStack(spacing: 0) {
                Text(span.person.name)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .lineLimit(1)
                    .frame(width: Self.nameWidth - 28, alignment: .leading)
                    .padding(.leading, 16).padding(.trailing, 12)
                GeometryReader { geo in
                    let start = scale.x(span.startYear, in: geo.size.width)
                    let end = max(start + 6, scale.x(span.endYear, in: geo.size.width))
                    // Something recorded just after the end, such as a probate, needs that space.
                    let isCrowded = span.events.contains { (end + 4...end + 80).contains(scale.x($0.year, in: geo.size.width)) }
                    ZStack(alignment: .leading) {
                        ForEach(scale.ticks, id: \.self) { year in
                            Rectangle().fill(DzindeTheme.hairline).frame(width: 1)
                                .offset(x: scale.x(year, in: geo.size.width))
                        }
                        // An open end fades out: the death date isn't known.
                        Capsule()
                            .fill(LinearGradient(colors: [color.opacity(0.42), color.opacity(span.isEstimatedEnd ? 0.04 : 0.42)],
                                                 startPoint: span.isEstimatedEnd ? .center : .leading, endPoint: .trailing))
                            .frame(width: end - start, height: 14)
                            .offset(x: start)
                        ForEach(span.events) { event in
                            Circle().fill(color).frame(width: 7, height: 7)
                                .help([event.label, "\(event.year)", event.place].filter { !$0.isEmpty }.joined(separator: ", "))
                                .offset(x: scale.x(event.year, in: geo.size.width) - 3.5)
                        }
                        Text(span.isEstimatedEnd ? "\(String(span.startYear))–" : "\(String(span.startYear))–\(String(span.endYear))")
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            .fixedSize()
                            // beside the bar, on whichever side has room
                            .offset(x: end + 80 < geo.size.width && !isCrowded ? end + 8 : max(0, start - 74))
                    }
                    .frame(maxHeight: .infinity)
                }
            }
            .frame(height: Self.rowHeight)
            .padding(.trailing, 28)
            .background(isSelected ? DzindeTheme.rootAccentSoft : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(span.person.name), \(span.person.lifespanText)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private struct YearScale {
        let first: Int, last: Int, ticks: [Int]

        init(first: Int, last: Int) {
            let step = [10, 20, 25, 50, 100, 200, 500].first { (last - first) / $0 <= 10 } ?? 1000
            self.first = first / step * step
            self.last = (last / step + 1) * step
            ticks = Array(stride(from: self.first, through: self.last, by: step))
        }

        func x(_ year: Int, in width: CGFloat) -> CGFloat {
            let inset: CGFloat = 18
            return inset + (width - inset * 2) * CGFloat(year - first) / CGFloat(max(1, last - first))
        }
    }
}

// MARK: - Places

struct PlacesAndMapView: View {
    @Environment(AppState.self) private var state
    @State private var places: [PlaceRecord] = []
    @State private var tree: [PlaceNode] = []
    @State private var points: [MapPlacePoint] = []
    @State private var selection: Int?
    @State private var query = ""
    @State private var onlySelectedPerson = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var camera: MapCameraPosition = .automatic
    @State private var cell = 0.0 // size in degrees of the squares that share one marker

    var body: some View {
        ListDetailLayout {
            Group {
                if query.isEmpty {
                    List(tree, children: \.children, selection: $selection) { node in row(node.place, name: node.label) }
                } else {
                    List(places.filter { $0.name.localizedStandardContains(query) }, selection: $selection) { row($0, name: $0.name) }
                }
            }
            .overlay {
                if places.isEmpty {
                    ContentUnavailableView("No places yet", systemImage: "map", description: Text("Places appear here when you add them to a birth, marriage or any other fact."))
                }
            }
        } detail: {
            VSplitView {
                map.frame(minHeight: 220, idealHeight: 420)
                if let place = places.first(where: { $0.id == selection }) {
                    PlaceEditor(place: place, parentName: places.first { $0.id == place.parentPlaceID }?.name ?? "")
                        .id(place.id)
                        .frame(minHeight: 220, idealHeight: 320)
                }
            }
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Search places")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Map", selection: $onlySelectedPerson) {
                    Text("Everyone").tag(false)
                    Text(state.selectedPersonDetail?.summary.name ?? "Selected Person").tag(true)
                }
                .pickerStyle(.segmented)
                .help("Map every event, or follow one person's life from place to place")
            }
        }
        .task(id: AnyHashable([AnyHashable(state.revision), AnyHashable(onlySelectedPerson), AnyHashable(state.selectedPersonID)])) { reload() }
        .onChange(of: selection) { _, id in
            if let place = places.first(where: { $0.id == id }), place.hasCoordinates {
                withAnimation(reduceMotion ? nil : .default) { camera = .region(MKCoordinateRegion(center: place.coordinate, latitudinalMeters: 400_000, longitudinalMeters: 400_000)) }
            }
        }
    }

    private var map: some View {
        Map(position: $camera, selection: Binding(get: { selection }, set: pick)) {
            ForEach(points.clustered(cell: onlySelectedPerson ? 0 : cell, apart: selection), id: \.first?.id) { group in
                let first = group[0], isPlace = group.count == 1
                Marker(isPlace ? first.name.components(separatedBy: ",").first ?? first.name : "\(group.count) places",
                       monogram: Text("\(group.reduce(0) { $0 + $1.events.count })"), coordinate: Self.region(group).center)
                    .tint(isPlace ? DzindeTheme.rootAccent : DzindeTheme.paternal)
                    .tag(isPlace ? first.placeID : -first.placeID) // a negative tag is a group
            }
            if onlySelectedPerson {
                MapPolyline(coordinates: journey).stroke(DzindeTheme.rootAccent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [6, 5]))
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .onMapCameraChange(frequency: .onEnd) { change in
            // Rounded to a power of two so markers don't regroup while the map is only being dragged.
            cell = pow(2, (log2(max(change.region.span.longitudeDelta, 0.001) / 16)).rounded(.up))
        }
        .mapControls { MapZoomStepper(); MapCompass(); MapScaleView() }
        .overlay(alignment: .top) {
            if points.isEmpty, !places.isEmpty {
                Text(onlySelectedPerson ? "None of this person's places are on the map yet." : "No places are on the map yet. Select one, then choose Find on Map.")
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.regularMaterial, in: Capsule())
                    .padding(12)
            }
        }
    }

    /// Clicking a group zooms in to it; clicking a place selects it.
    private func pick(_ id: Int?) {
        guard let id, id < 0 else { selection = id; return }
        guard let group = points.clustered(cell: cell, apart: selection).first(where: { $0[0].placeID == -id }) else { return }
        let area = Self.region(group)
        // Places recorded at the very same spot never separate, so open the first.
        if area.span.latitudeDelta < 0.02, area.span.longitudeDelta < 0.02 { selection = group[0].placeID } else { withAnimation(reduceMotion ? nil : .default) { camera = .region(area) } }
    }

    private static func region(_ points: [MapPlacePoint]) -> MKCoordinateRegion {
        let lat = points.map(\.latitude), lon = points.map(\.longitude)
        let (south, north, west, east) = (lat.min() ?? 0, lat.max() ?? 0, lon.min() ?? 0, lon.max() ?? 0)
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (south + north) / 2, longitude: (west + east) / 2),
                                  span: MKCoordinateSpan(latitudeDelta: min((north - south) * 1.3 + 0.01, 170), longitudeDelta: min((east - west) * 1.3 + 0.01, 350)))
    }

    /// One person's places in date order.
    private var journey: [CLLocationCoordinate2D] {
        points.flatMap { p in p.events.map { ($0.sortDate, CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude)) } }
            .sorted { $0.0 < $1.0 }.map(\.1)
    }

    private func row(_ place: PlaceRecord, name: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(1)
                if !place.category.isEmpty { Text(place.category).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if !place.hasCoordinates && place.usageCount > 0 {
                Image(systemName: "mappin.slash").foregroundStyle(.tertiary).help("Not on the map yet").accessibilityLabel("Not on the map")
            }
            if place.usageCount > 0 { Text("\(place.usageCount)").monospacedDigit().foregroundStyle(.secondary).help("Events here") }
        }
    }

    private func reload() {
        guard let db = state.db else { return }
        places = (try? db.allPlaces()) ?? []
        tree = PlaceNode.tree(places)
        points = (try? db.mapPoints(forPersonID: onlySelectedPerson ? state.selectedPersonID : nil)) ?? []
        if let reveal = state.revealID { selection = reveal; state.revealID = nil } else { camera = points.isEmpty ? .region(MKCoordinateRegion(.world)) : .region(Self.region(points)) } // a fixed region, so regrouping markers can't move the map
        if !places.contains(where: { $0.id == selection }) { selection = nil }
    }
}

struct PlaceNode: Identifiable {
    let place: PlaceRecord
    let label: String
    let children: [PlaceNode]?
    var id: Int { place.id }

    static func tree(_ places: [PlaceRecord]) -> [PlaceNode] {
        let ids = Set(places.map(\.id))
        let byParent = Dictionary(grouping: places) { ids.contains($0.parentPlaceID) && $0.parentPlaceID != $0.id ? $0.parentPlaceID : 0 }
        var placed = Set<Int>()
        func nodes(under parent: PlaceRecord?) -> [PlaceNode] {
            (byParent[parent?.id ?? 0] ?? []).filter { placed.insert($0.id).inserted }.map { p in
                // "Leeds, Yorkshire, England" reads as "Leeds" inside "Yorkshire, England"
                let suffix = parent.map { ", \($0.name)" } ?? ""
                let short = !suffix.isEmpty && p.name.hasSuffix(suffix) ? String(p.name.dropLast(suffix.count)) : p.name
                let kids = nodes(under: p)
                return PlaceNode(place: p, label: short, children: kids.isEmpty ? nil : kids)
            }
        }
        let roots = nodes(under: nil)
        // Places that are each other's parent would never be reached; list them at the top instead of hiding them.
        return roots + places.filter { !placed.contains($0.id) }.map { PlaceNode(place: $0, label: $0.name, children: nil) }
    }
}

private extension PlaceRecord {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

private struct PlaceEditor: View {
    @Environment(AppState.self) private var state
    let place: PlaceRecord
    let parentName: String
    @State private var draft: Draft
    @State private var isSearching = false

    struct Draft: Equatable {
        var name, category, parent, formerNames, note: String
        var latitude, longitude: Double?
    }

    init(place: PlaceRecord, parentName: String) {
        self.place = place
        self.parentName = parentName
        _draft = State(initialValue: Self.saved(place, parentName))
    }

    private static func saved(_ p: PlaceRecord, _ parent: String) -> Draft {
        Draft(name: p.name, category: p.category, parent: parent, formerNames: p.historicalNames.joined(separator: "\n"), note: p.note,
              latitude: p.hasCoordinates ? p.latitude : nil, longitude: p.hasCoordinates ? p.longitude : nil)
    }

    private var coordinateProblem: Bool {
        !(-90...90).contains(draft.latitude ?? 0) || !(-180...180).contains(draft.longitude ?? 0) || (draft.latitude == nil) != (draft.longitude == nil)
    }

    var body: some View {
        Form {
            Section {
                TextField("Place", text: $draft.name)
                TextField("Type", text: $draft.category, prompt: Text("Parish, town, county…"))
                TextField("Part of", text: $draft.parent, prompt: Text("Yorkshire, England"))
                TextField("Former names", text: $draft.formerNames, prompt: Text("One per line"), axis: .vertical)
            }
            Section("Location") {
                TextField("Latitude", value: $draft.latitude, format: .number.precision(.fractionLength(0...6)))
                TextField("Longitude", value: $draft.longitude, format: .number.precision(.fractionLength(0...6)))
                if coordinateProblem {
                    Text("Enter both: latitude from −90 to 90 and longitude from −180 to 180.").foregroundStyle(DzindeTheme.crimson)
                }
                HStack {
                    Button("Find on Map") { Task { await findOnMap() } }.disabled(isSearching || draft.name.isEmpty)
                        .help("Looks this place name up with Apple Maps")
                    if isSearching { ProgressView().controlSize(.small) }
                }
            }
            Section("Note") { TextEditor(text: $draft.note).font(.body).frame(minHeight: 60).accessibilityLabel("Note") }
        }
        .recordForm()
        .autosave(draft, saved: Self.saved(place, parentName)) { save($0) }
    }

    private func save(_ d: Draft) {
        guard d.latitude.map({ (-90...90).contains($0) }) ?? true, d.longitude.map({ (-180...180).contains($0) }) ?? true,
              (d.latitude == nil) == (d.longitude == nil) else {
            state.notify("\(place.name) wasn't saved because its coordinates aren't valid.", isError: true)
            return
        }
        state.perform { db in
            let parentID = try db.getOrCreatePlace(d.parent)
            try db.updatePlace(place.id, name: d.name.isEmpty ? place.name : d.name, abbrev: place.abbrev, normalized: place.normalized,
                               latitude: d.latitude ?? 0, longitude: d.longitude ?? 0, note: d.note,
                               parentPlaceID: parentID == place.id ? 0 : parentID, category: d.category,
                               historicalNames: d.formerNames.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        }
    }

    private func findOnMap() async {
        isSearching = true
        defer { isSearching = false }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = draft.name
        request.resultTypes = .address
        do {
            guard let found = try await MKLocalSearch(request: request).start().mapItems.first?.placemark.coordinate else { throw CocoaError(.fileNoSuchFile) }
            draft.latitude = (found.latitude * 1e6).rounded() / 1e6
            draft.longitude = (found.longitude * 1e6).rounded() / 1e6
            state.commitPendingEdit()
            save(draft)
        } catch {
            state.notify("Apple Maps couldn't find “\(draft.name)”. Old names often need the modern one, or enter coordinates yourself.", isError: true)
        }
    }
}

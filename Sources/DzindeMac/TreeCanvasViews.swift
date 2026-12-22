import SwiftUI
import DzindeCore

public struct TreeWorkspaceView: View {
    @Environment(AppState.self) private var state

    public init() {}

    public var body: some View {
        Group {
            if state.selectedPersonID == 0 {
                EmptyStudioState(symbol: "tree", title: "Who comes first?", message: "Start with yourself, a parent or a grandparent. You can add everyone else from there.",
                                 actionTitle: "Add the First Person") { state.addRelativeSheet = .individual }
            } else {
                switch state.treeMode {
                case .pedigree:
                    PedigreeCanvasView()
                case .family:
                    FamilyGroupStudioView()
                case .fan:
                    RadialFanChartView()
                case .descendants:
                    DescendantsOutlineView()
                }
            }
        }
    }
}

/// The strip under each chart: a hint or key on the left, the number of generations on the right.
private struct ChartBar<Extra: View>: View {
    @Environment(AppState.self) private var state
    let generations: ReferenceWritableKeyPath<AppState, Int>
    let range: ClosedRange<Int>
    @ViewBuilder let extra: Extra

    var body: some View {
        HStack(spacing: 14) {
            extra
            Spacer()
            Text("Generations").foregroundStyle(.secondary)
            Picker("Generations", selection: Binding(get: { state[keyPath: generations] }, set: {
                state[keyPath: generations] = $0
                state.refreshSelectedPersonAndTree()
            })) {
                ForEach(Array(range), id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(DzindeTheme.surface)
        .overlay(alignment: .top) { Divider() }
    }
}

// MARK: - Pedigree

public struct PedigreeCanvasView: View {
    @Environment(AppState.self) private var state
    @State private var zoom: CGFloat = 1
    @State private var zoomBeforePinch: CGFloat?
    @State private var hoveredAhn: Int?

    // Sized so four generations fit beside the sidebar and inspector in the default window.
    private let cardW: CGFloat = 180, cardH: CGFloat = 66, gapX: CGFloat = 22, rowStep: CGFloat = 78, chipStep: CGFloat = 48

    public var body: some View {
        if let ped = state.pedigreeData {
            let size = boardSize(ped)
            VStack(spacing: 0) {
                GeometryReader { geo in
                    ScrollViewReader { scroller in ScrollView([.horizontal, .vertical]) {
                        board(ped, size: size)
                            .scaleEffect(zoom, anchor: .topLeading)
                            .frame(width: size.width * zoom, height: size.height * zoom, alignment: .topLeading)
                            .padding(24)
                            .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                            .overlay(alignment: .leading) { Color.clear.frame(width: 1, height: 1).id("focus") } // level with the focused person
                    }
                    .defaultScrollAnchor(.leading)
                    // The anchor alone is worked out before the inspector and toolbar take their space, and opens too high.
                    .task { scroller.scrollTo("focus", anchor: .leading) }
                    .id("\(ped.rootID) \(ped.generations)")
                    .gesture(MagnifyGesture()
                        .onChanged { zoom = clamp((zoomBeforePinch ?? zoom) * $0.magnification); if zoomBeforePinch == nil { zoomBeforePinch = zoom } }
                        .onEnded { _ in zoomBeforePinch = nil })
                    }
                }
                .background(DzindeTheme.canvas)
                ChartBar(generations: \.pedigreeGenerations, range: 3...5) {
                    ControlGroup {
                        Button("Zoom Out", systemImage: "minus.magnifyingglass") { zoom = clamp(zoom - 0.1) }
                        Button("Actual Size", systemImage: "1.magnifyingglass") { zoom = 1 }.disabled(zoom == 1)
                        Button("Zoom In", systemImage: "plus.magnifyingglass") { zoom = clamp(zoom + 0.1) }
                    }
                    .labelStyle(.iconOnly).fixedSize()
                    key("Father", DzindeTheme.paternal)
                    key("Mother", DzindeTheme.maternal)
                }
            }
        }
    }

    private func clamp(_ z: CGFloat) -> CGFloat { min(1.6, max(0.5, z)) }

    private func key(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 5) { Capsule().fill(color).frame(width: 14, height: 3); Text(title).foregroundStyle(.secondary) }
    }

    /// Room under the focused person for their spouses, children and the two add buttons.
    private func familyHeight(_ ped: PedigreeData) -> CGFloat {
        (ped.spouses.isEmpty ? 0 : 30) + (ped.children.isEmpty ? 0 : 30) + CGFloat(ped.spouses.count + ped.children.count) * chipStep + 34
    }

    private func boardSize(_ ped: PedigreeData) -> CGSize {
        let gens = CGFloat(min(ped.generations, 5)), rows = CGFloat(1 << (min(ped.generations, 5) - 1)) * rowStep
        return CGSize(width: gens * cardW + (gens - 1) * gapX, height: max(rows, cardH + 2 * (familyHeight(ped) + 16)))
    }

    private func board(_ ped: PedigreeData, size: CGSize) -> some View {
        let gens = min(ped.generations, 5)
        let rows = CGFloat(1 << (gens - 1)) * rowStep, top = (size.height - rows) / 2
        func center(_ ahn: Int) -> CGPoint {
            let gen = Int(log2(Double(ahn))), index = ahn - (1 << gen), span = rows / CGFloat(1 << gen)
            return CGPoint(x: CGFloat(gen) * (cardW + gapX) + cardW / 2, y: top + span * (CGFloat(index) + 0.5))
        }
        let slots = (1..<(1 << gens)).filter { ped.people[$0] != nil || ped.people[$0 / 2] != nil }

        return ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                for ahn in slots where ahn > 1 {
                    let from = center(ahn / 2), to = center(ahn)
                    let start = CGPoint(x: from.x + cardW / 2, y: from.y), end = CGPoint(x: to.x - cardW / 2, y: to.y), midX = (start.x + end.x) / 2
                    var path = Path()
                    path.move(to: start)
                    path.addCurve(to: end, control1: CGPoint(x: midX, y: start.y), control2: CGPoint(x: midX, y: end.y))
                    if ped.people[ahn] != nil {
                        ctx.stroke(path, with: .color((ahn % 2 == 0 ? DzindeTheme.paternal : DzindeTheme.maternal).opacity(0.6)), lineWidth: 1.6)
                    } else {
                        ctx.stroke(path, with: .color(DzindeTheme.hairlineStrong), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                }
            }
            .accessibilityHidden(true)

            ForEach(slots, id: \.self) { ahn in
                if let person = ped.people[ahn] {
                    pedigreeCard(person: person, ahn: ahn, isLast: ahn >= 1 << (gens - 1)).position(center(ahn))
                } else if let child = ped.people[ahn / 2] {
                    addParentBud(isFather: ahn % 2 == 0, of: child).position(center(ahn))
                }
            }

            family(ped)
                .frame(width: cardW, height: familyHeight(ped), alignment: .topLeading)
                .offset(x: 0, y: size.height / 2 + cardH / 2 + 16)
        }
        .frame(width: size.width, height: size.height)
    }

    private func family(_ ped: PedigreeData) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !ped.spouses.isEmpty {
                Text(ped.spouses.count == 1 ? "Spouse" : "Spouses").font(.callout).foregroundStyle(.secondary)
                ForEach(ped.spouses) { compactLinkChip($0) }
            }
            if !ped.children.isEmpty {
                Text("Children").font(.callout).foregroundStyle(.secondary)
                ForEach(ped.children) { compactLinkChip($0) }
            }
            HStack {
                Button("Add Spouse…") { state.addRelativeSheet = .spouse(of: ped.rootID) }
                Button("Add Child…") { state.addRelativeSheet = .child(of: ped.rootID, familyID: 0) }
            }
            .controlSize(.small)
        }
    }

    private func compactLinkChip(_ person: PersonSummary) -> some View {
        Button { state.selectPerson(person.id) } label: {
            HStack(spacing: 8) {
                PersonAvatar(person: person, size: 24)
                VStack(alignment: .leading, spacing: 0) {
                    Text(person.name).lineLimit(1)
                    if !person.lifespanText.isEmpty { Text(person.lifespanText).font(.caption).monospacedDigit().foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: chipStep - 6)
            .background(DzindeTheme.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DzindeTheme.hairline))
        }
        .buttonStyle(.plain)
        .help(person.name)
    }

    private func pedigreeCard(person: PersonSummary, ahn: Int, isLast: Bool) -> some View {
        let isRoot = ahn == 1, isHovered = hoveredAhn == ahn
        let thread = isRoot ? DzindeTheme.rootAccent : ahn % 2 == 0 ? DzindeTheme.paternal : DzindeTheme.maternal
        return Button { state.selectPerson(person.id) } label: {
            HStack(spacing: 9) {
                PersonAvatar(person: person, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(person.name.isEmpty ? "(Unnamed)" : person.name).fontWeight(.semibold).lineLimit(2).multilineTextAlignment(.leading)
                    if !person.lifespanText.isEmpty { Text(person.lifespanText).font(.caption).monospacedDigit().foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                if isLast && person.hasParents {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(DzindeTheme.rootAccent)
                        .accessibilityLabel("Has earlier ancestors")
                }
            }
            .padding(.horizontal, 10)
            .frame(width: cardW, height: cardH)
            .background(isRoot ? DzindeTheme.rootAccentSoft : DzindeTheme.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(thread.opacity(isRoot || isHovered ? 1 : 0.35), lineWidth: isRoot ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredAhn = $0 ? ahn : hoveredAhn == ahn ? nil : hoveredAhn }
        .help([person.name, person.birth?.place ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
        .contextMenu {
            Button("Add Fact…") { state.addingFactForPersonID = person.id }
            Button("Add Spouse…") { state.addRelativeSheet = .spouse(of: person.id) }
            Button("Add Child…") { state.addRelativeSheet = .child(of: person.id, familyID: 0) }
        }
    }

    private func addParentBud(isFather: Bool, of child: PersonSummary) -> some View {
        Button { state.addRelativeSheet = isFather ? .father(of: child.id) : .mother(of: child.id) } label: {
            Text(isFather ? "Add Father" : "Add Mother")
                .foregroundStyle(.secondary)
                .frame(width: cardW, height: 40)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DzindeTheme.hairlineStrong, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add \(isFather ? "father" : "mother") of \(child.name)")
    }
}

// MARK: - Fan chart

public struct RadialFanChartView: View {
    @Environment(AppState.self) private var state
    @State private var hoveredAhn: Int? = nil

    public var body: some View {
        VStack(spacing: 0) {
            if let ped = state.pedigreeData {
                GeometryReader { geo in
                    let gens = min(state.pedigreeGenerations, 5)
                    let maxRadius = min(geo.size.width * 0.45, geo.size.height * 0.78)
                    let centerR = max(56, maxRadius * 0.22)
                    let ringW = (maxRadius - centerR) / CGFloat(max(1, gens - 1))
                    let cx = geo.size.width / 2
                    let cy = (geo.size.height + maxRadius - centerR) / 2 // fan and medallion centred together

                    ZStack {
                        // Outer ancestor wedges
                        ForEach(1..<gens, id: \.self) { g in
                            let count = 1 << g
                            let rIn = centerR + CGFloat(g - 1) * ringW + 4
                            let rOut = rIn + ringW - 4
                            let step = Double.pi / Double(count)

                            ForEach(0..<count, id: \.self) { i in
                                let ahn = count + i
                                let startAngle = Double.pi + Double(i) * step
                                let endAngle = startAngle + step
                                let person = ped.people[ahn]
                                let isPaternal = i < count / 2
                                let isHover = hoveredAhn == ahn

                                FanWedgeShape(
                                    center: CGPoint(x: cx, y: cy),
                                    innerRadius: rIn,
                                    outerRadius: rOut,
                                    startAngle: startAngle,
                                    endAngle: endAngle
                                )
                                .fill(wedgeFill(person: person, isPaternal: isPaternal, isHover: isHover))
                                .overlay(
                                    FanWedgeShape(
                                        center: CGPoint(x: cx, y: cy),
                                        innerRadius: rIn,
                                        outerRadius: rOut,
                                        startAngle: startAngle,
                                        endAngle: endAngle
                                    )
                                    .stroke(
                                        person == nil ? DzindeTheme.hairline : (isPaternal ? DzindeTheme.paternal.opacity(0.42) : DzindeTheme.maternal.opacity(0.42)),
                                        lineWidth: isHover ? 1.8 : 1
                                    )
                                )
                                .contentShape(
                                    FanWedgeShape(
                                        center: CGPoint(x: cx, y: cy),
                                        innerRadius: rIn,
                                        outerRadius: rOut,
                                        startAngle: startAngle,
                                        endAngle: endAngle
                                    )
                                )
                                .onHover { h in hoveredAhn = h ? ahn : (hoveredAhn == ahn ? nil : hoveredAhn) }
                                .onTapGesture {
                                    if let person {
                                        state.selectPerson(person.id)
                                    } else if let child = ped.people[ahn / 2] {
                                        state.addRelativeSheet = (ahn % 2 == 0) ? .father(of: child.id) : .mother(of: child.id)
                                    }
                                }
                                .allowsHitTesting(person != nil || ped.people[ahn / 2] != nil)
                                .accessibilityElement()
                                .accessibilityLabel(person.map { "\($0.name), \($0.lifespanText)" } ?? "Add \(ahn % 2 == 0 ? "father" : "mother") of \(ped.people[ahn / 2]?.name ?? "")")
                                .accessibilityAddTraits(.isButton)
                                .accessibilityHidden(person == nil && ped.people[ahn / 2] == nil)

                                // Label placed at midpoint of wedge
                                let midAngle = (startAngle + endAngle) / 2
                                let midR = (rIn + rOut) / 2
                                let lx = cx + midR * CGFloat(cos(midAngle))
                                let ly = cy + midR * CGFloat(sin(midAngle))
                                let degrees = midAngle * 180.0 / Double.pi + 90.0

                                if let person {
                                    VStack(spacing: 1) {
                                        Text(person.name)
                                            .font(.system(size: g <= 2 ? 12 : (g == 3 ? 10.5 : 9), weight: .semibold))
                                            .foregroundStyle(DzindeTheme.inkPrimary)
                                            .lineLimit(1)
                                        if g <= 3 && !person.lifespanText.isEmpty {
                                            Text(person.lifespanText)
                                                .font(.system(size: 9.5).monospacedDigit())
                                                .foregroundStyle(DzindeTheme.inkSecondary)
                                        }
                                    }
                                    .frame(width: max(58, ringW * (g <= 2 ? 1.8 : 1.05)))
                                    .rotationEffect(.degrees(degrees))
                                    .position(x: lx, y: ly)
                                    .allowsHitTesting(false)
                                } else if g <= 3 && ped.people[ahn / 2] != nil {
                                    Text("Add")
                                        .font(.callout).foregroundStyle(DzindeTheme.inkSecondary)
                                        .rotationEffect(.degrees(degrees))
                                        .position(x: lx, y: ly)
                                        .allowsHitTesting(false)
                                }
                            }
                        }

                        // Center Medallion for Root Person
                        if let root = ped.people[1] {
                            Circle()
                                .fill(DzindeTheme.rootAccent)
                                .frame(width: centerR * 2, height: centerR * 2)
                                .shadow(color: .black.opacity(0.14), radius: 12, x: 0, y: 4)
                                .overlay {
                                    VStack(spacing: 3) {
                                        Text(root.given)
                                            .font(DzindeTheme.editorialTitle(15, weight: .semibold))
                                            .foregroundStyle(DzindeTheme.rootAccentInk)
                                            .lineLimit(1)
                                        Text(root.surname)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(DzindeTheme.rootAccentInk.opacity(0.9))
                                            .lineLimit(1)
                                        if !root.lifespanText.isEmpty {
                                            Text(root.lifespanText)
                                                .font(.system(size: 10.5).monospacedDigit())
                                                .foregroundStyle(DzindeTheme.rootAccentInk.opacity(0.8))
                                        }
                                    }
                                    .padding(10)
                                }
                                .position(x: cx, y: cy)
                        }
                    }
                }
                .background(DzindeTheme.canvas)

                ChartBar(generations: \.pedigreeGenerations, range: 3...5) {
                    Text("Click an ancestor to put them at the centre.").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func wedgeFill(person: PersonSummary?, isPaternal: Bool, isHover: Bool) -> Color {
        guard person != nil else {
            return isHover ? DzindeTheme.surfaceHover : DzindeTheme.surfaceSubtle.opacity(0.55)
        }
        if isPaternal {
            return isHover ? DzindeTheme.paternal.opacity(0.24) : DzindeTheme.paternalSoft
        }
        return isHover ? DzindeTheme.maternal.opacity(0.24) : DzindeTheme.maternalSoft
    }
}

private struct FanWedgeShape: Shape {
    let center: CGPoint
    let innerRadius: CGFloat
    let outerRadius: CGFloat
    let startAngle: Double
    let endAngle: Double

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addArc(center: center, radius: outerRadius, startAngle: .radians(startAngle), endAngle: .radians(endAngle), clockwise: false)
        p.addArc(center: center, radius: innerRadius, startAngle: .radians(endAngle), endAngle: .radians(startAngle), clockwise: true)
        p.closeSubpath()
        return p
    }
}

// MARK: - Family

public struct FamilyGroupStudioView: View {
    @Environment(AppState.self) private var state
    @State private var activeSpouseIndex: Int = 0

    public var body: some View {
        ScrollView {
            if let detail = state.selectedPersonDetail {
                let me = detail.summary
                let spouses = detail.spouses
                let safeIdx = min(activeSpouseIndex, max(0, spouses.count - 1))
                let activeFamily: FamilyDetail? = spouses.isEmpty ? nil : spouses[safeIdx]
                let isMale = me.sex != .female
                let partnerA: PersonSummary? = isMale ? me : activeFamily?.spouse
                let partnerB: PersonSummary? = isMale ? activeFamily?.spouse : me

                VStack(alignment: .leading, spacing: 20) {
                    if spouses.count > 1 {
                        HStack(spacing: 8) {
                            Text("Family with")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(DzindeTheme.inkSecondary)
                            ForEach(Array(spouses.enumerated()), id: \.element.id) { idx, fam in
                                Button(fam.spouse?.name ?? "Unknown partner") {
                                    activeSpouseIndex = idx
                                }
                                .buttonStyle(.bordered)
                                .tint(idx == safeIdx ? DzindeTheme.rootAccent : nil)
                                .controlSize(.small)
                            }
                        }
                    }

                    // Couple side by side with clickable grandparents directly above
                    HStack(alignment: .top, spacing: 18) {
                        partnerColumn(person: partnerA, roleLabel: "Nobody recorded yet", defaultSex: .male, relativeOf: me.id)
                        partnerColumn(person: partnerB, roleLabel: "Nobody recorded yet", defaultSex: .female, relativeOf: me.id)
                    }

                    // Marriage & Family Facts Ribbon
                    if let fam = activeFamily {
                        ArchivalCard(padding: 16) {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("Marriage and family events").font(.headline)
                                    if fam.facts.isEmpty { Text("No wedding or other family event recorded.").foregroundStyle(.secondary) }
                                    ForEach(fam.facts) { f in
                                        Button { state.editingFact = f } label: {
                                            Text("\(f.typeName)  \(Text([f.dateText, f.place, f.description].filter { !$0.isEmpty }.joined(separator: ", ")).foregroundStyle(.secondary))")
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain).help("Edit this fact and its sources")
                                    }
                                }
                                Spacer()
                                Button("Swap Sides") { state.perform { try $0.swapCouple(familyID: fam.id) } }
                                    .help("Show the other partner on the left")
                                Button("Add Fact…") { state.addingFactForPersonID = me.id }
                            }
                            .controlSize(.small)
                        }
                    }

                    // Children Table
                    ArchivalCard(padding: 16) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("Children (\(activeFamily?.children.count ?? 0))")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(DzindeTheme.inkPrimary)
                                Spacer()
                                Button {
                                    state.addRelativeSheet = .child(of: me.id, familyID: activeFamily?.id ?? 0)
                                } label: {
                                    Text("Add Child…")
                                }
                                .controlSize(.small)
                            }

                            if let kids = activeFamily?.children, !kids.isEmpty {
                                VStack(spacing: 0) {
                                    ForEach(Array(kids.enumerated()), id: \.element.id) { idx, child in
                                        Button {
                                            state.selectPerson(child.person.id)
                                        } label: {
                                            HStack(spacing: 12) {
                                                Text("\(idx + 1)")
                                                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                                                    .foregroundStyle(DzindeTheme.inkTertiary)
                                                    .frame(width: 22, alignment: .trailing)
                                                PersonAvatar(person: child.person, size: 30)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    HStack(spacing: 6) {
                                                        Text(child.person.name)
                                                            .font(.system(size: 13.5, weight: .medium))
                                                            .foregroundStyle(DzindeTheme.inkPrimary)
                                                        if child.relFather != .birth {
                                                            StatusPill(child.relFather.label, foreground: DzindeTheme.ochre, background: DzindeTheme.ochreSoft)
                                                        }
                                                    }
                                                    if let bp = child.person.birth?.place, !bp.isEmpty {
                                                        Text(bp)
                                                            .font(.system(size: 11.5))
                                                            .foregroundStyle(DzindeTheme.inkSecondary)
                                                    }
                                                }
                                                Spacer()
                                                Text(child.person.lifespanText)
                                                    .font(.system(size: 12.5).monospacedDigit())
                                                    .foregroundStyle(DzindeTheme.inkSecondary)
                                                if child.spouseCount > 0 {
                                                    Text(child.spouseCount == 1 ? "1 family" : "\(child.spouseCount) families").font(.callout).foregroundStyle(.secondary)
                                                }
                                                Image(systemName: "chevron.right")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(DzindeTheme.inkTertiary)
                                            }
                                            .padding(.vertical, 9)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        if idx < kids.count - 1 { Divider() }
                                    }
                                }
                            } else {
                                Text("No children recorded.")
                                    .font(.system(size: 13))
                                    .foregroundStyle(DzindeTheme.inkTertiary)
                                    .padding(.vertical, 8)
                            }
                        }
                    }
                }
                .padding(28)
                .frame(maxWidth: 1020)
                .frame(maxWidth: .infinity)
            }
        }
        .background(DzindeTheme.canvas)
    }

    private func partnerColumn(person: PersonSummary?, roleLabel: String, defaultSex: Sex, relativeOf: Int) -> some View {
        let parents = person.flatMap { try? state.db?.parentLinks(for: $0.id).first }
        return VStack(alignment: .leading, spacing: 8) {
            if let p = person {
                HStack(spacing: 8) {
                    grandparentChip(title: "Father", parent: parents?.father, childID: p.id, isFather: true)
                    grandparentChip(title: "Mother", parent: parents?.mother, childID: p.id, isFather: false)
                }

                Button {
                    state.selectPerson(p.id)
                } label: {
                    ArchivalCard(padding: 16) {
                        HStack(spacing: 14) {
                            PersonAvatar(person: p, size: 48)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(p.name)
                                    .font(DzindeTheme.editorialTitle(19, weight: .semibold))
                                    .foregroundStyle(DzindeTheme.inkPrimary)
                                if let b = p.birth {
                                    Text("Born \([b.date, b.place].filter { !$0.isEmpty }.joined(separator: " · "))")
                                        .font(.system(size: 12))
                                        .foregroundStyle(DzindeTheme.inkSecondary)
                                        .lineLimit(1)
                                }
                                if let d = p.death {
                                    Text("Died \([d.date, d.place].filter { !$0.isEmpty }.joined(separator: " · "))")
                                        .font(.system(size: 12))
                                        .foregroundStyle(DzindeTheme.inkSecondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                        }
                    }
                }
                .buttonStyle(.plain)
            } else {
                ArchivalCard(padding: 20) {
                    VStack(spacing: 10) {
                        Text(roleLabel)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(DzindeTheme.inkTertiary)
                        Button {
                            state.addRelativeSheet = .spouse(of: relativeOf)
                        } label: {
                            Text("Add Spouse or Partner…")
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, minHeight: 86)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func grandparentChip(title: String, parent: PersonSummary?, childID: Int, isFather: Bool) -> some View {
        Button {
            if let parent {
                state.selectPerson(parent.id)
            } else {
                state.addRelativeSheet = isFather ? .father(of: childID) : .mother(of: childID)
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(isFather ? DzindeTheme.paternal : DzindeTheme.maternal)
                    .frame(width: 6, height: 6)
                Text(parent?.name ?? "Add \(title)")
                    .font(.system(size: 11.5, weight: parent != nil ? .medium : .regular))
                    .foregroundStyle(parent != nil ? DzindeTheme.inkPrimary : DzindeTheme.inkTertiary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(DzindeTheme.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(DzindeTheme.hairline, style: StrokeStyle(lineWidth: 1, dash: parent == nil ? [4, 3] : []))
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Descendants

public struct DescendantsOutlineView: View {
    @Environment(AppState.self) private var state

    public var body: some View {
        VStack(spacing: 0) {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let root = state.descendantTree {
                    DescendantBranchView(node: root, generation: 1)
                }
            }
            .padding(28)
            .frame(maxWidth: 940, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(DzindeTheme.canvas)
        ChartBar(generations: \.descendantGenerations, range: 2...6) {
            Text("Click someone to see their own descendants.").foregroundStyle(.secondary)
        }
        }
    }
}

private struct DescendantBranchView: View {
    @Environment(AppState.self) private var state
    let node: DescendantNode
    let generation: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                state.selectPerson(node.person.id)
            } label: {
                HStack(spacing: 10) {
                    PersonAvatar(person: node.person, size: 28)
                    Text(node.person.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(DzindeTheme.inkPrimary)
                    if !node.person.lifespanText.isEmpty {
                        Text(node.person.lifespanText)
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(DzindeTheme.inkSecondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(DzindeTheme.surface, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(DzindeTheme.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)

            ForEach(node.families) { fam in
                VStack(alignment: .leading, spacing: 6) {
                    if let sp = fam.spouse {
                        Button {
                            state.selectPerson(sp.id)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "heart")
                                    .font(.system(size: 11))
                                    .foregroundStyle(DzindeTheme.maternal)
                                Text(sp.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(DzindeTheme.inkSecondary)
                                if !fam.marriageDate.isEmpty {
                                    Text("m. \(fam.marriageDate)")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(DzindeTheme.inkTertiary)
                                }
                            }
                            .padding(.leading, 22)
                        }
                        .buttonStyle(.plain)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(fam.children) { child in
                            DescendantBranchView(node: child, generation: generation + 1)
                        }
                        if fam.hiddenChildCount > 0 {
                            Text(fam.hiddenChildCount == 1 ? "1 more child. Show more generations to see them." : "\(fam.hiddenChildCount) more children. Show more generations to see them.")
                                .font(.system(size: 12))
                                .foregroundStyle(DzindeTheme.inkTertiary)
                                .padding(.leading, 8)
                        }
                    }
                    .padding(.leading, 26)
                }
            }
        }
    }
}

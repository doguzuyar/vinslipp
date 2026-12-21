import SwiftUI

enum AuctionSortField: String, CaseIterable {
    case producer, lots, ratio, hammer

    var label: String {
        switch self {
        case .producer: return "Producer"
        case .lots: return "Lots"
        case .ratio: return "vs Est."
        case .hammer: return "Hammer"
        }
    }
}

struct AuctionTab: View {
    @ObservedObject var dataService: DataService
    @State private var searchText = ""
    @State private var expandedProducerId: String?
    @AppStorage("auction_sortField") private var sortField: AuctionSortField = .lots
    @AppStorage("auction_sortDirection") private var sortDirection: SortDirection = .descending
    @AppStorage("auction_showLive") private var showLive = false
    @AppStorage("auction_showVintageAnalysis") private var showVintageAnalysis = false
    @AppStorage("auction_selectedRegionsData") private var auctionSelectedRegionsData: Data = {
        (try? JSONEncoder().encode(Set(["Bordeaux", "Burgundy"]))) ?? Data()
    }()

    private func decodeSet(_ data: Data) -> Set<String> {
        (try? JSONDecoder().decode(Set<String>.self, from: data)) ?? []
    }

    private func encodeSet(_ set: Set<String>) -> Data {
        (try? JSONEncoder().encode(set)) ?? Data()
    }

    private func toggleExpanded(_ binding: Binding<String?>, to id: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            binding.wrappedValue = binding.wrappedValue == id ? nil : id
        }
    }

    private var auctionSelectedRegions: Set<String> {
        get { decodeSet(auctionSelectedRegionsData) }
        nonmutating set { auctionSelectedRegionsData = encodeSet(newValue) }
    }

    private let regionFilters = ["Bordeaux", "Burgundy"]

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.hasTopBand) private var hasTopBand
    // At accessibility text sizes the tab bar grows into the header's row, so keep the header below it.
    private var pullIntoTopBand: Bool { hasTopBand && !dynamicTypeSize.isAccessibilitySize }

    // Vintages backed by fewer lots than this are noise, so they are hidden everywhere.
    static let minLots = 3

    /// Region vintage index without the thinly traded vintages.
    private var vintageIndex: [String: [String: Double]] {
        let index = dataService.auctionData?.vintage_index ?? [:]
        let lots = dataService.auctionData?.vintage_index_lots ?? [:]
        return index.reduce(into: [:]) { result, entry in
            result[entry.key] = entry.value.filter { (lots[entry.key]?[$0.key] ?? 0) >= Self.minLots }
        }
    }

    private var hasActiveFilters: Bool {
        // Both regions selected is the default and filters nothing.
        !auctionSelectedRegions.isEmpty && auctionSelectedRegions != Set(regionFilters)
    }

    private var liveLotsByProducer: [String: [LiveWine]] {
        guard let data = dataService.liveWinesData else { return [:] }
        var map: [String: [LiveWine]] = [:]
        for w in data.wines {
            map[normalizedProducerKey(liveProducerKey(w.title)), default: []].append(w)
        }
        return map
    }

    private func liveProducerKey(_ title: String) -> String {
        var s = title
        if let r = s.range(of: #"^\d{4}(-\d{4})?\s+"#, options: .regularExpression) {
            s.removeSubrange(r)
        }
        return s.trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespaces))
    }

    private func normalizedProducerKey(_ s: String) -> String {
        let withoutParens = s.replacingOccurrences(
            of: #"\s*\([^)]*\)"#,
            with: "",
            options: .regularExpression
        )
        let folded = withoutParens.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en"))
            .lowercased()
            .replacingOccurrences(of: "-", with: " ")
        return folded.split(separator: " ").joined(separator: " ")
    }

    private var producers: [AuctionProducer] {
        guard let data = dataService.auctionData else { return [] }
        return data.producers.map { AuctionProducer(name: $0.key, data: $0.value) }
    }

    private var filtered: [AuctionProducer] {
        var list = producers
        let map = liveLotsByProducer

        if !searchText.isEmpty {
            // "haut brion" finds "Haut-Brion", "chateau" finds "Château".
            func fold(_ s: String) -> String {
                s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
                    .replacingOccurrences(of: "-", with: " ")
            }
            let query = fold(searchText)
            list = list.filter { fold($0.name).contains(query) }
        }

        if !auctionSelectedRegions.isEmpty {
            let lowered = auctionSelectedRegions.map { $0.lowercased() }
            list = list.filter { producer in
                producer.regions.contains { lowered.contains($0) }
            }
        }

        if showLive {
            list = list.filter { producer in
                guard let lots = map[normalizedProducerKey(producer.name)] else { return false }
                return !lots.isEmpty
            }
        }

        return sorted(list)
    }

    var body: some View {
        VStack(spacing: 0) {
            aggregateContent
        }
        .safeAreaInset(edge: .bottom) {
            if dataService.auctionData != nil && !(showVintageAnalysis && !showLive) {
                searchBar
            }
        }
        .task {
            if dataService.auctionData == nil {
                await dataService.loadAuction()
            }
            if dataService.liveWinesData == nil {
                await dataService.loadLiveWines()
            }
        }
    }

    @ViewBuilder
    private var aggregateContent: some View {
        if let data = dataService.auctionData {
            summaryBar(data: data)

            VStack(spacing: 0) {
                filterBar
                if showVintageAnalysis && !showLive {
                    vintageAnalysisList
                } else if showLive && dataService.liveWinesData == nil {
                    liveWinesStatus
                } else {
                    sortBar
                    producerList
                }
            }
            .padding(.top, pullIntoTopBand ? -15 : 0)
        } else if dataService.isLoadingAuction {
            Spacer()
            ProgressView("Loading auction data...")
            Spacer()
        } else if let error = dataService.auctionError {
            Spacer()
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(error)
                    .foregroundStyle(.secondary)
                Button("Retry") {
                    Task { await dataService.loadAuction() }
                }
            }
            Spacer()
        }
    }

    // Recent mode needs live_wines.json; without it the list would just be empty.
    @ViewBuilder
    private var liveWinesStatus: some View {
        Spacer()
        if let error = dataService.liveWinesError {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(error)
                    .foregroundStyle(.secondary)
                Button("Retry") {
                    Task { await dataService.loadLiveWines() }
                }
            }
        } else {
            ProgressView("Loading recent lots...")
        }
        Spacer()
    }

    private var searchBar: some View {
        SearchBar(text: $searchText, placeholder: "Search producers...")
    }

    private func summaryBar(data: AuctionData) -> some View {
        // Counts follow the search and filters, so the header matches the list below it.
        let shown = filtered
        return HStack {
            Text("\(shown.count) \(shown.count == 1 ? "producer" : "producers")")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            if showLive {
                let lots = liveLotsByProducer
                Text("\(shown.reduce(0) { $0 + (lots[normalizedProducerKey($1.name)]?.count ?? 0) }) recent lots")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            } else {
                Text("\(shown.reduce(0) { $0 + $1.totalLots }) lots")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        // One line at any text size: the bar shares its row with the iPad tab bar.
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .padding(.horizontal, 24)
        .offset(y: pullIntoTopBand ? -40 : 0)
    }

    private func filterMenu(
        label: String,
        options: [String],
        selected: Set<String>,
        onToggle: @escaping (String) -> Void
    ) -> some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    onToggle(option)
                } label: {
                    HStack {
                        Text(option)
                        if selected.contains(option) {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            FilterChipLabel(label: label, isActive: !selected.isEmpty)
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                FilterChip(label: "Recent", isActive: showLive) {
                    showLive.toggle()
                    if showLive && dataService.liveWinesData == nil {
                        Task { await dataService.loadLiveWines() }
                    }
                }

                filterMenu(label: "Region", options: regionFilters, selected: auctionSelectedRegions) {
                    toggle($0, in: auctionSelectedRegions) { auctionSelectedRegions = $0 }
                }

                if !showLive {
                    FilterChip(label: "Vintage", isActive: showVintageAnalysis) {
                        showVintageAnalysis.toggle()
                    }
                }

                if hasActiveFilters {
                    Button(action: clearAllFilters) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .accessibilityLabel("Reset filters")
                            // Chip-height tap area, so the row keeps its height when the arrow shows.
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    private var sortBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(AuctionSortField.allCases, id: \.self) { field in
                    Button {
                        if sortField == field {
                            sortDirection = sortDirection == .ascending ? .descending : .ascending
                        } else {
                            sortField = field
                            sortDirection = field == .producer ? .ascending : .descending
                        }
                    } label: {
                        HStack(spacing: 2) {
                            Text(field.label)
                                .font(.system(size: 10, weight: sortField == field ? .bold : .regular))
                            if sortField == field {
                                Image(systemName: sortDirection == .ascending ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 8))
                            }
                        }
                        .foregroundStyle(sortField == field ? .primary : .tertiary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                    }
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.bottom, 2)
    }

    private var producerList: some View {
        let map = liveLotsByProducer
        let index = vintageIndex
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(filtered) { producer in
                    let lots = map[normalizedProducerKey(producer.name)] ?? []
                    ProducerRow(
                        producer: producer,
                        liveLots: lots,
                        vintageIndex: index,
                        isExpanded: expandedProducerId == producer.id
                    )
                    .contentShape(Rectangle())
                    .onTapGesture { toggleExpanded($expandedProducerId, to: producer.id) }
                    Divider().padding(.leading, 28)
                }
            }
        }
        .contentMargins(.bottom, 16)
        .refreshable {
            await dataService.loadAuction()
            await dataService.loadLiveWines()
        }
        .overlay {
            if filtered.isEmpty {
                NoResultsView(searchText: searchText)
            }
        }
    }

    private var vintageAnalysisList: some View {
        // Every vintage, thin ones included: vintageSection greys those under minLots.
        let index = dataService.auctionData?.vintage_index ?? [:]
        let lotsIndex = dataService.auctionData?.vintage_index_lots ?? [:]
        let regions = regionFilters.filter {
            auctionSelectedRegions.isEmpty || auctionSelectedRegions.contains($0)
        }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(regions, id: \.self) { region in
                    if let factors = index[region.lowercased()], !factors.isEmpty {
                        vintageSection(region: region, factors: factors, lots: lotsIndex[region.lowercased()] ?? [:])
                    }
                }
            }
        }
        .contentMargins(.bottom, 16)
        .refreshable {
            await dataService.loadAuction()
        }
    }

    private func vintageSection(region: String, factors: [String: Double], lots: [String: Int]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(region)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 6)
            ForEach(factors.keys.sorted(by: >), id: \.self) { vintage in
                if let factor = factors[vintage] {
                    let isSignal = (lots[vintage] ?? 0) >= Self.minLots
                    HStack(spacing: 8) {
                        Text(vintage)
                            .font(.caption.weight(.medium))
                        if let n = lots[vintage] {
                            Text("\(n) \(n == 1 ? "lot" : "lots")")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Text(String(format: "%.2fx", factor))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(isSignal ? vintageFactorColor(factor) : .secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(isSignal ? vintageFactorColor(factor).opacity(0.08) : Color.clear)
                    Divider().padding(.leading, 16)
                }
            }
        }
    }

    private func sorted(_ list: [AuctionProducer]) -> [AuctionProducer] {
        list.sorted { x, y in
            // Descending swaps the pair; negating the result breaks on ties.
            let (a, b) = sortDirection == .ascending ? (x, y) : (y, x)
            let result: Bool
            switch sortField {
            case .producer:
                result = a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            case .lots:
                result = a.totalLots < b.totalLots
            case .hammer:
                result = a.avgHammerSek < b.avgHammerSek
            case .ratio:
                result = (a.avgRatio ?? 0) < (b.avgRatio ?? 0)
            }
            return result
        }
    }

    private func toggle(_ value: String, in set: Set<String>, update: (Set<String>) -> Void) {
        var s = set
        if s.contains(value) { s.remove(value) } else { s.insert(value) }
        update(s)
    }

    private func clearAllFilters() {
        auctionSelectedRegions = []
        searchText = ""
    }
}

// Green at or above the reference (1.0x), yellow down to 0.8x, red below.
func vintageFactorColor(_ factor: Double) -> Color {
    if factor >= 1 { return .green }
    if factor >= 0.8 { return .yellow }
    return .red
}

/// A producer's record against estimates: within 5% either way is just "as estimated".
func recordColor(_ percent: Double?) -> Color {
    guard let percent else { return .gray }
    // Rounded like the label, so "-5%" is never grey.
    let shown = percent.rounded()
    if shown >= 5 { return .green }
    if shown <= -5 { return .red }
    return .secondary
}

/// Whether a lot tends to sell above (+1) or below (-1) its estimate, 0 when nothing stands out.
/// From an analysis of 5 471 sold lots (2026-12-21): the producer's own record against estimates,
/// shrunk toward zero for producers with few sales, plus the price level (cheap lots go over, dear ones under).
/// Lots marked -1 sold at a median 0.90x estimate; Bukowskis' estimate alone is otherwise the best guess.
func estimateTrend(producer: AuctionProducer, estimatePerBottle: Int) -> Int {
    guard estimatePerBottle > 0 else { return 0 }
    let record = producer.avgRatio.map { log($0) * Double(producer.sold) / Double(producer.sold + 5) } ?? 0
    let level: Double
    switch estimatePerBottle {
    case ..<1000: level = 0.052
    case ..<2000: level = 0.040
    case ..<4000: level = 0.003
    default: level = -0.040
    }
    let score = record + level
    return score > 0.08 ? 1 : score < -0.08 ? -1 : 0
}

// MARK: - Producer Row

struct ProducerRow: View {
    let producer: AuctionProducer
    let liveLots: [LiveWine]
    let vintageIndex: [String: [String: Double]]
    let isExpanded: Bool
    @State private var expandedLotId: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(recordColor(producer.premiumPercent))
                    .frame(width: 4, height: 32)

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(producer.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if !liveLots.isEmpty {
                            Text("\(liveLots.count) recent")
                                .font(.system(size: 9, weight: .semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.15))
                                .foregroundStyle(Color.accentColor)
                                .clipShape(Capsule())
                        }
                        Spacer()
                        // The producer's track record against Bukowskis' estimates, the one stats number that predicts.
                        if let prem = producer.premiumPercent {
                            Text("\(prem >= 0 ? "+" : "")\(Int(prem.rounded()))%")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(recordColor(prem))
                                .accessibilityLabel("\(Int(prem.rounded())) percent versus estimate")
                        }
                    }
                    Text("\(producer.sold) sold, avg \(producer.avgHammerSek.formatted()) SEK/bt")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 12)

            if isExpanded {
                ProducerDetail(
                    producer: producer,
                    liveLots: liveLots,
                    vintageIndex: vintageIndex,
                    expandedLotId: $expandedLotId
                )
            }
        }
    }
}

// MARK: - Producer Detail

struct ProducerDetail: View {
    let producer: AuctionProducer
    let liveLots: [LiveWine]
    let vintageIndex: [String: [String: Double]]
    @Binding var expandedLotId: String?

    private func vintageFactor(for lot: LiveWine) -> Double? {
        guard lot.vintage > 0 else { return nil }
        return vintageIndex[lot.category]?[String(lot.vintage)]
    }

    private var producerRegion: String? { producer.regions.first }

    private var regionIndexLabel: String {
        guard let region = producerRegion else { return "Region" }
        return region == "bordeaux" ? "Bdx" : region == "burgundy" ? "Burg" : region
    }

    @EnvironmentObject private var dataService: DataService

    // Region-level vintage index (the Vintage view's factor) for this producer's region.
    // Like vs Avg, a vintage under minLots region lots still shows, in grey.
    @ViewBuilder
    private func regionIndexText(for vintage: Int) -> some View {
        if let region = producerRegion,
           let factor = dataService.auctionData?.vintage_index?[region]?[String(vintage)] {
            let lots = dataService.auctionData?.vintage_index_lots?[region]?[String(vintage)] ?? 0
            Text(String(format: "%.2fx", factor))
                .font(.caption2.weight(.medium))
                .foregroundStyle(lots >= AuctionTab.minLots ? vintageFactorColor(factor) : .secondary)
        } else {
            Text("n/a")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    // nil until tapped: the price history starts open only when nothing is for sale.
    @State private var showHistory: Bool?
    @State private var showAbout = false

    private var historyOpen: Bool { showHistory ?? liveLots.isEmpty }

    /// A vintage's past average per bottle against the producer's overall average.
    private func vintageRatio(_ vintage: Int) -> Double? {
        guard let stat = producer.vintageStats[String(vintage)],
              stat.avg_hammer_sek > 0, producer.avgHammerSek > 0 else { return nil }
        return Double(stat.avg_hammer_sek) / Double(producer.avgHammerSek)
    }

    // Same look as the app's other section titles and folds ("Past Releases (12)").
    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
    }

    private func foldHeader(_ title: String, isOpen: Bool, toggle: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { toggle() }
        } label: {
            HStack {
                sectionHeader(title)
                Spacer()
                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()

            if !liveLots.isEmpty {
                // Not "for sale": the list also holds lots that already ended unsold.
                sectionHeader("Current Auction (\(liveLots.count))")
                    .padding(.top, 6)
                VStack(spacing: 0) {
                    ForEach(liveLots.sorted(by: liveLotOrder)) { lot in
                        LiveWineRow(
                            wine: lot,
                            isExpanded: expandedLotId == lot.id,
                            vintageFactor: vintageFactor(for: lot),
                            trend: estimateTrend(producer: producer, estimatePerBottle: lot.displayEstimate.priceNumeric)
                        )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    expandedLotId = expandedLotId == lot.id ? nil : lot.id
                                }
                            }
                        Divider()
                    }
                }
                .padding(.horizontal, -28)
            }

            if !producer.vintages.isEmpty {
                foldHeader("Price History (\(producer.vintages.count) vintages)", isOpen: historyOpen) {
                    showHistory = !historyOpen
                }
                .padding(.top, 6)
            }

            if !producer.vintages.isEmpty && historyOpen {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Vintage / Lots / Avg Hammer per bt")
                        Spacer()
                        Text("vs Avg")
                            .frame(width: 42, alignment: .trailing)
                        Text(regionIndexLabel)
                            .frame(width: 42, alignment: .trailing)
                    }
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .textCase(.uppercase)
                    VStack(spacing: 0) {
                        ForEach(producer.vintages.sorted(by: >), id: \.self) { vintage in
                            let stat = producer.vintageStats[String(vintage)]
                            let ratio = vintageRatio(vintage)
                            // Under minLots sales the ratio is shown in grey: one or two lots are no vintage signal.
                            let isSignal = (stat?.lots ?? 0) >= AuctionTab.minLots
                            HStack(spacing: 8) {
                                Text(String(vintage))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 32, alignment: .leading)
                                if let stat {
                                    Text("\(stat.lots) \(stat.lots == 1 ? "lot" : "lots")")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                    Spacer()
                                    Text("\(stat.avg_hammer_sek.formatted()) SEK")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Group {
                                        if let ratio {
                                            Text(String(format: "%.2fx", ratio))
                                                .font(.caption2.weight(.medium))
                                                .foregroundStyle(isSignal ? vintageFactorColor(ratio) : .secondary)
                                        } else {
                                            Text("n/a")
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    .frame(width: 42, alignment: .trailing)
                                } else {
                                    Spacer()
                                    Text("No sales")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                regionIndexText(for: vintage)
                                    .frame(width: 42, alignment: .trailing)
                            }
                            .padding(.horizontal, 28)
                            .padding(.vertical, 4)
                            .background(isSignal ? ratio.map { vintageFactorColor($0).opacity(0.08) } ?? Color.clear : Color.clear)
                        }
                    }
                    .padding(.horizontal, -28)
                }
            }

            if let info = producer.info, !info.isEmpty {
                foldHeader("About", isOpen: showAbout) { showAbout.toggle() }
                if showAbout {
                    Text(info)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 10)
    }

    private func liveLotOrder(_ a: LiveWine, _ b: LiveWine) -> Bool {
        a.vintage > b.vintage
    }
}

// MARK: - Live Wine Row

struct LiveWineRow: View {
    let wine: LiveWine
    let isExpanded: Bool
    /// Region vintage index, only when backed by enough lots.
    var vintageFactor: Double?
    /// +1 likely above the estimate, -1 likely below, 0 nothing stands out (see estimateTrend).
    var trend: Int = 0
    @EnvironmentObject var cellarService: CellarService
    @State private var safariURL: URL?
    @State private var showAddToCellar = false

    private var barColor: Color {
        wine.category == "bordeaux" ? .vinslippBordeaux : .vinslippBurgundy
    }

    private var cellarEntry: CellarEntry {
        let winery: String
        if wine.vintage > 0 {
            winery = wine.title
                .replacingOccurrences(of: " \(wine.vintage)", with: "")
                .replacingOccurrences(of: "\(wine.vintage) ", with: "")
                .trimmingCharacters(in: .whitespaces)
        } else {
            winery = wine.title
        }
        return CellarEntry(
            status: .cellar,
            winery: winery,
            vintage: wine.vintage > 0 ? String(wine.vintage) : "",
            // Auction categories are Bordeaux and Burgundy, both French red.
            region: wine.category.capitalized,
            country: "France",
            wineType: "Red Wine",
            // "No bids" and "Unsold" carry no price, so fall back to the estimate.
            price: wine.hammer_price.priceNumeric > 0 ? wine.displayHammer : wine.displayEstimate,
            count: wine.bottles,
            links: [wine.url],
            source: .auction
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(barColor)
                    .frame(width: 4, height: 32)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        // How strong the year is for the region: green, yellow or red like the Vintage view.
                        if let vintageFactor {
                            Circle()
                                .fill(vintageFactorColor(vintageFactor))
                                .frame(width: 6, height: 6)
                                .accessibilityLabel(vintageFactor >= 1 ? "Strong vintage" : vintageFactor >= 0.8 ? "Average vintage" : "Weak vintage")
                        }
                        Text(wine.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Spacer()
                        Text(wine.hammer_price)
                            .font(.caption.weight(.medium))
                    }
                    HStack(spacing: 6) {
                        Text("Est. \(wine.estimate)\(wine.isMultiBottle ? ", \(wine.bottles) bts" : "")")
                            .lineLimit(1)
                        Spacer()
                        if trend != 0 {
                            Label(trend > 0 ? "Likely above" : "Likely below",
                                  systemImage: trend > 0 ? "arrow.up" : "arrow.down")
                                .labelStyle(.titleAndIcon)
                                .foregroundStyle(trend > 0 ? .red : .green)
                                .accessibilityLabel(trend > 0 ? "Likely to sell above estimate" : "Likely to sell below estimate")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 12)

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    Divider()

                    if wine.isMultiBottle {
                        Text("Per bottle: est. \(wine.displayEstimate)\(wine.hammer_price.priceNumeric > 0 ? ", bid \(wine.displayHammer)" : "")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 12) {
                        if let url = URL(string: wine.url) {
                            Button { safariURL = url } label: {
                                Label("Bukowskis", systemImage: "globe")
                                    .font(.caption.weight(.medium))
                            }
                        }
                        Button {
                            showAddToCellar = true
                        } label: {
                            Label("Cellar", systemImage: "plus.circle")
                                .font(.caption.weight(.medium))
                        }
                        Spacer()
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 10)
                .sheet(item: $safariURL) { url in
                    SafariView(url: url)
                        .ignoresSafeArea()
                }
                .sheet(isPresented: $showAddToCellar) {
                    WineEditSheet(entry: cellarEntry, isNew: true) { entry in
                        cellarService.addEntry(entry)
                    }
                }
            }
        }
        .background(
            isExpanded ? barColor.opacity(0.15) : Color.clear
        )
    }
}

import SwiftUI
import UniformTypeIdentifiers

enum CellarSortField: String, CaseIterable {
    case year, winery, wine, vintage, region, price, count

    var label: String {
        switch self {
        case .year: return "Year"
        case .winery: return "Winery"
        case .wine: return "Wine"
        case .vintage: return "Vintage"
        case .region: return "Region"
        case .price: return "Price"
        case .count: return "Count"
        }
    }
}

struct CellarTab: View {
    @ObservedObject var cellarService: CellarService
    @State private var selectedYear: String?
    @State private var expandedWineId: UUID?
    @AppStorage("cellar_sortField") private var sortField: CellarSortField = .year
    @AppStorage("cellar_sortDirection") private var sortDirection: SortDirection = .ascending
    @State private var searchText = ""
    @State private var showFilePicker = false
    @AppStorage("cellar_chartMode") private var showVintage = false
    @AppStorage("cellar_showHistory") private var showHistory = false
    @State private var showAddSheet = false
    @State private var editingEntry: CellarEntry?
    @State private var shareURL: URL?
    @State private var deleteCandidate: CellarEntry?
    @State private var ratingCandidate: CellarEntry?
    @State private var showClearConfirm = false
    @State private var showImportConfirm = false

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // A narrow iPad window (Slide Over, a small Split View side) is compact and gets the phone layout.
    private var isSideBySide: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular
    }

    private var filtered: [CellarEntry] {
        guard let data = cellarService.cellarData else { return [] }
        var wines = data.wines

        if let year = selectedYear {
            wines = wines.filter { wine in
                if showVintage {
                    return (wine.vintage.isEmpty ? "-" : wine.vintage) == year
                } else {
                    let yearKey = wine.drinkYear.isEmpty
                        ? (wine.vintage.isEmpty ? "-" : wine.vintage)
                        : wine.drinkYear
                    return yearKey == year
                }
            }
        }

        return sorted(filteredBySearch(wines))
    }

    private var filteredHistory: [CellarEntry] {
        filteredBySearch(cellarService.historyEntries)
    }

    private func filteredBySearch(_ wines: [CellarEntry]) -> [CellarEntry] {
        guard !searchText.isEmpty else { return wines }
        let query = searchText.lowercased()
        return wines.filter {
            $0.winery.lowercased().contains(query) ||
            $0.wineName.lowercased().contains(query) ||
            $0.region.lowercased().contains(query)
        }
    }

    var body: some View {
        Group {
            if showHistory && cellarService.hasHistory {
                VStack(spacing: 0) {
                    historyBar
                    historyList
                }
            } else if let data = cellarService.cellarData {
                if isSideBySide {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 8) {
                            BottleChart(
                                yearCounts: showVintage ? data.vintageCounts : data.yearCounts,
                                colorPalette: showVintage ? data.vintagePalette : data.colorPalette,
                                selectedYear: $selectedYear,
                                vertical: true
                            )
                            .padding(.horizontal, 12)
                            .padding(.top, 4)

                            Spacer()
                            summaryBar(data: data)
                            sortBar
                        }
                        .frame(width: 400)

                        Divider()

                        wineList
                    }
                } else {
                    VStack(spacing: 0) {
                        BottleChart(
                            yearCounts: showVintage ? data.vintageCounts : data.yearCounts,
                            colorPalette: showVintage ? data.vintagePalette : data.colorPalette,
                            selectedYear: $selectedYear
                        )
                        .padding(.horizontal, 12)
                        .padding(.top, 4)

                        summaryBar(data: data)
                        sortBar
                        wineList
                    }
                }
            } else if cellarService.isProcessing {
                VStack {
                    Spacer()
                    ProgressView("Processing...")
                    Spacer()
                }
            } else {
                emptyState
            }
        }
        .safeAreaInset(edge: .bottom) {
            if cellarService.cellarData != nil || (showHistory && cellarService.hasHistory) {
                searchBar
            }
        }
        .fileImporter(
            isPresented: $showFilePicker,
            allowedContentTypes: [.commaSeparatedText, .plainText, .data],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                cellarService.importFromURLs(urls)
            }
        }
        .sheet(isPresented: $showAddSheet) {
            WineEditSheet(entry: CellarEntry(), isNew: true) { newEntry in
                cellarService.addEntry(newEntry)
            }
        }
        .sheet(item: $editingEntry) { entry in
            WineEditSheet(
                entry: entry,
                isNew: false,
                onDuplicate: { edited in
                    cellarService.addEntry(edited.duplicated())
                }
            ) { updated in
                cellarService.updateEntry(updated)
            }
        }
        // Cellar and History share expandedWineId; start each list collapsed.
        .onChange(of: showHistory) { expandedWineId = nil }
        // A selected year whose last wine left has no bar to tap off; drop the selection.
        .onChange(of: cellarService.entries) {
            guard let year = selectedYear else { return }
            let data = cellarService.cellarData
            let counts = (showVintage ? data?.vintageCounts : data?.yearCounts) ?? [:]
            if counts[year] == nil { selectedYear = nil }
        }
        .sheet(item: $shareURL) { url in
            ActivityView(activityItems: [url])
        }
        .alert(
            "Remove Wine",
            isPresented: Binding(
                get: { deleteCandidate != nil },
                set: { if !$0 { deleteCandidate = nil } }
            )
        ) {
            if let entry = deleteCandidate, entry.count > 1 {
                Button("Remove 1 Bottle") {
                    cellarService.decrementCount(id: entry.id)
                    deleteCandidate = nil
                }
            }
            if deleteCandidate?.status == .cellar {
                Button("Move to History") {
                    if let entry = deleteCandidate {
                        cellarService.moveToHistory(id: entry.id)
                        deleteCandidate = nil
                        ratingCandidate = entry
                    }
                }
            }
            Button("Delete Permanently", role: .destructive) {
                if let entry = deleteCandidate {
                    cellarService.removeEntry(id: entry.id)
                    deleteCandidate = nil
                }
            }
            Button("Cancel", role: .cancel) {
                deleteCandidate = nil
            }
        } message: {
            if let entry = deleteCandidate {
                Text("What would you like to do with \(entry.winery) \(entry.wineName)?")
            }
        }
        .alert(
            "Rate This Wine",
            isPresented: Binding(
                get: { ratingCandidate != nil },
                set: { if !$0 { ratingCandidate = nil } }
            )
        ) {
            ForEach((1...4).reversed(), id: \.self) { n in
                Button(String(repeating: "\u{2605}", count: n)) {
                    // Rate the stored history entry, not the cellar copy captured before the move.
                    if let id = ratingCandidate?.id,
                       var entry = cellarService.entries.first(where: { $0.id == id }) {
                        entry.userRating = "\(n)"
                        cellarService.updateEntry(entry)
                    }
                    ratingCandidate = nil
                }
            }
            Button("Not Now", role: .cancel) {
                ratingCandidate = nil
            }
        } message: {
            if let entry = ratingCandidate {
                Text("How was \(entry.winery) \(entry.wineName)?")
            }
        }
        .alert("Clear All Wines?", isPresented: $showClearConfirm) {
            Button("Clear All", role: .destructive) {
                cellarService.clearData()
                selectedYear = nil
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This removes every wine in your cellar and history. Export first if you want a backup.")
        }
        .alert("Replace Your Cellar?", isPresented: $showImportConfirm) {
            Button("Import", role: .destructive) { showFilePicker = true }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Importing replaces all wines currently in your cellar and history. Export first if you want a backup.")
        }
        .alert(
            "Cellar Error",
            isPresented: Binding(
                get: { cellarService.error != nil },
                set: { if !$0 { cellarService.error = nil } }
            )
        ) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(cellarService.error ?? "")
        }
    }

    private func requestImport() {
        if cellarService.entries.isEmpty {
            showFilePicker = true
        } else {
            showImportConfirm = true
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "cube.box")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("Cellar")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("Add wines from Releases or Auctions, or import your cellar")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)

            HStack(spacing: 12) {
                Button {
                    showAddSheet = true
                } label: {
                    Label("Add Wine", systemImage: "plus")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(Color(.systemGray5))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                Button {
                    requestImport()
                } label: {
                    Label("Import Cellar", systemImage: "doc.badge.plus")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(Color(.systemGray5))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }

            if cellarService.hasHistory {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showHistory = true }
                } label: {
                    Label("View History", systemImage: "clock.arrow.circlepath")
                        .font(.caption.weight(.medium))
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Ways to build your cellar:")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "plus.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Tap \"Cellar\" on any wine in Releases or Auctions")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "square.and.pencil")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Manually add wines with the Add Wine button")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "doc.badge.plus")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Import a Vinslipp export, or your Vivino cellar CSV export")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 4)

            Spacer()
        }
    }

    // MARK: - Summary Bar

    @ViewBuilder
    private var summaryChips: some View {
        if cellarService.hasHistory {
            FilterChip(label: "History", isActive: false) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showHistory = true
                }
            }
        }
        FilterChip(label: showVintage ? "Vintage" : "Drink year", isActive: false) {
            withAnimation(.easeInOut(duration: 0.2)) {
                showVintage.toggle()
                selectedYear = nil
            }
        }

        Button {
            showAddSheet = true
        } label: {
            Image(systemName: "plus")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .background(Color(.systemGray5))
                .clipShape(Capsule())
        }
    }

    @ViewBuilder
    private func summaryTotals(_ data: CellarData) -> some View {
        Text("\(data.totalBottles) bottles")
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
        if !data.totalValueText.isEmpty {
            Text("·")
                .foregroundStyle(.tertiary)
            Text(data.totalValueText)
                .font(.caption)
                .foregroundStyle(.tertiary)
        }

    }

    private var summaryMenu: some View {
        Menu {
            Button {
                if let url = cellarService.exportCSV() {
                    shareURL = url
                }
            } label: {
                Label("Export Cellar", systemImage: "square.and.arrow.up")
            }
            Button {
                requestImport()
            } label: {
                Label("Import Cellar", systemImage: "doc.badge.plus")
            }
            Divider()
            Button(role: .destructive) {
                showClearConfirm = true
            } label: {
                Label("Clear All", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    private func summaryBar(data: CellarData) -> some View {
        Group {
            // Accessibility text sizes don't fit one row (the iPad column is 400 pt): totals go below.
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        summaryChips
                        Spacer()
                        summaryMenu
                    }
                    HStack(spacing: 6) { summaryTotals(data) }
                }
            } else {
                HStack(spacing: 6) {
                    summaryChips
                    Spacer()
                    summaryTotals(data)
                    summaryMenu
                }
            }
        }
        // Shrink rather than wrap a letter per line.
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    // MARK: - Sort Bar

    private var sortBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(CellarSortField.allCases, id: \.self) { field in
                    Button {
                        if sortField == field {
                            sortDirection = sortDirection == .ascending ? .descending : .ascending
                        } else {
                            sortField = field
                            sortDirection = .ascending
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

    // MARK: - Search Bar

    private var searchBar: some View {
        SearchBar(text: $searchText)
    }

    // MARK: - Wine List

    @State private var draggedCellarWine: CellarEntry?

    private var wineList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(filtered) { wine in
                    let row = CellarWineRow(
                        wine: wine,
                        isExpanded: expandedWineId == wine.id,
                        colorHex: showVintage
                            ? cellarService.cellarData?.vintagePalette[wine.vintage.isEmpty ? "-" : wine.vintage]
                            : nil,
                        onEdit: { editingEntry = wine },
                        onIncrement: { cellarService.incrementCount(id: wine.id) },
                        onDecrement: {
                            deleteCandidate = wine
                        }
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            expandedWineId = expandedWineId == wine.id ? nil : wine.id
                        }
                    }

                    if canReorder {
                        row
                            .onDrag {
                                draggedCellarWine = wine
                                return NSItemProvider(object: wine.id.uuidString as NSString)
                            }
                            .onDrop(of: [.text], delegate: CellarReorderDelegate(
                                target: wine,
                                draggedItem: $draggedCellarWine,
                                group: { yearGroup(for: $0) },
                                cellarService: cellarService
                            ))
                    } else {
                        row
                    }
                    Divider().padding(.leading, 28)
                }
            }
        }
        .contentMargins(.bottom, 16)
        .overlay {
            if filtered.isEmpty {
                NoResultsView(searchText: searchText)
            }
        }
    }

    // MARK: - History Bar

    private var historyBar: some View {
        HStack(spacing: 6) {
            FilterChip(label: "Cellar", isActive: false) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showHistory = false
                }
            }

            Button {
                showAddSheet = true
            } label: {
                Image(systemName: "plus")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .background(Color(.systemGray5))
                    .clipShape(Capsule())
            }

            Spacer()
            Text("\(filteredHistory.count) \(filteredHistory.count == 1 ? "wine" : "wines")")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    // MARK: - History List

    private var historyList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(filteredHistory) { wine in
                    HistoryWineRow(
                        wine: wine,
                        isExpanded: expandedWineId == wine.id,
                        onEdit: { editingEntry = wine },
                        onDelete: { deleteCandidate = wine },
                        onRestore: { cellarService.incrementCount(id: wine.id) }
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            expandedWineId = expandedWineId == wine.id ? nil : wine.id
                        }
                    }
                    Divider().padding(.leading, 16)
                }
            }
        }
        .contentMargins(.bottom, 16)
        .overlay {
            if filteredHistory.isEmpty {
                NoResultsView(searchText: searchText)
            }
        }
    }

    // MARK: - Sorting

    // Hand ordering only makes sense while the list is grouped by drink year.
    private var canReorder: Bool {
        sortField == .year && !showVintage
    }

    private func drinkYearKey(_ wine: CellarEntry) -> String {
        wine.drinkYear.isEmpty ? wine.vintage : wine.drinkYear
    }

    /// All cellar wines sharing a wine's drink year, in display order.
    private func yearGroup(for wine: CellarEntry) -> [CellarEntry] {
        guard let wines = cellarService.cellarData?.wines else { return [] }
        let key = drinkYearKey(wine)
        return sorted(wines.filter { drinkYearKey($0) == key })
    }

    private func sorted(_ wines: [CellarEntry]) -> [CellarEntry] {
        wines.sorted { x, y in
            if sortField == .year && !showVintage && drinkYearKey(x) == drinkYearKey(y) {
                // Same drink year: hand order first, vintage for the rest.
                // Both stay ascending so flipping the year arrow doesn't
                // reverse an order set by hand.
                let xOrder = x.manualOrder ?? Int.max
                let yOrder = y.manualOrder ?? Int.max
                return xOrder == yOrder ? x.vintage < y.vintage : xOrder < yOrder
            }
            // Descending swaps the pair; negating the result breaks on ties.
            let (a, b) = sortDirection == .ascending ? (x, y) : (y, x)
            let result: Bool
            switch sortField {
            case .year:
                if showVintage {
                    result = a.vintage < b.vintage
                } else {
                    result = drinkYearKey(a) < drinkYearKey(b)
                }
            case .winery:
                result = a.winery.localizedCaseInsensitiveCompare(b.winery) == .orderedAscending
            case .wine:
                result = a.wineName.localizedCaseInsensitiveCompare(b.wineName) == .orderedAscending
            case .vintage:
                result = a.vintage < b.vintage
            case .region:
                result = a.region.localizedCaseInsensitiveCompare(b.region) == .orderedAscending
            case .price:
                result = a.priceNumeric < b.priceNumeric
            case .count:
                result = a.count < b.count
            }
            return result
        }
    }

}

// MARK: - Cellar Wine Row

struct CellarWineRow: View {
    let wine: CellarEntry
    let isExpanded: Bool
    /// Overrides the drink-year colour, e.g. with the vintage colour in Vintage mode.
    var colorHex: String?
    let onEdit: () -> Void
    let onIncrement: () -> Void
    let onDecrement: () -> Void

    private var color: Color { Color(hex: colorHex ?? wine.color) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(color)
                    .frame(width: 4, height: 44)

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(wine.winery)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Spacer()
                        Text("\u{00d7}\(wine.count)")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text(wine.wineName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        if !wine.price.isEmpty {
                            Text(wine.price)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 8) {
                        Text(wine.vintage)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                        if !wine.region.isEmpty {
                            Text(wine.region)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                        if !wine.country.isEmpty {
                            Text(wine.country)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                        if !wine.wineType.isEmpty {
                            Text(wine.wineType)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if !wine.drinkYear.isEmpty {
                            Text(wine.drinkYear)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 12)

            if isExpanded {
                CellarWineDetail(
                    wine: wine,
                    onEdit: onEdit,
                    onIncrement: onIncrement,
                    onDecrement: onDecrement
                )
            }
        }
        .background(
            isExpanded ? color.opacity(0.15) : Color.clear
        )
    }
}

// MARK: - History Wine Row

private struct HistoryWineRow: View {
    let wine: CellarEntry
    let isExpanded: Bool
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onRestore: () -> Void
    @State private var safariURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(wine.winery)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    if wine.stars > 0 {
                        Text(String(repeating: "\u{2605}", count: wine.stars))
                            .font(.caption)
                            .foregroundStyle(.yellow)
                    }
                }
                HStack {
                    Text(wine.wineName)
                        .lineLimit(1)
                    Spacer()
                    Text(wine.price)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if !wine.vintage.isEmpty {
                        Text(wine.vintage)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    if !wine.region.isEmpty {
                        Text(wine.region)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    if !wine.country.isEmpty {
                        Text(wine.country)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    if !wine.wineType.isEmpty {
                        Text(wine.wineType)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Spacer()
                    // Moving a wine to history stamps addedDate, so here it is the day it was drunk.
                    Text(DateFormatters.iso.date(from: wine.addedDate)?
                        .formatted(date: .abbreviated, time: .omitted) ?? wine.addedDate)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 16)

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    Divider()

                    HStack(spacing: 12) {
                        linkButtons(wine.links, safariURL: $safariURL)
                        Button(action: onEdit) {
                            Label("Edit", systemImage: "pencil")
                                .font(.caption.weight(.medium))
                        }
                        Button(action: onRestore) {
                            Label("Restore", systemImage: "arrow.uturn.backward")
                                .lineLimit(1)
                                .font(.caption.weight(.medium))
                        }

                        Spacer()

                        Button(role: .destructive, action: onDelete) {
                            Label("Delete", systemImage: "trash")
                                .font(.caption.weight(.medium))
                        }
                    }

                    if !wine.notes.isEmpty {
                        Text(wine.notes)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 10)
                .sheet(item: $safariURL) { url in
                    SafariView(url: url)
                        .ignoresSafeArea()
                }
            }
        }
        .background(isExpanded ? Color(.systemGray5).opacity(0.5) : Color.clear)
    }
}

// MARK: - Cellar Wine Detail

struct CellarWineDetail: View {
    let wine: CellarEntry
    let onEdit: () -> Void
    let onIncrement: () -> Void
    let onDecrement: () -> Void
    @State private var safariURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()

            HStack(spacing: 12) {
                linkButtons(wine.links, safariURL: $safariURL)

                Button(action: onEdit) {
                    Label("Edit", systemImage: "pencil")
                        .font(.caption.weight(.medium))
                }

                Spacer()

                HStack(spacing: 8) {
                    Button(action: onDecrement) {
                        Image(systemName: "minus.circle")
                            .font(.body)
                    }
                    .disabled(wine.count <= 0)

                    Text("\(wine.count)")
                        .font(.subheadline.weight(.medium).monospacedDigit())
                        .frame(minWidth: 20)

                    Button(action: onIncrement) {
                        Image(systemName: "plus.circle")
                            .font(.body)
                    }
                }
            }

            if !wine.notes.isEmpty {
                Text(wine.notes)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 10)
        .sheet(item: $safariURL) { url in
            SafariView(url: url)
                .ignoresSafeArea()
        }
    }
}

// MARK: - Link Label Helper

@ViewBuilder
private func linkButtons(_ links: [String], safariURL: Binding<URL?>) -> some View {
    ForEach(links.filter { !$0.isEmpty }, id: \.self) { linkStr in
        if let url = URL(string: linkStr) {
            Button { safariURL.wrappedValue = url } label: {
                Label(linkLabel(linkStr), systemImage: "globe")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            }
        }
    }
}

private func linkLabel(_ urlString: String) -> String {
    // Same normalising as SafariView, so "www.vivino.com/..." is labelled Vivino too.
    guard let url = URL(string: urlString), let host = SafariView.webURL(url).host?.lowercased() else { return "Link" }
    if host.contains("vivino") { return "Vivino" }
    if host.contains("bukowskis") { return "Bukowskis" }
    if host.contains("systembolaget") { return "Systembolaget" }
    return "Link"
}

// MARK: - Activity View (Share Sheet)

struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Cellar Reorder Drop Delegate

private struct CellarReorderDelegate: DropDelegate {
    let target: CellarEntry
    @Binding var draggedItem: CellarEntry?
    let group: (CellarEntry) -> [CellarEntry]
    let cellarService: CellarService

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func dropEntered(info: DropInfo) {
        guard let dragged = draggedItem, dragged.id != target.id else { return }
        var wines = group(dragged)
        // Wines only move within their own drink year.
        guard let fromIndex = wines.firstIndex(where: { $0.id == dragged.id }),
              let toIndex = wines.firstIndex(where: { $0.id == target.id }) else { return }
        wines.move(
            fromOffsets: IndexSet(integer: fromIndex),
            toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex
        )
        withAnimation {
            cellarService.setCellarOrder(wines.map(\.id))
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedItem = nil
        return true
    }
}


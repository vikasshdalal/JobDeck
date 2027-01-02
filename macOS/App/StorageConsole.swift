import AppKit
import SwiftUI

private struct DiskDial: View {
  let percent: Double?
  var body: some View {
    let used = (percent ?? 0) / 100
    let tint = used > 0.9 ? gold : ice
    ZStack {
      Circle().stroke(steel.opacity(0.17), lineWidth: 9)
      Circle().trim(from: 0, to: used)
        .stroke(
          AngularGradient(colors: [mintLight, ice, tint], center: .center),
          style: StrokeStyle(lineWidth: 9, lineCap: .round)
        )
        .rotationEffect(.degrees(-90))
      Circle().inset(by: 11).stroke(
        steel.opacity(0.55), style: StrokeStyle(lineWidth: 4, dash: [1, 5]))
      VStack(spacing: 3) {
        Text(percent.map { String(format: "%.0f%%", $0) } ?? "—")
          .font(.system(size: 24, weight: .semibold, design: .rounded)).monospacedDigit()
        Text("USED").micro(10).foregroundStyle(steel)
      }
    }.frame(width: 104, height: 104).padding(6)
  }
}

private struct StorageMap: View {
  let survey: StorageSurvey
  @State private var expanded = false
  var body: some View {
    let keys = survey.groupTotals.keys.sorted {
      survey.groupTotals[$0, default: 0] > survey.groupTotals[$1, default: 0]
    }
    let peak = max(1, survey.groupTotals[keys.first ?? "", default: 0])
    Panel("Storage map  /  Scanned folders") {
      Text("Allocated space in supported files. Open a folder to inspect it in Finder.")
        .font(.callout).foregroundStyle(steel)
      ForEach(keys.prefix(expanded ? min(50, keys.count) : 5), id: \.self) { key in
        let bytes = survey.groupTotals[key, default: 0]
        HStack(spacing: 14) {
          VStack(alignment: .leading, spacing: 6) {
            Text(key).lineLimit(1).truncationMode(.middle).help(key)
            GeometryReader { g in
              ZStack(alignment: .leading) {
                Capsule().fill(steel.opacity(0.14))
                Capsule().fill(
                  LinearGradient(
                    colors: [ice, mintLight], startPoint: .leading, endPoint: .trailing)
                )
                .frame(width: g.size.width * Double(bytes) / Double(peak))
              }
            }.frame(height: 5)
          }
          Text(capacity(Double(bytes))).monospacedDigit().frame(width: 90, alignment: .trailing)
          Button {
            if let url = survey.places[key] { NSWorkspace.shared.open(url) }
          } label: {
            Image(systemName: "folder")
          }.help("Open folder in Finder").accessibilityLabel("Open " + key)
        }
      }
      if keys.count > 5 {
        Button(expanded ? "Show largest five" : "Show top \(min(50,keys.count)) folders") {
          expanded.toggle()
        }
      }
    }
  }
}

private enum StorageFilter: String, CaseIterable {
  case all = "All"
  case caches = "Caches"
  case extra = "Installers & logs"
  case copies = "Duplicates"
  case review = "Review only"
  case selected = "Selected"
  func includes(_ row: DiskCandidate, selected: Set<String>) -> Bool {
    switch self {
    case .all: return true
    case .caches: return row.cache
    case .extra: return [DeepClean.installers, DeepClean.logs].contains(row.group)
    case .copies: return row.group == DeepClean.copies
    case .review: return !row.disposable
    case .selected: return selected.contains(row.id)
    }
  }
}

struct CleanRoom: View {
  @ObservedObject var center: ControlRoom
  @ObservedObject var pulse: Pulse
  @State private var options = CleanOptions()
  @State private var selection = Set<String>()
  @State private var filter = StorageFilter.all
  @State private var group = "All categories"
  @State private var query = ""
  @State private var oldest = false
  @State private var limit = 30
  @State private var confirm = false
  @State private var showOptions = false
  @State private var showHistory = false
  private var survey: StorageSurvey { center.survey }
  private var locked: Bool { center.scanning || center.moving }
  private var selected: [DiskCandidate] {
    survey.items.filter { selection.contains($0.id) && $0.disposable }
  }
  private var visible: [DiskCandidate] {
    let results = survey.items.filter { row in
      filter.includes(row, selected: selection) && (group == "All categories" || row.group == group)
        && (query.isEmpty || row.path.localizedCaseInsensitiveContains(query))
    }
    return oldest ? results.sorted { $0.seconds < $1.seconds } : results
  }
  private func bytes(_ rows: [DiskCandidate]) -> String {
    rows.isEmpty ? "0 B" : capacity(Double(rows.reduce(Int64(0)) { $0 + $1.allocated }))
  }
  private func resetFilters() {
    limit = 30
    group = "All categories"
    query = ""
    filter = .all
    selection = []
  }
  private func reveal(_ row: DiskCandidate) {
    NSWorkspace.shared.activateFileViewerSelecting([row.url])
  }
  private var scanOptions: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(
        "Always includes Downloads, archived logs, build files and supported browser and package caches."
      )
      .foregroundStyle(steel)
      Toggle("Compare duplicate downloads locally", isOn: $options.duplicates)
      Text(
        "Reads same-size files of at least 1 MiB in Downloads. Up to 8 GiB per scan. No uploads."
      )
      .font(.caption).foregroundStyle(steel)
      Toggle("Include Desktop, Documents and Movies for review only", isOn: $options.personal)
      Toggle("Map other app caches for review in Finder", isOn: $options.appCaches)
      Toggle(
        "Map Xcode archives, simulators, device support and iPhone backups",
        isOn: $options.developer)
      HStack {
        Picker("Large files", selection: $options.largeMiB) {
          ForEach([50, 100, 500, 1024], id: \.self) { Text("\($0) MiB+").tag($0) }
        }
        Picker("Last modified", selection: $options.oldDays) {
          ForEach([30, 90, 180, 365], id: \.self) { Text("\($0)+ days ago").tag($0) }
        }
      }
      Text(
        "Age applies to review files of at least 10 MiB. The 30-day cleanup minimum for caches, logs and installers is fixed."
      )
      .font(.caption).foregroundStyle(steel)
    }.toggleStyle(.checkbox).disabled(locked)
  }
  private var overview: some View {
    Panel("Deep Clean  /  Storage control") {
      HStack(spacing: 20) {
        DiskDial(percent: pulse.reading.diskPercent)
        VStack(alignment: .leading, spacing: 8) {
          Text((pulse.reading.free.map(capacity) ?? "—") + " available")
            .font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
          Text(pulse.book.freePrediction).foregroundStyle(steel)
          if survey.scanned {
            Text(
              "\(survey.examined.formatted()) files inspected · "
                + (survey.partial ? "Partial results" : "Selected folders scanned")
            )
            .foregroundStyle(survey.partial ? gold : mintLight)
          } else {
            Text("Scan first. Nothing is selected automatically.").foregroundStyle(ice)
          }
        }
        Spacer()
      }
      if survey.scanned {
        Values(items: [
          ("Candidates", capacity(Double(survey.eligible))),
          ("Review only", capacity(Double(survey.reviewBytes))),
          ("Extra copies", String(survey.keepers.count)), ("Files", String(survey.items.count)),
          ("Selected", bytes(selected)),
        ])
      }
      DisclosureGroup("Scan options", isExpanded: $showOptions) { scanOptions.padding(.top, 8) }
      if options.duplicates {
        Label("Duplicate comparison on · local file reads", systemImage: "doc.on.doc")
          .foregroundStyle(ice)
      }
      if survey.scanned && options != survey.options {
        Text("Scan again to apply your new options.").foregroundStyle(gold)
      }
      if center.scanning {
        if let progress = center.scanProgress {
          ProgressView(value: progress.fraction).tint(ice)
          Text("\(progress.phase) · \(progress.inspected) files inspected").font(.caption)
            .foregroundStyle(steel)
        } else {
          ProgressView().controlSize(.small)
        }
      }
      if center.moving { ProgressView("Updating Trash and checking files…").controlSize(.small) }
      HStack {
        Button {
          resetFilters()
          center.scan(options)
        } label: {
          Label(
            center.scanning ? "Scanning…" : "Scan storage", systemImage: "sparkle.magnifyingglass")
        }
        .buttonStyle(ControlStyle(primary: true)).disabled(
          locked || !center.allowed(.files) || center.busy)
        if center.scanning { Button("Stop") { center.scanTask?.cancel() } }
        Button("Policies") { center.model?.open(.rules) }
        Spacer()
        Button("Open Trash") {
          NSWorkspace.shared.open(center.home.appendingPathComponent(".Trash"))
        }
      }
      if !center.allowed(.files) {
        Text("Enable Inspect selected folders in Policies to scan.").foregroundStyle(gold)
      }
      if !center.diskStatus.isEmpty { Text(center.diskStatus).foregroundStyle(ice) }
      if survey.scanned && !survey.items.isEmpty {
        Text(
          "Estimates use allocated space. Moving files to Trash does not free that space until Trash is emptied."
        ).font(.caption).foregroundStyle(steel)
      }
      if !survey.notes.isEmpty {
        DisclosureGroup("Scan coverage · \(survey.skipped) skipped") { Lines(survey.notes) }
      }
    }
  }
  private func fileRow(_ row: DiskCandidate) -> some View {
    HStack(spacing: 12) {
      Toggle(
        "Select " + row.url.lastPathComponent,
        isOn: Binding(
          get: { selection.contains(row.id) },
          set: { on in
            if on && selection.count < 200 {
              selection.insert(row.id)
            } else if !on {
              selection.remove(row.id)
            }
          })
      ).labelsHidden().toggleStyle(.checkbox)
        .disabled(!row.disposable || (selection.count >= 200 && !selection.contains(row.id)))
      VStack(alignment: .leading, spacing: 4) {
        Text(row.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
        Text(
          row.group + "  ·  " + row.modified.formatted(date: .abbreviated, time: .omitted)
            + (row.disposable ? "" : "  ·  Finder only")
        )
        .font(.caption).foregroundStyle(row.cache ? ice : (row.disposable ? gold : steel))
        Text(row.url.deletingLastPathComponent().path).font(.caption).foregroundStyle(steel)
          .lineLimit(1).truncationMode(.middle)
        if let kept = survey.keepers[row.id] {
          Button("Reveal kept copy · " + kept.url.lastPathComponent) { reveal(kept) }
            .buttonStyle(.link).lineLimit(1).truncationMode(.middle).help(kept.path)
        }
      }.help(row.path)
      Spacer()
      Text(row.label).monospacedDigit()
      Button("Reveal") { reveal(row) }
    }.padding(.vertical, 3)
  }
  private var results: some View {
    let rows = visible
    let chosen = selected
    return Panel("Review files  /  \(rows.count) matches") {
      Picker("Show", selection: $filter) {
        ForEach(StorageFilter.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
      }.labelsHidden().pickerStyle(.segmented).onChange(of: filter) {
        group = "All categories"
        limit = 30
      }
      HStack {
        TextField("Search name or path", text: $query).textFieldStyle(.roundedBorder)
          .onChange(of: query) { limit = 30 }
        Picker("Category", selection: $group) {
          Text("All categories").tag("All categories")
          ForEach(
            Set(survey.items.filter { filter.includes($0, selected: selection) }.map(\.group))
              .sorted(), id: \.self
          ) { name in
            Text(name).tag(name)
          }
        }.labelsHidden().frame(maxWidth: 180).onChange(of: group) { limit = 30 }
        Picker("Order", selection: $oldest) {
          Text("Largest first").tag(false)
          Text("Oldest first").tag(true)
        }.labelsHidden().frame(width: 122)
      }
      HStack {
        Button("Select visible caches") {
          for row in rows.prefix(limit) where row.cache && selection.count < 200 {
            selection.insert(row.id)
          }
        }.disabled(!rows.prefix(limit).contains(where: \.cache))
        Button("Clear") { selection = [] }.disabled(selection.isEmpty)
        Spacer()
        Button("Review \(chosen.count) · " + bytes(chosen)) { confirm = true }
          .buttonStyle(ControlStyle(primary: true))
          .disabled(chosen.isEmpty || !chosen.allSatisfy(center.permitsMove))
      }
      if chosen.contains(where: { !center.permitsMove($0) }) {
        Text("Enable the matching move permission in Policies for your selection.").foregroundStyle(
          gold)
      }
      Text(
        "Select installers, archived logs and duplicate copies individually. Up to 200 files per batch. Close affected apps and finish builds first."
      )
      .font(.caption).foregroundStyle(steel)
      if rows.isEmpty { Text("No matching files in this scan.").foregroundStyle(steel) }
      ForEach(rows.prefix(limit)) { row in
        fileRow(row)
        Divider()
      }
      if rows.count > limit { Button("Show 30 more") { limit += 30 } }
    }.disabled(locked)
  }
  private var confirmation: some View {
    let chosen = selected
    return VStack(alignment: .leading, spacing: 14) {
      Text("Move \(chosen.count) files to Trash?").font(.title2)
      Text(
        bytes(chosen)
          + " selected across all filters. Space is released only after you empty Trash in Finder.")
      List(chosen) { row in
        VStack(alignment: .leading, spacing: 4) {
          Text(row.group + " · " + row.label).foregroundStyle(.secondary)
          Text(row.path).textSelection(.enabled)
          if let kept = survey.keepers[row.id] {
            Text("Keeping " + kept.path).textSelection(.enabled)
          }
        }
      }
      HStack {
        Button("Cancel") { confirm = false }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("Move reviewed files to Trash", role: .destructive) {
          center.move(chosen)
          selection = []
          confirm = false
        }.disabled(locked || chosen.isEmpty || !chosen.allSatisfy(center.permitsMove))
      }
    }.padding(24).frame(width: 660, height: 460)
  }
  var body: some View {
    overview.onChange(of: survey.id) { resetFilters() }.sheet(isPresented: $confirm) {
      confirmation
    }
    if !center.state.bin.isEmpty {
      Panel("Recovery  /  Trash") {
        Text(
          "Last batch · \(center.state.batches.last ?? 0) files. Restore before emptying Trash. Occupied paths are never overwritten."
        )
        Button("Restore last batch") { center.restore() }.disabled(locked || !center.canRestoreLast)
        if !center.canRestoreLast {
          Text("Enable the matching permissions in Policies to restore this batch.")
            .foregroundStyle(gold)
        }
        DisclosureGroup("Recent moves") {
          ForEach(center.state.bin.suffix(10).reversed()) { item in
            Text(item.original.path).lineLimit(1).truncationMode(.middle).help(item.original.path)
          }
        }
      }
    }
    if !survey.groupTotals.isEmpty { StorageMap(survey: survey) }
    if !survey.items.isEmpty { results }
    DisclosureGroup("Storage history and recovery checks", isExpanded: $showHistory) {
      if showHistory { StorageReview(controls: center, pulse: pulse) }
    }
  }
}

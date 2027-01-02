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
  @State private var limit = 5
  var body: some View {
    let keys = survey.groupTotals.keys.sorted {
      survey.groupTotals[$0, default: 0] > survey.groupTotals[$1, default: 0]
    }
    let peak = max(1, survey.groupTotals[keys.first ?? "", default: 0])
    Panel("Storage map  /  Scanned folders") {
      Text(
        capacity(Double(survey.groupTotals.values.reduce(0, +)))
          + " mapped at scan time · Bars compare each folder with the largest. Separately listed subfolders are counted once."
      )
      .font(.callout).foregroundStyle(steel)
      ForEach(keys.prefix(limit), id: \.self) { key in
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
            if let url = survey.places[key] {
              NSWorkspace.shared.activateFileViewerSelecting([url])
            }
          } label: {
            Image(systemName: "folder")
          }.help("Reveal folder in Finder").accessibilityLabel("Open " + key)
        }
      }
      if keys.count > 5 {
        HStack {
          if keys.count > limit { Button("Show more folders") { limit += 25 } }
          if limit > 5 { Button("Show largest five") { limit = 5 } }
        }
      }
    }
  }
}

private enum StorageFilter: String, CaseIterable {
  case all = "All"
  case cleanup = "Cleanup"
  case personal = "Personal"
  case copies = "Duplicates"
  case review = "Review only"
  case selected = "Selected"
  func includes(_ row: DiskCandidate, selected: Set<String>) -> Bool {
    switch self {
    case .all: return true
    case .cleanup: return row.disposable
    case .personal: return row.manual
    case .copies: return row.group == DeepClean.copies
    case .review: return !row.selectable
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
  @State private var review: CleanupSelection?
  @State private var active = Set<String>()
  @State private var showMap = false
  @State private var showFiles = false
  @State private var showOptions = false
  @State private var showHistory = false
  private var survey: StorageSurvey { center.survey }
  private var locked: Bool { center.scanning || center.moving }
  private var selected: [DiskCandidate] {
    survey.items.filter { selection.contains($0.id) && $0.selectable }
  }
  private var recommended: [DiskCandidate] {
    survey.items.filter { survey.recommended.contains($0.id) && !active.contains($0.group) }
  }
  private func recommend() {
    active = ControlRoom.activeCaches()
    selection = Set(recommended.map(\.id))
  }
  private func openReview(_ rows: [DiskCandidate]) {
    guard !rows.isEmpty else { return }
    review = CleanupSelection(
      scan: survey.id, rows: rows,
      canErase: rows.allSatisfy { survey.recommended.contains($0.id) && $0.cache })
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
        "Reads same-size local downloads of 1 MiB or more. Large comparisons can take time. No uploads."
      )
      .font(.caption).foregroundStyle(steel)
      if !options.fullMac {
        Toggle("Include Desktop, Documents and Movies for review only", isOn: $options.personal)
        Toggle("Map other app caches for review in Finder", isOn: $options.appCaches)
        Toggle(
          "Map Xcode archives, simulators, device support and iPhone backups",
          isOn: $options.developer)
      }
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
    Panel("Deep Clean  /  Local storage") {
      HStack(spacing: 20) {
        DiskDial(percent: pulse.reading.diskPercent)
        VStack(alignment: .leading, spacing: 8) {
          Text((pulse.reading.free.map(capacity) ?? "—") + " available")
            .font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
          Text(pulse.book.freePrediction).foregroundStyle(steel)
          if survey.scanned && !center.scanning {
            Text(
              "\(survey.examined.formatted()) files inspected · "
                + survey.status
            )
            .foregroundStyle(
              survey.partial || survey.errors + survey.blocked > 0 ? gold : mintLight)
          } else {
            Text(
              center.scanning
                ? "Scanning… Nothing will be moved."
                : "Scan to find old, rebuildable caches. You approve every cleanup."
            ).foregroundStyle(ice)
          }
        }
        Spacer()
      }
      HStack(spacing: 14) {
        Picker("Scan scope", selection: $options.fullMac) {
          Text("Smart Scan").tag(false)
          Text("Full Mac").tag(true)
        }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 290).disabled(locked)
        Spacer()
        if center.scanning { Button("Stop scan") { center.scanTask?.cancel() } }
        Button {
          if !center.allowed(.files) { center.set(.files, true) }
          center.scan(options)
        } label: {
          Label(
            center.scanning
              ? "Scanning…"
              : (!center.allowed(.files)
                ? "Enable inspection & scan" : (survey.scanned ? "Scan again" : "Scan")),
            systemImage: "sparkle.magnifyingglass")
        }.buttonStyle(ControlStyle(primary: true)).disabled(
          locked || !center.issue.isEmpty || center.busy)
      }
      Text(
        options.fullMac
          ? "Maps accessible startup disk storage. Protected folders may require permission. Other accounts and external disks are excluded."
          : "Checks supported caches, build files, old logs and downloaded installers. Full Mac adds a disk map and personal file review."
      )
      .font(.callout).foregroundStyle(steel)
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
          if let fraction = progress.fraction {
            ProgressView(value: fraction).tint(ice)
          } else {
            ProgressView().controlSize(.small)
          }
          Text("\(progress.phase) · \(progress.inspected) files inspected").font(.caption)
            .foregroundStyle(steel)
        } else {
          ProgressView().controlSize(.small)
        }
      }
      if center.moving {
        ProgressView(value: center.cleanProgress).tint(ice)
        HStack {
          Text(
            center.stoppingCleanup
              ? "Stopping after the current file…"
              : "Checking files · \(Int(center.cleanProgress*100))%")
          Spacer()
          Button("Stop cleanup") { center.stopCleanup() }.disabled(center.stoppingCleanup)
        }
      }
      if !center.issue.isEmpty { Text(center.issue).foregroundStyle(gold) }
      if center.busy && !locked {
        Text("Another operation is active. Scan will be available when it finishes.")
          .foregroundStyle(gold)
      }
      if !center.diskStatus.isEmpty { Text(center.diskStatus).foregroundStyle(ice) }
      if !center.scanning && !survey.notes.isEmpty {
        DisclosureGroup("Scan coverage · \(survey.blocked) denied · \(survey.errors) read errors") {
          Lines(survey.notes)
          if survey.blocked > 0 && !center.scanning {
            Text(
              "macOS restricted access. Expand Scan coverage for examples. To include more folders, allow Jobdeck in System Settings → Privacy & Security → Full Disk Access, relaunch and scan again. Some paths remain protected."
            )
            .font(.caption).foregroundStyle(gold)
            Button("Open Full Disk Access settings") {
              if let url = URL(
                string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
              {
                NSWorkspace.shared.open(url)
              }
            }
          }
          if survey.unreadCopies > 0 {
            Text("\(survey.unreadCopies) downloads could not be compared.").foregroundStyle(gold)
          }
        }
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
            if on {
              selection.insert(row.id)
            } else if !on {
              selection.remove(row.id)
            }
          })
      ).labelsHidden().toggleStyle(.checkbox)
        .disabled(!row.selectable || active.contains(row.group))
      VStack(alignment: .leading, spacing: 4) {
        Text(row.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
        Text(
          row.group + "  ·  " + row.modified.formatted(date: .abbreviated, time: .omitted)
            + (row.selectable ? "" : "  ·  Finder only")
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
      if row.selectable {
        Button {
          openReview([row])
        } label: {
          Image(systemName: "trash")
        }
        .help("Review this file for Trash").accessibilityLabel(
          "Review for Trash " + row.url.lastPathComponent
        )
        .disabled(active.contains(row.group))
      }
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
        if group != "All categories"
          && !survey.items.contains(where: {
            $0.group == group && filter.includes($0, selected: selection)
          })
        {
          group = "All categories"
        }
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
        Button("Select matching caches") {
          selection.formUnion(rows.filter { $0.cache && !active.contains($0.group) }.map(\.id))
        }.disabled(!rows.contains(where: { $0.cache && !active.contains($0.group) }))
        Button("Clear") { selection = [] }.disabled(selection.isEmpty)
        Spacer()
        Button("Review \(chosen.count) · " + bytes(chosen)) { openReview(chosen) }
          .buttonStyle(ControlStyle(primary: true)).disabled(chosen.isEmpty)
      }
      Text(
        "Selection spans all filters. Use a row’s Trash icon to review only that file. Personal files may be unique."
      ).font(.caption).foregroundStyle(steel)
      if rows.isEmpty { Text("No matching files in this scan.").foregroundStyle(steel) }
      LazyVStack(alignment: .leading) {
        ForEach(rows.prefix(limit)) { row in
          fileRow(row)
          Divider()
        }
      }
      if rows.count > limit { Button("Show more files") { limit += 100 } }
    }.disabled(locked)
  }
  private var suggestions: some View {
    let groups = Dictionary(
      grouping: survey.items.filter { survey.recommended.contains($0.id) }, by: \.group)
    let chosen = selected
    let available = recommended
    return Panel("Recommended  /  Rebuildable caches") {
      HStack(alignment: .center, spacing: 14) {
        VStack(alignment: .leading, spacing: 4) {
          Text(bytes(available)).font(.system(size: 32, weight: .semibold, design: .rounded))
            .foregroundStyle(mintLight)
          Text("\(available.count.formatted()) cache files ready · 30+ days old").foregroundStyle(
            steel)
        }
        Spacer()
        Button("Review cleanup · " + bytes(chosen)) { openReview(chosen) }
          .buttonStyle(ControlStyle(primary: true)).disabled(chosen.isEmpty)
      }
      ForEach(groups.keys.sorted(), id: \.self) { name in
        let files = groups[name] ?? []
        let ids = Set(files.map(\.id))
        let blocked = active.contains(name)
        HStack(spacing: 10) {
          Toggle(
            name,
            isOn: Binding(
              get: { ids.isSubset(of: selection) },
              set: { on in
                if on { selection.formUnion(ids) } else { selection.subtract(ids) }
              })
          ).toggleStyle(.checkbox).disabled(blocked)
          Text(
            blocked ? "Quit to include" : "\(ids.intersection(selection).count) of \(files.count)"
          ).font(.caption).foregroundStyle(blocked ? gold : steel)
          Spacer()
          Text(bytes(files)).monospacedDigit()
          Button("Inspect") {
            filter = .all
            query = ""
            group = name
            showFiles = true
            limit = 30
          }
        }
      }
      if groups.isEmpty {
        Text("No matching caches found. Review other items below.").foregroundStyle(steel)
      }
      HStack {
        Button("Select recommended") { recommend() }
        Button("Deselect all") { selection = [] }.disabled(selection.isEmpty)
        Spacer()
        Button("Review other files") {
          selection = []
          filter = .all
          group = "All categories"
          query = ""
          showFiles = true
        }
      }
      Text(
        "Close affected apps and finish builds or package installs. Caches may download or rebuild. Installers, logs, duplicates and personal files require individual selection."
      ).font(.caption).foregroundStyle(steel)
    }.disabled(locked)
  }

  private func reportPanel(_ report: CleanupReport) -> some View {
    Panel("Cleanup results") {
      Text(report.summary).font(.headline).foregroundStyle(
        report.skipped.isEmpty ? mintLight : gold)
      if report.permanent {
        if let delta = report.delta {
          Text(
            "Observed free space change · " + (delta < 0 ? "−" : "+") + capacity(Double(abs(delta)))
          )
        }
        Text(
          "The file total is allocated size. Snapshots, shared blocks and other activity can change actual free space."
        ).font(.caption).foregroundStyle(steel)
      } else {
        Text("Trash still occupies disk space. Check the files in Finder before emptying it.")
          .foregroundStyle(steel)
      }
      ForEach(report.skipped.keys.sorted(), id: \.self) { key in
        Text("\(report.skipped[key] ?? 0) · " + key).foregroundStyle(gold)
      }
      if !report.skipped.isEmpty {
        Button("Rescan to retry") { center.scan(survey.options) }.disabled(
          locked || !center.allowed(.files))
      }
    }
  }
  var body: some View {
    overview.onChange(of: survey.id, initial: true) {
      resetFilters()
      if survey.scanned {
        options = survey.options
        recommend()
      }
    }.onReceive(
      NSWorkspace.shared.notificationCenter.publisher(
        for: NSWorkspace.didLaunchApplicationNotification)
    ) { _ in
      active = ControlRoom.activeCaches()
      selection.subtract(survey.items.filter { active.contains($0.group) }.map(\.id))
    }.onReceive(
      NSWorkspace.shared.notificationCenter.publisher(
        for: NSWorkspace.didTerminateApplicationNotification)
    ) { _ in
      active = ControlRoom.activeCaches()
    }.sheet(item: $review) { plan in
      CleanApproval(center: center, plan: plan)
    }
    if let report = center.cleanupReport, !locked { reportPanel(report) }
    if survey.scanned && !locked && !survey.items.isEmpty { suggestions }
    if !survey.items.isEmpty && !locked {
      DisclosureGroup("Review files · \(survey.items.count) matches", isExpanded: $showFiles) {
        if showFiles { results }
      }
    } else if survey.scanned && !locked {
      Text("No matching files remain. Scan again to check for changes.").foregroundStyle(steel)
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
    if !survey.groupTotals.isEmpty && !locked {
      DisclosureGroup(
        "Storage map at scan time · \(survey.groupTotals.count) folders", isExpanded: $showMap
      ) {
        if showMap { StorageMap(survey: survey) }
      }
    }
    HStack {
      Button("Open Trash") { NSWorkspace.shared.open(center.home.appendingPathComponent(".Trash")) }
      Button("Policies") { center.model?.open(.rules) }
    }
    DisclosureGroup("Storage history and recovery checks", isExpanded: $showHistory) {
      if showHistory { StorageReview(controls: center, pulse: pulse) }
    }
  }
}

private struct CleanupSelection: Identifiable {
  let id = UUID()
  let scan: UUID
  let rows: [DiskCandidate]
  let canErase: Bool
}

private struct CleanApproval: View {
  @ObservedObject var center: ControlRoom
  let plan: CleanupSelection
  @Environment(\.dismiss) var dismiss
  @State private var warning = false
  private var valid: Bool {
    center.allowed(.files) && !center.scanning && !center.moving && plan.scan == center.survey.id
      && !plan.rows.isEmpty
  }
  private var total: String { capacity(Double(plan.rows.reduce(Int64(0)) { $0 + $1.allocated })) }
  private func run(_ permanent: Bool) {
    guard valid && (!permanent || plan.canErase) else { return }
    center.clean(plan.rows, permanently: permanent, scanID: plan.scan)
    dismiss()
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Review cleanup · " + total).font(.title2.bold())
      Text(
        "\(plan.rows.count.formatted()) files across all filters. Moving to Trash keeps files recoverable and still uses storage."
      )
      if plan.canErase {
        Text(
          "Free Space Now permanently deletes these rebuildable caches after a second confirmation. Finish all builds and installs first."
        ).foregroundStyle(.secondary)
      } else {
        Text(
          "This selection includes files that can only go to Trash. Check for unique files and keep backups."
        ).foregroundStyle(.orange)
      }
      List(plan.rows) { row in
        VStack(alignment: .leading, spacing: 3) {
          Text(row.group + " · " + row.label).font(.headline)
          Text(row.path).textSelection(.enabled)
          if let kept = center.survey.keepers[row.id] {
            Text("Keeping " + kept.path).textSelection(.enabled).foregroundStyle(.secondary)
          }
        }
      }
      if !valid {
        Text("Access or results changed. Close this review and scan again.").foregroundStyle(
          .orange)
      }
      if plan.rows.contains(where: { !center.permitsMove($0) }) {
        VStack(alignment: .leading, spacing: 6) {
          Text(
            "To use Trash, enable the required permissions. They stay on until disabled in Policies."
          ).font(.caption)
          ForEach(
            Authority.allCases.filter { policy in
              plan.rows.contains { $0.movePermission == policy }
            }, id: \.self
          ) { policy in
            Toggle(
              policy.rawValue,
              isOn: Binding(get: { center.allowed(policy) }, set: { center.set(policy, $0) }))
          }
        }.disabled(!valid)
      }
      HStack {
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("Move to Trash") { run(false) }.disabled(
          !valid || !plan.rows.allSatisfy(center.permitsMove))
        if plan.canErase {
          Button("Free Space Now…") { warning = true }.buttonStyle(.borderedProminent).disabled(
            !valid)
        }
      }
    }.padding(22).frame(width: 650, height: 510)
      .alert(
        "Permanently delete \(plan.rows.count.formatted()) cache files?", isPresented: $warning
      ) {
        Button("Cancel", role: .cancel) {}
        Button("Permanently delete", role: .destructive) { run(true) }
      } message: {
        Text(
          "\(total) selected. This cannot be undone. Only the reviewed cache files will be deleted. Existing Trash contents are untouched. Actual free space may vary."
        )
      }
  }
}

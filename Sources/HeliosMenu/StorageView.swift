import HeliosCore
import SwiftUI

struct StorageView: View {
  static let windowID = "storage"
  let dashboard: Dashboard
  @ViewState private var roots: Set<String> = []
  @ViewState private var observed: Set<String> = []
  @ViewState private var items: [StorageItem] = []
  @ViewState private var scan: Task<Void, Never>?
  @ViewState private var started = Date.now
  @ViewState private var message: String?
  @ViewState private var choosing = false
  @ViewState private var reviewOnly = false

  var body: some View {
    let candidates = items.filter(isCandidate)
    let groups = StorageGroup.group(reviewOnly ? candidates : items)
    VStack(spacing: 0) {
      summary(candidates)
      Divider()
      List {
        ForEach(groups, id: \.project) { group in
          Section {
            ForEach(group.items, id: \.path) { item in
              StorageRow(item: item, active: dashboard.activeRoots, candidate: isCandidate(item))
            }
          } header: {
            HStack {
              if let project = group.project {
                Label((project.path as NSString).lastPathComponent, systemImage: "folder.fill")
                  .help(project.path)
                Text("· Rust targets").foregroundStyle(.secondary)
              } else {
                Label("Shared Go caches", systemImage: "shippingbox")
              }
              Spacer()
              Text(size(group.bytes))
            }
            .lineLimit(1)
          }
        }
      }
      .listStyle(.inset)
      .overlay {
        if groups.isEmpty {
          if scan != nil {
            ProgressView("Measuring folders…")
          } else if reviewOnly {
            ContentUnavailableView(
              "No targets to review", systemImage: "clock")
          } else {
            ContentUnavailableView(
              "No build folders found", systemImage: "folder",
              description: Text("Add a project with a Cargo.toml and a target folder."))
          }
        }
      }
      Divider()
      HStack {
        Label("Read-only", systemImage: "eye")
        if dashboard.activeRoots == nil { Text("· Process data unavailable") }
        Spacer()
        if let message {
          Text(message)
        } else if scan != nil {
          ProgressView().controlSize(.small)
          Text("Scanning…")
        } else {
          Text("Scanned at \(started, style: .time)")
        }
        if items.contains(where: \.partial) { Text("· Some sizes are incomplete") }
      }
      .font(.callout).foregroundStyle(.secondary)
      .padding(.horizontal, 20).padding(.vertical, 10)
    }
    .frame(minWidth: 610, minHeight: 400)
    .toolbar {
      Button("Add Project…", systemImage: "folder.badge.plus") { choosing = true }
        .help("Include a Rust project for this review")
        .disabled(scan != nil)
      if scan == nil {
        Button("Refresh", systemImage: "arrow.clockwise") { refresh() }
          .keyboardShortcut("r")
      } else {
        Button("Stop Scan", systemImage: "stop.circle") {
          scan?.cancel()
          scan = nil
          message = "Scan stopped"
        }
      }
    }
    .fileImporter(
      isPresented: $choosing, allowedContentTypes: [.folder], allowsMultipleSelection: true
    ) { result in
      switch result {
      case .success(let urls):
        roots.formUnion(urls.map(\.path))
        reviewOnly = false
        refresh()
      case .failure:
        message = "Couldn’t open the selected folders"
      }
    }
    .fileDialogMessage("Choose a Rust project containing Cargo.toml and a target folder.")
    .onAppear {
      dashboard.reviewingStorage = true
      refresh()
    }
    .onChange(of: dashboard.activeRoots) {
      // A build may have started and finished since we measured this target.
      if let active = dashboard.activeRoots { observed.formUnion(active) }
    }
    .onDisappear {
      scan?.cancel()
      dashboard.reviewingStorage = false
      roots = []
      observed = []
      items = []
    }
  }

  private func refresh() {
    scan?.cancel()
    observed = dashboard.activeRoots ?? []
    roots.formUnion(observed)
    started = .now
    items = []
    message = nil
    scan = Task(priority: .utility) {
      do {
        try await StorageScan.run(roots: roots) { item in
          if !Task.isCancelled { items.append(item) }
        }
      } catch {
        guard !Task.isCancelled else { return }
        message = "Couldn’t finish the scan"
      }
      if !Task.isCancelled { scan = nil }
    }
  }

  private func isCandidate(_ item: StorageItem) -> Bool {
    item.reviewCandidate(active: dashboard.activeRoots == nil ? nil : observed, now: started)
  }

  private func summary(_ candidates: [StorageItem]) -> some View {
    let total = (reviewOnly ? candidates : items).reduce(0) { $0 + $1.bytes }
    return VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(size(total)).font(.largeTitle.weight(.semibold))
        Text(reviewOnly ? "for review" : "on disk").foregroundStyle(.secondary)
        Spacer()
        Picker("Show", selection: $reviewOnly) {
          Text("All").tag(false)
          Text("For review (\(candidates.count))").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .help("Rust targets with no observed process and no changes for 30 days")
      }
      if reviewOnly {
        Text("Rust targets with no observed process and no file changes for at least 30 days.")
          .foregroundStyle(.secondary)
      } else {
        let rust = items.filter { $0.project != nil }.reduce(0) { $0 + $1.bytes }
        GeometryReader { geometry in
          if total > 0 {
            Color.blue.overlay(alignment: .leading) {
              Color.orange.frame(width: geometry.size.width * CGFloat(rust) / CGFloat(total))
            }
          } else {
            Color.secondary.opacity(0.2)
          }
        }
        .frame(height: 10).clipShape(.capsule).accessibilityHidden(true)
        HStack(spacing: 8) {
          Circle().fill(.orange).frame(width: 9)
          Text("Rust targets · \(size(rust))")
          Circle().fill(.blue).frame(width: 9).padding(.leading, 10)
          Text("Shared Go caches · \(size(total - rust))")
        }
        .font(.callout).fixedSize()
      }
    }
    .padding(20)
  }
}

private struct StorageRow: View {
  let item: StorageItem
  let active: Set<String>?
  let candidate: Bool

  var body: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          switch item.kind {
          case .cargo(let project, let root):
            Label((root as NSString).lastPathComponent, systemImage: "arrow.triangle.branch")
              .lineLimit(1).truncationMode(.middle)
            if active?.contains(root) == true {
              Circle().fill(.green).frame(width: 8)
              Text("Active").font(.callout)
            } else if candidate {
              Image(systemName: "clock").foregroundStyle(.orange)
              Text("For review").font(.callout)
            } else if active == nil || project == .isolatedCheckout(root) {
              Text("Activity unknown").foregroundStyle(.secondary)
            } else {
              Text("No process seen").foregroundStyle(.secondary)
            }
          case .goBuild:
            Label("Build cache", systemImage: "hammer")
          case .goModules:
            Label("Module cache", systemImage: "shippingbox")
          }
        }
        .fontWeight(.medium)
        HStack {
          if let change = item.latestChange {
            Text("Modified \(change.formatted(date: .abbreviated, time: .shortened))")
          } else {
            Text("No modification date")
          }
          if let timing = item.timing {
            let duration = Duration.seconds(timing.seconds)
            let time = duration.formatted(
              .units(
                allowed: [.minutes, .seconds], width: .narrow, fractionalPart: .show(length: 1)))
            Text("· Recorded rebuild \(time)").help("Cargo timing from \(timing.date.formatted())")
          }
        }
        .font(.callout).foregroundStyle(.secondary)
        .padding(.leading, 22)
      }
      .help(item.path)
      Spacer()
      if item.partial { Text("Incomplete").foregroundStyle(.secondary) }
      Text(size(item.bytes)).monospacedDigit().fontWeight(.medium)
      Button("Reveal in Finder", systemImage: "magnifyingglass") {
        NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: item.path)])
      }
      .labelStyle(.iconOnly).buttonStyle(.borderless)
      .help("Reveal \(item.path) in Finder")
    }
    .padding(.vertical, 6)
  }
}

private func size(_ bytes: UInt64) -> String {
  bytes.formatted(.byteCount(style: .file, spellsOutZero: false))
}

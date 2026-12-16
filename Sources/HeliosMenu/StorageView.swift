import HeliosCore
import SwiftUI

struct StorageView: View {
  let dashboard: Dashboard
  private var monitor: StorageMonitor { dashboard.storage }
  private var items: [StorageItem] { monitor.items }
  private var scan: String? { monitor.progress }
  @ViewState private var choosing = false
  @ViewState private var folder = ""
  @ViewState private var reviewOnly = false
  @ViewState private var managing = false

  var body: some View {
    if managing {
      CleanupView(monitor: monitor, active: dashboard.activeRoots) { managing = false }
    } else {
      overview
    }
  }

  private var overview: some View {
    let candidates = items.filter(isCandidate)
    let groups = StorageGroup.group(reviewOnly ? candidates : items)
    return VStack(spacing: 10) {
      header
      if choosing {
        HStack {
          TextField("Rust project folder (~/Projects/…)", text: $folder)
            .onSubmit(addProject)
          Button("Add", action: addProject).disabled(folder.isEmpty)
        }
      }
      summary(candidates)
      Divider()
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 4) {
          ForEach(groups, id: \.project) { group in
            HStack {
              if let project = group.project {
                Label((project.path as NSString).lastPathComponent, systemImage: "folder.fill")
                  .help(project.path)
              } else {
                Label("Shared Go caches", systemImage: "shippingbox")
              }
              Spacer()
              Text(size(group.bytes))
            }
            .lineLimit(1).truncationMode(.middle)
            .font(.callout.weight(.semibold)).padding(.vertical, 5)
            ForEach(group.items, id: \.path) { item in
              StorageRow(item: item, active: dashboard.activeRoots, candidate: isCandidate(item))
              Divider()
            }
          }
        }
      }
      .id(reviewOnly)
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
        Button("Cleanup…") { managing = true }
          .disabled(scan != nil)
        if let warning = monitor.warningText {
          Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        }
        Spacer()
        if let message = monitor.message {
          Text(message)
        } else if let scan {
          ProgressView().controlSize(.small)
          Text(scan).lineLimit(1).truncationMode(.middle)
        } else if dashboard.activeRoots == nil {
          Text("Process data unavailable")
        } else if items.contains(where: \.partial) {
          Text("Some sizes are incomplete")
        } else {
          Text("Scanned at \(monitor.started, style: .time)")
        }
      }
      .font(.caption).foregroundStyle(.secondary)
    }
    .padding(.horizontal, 4)
    .dropDestination(for: URL.self) { urls, _ in
      let folders = urls.filter { $0.isFileURL && $0.hasDirectoryPath }
      guard !folders.isEmpty else { return false }
      include(folders.map(\.path))
      return true
    }
    .onAppear { monitor.open(dashboard.activeRoots) }
  }

  private var header: some View {
    HStack {
      Button("Projects", systemImage: "chevron.backward") { dashboard.page = .projects }
        .buttonBorderShape(.capsule)
      Spacer()
      Button("Add Project", systemImage: "folder.badge.plus") {
        choosing.toggle()
        monitor.message = nil
      }
      .labelStyle(.iconOnly)
      .help("Include a Rust project for this review")
      .disabled(scan != nil)
      if scan == nil {
        Button("Refresh", systemImage: "arrow.clockwise") {
          monitor.refresh(dashboard.activeRoots ?? [])
        }
        .labelStyle(.iconOnly).help("Refresh").keyboardShortcut("r")
      } else if !monitor.cleaning {
        Button("Stop Scan", systemImage: "stop.circle") {
          monitor.stop()
        }
        .labelStyle(.iconOnly).help("Stop scan")
      }
    }
    .buttonStyle(.glass)
    .overlay { Text("Storage").font(.headline) }
  }

  private func addProject() {
    let path = (folder as NSString).expandingTildeInPath
    guard path.hasPrefix("/") else {
      monitor.message = "Enter a full folder path"
      return
    }
    include([path])
  }

  private func include(_ paths: [String]) {
    folder = ""
    choosing = false
    reviewOnly = false
    monitor.refresh(dashboard.activeRoots ?? [], adding: paths)
  }

  private func isCandidate(_ item: StorageItem) -> Bool {
    item.reviewCandidate(
      active: dashboard.activeRoots == nil ? nil : monitor.observed, now: monitor.started)
  }

  private func summary(_ candidates: [StorageItem]) -> some View {
    let total = (reviewOnly ? candidates : items).reduce(0) { $0 + $1.bytes }
    return VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(size(total)).font(.title2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
        Spacer()
        Picker("Show", selection: $reviewOnly) {
          Text("All").tag(false)
          Text("For review (\(candidates.count))").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .help("Rust targets with no observed process and no changes for 30 days")
      }
      if reviewOnly {
        Text("Rust targets unchanged for 30 days with no process seen.")
          .font(.caption)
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
        .frame(height: 7).clipShape(.capsule).accessibilityHidden(true)
        HStack(spacing: 8) {
          Circle().fill(.orange).frame(width: 8, height: 8)
          Text("Rust targets · \(size(rust))")
          Spacer(minLength: 0)
          Circle().fill(.blue).frame(width: 8, height: 8)
          Text("Shared Go · \(size(total - rust))")
        }
        .font(.caption).lineLimit(1).minimumScaleFactor(0.8)
      }
    }
  }
}

private struct StorageRow: View {
  let item: StorageItem
  let active: Set<String>?
  let candidate: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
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
        Spacer(minLength: 0)
        Text(size(item.bytes)).monospacedDigit().fontWeight(.medium)
          .fixedSize()
        Button("Reveal in Finder", systemImage: "magnifyingglass") {
          NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: item.path)])
        }
        .labelStyle(.iconOnly).buttonStyle(.borderless)
        .help("Reveal \(item.path) in Finder")
      }
      .font(.callout).lineLimit(1)
      HStack {
        if let change = item.latestChange {
          Text("Modified \(change.formatted(date: .abbreviated, time: .shortened))")
        } else {
          Text("No modification date")
        }
        if item.partial { Text("· Incomplete") }
        if let timing = item.timing {
          let duration = Duration.seconds(timing.seconds)
          let time = duration.formatted(
            .units(allowed: [.minutes, .seconds], width: .narrow, fractionalPart: .show(length: 1)))
          Text("· Rebuild \(time)").help("Cargo timing from \(timing.date.formatted())")
        }
      }
      .font(.caption).foregroundStyle(.secondary)
    }
    .padding(.vertical, 5)
    .help(item.path)
  }
}

private func size(_ bytes: UInt64) -> String {
  bytes.formatted(.byteCount(style: .file, spellsOutZero: false))
}

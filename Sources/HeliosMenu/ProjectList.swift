import HeliosCore
import SwiftUI

struct ProjectList: View {
  let projects: [ProjectSummary]
  let system: SystemMetrics
  let storage: StorageMonitor
  @ViewState private var planning: String?

  var body: some View {
    if let planning {
      NextBuildView(root: planning, system: system, storage: storage) { self.planning = nil }
    } else {
      projectList
    }
  }

  private var projectList: some View {
    VStack(spacing: 6) {
      HStack {
        Text("Projects")
        if projects.contains(where: { $0.id != nil }) {
          Menu("Next Build", systemImage: "hammer") {
            ForEach(projects, id: \.id) { project in
              if let path = project.id?.path {
                ForEach(project.worktrees, id: \.root) { tree in
                  if let root = tree.root {
                    let name = (path as NSString).lastPathComponent
                    let treeName = (root as NSString).lastPathComponent
                    Button(root == path ? name : "\(name) / \(treeName)") { planning = root }
                      .help(root)
                  }
                }
              }
            }
          }
          .menuStyle(.borderlessButton).controlSize(.small).fixedSize()
          .help("Check where to run your next build")
        }
        Spacer()
        Text("CPU").frame(width: 65, alignment: .trailing)
        Text("Footprint").frame(width: 75, alignment: .trailing)
      }
      .font(.caption.weight(.medium)).foregroundStyle(.secondary)
      .padding(.horizontal, 6)
      ScrollView {
        LazyVStack(spacing: 1) {
          ForEach(projects, id: \.id) { project in
            let path = project.id?.path
            UsageRow(
              title: path.map { ($0 as NSString).lastPathComponent } ?? "Unattributed",
              symbol: path == nil ? "questionmark.folder" : "folder.fill",
              usage: project.usage, depth: 0, path: path
            ) {
              ForEach(project.worktrees, id: \.root) { tree in
                if let root = tree.root, project.worktrees.count > 1 || root != path {
                  UsageRow(
                    title: (root as NSString).lastPathComponent, symbol: "arrow.triangle.branch",
                    usage: tree.usage, depth: 1, path: root
                  ) {
                    workloads(tree, depth: 2)
                  }
                } else {
                  workloads(tree, depth: 1)
                }
              }
            }
          }
        }
      }
    }
  }

  private func workloads(_ tree: WorktreeSummary, depth: CGFloat) -> some View {
    ForEach(tree.workloads, id: \.leader?.start) { workload in
      let count = workload.processes.count
      let name = workload.label.title + (count > 1 ? " · \(count)" : "")
      UsageRow(
        title: name, symbol: symbol(workload.label.kind), usage: workload.usage, depth: depth
      ) {
        ForEach(workload.processes, id: \.sample.pid) { row in
          HStack {
            Text(row.sample.name).lineLimit(1).truncationMode(.middle)
            Text("\(String(row.sample.pid))").foregroundStyle(.secondary)
            Spacer()
            ResourceValues(cpu: row.cpu, footprint: row.sample.footprint, approximate: false)
          }
          .font(.caption)
          .padding(.leading, 36 + depth * 14).padding(.trailing, 6).padding(.vertical, 3)
          .help("PID \(row.sample.pid) · \(row.association.reason)")
        }
      }
    }
  }

  private func symbol(_ kind: WorkloadLabel.Kind) -> String {
    switch kind {
    case .build: "hammer"
    case .tests: "checkmark.diamond"
    case .languageServer: "chevron.left.forwardslash.chevron.right"
    case .lint: "checklist"
    case .runtime: "play.circle"
    case .tooling: "wrench"
    case .other: "ellipsis.circle"
    }
  }
}

private struct UsageRow<Children: View>: View {
  let title: String
  let symbol: String
  let usage: Usage
  let depth: CGFloat
  var path: String?
  @ViewBuilder let children: () -> Children
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ViewState private var expanded = false
  @ViewState private var hovering = false

  var body: some View {
    Button {
      expanded.toggle()
    } label: {
      HStack(spacing: 8) {
        Image(systemName: "chevron.right")
          .font(.caption2.bold()).foregroundStyle(.secondary).frame(width: 8)
          .rotationEffect(.degrees(expanded ? 90 : 0))
          .flipsForRightToLeftLayoutDirection(true)
          .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: expanded)
        Image(systemName: symbol).frame(width: 15)
          .foregroundStyle(depth == 0 && path != nil ? Color.accentColor : .secondary)
        Text(title).fontWeight(depth == 0 ? .medium : .regular)
          .lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 0)
        ResourceValues(
          cpu: usage.cpu == 0 && usage.missingBaselines > 0 ? nil : usage.cpu,
          footprint: usage.footprint,
          approximate: usage.estimatedCPU > 0 || usage.missingBaselines > 0)
      }
      .font(depth == 0 ? .body : .callout)
      .padding(.leading, depth * 14 + 6).padding(.trailing, 6).padding(.vertical, 7)
      .background(.quaternary.opacity(hovering ? 1 : 0), in: .capsule)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityValue(expanded ? "Expanded" : "Collapsed")
    .onHover { hovering = $0 }
    .help(path ?? title)
    .contextMenu {
      if let path {
        Button("Reveal in Finder") {
          NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
        }
      }
    }
    if expanded { children() }
  }
}

private struct ResourceValues: View {
  let cpu: Double?
  let footprint: UInt64
  let approximate: Bool

  var body: some View {
    let value = cpu.map { String(format: "%.0f%%", $0) } ?? "—"
    Text(approximate && cpu != nil ? "≈\(value)" : value)
      .frame(width: 65, alignment: .trailing)
      .help(approximate ? "Includes estimated CPU or incomplete samples" : "CPU usage")
    Text(footprint.formatted(.byteCount(style: .memory, allowedUnits: [.mb, .gb])))
      .lineLimit(1).minimumScaleFactor(0.8)
      .frame(width: 75, alignment: .trailing)
  }
}

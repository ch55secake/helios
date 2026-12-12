import HeliosCore
import SwiftUI

struct AgentButton: View {
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    Button("Agents", systemImage: "person.2") {
      openWindow(id: AgentView.windowID)
      NSApp.activate()
    }
    .buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.small)
    .help("Review Caelum sessions and process groups")
  }
}

struct AgentView: View {
  static let windowID = "agents"
  @ViewState private var report: AgentReview?
  @ViewState private var refreshing = true
  @ViewState private var request = 0
  @ViewState private var pending: AgentJob?
  @ViewState private var message: String?
  @ViewState private var reviewOnly = false

  var body: some View {
    VStack(spacing: 0) {
      if let report {
        sessions(report)
        Divider()
        HStack {
          if let message {
            Text(message)
          } else if !report.connected {
            Text("Saved sessions only · Live activity unavailable")
          } else {
            Text("CPU and memory include only verified shell groups.")
          }
          Spacer()
          Text("Snapshot at \(report.date, style: .time)")
        }
        .font(.callout).foregroundStyle(.secondary)
        .padding(.horizontal, 18).padding(.vertical, 10)
      } else if refreshing {
        ProgressView("Reading Caelum sessions…")
      } else {
        ContentUnavailableView(
          "Caelum workspace unavailable", systemImage: "person.2",
          description: Text("Couldn’t read ~/.caelum/workspace-v1.json."))
      }
    }
    .frame(minWidth: 640, maxWidth: .infinity, minHeight: 370, maxHeight: .infinity)
    .toolbar {
      if refreshing {
        ProgressView().controlSize(.small)
      } else {
        Button("Refresh", systemImage: "arrow.clockwise") {
          message = nil
          request += 1
        }
        .keyboardShortcut("r")
      }
    }
    .task(id: request) {
      refreshing = true
      let result = try? await AgentReview.load()
      guard !Task.isCancelled else { return }
      report = result
      refreshing = false
    }
    .alert(
      "Cancel this OpenCode job?",
      isPresented: .init(
        get: { pending != nil }, set: { if !$0 { pending = nil } }),
      presenting: pending
    ) { job in
      Button("Keep Running", role: .cancel) {}
      Button("Cancel Job", role: .destructive) {
        refreshing = true
        Task {
          do {
            try await AgentReview.cancel(job)
            message = "Cancellation requested for group \(String(job.group))."
          } catch {
            message = "Couldn’t confirm or cancel this job. Check OpenCode."
          }
          request += 1
        }
      }
    } message: { job in
      Text("Process group \(String(job.group))\nSession \(job.session)\n\(job.directory)")
    }
  }

  private func sessions(_ report: AgentReview) -> some View {
    let candidates = report.sessions.filter { $0.status == .review }
    let rows = reviewOnly ? candidates : report.sessions
    let trees = Dictionary(grouping: rows, by: \.root)
    let groups = rows.reduce(0) { $0 + $1.groups.count }
    return VStack(alignment: .leading, spacing: 0) {
      HStack {
        Label(
          trees.count == 1 ? "1 worktree" : "\(trees.count) worktrees",
          systemImage: "arrow.triangle.branch")
        Text(groups == 1 ? "· 1 process group" : "· \(groups) process groups")
          .foregroundStyle(.secondary)
        Spacer()
        Picker("Sessions", selection: $reviewOnly) {
          Text("All (\(report.sessions.count))").tag(false)
          Text("For review (\(candidates.count))").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
      }
      .padding(18)
      if reviewOnly {
        Text("Idle for at least 24 hours with no known job, queue or input request.")
          .foregroundStyle(.secondary).padding(.horizontal, 18).padding(.bottom, 12)
      }
      Divider()
      List {
        ForEach(trees.keys.sorted(), id: \.self) { root in
          if let sessions = trees[root], let project = sessions.first?.project {
            Section {
              ForEach(sessions.sorted(by: newest), id: \.key) { session in
                AgentRow(session: session) { pending = $0 }
                  .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
              }
            } header: {
              let name = (project as NSString).lastPathComponent
              let tree = (root as NSString).lastPathComponent
              HStack {
                Label(root == project ? name : "\(name) / \(tree)", systemImage: "folder.fill")
                  .lineLimit(1).truncationMode(.middle).help(root)
                Spacer()
                Button("Reveal in Finder", systemImage: "magnifyingglass") {
                  NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: root)])
                }
                .buttonStyle(.borderless).labelStyle(.iconOnly).help(root)
              }
            }
          }
        }
      }
      .disabled(refreshing)
      .listStyle(.inset)
      .overlay {
        if rows.isEmpty {
          ContentUnavailableView(
            reviewOnly ? "No idle sessions for review" : "No local Git sessions",
            systemImage: "person.2")
        }
      }
    }
  }

  private func newest(_ a: AgentSession, _ b: AgentSession) -> Bool {
    (a.lastActivity ?? .distantPast) > (b.lastActivity ?? .distantPast)
  }
}

extension AgentSession {
  fileprivate var key: [String] { [provider, id] }
}

private struct AgentRow: View {
  let session: AgentSession
  let confirm: (AgentJob) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(session.provider == "opencode" ? "OpenCode" : session.provider.capitalized)
          .fontWeight(.medium)
        Text(session.id.suffix(8)).font(.system(.callout, design: .monospaced))
          .foregroundStyle(.secondary).help(session.id)
        Spacer()
        status.font(.callout.weight(.medium))
      }
      if let date = session.lastActivity {
        Text("Last activity \(date.formatted(date: .abbreviated, time: .shortened))")
          .font(.callout).foregroundStyle(.secondary)
      }
      ForEach(session.groups, id: \.id) { group in
        AgentGroupRow(group: group, confirm: confirm)
      }
    }
    .padding(.vertical, 6)
  }

  @ViewBuilder private var status: some View {
    switch session.status {
    case .queued: Label("Queued or pending", systemImage: "hourglass")
    case .needsInput: Label("Waiting for input", systemImage: "exclamationmark.circle")
    case .background: Label("Running shell", systemImage: "terminal")
    case .waiting: Label("Waiting on work", systemImage: "hourglass")
    case .active: Label("Active turn", systemImage: "bolt.fill")
    case .recent: Label("Recently idle", systemImage: "clock")
    case .review: Label("Idle · For review", systemImage: "clock")
    case .unknown: Text("Activity unknown").foregroundStyle(.secondary)
    }
  }
}

private struct AgentGroupRow: View {
  let group: AgentGroup
  let confirm: (AgentJob) -> Void
  @ViewState private var expanded = false

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Button {
          expanded.toggle()
        } label: {
          HStack {
            Image(systemName: expanded ? "chevron.down" : "chevron.right")
              .font(.caption2.bold()).foregroundStyle(.secondary).frame(width: 10)
            Text("Group \(String(group.id))")
            let count = group.processes.count
            Text(count == 1 ? "· 1 process" : "· \(count) processes")
              .foregroundStyle(.secondary)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        if let job = group.job {
          Button("Cancel Job…") { confirm(job) }
            .buttonStyle(.bordered).controlSize(.small)
        }
        Spacer()
        let usage = group.usage
        let cpu = usage.missingBaselines > 0 && usage.cpu == 0 ? nil : usage.cpu
        resources(cpu, usage.footprint, partial: usage.missingBaselines > 0)
      }
      if expanded {
        ForEach(group.processes, id: \.sample.pid) { process in
          HStack {
            Text(process.sample.name).lineLimit(1).truncationMode(.middle)
            Text("PID \(String(process.sample.pid))").foregroundStyle(.secondary)
            Spacer()
            resources(process.cpu, process.sample.footprint)
          }
          .padding(.leading, 18)
        }
      }
    }
    .font(.callout).monospacedDigit()
  }

  private func resources(_ cpu: Double?, _ footprint: UInt64, partial: Bool = false) -> some View {
    HStack {
      Text(cpu.map { (partial ? "≈" : "") + String(format: "%.0f%% CPU", $0) } ?? "CPU —")
        .help(partial ? "Missing process baselines" : "100% = one logical core")
      Text(footprint.formatted(.byteCount(style: .memory)))
        .frame(width: 85, alignment: .trailing).help("Physical memory footprint")
    }
  }
}

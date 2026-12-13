import HeliosCore
import SwiftUI

struct AgentView: View {
  let back: () -> Void
  @ViewState private var report: AgentReview?
  @ViewState private var refreshing = true
  @ViewState private var request = 0
  @ViewState private var pending: AgentJob?
  @ViewState private var message: String?
  private enum Filter { case all, active, review }
  @ViewState private var filter = Filter.all

  var body: some View {
    VStack(spacing: 10) {
      HStack {
        Button("Projects", systemImage: "chevron.backward", action: back)
          .buttonBorderShape(.capsule)
        Spacer()
        if refreshing {
          ProgressView().controlSize(.small)
        } else {
          Button("Refresh", systemImage: "arrow.clockwise") {
            message = nil
            request += 1
          }
          .labelStyle(.iconOnly).help("Refresh sessions").keyboardShortcut("r")
          .disabled(pending != nil)
        }
      }
      .buttonStyle(.glass)
      .overlay { Text("Caelum Sessions").font(.headline) }
      if let pending {
        confirmation(pending)
      } else if let report {
        sessions(report)
        HStack {
          if let message {
            Text(message)
          } else if !report.connected {
            Text("Live activity unavailable")
          } else {
            Text("Usage covers verified shell groups only")
          }
          Spacer()
          Text(report.date, style: .time).fixedSize().help("Snapshot time")
        }
        .font(.caption).foregroundStyle(.secondary)
      } else if refreshing {
        Text("Reading Caelum sessions…").frame(maxHeight: .infinity)
      } else {
        ContentUnavailableView(
          "Caelum workspace unavailable", systemImage: "person.2",
          description: Text("Couldn’t read ~/.caelum/workspace-v1.json."))
      }
    }
    .padding(.horizontal, 4)
    .task(id: request) {
      refreshing = true
      let result = try? await AgentReview.load()
      guard !Task.isCancelled else { return }
      report = result
      refreshing = false
    }
  }

  private func confirmation(_ job: AgentJob) -> some View {
    VStack(spacing: 12) {
      Text("Cancel this OpenCode job?").font(.headline)
      Text("Process group \(String(job.group))\nSession \(job.session)\n\(job.directory)")
        .font(.callout).multilineTextAlignment(.center).lineLimit(6).truncationMode(.middle)
      Button("Keep Running", role: .cancel) { pending = nil }
      Button("Cancel Job", role: .destructive) {
        pending = nil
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
    }
    .buttonStyle(.glass)
    .frame(maxHeight: .infinity)
  }

  private func sessions(_ report: AgentReview) -> some View {
    let candidates = report.sessions.filter { $0.status == .review }
    let active = report.sessions.filter(\.isActive)
    let rows =
      switch filter {
      case .all: report.sessions
      case .active: active
      case .review: candidates
      }
    let trees = Dictionary(grouping: rows.sorted(by: first), by: \.root)
    let leaders = trees.values.compactMap(\.first).sorted(by: first)
    let groups = rows.reduce(0) { $0 + $1.groups.count }
    return VStack(alignment: .leading, spacing: 8) {
      Picker("Sessions", selection: $filter) {
        Text("All (\(report.sessions.count))").tag(Filter.all)
        Text("Active (\(active.count))").tag(Filter.active)
        Text("For review (\(candidates.count))").tag(Filter.review)
      }
      .pickerStyle(.segmented).labelsHidden().frame(maxWidth: .infinity)
      Group {
        if filter == .review {
          Text("Idle for 24h or more · No known job, queue or input request")
        } else {
          HStack {
            Label(
              trees.count == 1 ? "1 worktree" : "\(trees.count) worktrees",
              systemImage: "arrow.triangle.branch")
            Text(groups == 1 ? "· 1 process group" : "· \(groups) process groups")
          }
        }
      }
      .font(.caption).foregroundStyle(.secondary)
      Divider()
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 4) {
          ForEach(leaders, id: \.root) { leader in
            let root = leader.root
            let name = (leader.project as NSString).lastPathComponent
            let tree = (root as NSString).lastPathComponent
            HStack {
              Label(root == leader.project ? name : "\(name) / \(tree)", systemImage: "folder.fill")
                .lineLimit(1).truncationMode(.middle).help(root)
              Spacer()
              Button("Reveal in Finder", systemImage: "magnifyingglass") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: root)])
              }
              .buttonStyle(.borderless).labelStyle(.iconOnly).help("Reveal \(root) in Finder")
            }
            .font(.callout.weight(.semibold)).padding(.vertical, 5)
            ForEach(trees[root] ?? [], id: \.key) { session in
              AgentRow(session: session) { pending = $0 }
              Divider()
            }
          }
        }
      }
      .id(filter)
      .disabled(refreshing)
      .overlay {
        if rows.isEmpty {
          let title =
            switch filter {
            case .all: "No local Git sessions"
            case .active: "No known active sessions"
            case .review: "No idle sessions for review"
            }
          ContentUnavailableView(title, systemImage: "person.2")
        }
      }
    }
  }

  private func first(_ a: AgentSession, _ b: AgentSession) -> Bool {
    if a.groups.isEmpty != b.groups.isEmpty { return !a.groups.isEmpty }
    if a.isActive != b.isActive { return a.isActive }
    if a.lastActivity != b.lastActivity {
      return (a.lastActivity ?? .distantPast) > (b.lastActivity ?? .distantPast)
    }
    return a.key.lexicographicallyPrecedes(b.key)
  }
}

extension AgentSession {
  fileprivate var key: [String] { [provider, id] }
  fileprivate var isActive: Bool {
    switch status {
    case .active, .background, .needsInput, .waiting, .queued: true
    case .recent, .review, .unknown: false
    }
  }
}

private struct AgentRow: View {
  let session: AgentSession
  let confirm: (AgentJob) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack {
        Text(session.provider == "opencode" ? "OpenCode" : session.provider.capitalized)
          .fontWeight(.medium)
        Text(session.id.suffix(8)).font(.system(.callout, design: .monospaced))
          .foregroundStyle(.secondary).help(session.id)
        Spacer()
        status.font(.caption.weight(.medium)).fixedSize()
      }
      if let date = session.lastActivity {
        Text("Last activity \(date.formatted(date: .abbreviated, time: .shortened))")
          .font(.caption).foregroundStyle(.secondary)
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
            Text("(\(count))").foregroundStyle(.secondary).help("Process count")
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        if let job = group.job {
          Button("Cancel Job…", systemImage: "stop.circle") { confirm(job) }
            .buttonStyle(.borderless).labelStyle(.iconOnly).help("Cancel Job…")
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
        .frame(width: 70, alignment: .trailing).help("Physical memory footprint")
    }
  }
}

import HeliosCore
import SwiftUI

struct NextBuildView: View {
  let root: String
  let system: SystemMetrics
  let storage: StorageMonitor
  let back: () -> Void
  @ViewState private var plan: BuildPlan?
  @ViewState private var request = 0

  var body: some View {
    VStack(spacing: 12) {
      HStack {
        Button("Projects", systemImage: "chevron.backward", action: back)
          .buttonStyle(.borderless)
        Spacer()
        Text("Next build · \((root as NSString).lastPathComponent)")
          .fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(root)
        Button("Refresh", systemImage: "arrow.clockwise") { request += 1 }
          .buttonStyle(.borderless).labelStyle(.iconOnly).disabled(plan == nil)
          .help("Refresh Nova history and Aegis capacity")
      }
      if let plan {
        TimelineView(.periodic(from: .now, by: 1)) { context in
          details(plan, now: context.date)
        }
      } else {
        ProgressView("Checking Nova and Aegis…").frame(maxHeight: .infinity)
      }
    }
    .padding(.horizontal, 6)
    .task(id: request) {
      plan = nil
      let result = await BuildPlan.check(root: root)
      if !Task.isCancelled { plan = result }
    }
  }

  private func details(_ plan: BuildPlan, now: Date) -> some View {
    let (advice, reason) = plan.advice(
      system: system, now: now, storageWarning: storage.buildWarning(root: root, now: now))
    return ScrollView {
      VStack(alignment: .leading, spacing: 7) {
        Group {
          switch advice {
          case .local: Label("Build on this Mac", systemImage: "desktopcomputer")
          case .wait: Label("Wait for local conditions to improve", systemImage: "hourglass")
          case .considerAegis: Label("Consider Aegis via Nova", systemImage: "macmini")
          case .unknown: Label("No recommendation yet", systemImage: "exclamationmark.circle")
          }
        }
        .font(.headline)
        Text(reason)
        Divider().padding(.vertical, 3)
        HStack {
          Text("Aegis").fontWeight(.semibold)
          Spacer()
          if let jobs = plan.activeJobs, let limit = plan.limit, plan.isFresh(now) {
            Text("Nova jobs from this Mac: \(jobs) / \(limit)").foregroundStyle(.secondary)
          }
        }
        if let cpu = plan.remoteCPU, let memory = plan.remoteMemory, plan.isFresh(now) {
          Text(String(format: "%.0f%% CPU  ·  %.0f%% memory used", cpu, memory))
        }
        Text(plan.remoteBlocker(now: now) ?? "Capacity available for a compatible build.")
          .foregroundStyle(.secondary)
        if let timing = plan.timing {
          Divider().padding(.vertical, 3)
          HStack {
            Text("Last Nova run").fontWeight(.semibold)
            Spacer()
            Text(timing.date.formatted(date: .abbreviated, time: .shortened))
              .foregroundStyle(.secondary)
          }
          Text(
            String(
              format: "%.1fs total  ·  %.1fs queue  ·  %.1fs execution",
              timing.total, timing.queue, timing.execution))
        }
      }
      .font(.callout)
      .frame(maxWidth: .infinity, alignment: .leading)
      .textSelection(.enabled)
    }
  }
}

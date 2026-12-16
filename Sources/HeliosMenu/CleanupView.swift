import HeliosCore
import SwiftUI

struct CleanupView: View {
  let monitor: StorageMonitor
  let active: Set<String>?
  let back: () -> Void
  @ViewState private var selection = Set<String>()
  @ViewState private var days = 7
  @ViewState private var previews: [CachePreview] = []
  @ViewState private var skipped: [String: String] = [:]
  @ViewState private var working = false
  @ViewState private var reviewed = false
  @ViewState private var scopes = [CacheScope]()
  @ViewState private var settings = false
  @ViewState private var confirming = false

  private var targets: [StorageItem] {
    monitor.items.filter {
      if case .cargo(.gitDirectory, _) = $0.kind { return !$0.partial && $0.bytes > 0 }
      return false
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Button(settings ? "Cleanup" : "Storage", systemImage: "chevron.backward") {
          if settings { settings = false } else { back() }
        }
        Spacer()
        if !settings {
          Button(
            monitor.rule.scopes.isEmpty ? "Automation off" : "Automation on",
            systemImage: "gearshape"
          ) { settings = true }
        }
      }
      if settings { preferences } else { controls }
    }.disabled(working)
  }

  @ViewBuilder private var controls: some View {
    Text(
      "Only Rust compiler caches in target/debug/incremental. Removing them may slow the next build. Sizes before preview include the whole target."
    )
    .font(.callout).foregroundStyle(.secondary)
    Picker("Minimum age", selection: $days) {
      ForEach([1, 3, 7, 14, 30], id: \.self) { Text("\($0) days").tag($0) }
    }.disabled(reviewed)
    ScrollView {
      LazyVStack(alignment: .leading) {
        ForEach(targets, id: \.path) { item in
          if !reviewed || selection.contains(item.path) {
            Toggle(
              isOn: Binding(
                get: { selection.contains(item.path) },
                set: { value in
                  if value { selection.insert(item.path) } else { selection.remove(item.path) }
                })
            ) {
              HStack {
                Text(String(item.path.dropLast(7))).lineLimit(1).truncationMode(.middle)
                Spacer()
                if let reason = skipped[item.path] {
                  Text(reason).foregroundStyle(.secondary)
                } else {
                  let bytes = previews.first { $0.scope.root + "/target" == item.path }?.bytes
                  Text((bytes ?? item.bytes).formatted(.byteCount(style: .file)))
                }
              }.font(.caption).help(item.path)
            }.disabled(reviewed)
          }
        }
      }
    }
    if working {
      ProgressView("Checking caches…")
    } else if reviewed {
      let total = previews.reduce(UInt64(0)) { $0 + $1.bytes }
      Text("Eligible: \(total.formatted(.byteCount(style:.file))) · Actual space freed may vary.")
        .font(.caption)
      if confirming {
        Text(
          "Replace the rule? Every 6 hours and at launch, permanently clean eligible incremental caches in all \(scopes.count) selected checkouts after \(days) days, including those currently skipped once safe."
        ).font(.callout)
        HStack {
          Button("Cancel") { confirming = false }
          Button("Enable automatic cleanup", role: .destructive) {
            monitor.configure(scopes, days: days)
            back()
          }.disabled(monitor.progress != nil)
        }
      } else {
        HStack {
          Button("Edit") {
            reviewed = false
            previews = []
            skipped = [:]
            scopes = []
          }
          Spacer()
          Button("Automate…") { confirming = true }
            .disabled(scopes.isEmpty || scopes.count != selection.count || monitor.progress != nil)
          Button("Delete eligible caches", role: .destructive) {
            monitor.clean(previews)
            back()
          }.disabled(previews.isEmpty || active == nil || monitor.progress != nil)
        }
      }
    } else {
      Button("Preview cleanup") { preview() }
        .disabled(selection.isEmpty || active == nil || monitor.progress != nil)
    }
  }

  private var preferences: some View {
    @Bindable var model = monitor
    return ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        Text("Automatic cleanup").font(.headline)
        if monitor.rule.scopes.isEmpty {
          Text("Off. Select checkouts and preview cleanup to enable a rule.")
        } else {
          Text("Every 6 hours · Minimum age \(monitor.rule.days) days")
          ForEach(monitor.rule.scopes, id: \.self) { scope in
            Text(scope.root).font(.caption).textSelection(.enabled)
          }
          Button("Disable automatic cleanup") { monitor.configure([], days: 7) }
        }
        Divider()
        Text("Warnings").font(.headline)
        Stepper(
          "Total: \(monitor.budget.totalGB) GB", value: $model.budget.totalGB, in: 10...1000,
          step: 10)
        Stepper(
          "Per project: \(monitor.budget.projectGB) GB", value: $model.budget.projectGB,
          in: 5...500, step: 5)
        Stepper(
          "Minimum free: \(monitor.budget.freePercent)%", value: $model.budget.freePercent,
          in: 5...50, step: 5)
        Toggle(
          "Send macOS notifications",
          isOn: Binding(get: { monitor.notify }, set: monitor.notifications))
        Divider()
        Text("Recent cleanup · allocated sizes").font(.headline)
        ForEach(monitor.history.indices, id: \.self) { index in
          Text(monitor.history[index]).font(.caption)
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func preview() {
    working = true
    Task {
      for item in targets where selection.contains(item.path) {
        do {
          guard let scope = CacheScope(item) else { throw CleanupError.unsafe }
          scopes.append(scope)
          guard active?.contains(scope.root) == false else {
            throw CleanupError.busy
          }
          previews.append(try await scope.preview(days: days))
        } catch {
          skipped[item.path] = (error as? CleanupError)?.rawValue ?? "Check failed"
        }
      }
      reviewed = true
      working = false
    }
  }
}

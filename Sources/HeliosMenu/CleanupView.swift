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

  private var targets: [StorageItem] {
    monitor.items.filter {
      if case .cargo(.gitDirectory, _) = $0.kind { return !$0.partial && $0.bytes > 0 }
      return false
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Button("Storage", systemImage: "chevron.backward", action: back)
        Spacer()
        Text("Incremental cleanup").font(.headline)
      }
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
        HStack {
          Button("Edit") {
            reviewed = false
            previews = []
            skipped = [:]
          }
          Spacer()
          Button("Delete eligible caches", role: .destructive) {
            monitor.clean(previews)
            back()
          }.disabled(previews.isEmpty || active == nil || monitor.progress != nil)
        }
      } else {
        Button("Preview cleanup") { preview() }
          .disabled(selection.isEmpty || active == nil || monitor.progress != nil)
      }
    }.disabled(working)
  }

  private func preview() {
    working = true
    Task {
      for item in targets where selection.contains(item.path) {
        do {
          guard let scope = CacheScope(item), active?.contains(scope.root) == false else {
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

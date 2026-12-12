import HeliosCore
import SwiftUI

// Use the property wrapper directly: Command Line Tools lack Xcode's State macro plugin.
typealias ViewState<Value> = SwiftUI.State<Value>

public struct HeliosMenu: Scene {
  @ViewState private var dashboard = Dashboard()

  public init() {}

  public var body: some Scene {
    Window("Caelum Sessions", id: AgentView.windowID) {
      AgentView()
    }
    .defaultSize(width: 740, height: 560)
    .windowResizability(.contentMinSize)
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)

    MenuBarExtra {
      DashboardView(dashboard: dashboard)
    } label: {
      Image(nsImage: solarCore(dashboard.level))
        .accessibilityLabel("Helios, \(String(describing: dashboard.level)) pressure")
    }
    .menuBarExtraStyle(.window)

    Window("Helios Storage", id: StorageView.windowID) {
      StorageView(dashboard: dashboard)
    }
    .defaultSize(width: 720, height: 610)
    .windowResizability(.contentMinSize)
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
  }
}

@MainActor
func solarCore(_ level: PressureIndicator.Level) -> NSImage {
  let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
    NSColor.black.set()
    let center = NSPoint(x: 9, y: 9)
    let corona = NSBezierPath()
    corona.lineCapStyle = .round
    corona.lineWidth = 1.6
    for angle in stride(from: 0, to: 360, by: 90) {
      let arc = NSBezierPath()
      arc.appendArc(
        withCenter: center, radius: 7.6, startAngle: CGFloat(angle + 10),
        endAngle: CGFloat(angle + 80))
      corona.append(arc)
    }
    corona.stroke()
    if level == .critical {
      let mark = NSBezierPath()
      mark.lineWidth = 2.3
      mark.lineCapStyle = .round
      mark.move(to: NSPoint(x: 9, y: 13))
      mark.line(to: NSPoint(x: 9, y: 8.5))
      mark.stroke()
      NSBezierPath(ovalIn: NSRect(x: 7.8, y: 4, width: 2.4, height: 2.4)).fill()
    } else {
      let core = NSBezierPath(ovalIn: NSRect(x: 5, y: 5, width: 8, height: 8))
      core.lineWidth = 1.6
      core.stroke()
      if level != .nominal {
        if level == .elevated {
          NSBezierPath(rect: NSRect(x: 0, y: 0, width: 18, height: 9)).addClip()
        }
        core.fill()
      }
    }
    return true
  }
  image.isTemplate = true
  return image
}

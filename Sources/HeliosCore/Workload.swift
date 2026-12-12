// Use the same driver names for attribution, adaptive sampling and grouping.
enum BuildTool {
  case cargo, rustc, clippy, nextest, go, swiftBuild, swiftCompiler, swiftTest, xcodebuild, make

  init?(_ name: String) {
    switch name {
    case "cargo", ".cargo-wrapped": self = .cargo
    case "rustc", ".rustc-wrapped": self = .rustc
    case "cargo-clippy", "clippy-driver": self = .clippy
    case "cargo-nextest": self = .nextest
    case "go", ".go-wrapped": self = .go
    case "swift-build": self = .swiftBuild
    case "swiftc", "swift-driver", "swift-frontend": self = .swiftCompiler
    case "swift-test": self = .swiftTest
    case "xcodebuild": self = .xcodebuild
    case "make", "gnumake": self = .make
    default: return nil
    }
  }

  func ownsWorker(_ name: String) -> Bool {
    switch self {
    case .cargo, .clippy, .nextest:
      return BuildTool(name) == .rustc || name == "clippy-driver" || name == "build-script-build"
    case .rustc, .swiftCompiler:
      return ["cc", "clang", "ld", "ld64", "rust-lld"].contains(name)
        || (self == .swiftCompiler && name == "swift-frontend")
    case .go:
      return ["compile", "link", "asm", "cgo", "vet"].contains(name) || name.hasSuffix(".test")
    case .swiftBuild, .swiftTest, .xcodebuild:
      return BuildTool(name) == .swiftCompiler || name == "xctest"
    case .make:
      // make run may launch an application that outlives the build.
      return false
    }
  }
}

package struct WorkloadLabel: Equatable {
  package enum Ecosystem { case rust, go, swift, python, other }
  package enum Kind { case build, tests, languageServer, lint, runtime, tooling, other }

  package let ecosystem: Ecosystem
  package let kind: Kind
  package let title: String

  private init(_ ecosystem: Ecosystem, _ kind: Kind, _ title: String) {
    self.ecosystem = ecosystem
    self.kind = kind
    self.title = title
  }

  static let other = WorkloadLabel(.other, .other, "Other")

  static func identify(_ name: String, members: [Reading]) -> WorkloadLabel {
    switch BuildTool(name) {
    case .cargo:
      if members.contains(where: { $0.sample.name == "clippy-driver" }) {
        return Self(.rust, .lint, "Clippy")
      }
      return members.count > 1 ? Self(.rust, .build, "Cargo build") : Self(.rust, .tooling, "Cargo")
    case .rustc: return Self(.rust, .build, "Rust compiler")
    case .clippy: return Self(.rust, .lint, "Clippy")
    case .nextest: return Self(.rust, .tests, "Nextest")
    case .go:
      if members.contains(where: { $0.sample.name.hasSuffix(".test") }) {
        return Self(.go, .tests, "Go tests")
      }
      if members.contains(where: { $0.sample.name == "vet" }) {
        return Self(.go, .lint, "Go vet")
      }
      return members.count > 1 ? Self(.go, .build, "Go build") : Self(.go, .tooling, "Go tool")
    case .swiftBuild: return Self(.swift, .build, "SwiftPM build")
    case .swiftCompiler: return Self(.swift, .build, "Swift compiler")
    case .swiftTest: return Self(.swift, .tests, "SwiftPM tests")
    case .xcodebuild:
      if members.contains(where: { $0.sample.name == "xctest" }) {
        return Self(.other, .tests, "Xcode tests")
      }
      return Self(.other, .build, "Xcode build")
    case .make: return Self(.other, .tooling, "Make")
    case nil: break
    }

    switch name {
    case "rust-analyzer": return Self(.rust, .languageServer, "rust-analyzer")
    case "gopls": return Self(.go, .languageServer, "gopls")
    case "sourcekit-lsp", "SourceKitService": return Self(.swift, .languageServer, name)
    case "xctest": return Self(.swift, .tests, "XCTest")
    case "Xcode": return Self(.other, .tooling, "Xcode")
    case "uv": return Self(.python, .tooling, "uv")
    case "ruff": return Self(.python, .lint, "Ruff")
    case "pytest", "py.test": return Self(.python, .tests, "pytest")
    case "pyright-langserver", "basedpyright-langserver", "pylsp":
      return Self(.python, .languageServer, name)
    case "pyright", "basedpyright": return Self(.python, .lint, name)
    case "Python", "python", "python3": return Self(.python, .runtime, "Python")
    case "pip", "pip3": return Self(.python, .tooling, "pip")
    default:
      if name.hasPrefix("python3."), UInt(name.dropFirst(8)) != nil {
        return Self(.python, .runtime, "Python")
      }
      if name.hasPrefix("pip3."), UInt(name.dropFirst(5)) != nil {
        return Self(.python, .tooling, "pip")
      }
      return .other
    }
  }
}

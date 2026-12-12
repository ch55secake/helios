import Testing

@testable import HeliosCore

private func row(
  _ pid: Int32, _ name: String, parent: Int32 = 1, root: String? = "/repo",
  start: UInt64 = 10, ticks: UInt64? = 10
) -> Reading {
  let sample = Sample(
    pid: pid, parent: parent, start: start, name: name, directory: root,
    ticks: ticks ?? 0, childTicks: 0, timestamp: 200, footprint: 64)
  let checkout = root.map { GitCheckout(root: $0, project: .isolatedCheckout($0)) }
  return Reading(
    sample: sample, association: Association(checkout: checkout, reason: "fixture"),
    delta: ticks.map { ($0, 100) })
}

private func summaries(_ rows: [Reading]) -> [WorktreeSummary] {
  WorktreeSummary.group(Dictionary(uniqueKeysWithValues: rows.map { ($0.sample.pid, $0) }))
}

@Test func concurrentCargoInvocationsRemainDistinctFromEachOtherAndLanguageServers() throws {
  let rows = [
    row(11, "rustc", parent: 10), row(10, ".cargo-wrapped"), row(12, "ld", parent: 11),
    row(13, "rustc", parent: 10), row(20, "cargo"), row(21, "rustc", parent: 20),
    row(30, "rust-analyzer", parent: 10), row(31, "shell", ticks: nil),
  ]
  let group = try #require(summaries(rows).first)
  #expect(
    group.workloads.map(\.label.title) == ["Cargo build", "Cargo build", "rust-analyzer", "Other"])
  let pids = group.workloads.map { $0.processes.map(\.sample.pid) }
  #expect(pids == [[10, 11, 12, 13], [20, 21], [30], [31]])
  #expect(group.workloads[0].usage.cpu == 40)
  #expect(group.workloads[2].label.kind == .languageServer)
  #expect(group.usage.cpu == 70)
  #expect(group.usage.missingBaselines == 1)
  #expect(group.usage.footprint == 512)
}

@Test func genericGoWorkersNeedValidParentAndWorktreeEvidence() throws {
  let groups = summaries([
    row(10, "go", start: 20), row(11, "link", parent: 10, start: 30),
    row(12, "compile", parent: 10, start: 5),
    row(13, "compile", parent: 10, root: "/other", start: 30),
    row(14, "link", parent: 10, root: nil, start: 30), row(15, "project.test"),
    row(20, "go"), row(21, "project.test", parent: 20), row(22, "gopls"),
  ])
  let repo = try #require(groups.first { $0.root == "/repo" })
  #expect(repo.workloads.map(\.label.title) == ["Go build", "Go tests", "gopls", "Other"])
  #expect(repo.workloads[0].processes.map(\.sample.pid) == [10, 11])
  #expect(repo.workloads[1].label.kind == .tests)
  #expect(repo.workloads[3].processes.map(\.sample.pid) == [12, 15])
  let others = groups.filter { $0.root != "/repo" }.flatMap(\.workloads)
  #expect(others.map(\.label) == [.other, .other])
}

@Test func swiftWorkersFollowTheDriverButSourceKitRemainsIndependent() throws {
  let group = try #require(
    summaries([
      row(10, "swift-build"), row(11, "swift-driver", parent: 10),
      row(12, "swift-frontend", parent: 11), row(13, "sourcekit-lsp", parent: 10),
      row(20, "swift-test"), row(21, "xctest", parent: 20),
    ]).first)
  #expect(group.workloads.map(\.label.kind) == [.build, .languageServer, .tests])
  #expect(group.workloads.map { $0.processes.count } == [3, 1, 2])
  #expect(group.workloads.allSatisfy { $0.label.ecosystem == .swift })
}

@Test func interpreterNamesDoNotImplyPythonTestsOrPackageInstalls() throws {
  let group = try #require(
    summaries([
      row(10, "Python"), row(11, "python3.13"), row(12, "pytest"), row(13, "uv"),
      row(14, "ruff"), row(15, "pyright-langserver"), row(16, "python3.helper"),
    ]).first)
  #expect(
    group.workloads.map(\.label.kind) == [
      .runtime, .runtime, .tests, .tooling, .lint, .languageServer, .other,
    ])
  #expect(group.workloads[0].leader?.pid != group.workloads[1].leader?.pid)
}

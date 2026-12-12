import Foundation
import Testing

@testable import HeliosCore

private let directory = "/projects/feature"
private let timestamp: UInt64 = 1_800_000_000_000
private let now = Date(timeIntervalSince1970: Double(timestamp) / 1000)

private func saved(_ id: String = "ses_one", pending: Bool = false) -> CaelumSession {
  CaelumSession(
    id: id, provider: "opencode", directory: directory,
    checkout: GitCheckout(root: directory, project: .gitDirectory("/projects/main/.git")),
    lastActivity: timestamp - 90_000_000, pending: pending)
}

private func shell(_ id: String = "ses_one") -> OpenCodeState.Shell {
  .init(
    id: "sh_1", status: "running", pid: 20, metadata: .init(sessionID: id),
    time: .init(started: timestamp))
}

private func provider(
  path: String = directory, active: Set<String>? = [], shells: [OpenCodeState.Shell] = [],
  input: Set<String> = [], jobs: [OpenCodeState.Job]? = [], idle: UInt64? = timestamp - 90_000_000
) -> OpenCodeState {
  let sessions = ["ses_one", "ses_two"].map {
    OpenCodeState.Session(
      id: $0, parentID: $0 == "ses_two" ? "ses_one" : nil,
      location: .init(directory: path, workspaceID: nil),
      time: .init(
        updated: timestamp - 90_000_000, busy: timestamp - 91_000_000, idle: idle, archived: nil))
  }
  return OpenCodeState(
    pid: 10, sessions: Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) }),
    active: active, jobs: jobs, directories: [path: .init(shells: shells, input: input)])
}

private func snapshot(_ elapsed: UInt64, start: UInt64 = 10) -> [Int32: Sample] {
  func sample(
    _ pid: Int32, _ parent: Int32, _ group: Int32, born: UInt64, cpu: UInt64 = 0
  ) -> Sample {
    Sample(
      pid: pid, parent: parent, start: born, name: pid == 10 ? "opencode" : "tool",
      directory: directory, ticks: cpu, childTicks: 0, timestamp: 1000 + elapsed, footprint: 64,
      processGroup: group, startedMS: timestamp)
  }
  return [
    10: sample(10, 1, 10, born: 1, cpu: elapsed),
    12: sample(12, 10, 12, born: 5),
    20: sample(20, 12, 20, born: start, cpu: elapsed / 2),
    21: sample(21, 20, 20, born: 12, cpu: elapsed / 4),
    22: sample(22, 20, 22, born: 13, cpu: elapsed),
  ]
}

@Test func caelumKeepsOnlyBoundLocalSessionsAndResolvesLinkedGitRoots() throws {
  let fm = FileManager.default
  let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? fm.removeItem(at: home) }
  let files = [
    "main/.git/worktrees/test/commondir": "../..\n",
    "main/.git/worktrees/test/gitdir": "../../../../test/.git\n",
    "test/.git": "gitdir: ../main/.git/worktrees/test\n",
    "test/src/file": "",
  ]
  for (file, value) in files {
    let url = home.appendingPathComponent(file)
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try value.write(to: url, atomically: true, encoding: .utf8)
  }
  func row(_ id: String) -> [String: Any] {
    [
      "scope": ["project": home.path + "/test/src", "provider": "opencode"],
      "remote_id": id, "archived": false, "queue": [], "last_activity": timestamp,
    ]
  }
  let records = [
    row("ses_one").merging(["inbox": [["text": "pending"]]]) { _, new in new },
    row("ses_two").merging(["archived": true]) { _, new in new },
    row("ses_three").merging(["unbound": true]) { _, new in new },
    row("ses_four").merging(["vm_link": ["id": 3]]) { _, new in new },
    row("ses_duplicate"), row("ses_duplicate"),
  ]
  let path = home.appendingPathComponent(".caelum/workspace-v1.json")
  try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
  try JSONSerialization.data(withJSONObject: ["version": 1, "sessions": records]).write(to: path)
  let sessions = try Caelum.sessions(home: home.path)
  #expect(sessions.count == 1)
  let session = try #require(sessions.first)
  #expect(session.id == "ses_one")
  #expect(session.pending)
  #expect(session.checkout.root.hasSuffix("/test"))
  #expect(session.checkout.project.path.hasSuffix("/main"))
  #expect(session.directory.hasSuffix("/test/src"))
}

@Test func quietProcessesAndMissingEvidenceCannotProveInactivity() {
  func status(_ state: OpenCodeState?, pending: Bool = false) -> AgentSession.Status {
    AgentReview(saved: [saved(pending: pending)], state: state, groups: [:], now: now)
      .sessions[0].status
  }
  #expect(status(provider()) == .review)
  #expect(status(provider(idle: timestamp - 100)) == .recent)
  #expect(status(provider(idle: timestamp - 92_000_000)) == .unknown)
  #expect(status(provider(input: ["ses_one"])) == .needsInput)
  #expect(status(provider(input: ["ses_two"])) == .waiting)
  #expect(status(provider(shells: [shell("ses_two")])) == .waiting)
  #expect(status(provider(active: ["ses_two"])) == .waiting)
  #expect(status(provider(active: ["ses_one"])) == .active)
  #expect(status(provider(shells: [shell()])) == .background)
  #expect(status(provider(), pending: true) == .queued)
  #expect(status(nil) == .unknown)
  #expect(status(provider(path: "/other")) == .unknown)
  #expect(status(provider(jobs: nil)) == .unknown)
  #expect(status(provider(active: nil)) == .unknown)
  #expect(status(provider(idle: nil)) == .unknown)
  #expect(status(provider(idle: timestamp + 1)) == .unknown)
}

@Test func onlyUnambiguousLiveProcessGroupsAreChargedOnce() throws {
  let sessions = [saved(), saved("ses_two")]
  let before = snapshot(0)
  let after = snapshot(100)
  let owner = provider(shells: [shell()])
  let groups = owner.groups(sessions, previous: before, current: after)
  #expect(groups.count == 1)
  let group = try #require(groups["ses_one"]?.first)
  #expect(group.processes.map(\.sample.pid) == [20, 21])
  #expect(group.usage.cpu == 75)
  #expect(group.usage.footprint == 128)
  #expect(group.job == nil)
  let conflict = provider(shells: [shell(), shell("ses_two")])
  #expect(conflict.groups(sessions, previous: before, current: after).isEmpty)
  #expect(owner.groups(sessions, previous: before, current: snapshot(100, start: 11)).isEmpty)
  var unrelated = after
  unrelated[12] = nil
  #expect(owner.groups(sessions, previous: before, current: unrelated).isEmpty)
  var reused = after
  reused[20]?.startedMS += 60_000
  #expect(owner.groups(sessions, previous: before, current: reused).isEmpty)
}

private final class MockService: URLProtocol, @unchecked Sendable {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    guard let url = request.url, request.httpMethod == "POST",
      url.path == "/api/experimental/job/sh_1/cancel",
      let response = HTTPURLResponse(url: url, statusCode: 204, httpVersion: nil, headerFields: nil)
    else {
      client?.urlProtocol(self, didFailWithError: URLError(.badURL))
      return
    }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocolDidFinishLoading(self)
  }
}

@Test func cancellationRequiresTheSameVerifiedBackgroundJobAfterConfirmation() async throws {
  let fm = FileManager.default
  let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? fm.removeItem(at: home) }
  let file = home.appendingPathComponent(".local/state/opencode/service.json")
  try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
  let registration = #"{"url":"http://127.0.0.1:9999","pid":10}"#
  try registration.write(to: file, atomically: true, encoding: .utf8)
  try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
  let config = URLSessionConfiguration.ephemeral
  config.protocolClasses = [MockService.self]
  let client = URLSession(configuration: config)
  defer { client.invalidateAndCancel() }
  let service = try OpenCode(home: home.path, client: client)
  func review(_ id: String, born: UInt64 = 10) -> AgentReview {
    let job = OpenCodeState.Job(
      id: "sh_1", sessionID: id, status: "running", kind: "shell", shellID: "sh_1")
    let state = provider(shells: [shell()], jobs: [job])
    let groups = state.groups(
      [saved()], previous: snapshot(0, start: born), current: snapshot(100, start: born))
    return AgentReview(saved: [saved()], state: state, groups: groups, now: now)
  }
  let original = review("ses_one")
  let job = try #require(original.sessions.first?.groups.first?.job)
  try await service.cancel(job, after: original)
  for stale in [review("ses_two"), review("ses_one", born: 11)] {
    await #expect(throws: URLError.self) { try await service.cancel(job, after: stale) }
  }
}

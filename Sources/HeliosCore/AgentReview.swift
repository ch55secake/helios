import Foundation

package struct AgentReview: Sendable {
  package let sessions: [AgentSession]
  package let date: Date
  package let connected: Bool

  @concurrent
  package static func load() async throws -> Self {
    let client = URLSession.localService()
    defer { client.invalidateAndCancel() }
    return try await review(client: client).0
  }

  @concurrent
  package static func cancel(_ target: AgentJob) async throws {
    let client = URLSession.localService()
    defer { client.invalidateAndCancel() }
    // A confirmation may stay open across a checkout move, service restart
    // or PID reuse. Rebuild the evidence instead of signalling a captured PID.
    let (current, service) = try await review(client: client)
    guard let service else { throw URLError(.cannotConnectToHost) }
    try Task.checkCancellation()
    try await service.cancel(target, after: current)
  }

  private static func review(client: URLSession) async throws -> (Self, OpenCode?) {
    let home = NSHomeDirectory()
    let saved = try Caelum.sessions(home: home)
    let service =
      saved.contains(where: { $0.provider == "opencode" })
      ? try? OpenCode(home: home, client: client) : nil
    let state = try? await service?.read(saved)
    try Task.checkCancellation()
    var groups: [String: [AgentGroup]] = [:]
    if let state, state.directories.values.contains(where: { !$0.shells.isEmpty }),
      let baseline = try? Snapshot()
    {
      try await Task.sleep(for: .milliseconds(500))
      if let snapshot = try? Snapshot() {
        groups = state.groups(saved, previous: baseline.samples, current: snapshot.samples)
      }
    }
    return (Self(saved: saved, state: state, groups: groups, now: .now), service)
  }

  init(
    saved: [CaelumSession], state: OpenCodeState?, groups: [String: [AgentGroup]], now: Date
  ) {
    date = now
    connected = state != nil
    let waiting = state?.waitingSessions(saved) ?? []
    sessions = saved.map { session in
      AgentSession(
        session, state: state, waiting: waiting,
        groups: session.provider == "opencode" ? groups[session.id] ?? [] : [],
        now: now)
    }
  }
}

package struct AgentJob: Equatable, Sendable {
  let server: Int32
  let job: String
  let shell: String
  let started: UInt64
  let processStart: UInt64
  package let group: Int32
  package let session: String
  package let directory: String
}

package struct AgentGroup: Sendable {
  package let id: Int32
  package let processes: [Reading]
  package let usage: Usage
  package let job: AgentJob?
}

package struct AgentSession: Sendable {
  package enum Status: Sendable {
    case queued, needsInput, background, waiting, active, recent, review, unknown
  }
  package let id: String
  package let provider: String
  package let project: String
  package let root: String
  package let lastActivity: Date?
  package let status: Status
  package let groups: [AgentGroup]

  fileprivate init(
    _ saved: CaelumSession, state: OpenCodeState?, waiting: Set<String>,
    groups: [AgentGroup], now: Date
  ) {
    id = saved.id
    provider = saved.provider
    project = saved.checkout.project.path
    root = saved.checkout.root
    self.groups = groups
    let live = state?.verified(saved)
    let latest = max(saved.lastActivity ?? 0, live?.time.updated ?? 0, live?.time.idle ?? 0)
    lastActivity = latest > 0 ? Date(timeIntervalSince1970: Double(latest) / 1000) : nil
    let activity = state?.directories[saved.directory]
    if live != nil, activity?.input.contains(saved.id) == true {
      status = .needsInput
    } else if saved.pending {
      status = .queued
    } else if let live, let state {
      if activity?.shells.contains(where: { $0.metadata.sessionID == saved.id }) == true {
        status = .background
      } else if waiting.contains(saved.id) {
        status = .waiting
      } else if state.active?.contains(saved.id) == true {
        status = .active
      } else if let activity, activity.shells.allSatisfy({ $0.metadata.sessionID != nil }),
        state.active != nil, state.jobs != nil,
        let idle = live.time.idle, idle > 0, idle >= (live.time.busy ?? 0),
        let lastActivity, lastActivity <= now
      {
        status = now.timeIntervalSince(lastActivity) >= 86_400 ? .review : .recent
      } else {
        status = .unknown
      }
    } else {
      status = .unknown
    }
  }
}

extension OpenCodeState {
  // A parent can be idle while a nested agent waits for approval or runs a
  // background job. Propagate the wait, never the child's resource totals.
  fileprivate func waitingSessions(_ saved: [CaelumSession]) -> Set<String> {
    var waiting = Set(jobs?.map(\.sessionID) ?? [])
    var work = waiting.union(active ?? [])
    for session in saved where session.pending && verified(session) != nil {
      work.insert(session.id)
    }
    for activity in directories.values {
      work.formUnion(activity.input)
      work.formUnion(activity.shells.compactMap(\.metadata.sessionID))
    }
    while let id = work.popFirst() {
      if let parent = sessions[id]?.parentID, waiting.insert(parent).inserted {
        work.insert(parent)
      }
    }
    return waiting
  }

  // A process group has one owner or none. Never infer ownership from a
  // directory, a provider's shared server, or whichever session was selected.
  func groups(
    _ saved: [CaelumSession], previous: [Int32: Sample], current: [Int32: Sample]
  ) -> [String: [AgentGroup]] {
    let owners = Dictionary(grouping: saved.filter { verified($0) != nil }, by: \.id)
    let shells = directories.values.flatMap(\.shells)
    let claims = Dictionary(grouping: shells, by: \.pid)
    let identities = Dictionary(grouping: shells, by: \.id)
    let members = Dictionary(grouping: current.values, by: \.processGroup)
    var result: [String: [AgentGroup]] = [:]
    for (path, activity) in directories {
      for shell in activity.shells {
        guard let id = shell.metadata.sessionID, let records = owners[id], records.count == 1,
          let session = records.first, session.directory == path,
          identities[shell.id]?.count == 1, let group = shell.pid, group > 1,
          claims[group]?.count == 1,
          let leader = current[group], leader.processGroup == group,
          leader.start == previous[group]?.start, previous[group]?.processGroup == group,
          abs(Double(leader.startedMS) - Double(shell.time.started)) <= 2000,
          descendsFromService(leader, in: current), let samples = members[group],
          samples.allSatisfy({ $0.start >= leader.start })
        else { continue }
        let readings = samples.sorted { $0.pid < $1.pid }.map { sample in
          let prior = previous[sample.pid]
          return Reading(
            sample: sample, association: Association(checkout: session.checkout, reason: "shell"),
            delta: sample.delta(
              since: prior?.processGroup == group ? prior : nil, after: nil))
        }
        let matches = jobs?.filter { $0.kind == "shell" && $0.shellID == shell.id } ?? []
        var job: AgentJob?
        if matches.count == 1, let match = matches.first, match.sessionID == id,
          jobs?.count(where: { $0.id == match.id }) == 1
        {
          job = AgentJob(
            server: pid, job: match.id, shell: shell.id, started: shell.time.started,
            processStart: leader.start, group: group, session: id, directory: path)
        }
        result[id, default: []].append(
          AgentGroup(id: group, processes: readings, usage: Usage(readings), job: job))
      }
    }
    return result
  }

  private func descendsFromService(_ leader: Sample, in table: [Int32: Sample]) -> Bool {
    var child = leader
    var seen: Set<Int32> = []
    while seen.insert(child.pid).inserted, let parent = table[child.parent],
      parent.start <= child.start
    {
      if parent.pid == pid { return true }
      child = parent
    }
    return false
  }
}

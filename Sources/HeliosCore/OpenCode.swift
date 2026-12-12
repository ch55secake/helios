import Foundation

// Projections of the OpenCode v2 responses. In particular, do not decode
// shell commands, output, session titles, form fields or permission details.
struct OpenCodeState: Sendable {
  struct Location: Decodable {
    let directory: String
    let workspaceID: String?
  }
  struct Session: Decodable {
    struct Time: Decodable {
      let updated: UInt64
      let busy: UInt64?
      let idle: UInt64?
      let archived: UInt64?
    }
    let id: String
    let parentID: String?
    let location: Location?
    let time: Time
  }
  struct Shell: Decodable {
    struct Metadata: Decodable { let sessionID: String? }
    struct Time: Decodable { let started: UInt64 }
    let id: String
    let status: String
    let pid: Int32?
    let metadata: Metadata
    let time: Time
  }
  struct Job: Decodable {
    let id: String
    let sessionID: String
    let status: String
    let kind: String
    let shellID: String?
  }
  struct Activity {
    let shells: [Shell]
    let input: Set<String>
  }

  let pid: Int32
  let sessions: [String: Session]
  let active: Set<String>?
  let jobs: [Job]?
  var directories: [String: Activity] = [:]

  func verified(_ saved: CaelumSession) -> Session? {
    guard saved.provider == "opencode", let session = sessions[saved.id],
      session.time.archived == nil, session.location?.directory == saved.directory,
      session.location?.workspaceID == nil
    else { return nil }
    return session
  }
}

struct OpenCode: Sendable {
  private struct Registration: Decodable {
    let url: URL
    let pid: Int32
    let password: String?
    let version: String?
  }
  private struct Info: Decodable {
    let pid: Int32
    let version: String
  }
  private struct Envelope<Value: Decodable>: Decodable {
    let data: Value
    let location: OpenCodeState.Location?
  }
  private struct Active: Decodable { let type: String }
  private struct Request: Decodable { let sessionID: String }

  private let registration: Registration
  private let client: URLSession

  init(home: String, client: URLSession) throws {
    let file = home + "/.local/state/opencode/service.json"
    let bytes = try localFile(file, limit: 16_384, privateFile: true)
    let service = try JSONDecoder().decode(Registration.self, from: bytes)
    let url = service.url
    guard url.scheme == "http", url.host == "127.0.0.1" || url.host == "::1",
      url.port != nil, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
      url.path.isEmpty || url.path == "/", service.pid > 1
    else { throw URLError(.badURL) }
    registration = service
    self.client = client
  }

  private func request(_ endpoint: String, query: [URLQueryItem] = []) -> URLRequest {
    let url = registration.url.appending(path: "api/" + endpoint)
    var request = URLRequest(url: query.isEmpty ? url : url.appending(queryItems: query))
    if let password = registration.password {
      let auth = Data("opencode:\(password)".utf8).base64EncodedString()
      request.setValue("Basic " + auth, forHTTPHeaderField: "Authorization")
    }
    return request
  }

  private func get<T: Decodable>(
    _ endpoint: String, _ type: T.Type, query: [URLQueryItem] = []
  ) async throws -> T {
    let data = try await client.read(request(endpoint, query: query), limit: 2 * 1024 * 1024)
    return try JSONDecoder().decode(type, from: data)
  }

  func read(_ saved: [CaelumSession]) async throws -> OpenCodeState {
    let deadline = ContinuousClock.now + .seconds(5)
    let info = try await get("info", Info.self)
    guard info.pid == registration.pid, info.version.hasPrefix("2."),
      registration.version == nil || registration.version == info.version
    else { throw URLError(.badServerResponse) }

    async let active = try? get("session/active", Envelope<[String: Active]>.self)
    async let jobs = try? get(
      "experimental/job", Envelope<[OpenCodeState.Job]>.self,
      query: [URLQueryItem(name: "status", value: "running")])
    async let loaded = try? get("debug/location", [OpenCodeState.Location].self)
    let list = try await get(
      "session", Envelope<[OpenCodeState.Session]>.self,
      query: [
        URLQueryItem(name: "limit", value: "500"), URLQueryItem(name: "archived", value: "false"),
      ])
    let sessions = Dictionary(grouping: list.data, by: \.id).compactMapValues {
      $0.count == 1 ? $0.first : nil
    }
    var state = await OpenCodeState(
      pid: info.pid, sessions: sessions, active: active.map { Set($0.data.keys) },
      jobs: jobs?.data.filter { $0.status == "running" })
    guard let loaded = await loaded else { return state }
    let locations = Set(loaded.filter { $0.workspaceID == nil }.map(\.directory))
    // Query only locations already loaded by the service. Visiting a dormant
    // location through a scoped API can start tools in that checkout.
    let paths = Set(saved.filter { state.verified($0) != nil }.map(\.directory))
    for path in paths.sorted() {
      try Task.checkCancellation()
      if !locations.contains(path) {
        state.directories[path] = .init(shells: [], input: [])
        continue
      }
      guard ContinuousClock.now < deadline else { break }
      let scope = [URLQueryItem(name: "location[directory]", value: path)]
      async let shells = get("shell", Envelope<[OpenCodeState.Shell]>.self, query: scope)
      async let forms = get("form", Envelope<[Request]>.self, query: scope)
      async let permissions = get("permission/request", Envelope<[Request]>.self, query: scope)
      guard let (commands, questions, approvals) = try? await (shells, forms, permissions),
        [commands.location, questions.location, approvals.location].allSatisfy({
          $0?.directory == path && $0?.workspaceID == nil
        })
      else { continue }
      state.directories[path] = .init(
        shells: commands.data.filter { $0.status == "running" },
        input: Set((questions.data + approvals.data).map(\.sessionID)))
    }
    return state
  }

  // The job-specific operation does nothing if this exact job already finished.
  func cancel(_ target: AgentJob, after review: AgentReview) async throws {
    let job = target.job
    guard registration.pid == target.server,
      review.sessions.contains(where: { row in row.groups.contains { $0.job == target } }),
      !job.isEmpty, job.utf8.count <= 128,
      job.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") })
    else { throw URLError(.badURL) }
    var post = request("experimental/job/\(job)/cancel")
    post.httpMethod = "POST"
    _ = try await client.read(post, limit: 0, status: 204)
  }
}

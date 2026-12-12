import Foundation

struct AegisCapacity: Sendable {
  let date: Date
  let cpu: Double
  let memory: Double

  var available: Bool { cpu < 75 && memory < 85 }

  static func fetch() async -> Self? {
    guard let url = URL(string: "http://127.0.0.1:28787/api/v1/metrics") else { return nil }
    let session = URLSession.localService()
    defer { session.invalidateAndCancel() }
    guard let data = try? await session.read(URLRequest(url: url), limit: 256 * 1024) else {
      return nil
    }
    return decode(data)
  }

  static func decode(_ data: Data) -> Self? {
    struct Response: Decodable {
      struct Metrics: Decodable {
        struct OS: Decodable {
          let name: String
          let kernelArch: String
        }
        struct CPU: Decodable {
          let logicalCores: Int
          let usagePercent: Double
        }
        struct Memory: Decodable {
          let totalBytes: UInt64
          let usedPercent: Double
        }
        struct Problem: Decodable { let metric: String }
        let hostname: String
        let os: OS
        let cpu: CPU
        let memory: Memory
        let errors: [Problem]?
      }
      let apiVersion: String
      let timestamp: String
      let data: Metrics
    }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    guard let response = try? decoder.decode(Response.self, from: data),
      response.apiVersion == "v1",
      let date = try? Date(response.timestamp, strategy: .iso8601)
    else { return nil }
    let host = response.data
    guard ["aegis", "aegis.local"].contains(host.hostname.lowercased()),
      host.os.name == "darwin", host.os.kernelArch == "arm64",
      host.errors?.contains(where: { ["host", "cpu", "memory"].contains($0.metric) }) != true,
      host.cpu.logicalCores > 0, host.memory.totalBytes > 0,
      (0...100).contains(host.cpu.usagePercent), (0...100).contains(host.memory.usedPercent)
    else { return nil }
    return Self(date: date, cpu: host.cpu.usagePercent, memory: host.memory.usedPercent)
  }
}

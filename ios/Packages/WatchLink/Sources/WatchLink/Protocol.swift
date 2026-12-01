// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Typed wrist command. Mutations target stable identifiers from a phone projection.
public enum Action: Codable, Equatable, Sendable {
  case startToday
  case log(weight: Double, amount: Int)
  case miss
  case select(move: Int)
  case add(move: Int)
  case undo
  case adjustRest(steps: Int, deadline: Date)
  case begin(stamp: Date, deadline: Date)
  case preview(WorkoutExit)
  case finish(WorkoutExit, confirmed: Bool)
  case completeCardio
  /// b34: log the next open drop of the command's row (the set it hangs on) at this load (display units) and amount.
  /// Sent only to a phone that says it understands it (`WorkoutState.canDrop`): an older phone cannot decode it.
  case logDrop(weight: Double, amount: Int)
  /// b34: hang one drop under the command's row (its move's last logged set; "DROP 37.5?"). Same rule as `logDrop`.
  case addDrop
}
extension Action {
  /// b34: an action an older phone cannot decode (the wrist sends it only when the snapshot's `canDrop` is true).
  public var needsDrops: Bool {
    switch self {
    case .logDrop, .addDrop: true
    default: false
    }
  }
}
/// One numbered watch mutation, including its target session and originating revision.
public struct Command: Codable, Equatable, Sendable {
  public let device: UUID, sequence: UInt64, session: UUID, revision: UInt64
  public let row: Int?
  private var predictionID: UUID?
  private var tapTime: Date?
  /// Estimated phone-clock time at input. Legacy journal entries use the store's replay fallback.
  public var at: Date { tapTime ?? .distantPast }
  /// For time-bearing actions the phone clamps the author's estimate to the live session.
  public func eventTime(start: Date, received: Date) -> Date {
    let fallback: Date
    if case .begin(let stamp, _) = action { fallback = stamp } else { fallback = received }
    return min(received, max(start, tapTime ?? fallback))
  }
  public var restIdentity: String { predictionID?.uuidString ?? "\(device.uuidString)/\(sequence)" }
  enum CodingKeys: String, CodingKey {
    case device, sequence, session, revision, row, action, predictionID
    case tapTime = "at"
  }
  public let action: Action
  /// Capture the authoritative session, row and revision at the user's tap.
  public init(
    device: UUID, sequence: UInt64, session: UUID, revision: UInt64, row: Int?, action: Action,
    at: Date = Date(), predictionID: UUID? = nil
  ) {
    self.device = device
    self.sequence = sequence
    self.session = session
    self.revision = revision
    self.row = row
    self.action = action
    self.predictionID = predictionID
    self.tapTime = at
  }
}
/// Terminal reasons returned to the watch when a command cannot be applied.
public enum Rejection: String, Codable, Error, Sendable {
  case alreadyLogged, setGone, sessionEnded, staleRestDeadline, unsupported, invalidValue,
    needsPreview, stalePreview, staleRevision, unavailable
}
/// Terminal result of one command, independent of transport delivery status.
public enum Verdict: Codable, Equatable, Sendable {
  case accepted
  case rejected(Rejection)
}
/// Durable application acknowledgement and the revision containing its result.
public struct Receipt: Codable, Equatable, Sendable {
  public let device: UUID, sequence: UInt64, outcome: Verdict
  private enum CodingKeys: String, CodingKey { case device, sequence, outcome, committedRevision }
  private struct Field: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(intValue: Int) { return nil }
    init?(stringValue: String) { self.stringValue = stringValue }
  }
  public init(from decoder: Decoder) throws {
    let keys = try decoder.container(keyedBy: CodingKeys.self)
    device = try keys.decode(UUID.self, forKey: .device)
    sequence = try keys.decode(UInt64.self, forKey: .sequence)
    committedRevision = try keys.decodeIfPresent(UInt64.self, forKey: .committedRevision)
    if let current = try keys.decodeIfPresent(Verdict.self, forKey: .outcome) {
      outcome = current
      return
    }
    let previous = try decoder.container(keyedBy: Field.self)
    let candidates = previous.allKeys.filter { CodingKeys(rawValue: $0.stringValue) == nil }
    guard candidates.count == 1 else {
      throw DecodingError.dataCorrupted(
        .init(codingPath: decoder.codingPath, debugDescription: "Missing receipt outcome"))
    }
    outcome = try previous.decode(Verdict.self, forKey: candidates[0])
  }
  public let committedRevision: UInt64?
  /// Associate a terminal result with the originating tap and, if known, its committed revision.
  public init(_ command: Command, _ verdict: Verdict, revision: UInt64? = nil) {
    committedRevision = revision
    device = command.device
    sequence = command.sequence
    self.outcome = verdict
  }
}
/// Versioned link payloads for projections, mutations, acknowledgements, moments and health.
public enum WireMessage: Codable, Equatable, Sendable {
  case commands([Command])
  case settled([Receipt], WorkoutState)
  case idleHeartbeat(sent: Date, session: UUID?, revision: UInt64?, planUpdated: Date?)
  case restArmed(session: UUID, generation: UInt64, deadline: Date)
  case snapshot(WorkoutState)
  case command(Command)
  case receipt(Receipt)
  case widget(WidgetState)
  case heartbeat(sent: Date, session: UUID?, revision: UInt64?)
  case pulse(sent: Date)
  case clock(sent: Date, phone: Date)
  case requestSnapshot
  case moment(Moment)
  case moments([Moment])
  case savedAck(session: UUID, workout: UUID)
  case saved(session: UUID, workout: UUID, average: Double? = nil)
  case vitals(session: UUID, bpm: Double?, kcal: Double?)
}
/// Envelope validation failures returned before applying untrusted radio bytes.
public enum CodecError: Error, Equatable {
  case version(UInt8)
  case malformed, tooLarge
}
/// One version octet followed by a binary property list. Decoder rejects oversized or unknown input before deserialization.
public enum WireCodec {
  /// Encode a bounded packet and prefix the supported protocol version.
  public static func encode(_ value: WireMessage) throws -> Data {
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    let bytes = try encoder.encode(value)
    guard bytes.count < 65_536 else { throw CodecError.tooLarge }
    return Data([2]) + bytes
  }
  /// Validate version and size, then decode the binary property list or throw a typed error.
  public static func decode(_ data: Data) throws -> WireMessage {
    guard let version = data.first else { throw CodecError.malformed }
    guard version == 1 || version == 2 else { throw CodecError.version(version) }
    guard data.count <= 65_536 else { throw CodecError.tooLarge }
    do {
      return try PropertyListDecoder().decode(WireMessage.self, from: Data(data.dropFirst()))
    } catch { throw CodecError.malformed }
  }
}
/// Asynchronous byte transport; successful delivery alone does not commit a workout mutation.
public protocol LinkTransport: Sendable { func send(_ data: Data) async throws }
/// Selects the single Health writer for this workout's external identifier.
public enum HealthRecordOwner: String, Codable, Sendable { case watch, phone }
/// Bridge mutation and idempotency receipt must commit together in the backing store.
public protocol PhoneTrainingPort: AnyObject {
  var snapshot: WorkoutState { get }
  var today: WidgetState { get }
  func receipt(device: UUID, sequence: UInt64) -> Receipt?
  func transact(_ command: Command, now: Date) -> Receipt
  func finishPreview() -> FinishPreview
  func finish(exit: WorkoutExit, confirmed: Bool, command: Command, now: Date) -> Receipt
  func watchSaved(session: UUID, workout: UUID, average: Double?)
  func healthRecordOwner(for session: UUID) -> HealthRecordOwner
  func updateVitals(session: UUID, bpm: Double?, kcal: Double?)
}
/// Routes decoded wrist messages through an injected phone store and generates the reply packets.
public struct PhoneBridge {
  public let port: any PhoneTrainingPort
  /// Connect to the authoritative store or its dedicated test substitute.
  public init(port: any PhoneTrainingPort) { self.port = port }
  /// Scope director output to the current workout and select the coach from the authoritative phone snapshot.
  public func moments(_ source: [Moment]) -> WireMessage? {
    guard !source.isEmpty else { return nil }
    let state = port.snapshot
    let scoped = source.map { original in
      var m = Moment(
        id: original.id, kind: original.kind, coach: state.coach, tier: state.tier,
        timestamp: original.timestamp, value: original.value)
      m.sessionID = state.session
      return m
    }
    return .moments(scoped)
  }
  /// Apply one incoming envelope and return the responses to encode and send.
  public func receive(_ message: WireMessage, now: Date) -> [WireMessage] {
    switch message {
    case .command(let command):
      return [.receipt(apply(command, now: now)), .snapshot(port.snapshot)]
    case .commands(let ordered):
      let decisions = ordered.map { apply($0, now: now) }
      return [.settled(decisions, port.snapshot)]
    case .idleHeartbeat(let sent, let session, let revision, let planUpdated):
      var result = receive(.heartbeat(sent: sent, session: session, revision: revision), now: now)
      if planUpdated != port.today.updated { result.append(.widget(port.today)) }
      return result
    case .heartbeat(let sent, let session, let revision):
      var response: [WireMessage] = [.clock(sent: sent, phone: now)]
      if session != port.snapshot.session || revision != port.snapshot.revision {
        response.append(.snapshot(port.snapshot))
      }
      return response
    case .pulse(let sent): return [.clock(sent: sent, phone: now), .snapshot(port.snapshot)]
    case .requestSnapshot: return [.snapshot(port.snapshot), .widget(port.today)]
    case .saved(let session, let workout, let average):
      port.watchSaved(session: session, workout: workout, average: average)
      return [.savedAck(session: session, workout: workout)]
    case .vitals(let session, let bpm, let kcal):
      port.updateVitals(session: session, bpm: bpm, kcal: kcal)
      return []
    default: return []
    }
  }
  private func apply(_ command: Command, now: Date) -> Receipt {
    if let receipt = port.receipt(device: command.device, sequence: command.sequence) {
      return receipt
    }
    if case .finish(let exit, let confirmed) = command.action {
      return port.finish(exit: exit, confirmed: confirmed, command: command, now: now)
    }
    return port.transact(command, now: now)
  }
}

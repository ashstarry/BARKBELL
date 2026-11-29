// SPDX-License-Identifier: AGPL-3.0-only
import AppIntents
import Foundation
import HealthKit
import WatchLink

/// Measures the live workout APIs, including failure callbacks on the paired simulators.
@MainActor final class WristWorkout: NSObject, HKWorkoutSessionDelegate, LinkTransport {
  let store = HKHealthStore()
  private var session: HKWorkoutSession?
  var inbound: ((Data) -> Void)?
  var onSaved: ((UUID, UUID, Double?) -> Void)?
  var onVitals: ((Double?, Double?) -> Void)?
  private var external: UUID?
  private var lastVitals = Date.distantPast
  func send(_ data: Data) async throws {
    guard let session else { throw Rejection.unavailable }
    try await session.sendToRemoteWorkoutSession(data: data)
  }
  #if WATCH_LAB
    private var sent: Date?
    private var rtts = [TimeInterval]()
  #endif
  private let heart = HKQuantityType(.heartRate)
  private let energy = HKQuantityType(.activeEnergyBurned)
  #if os(watchOS)
    private var builder: HKLiveWorkoutBuilder?
  #endif

  #if WATCH_LAB
    func inspect(externalID: String) async {
      let predicate = HKQuery.predicateForObjects(
        withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [externalID])
      do {
        let matches = try await HKSampleQueryDescriptor(
          predicates: [.workout(predicate)], sortDescriptors: []
        ).result(for: store)
        guard let workout = matches.first else {
          Instrument.note("audit external=\(externalID) count=0")
          return
        }
        let samples = try await HKSampleQueryDescriptor(
          predicates: [
            .quantitySample(type: heart, predicate: HKQuery.predicateForObjects(from: workout))
          ], sortDescriptors: []
        ).result(for: store)
        Instrument.note(
          "audit external=\(externalID) count=\(matches.count) heartSamples=\(samples.count) workout=\(workout.uuid)"
        )
        #if DEBUG
          let evidence = HealthEvidence(
            externalID: externalID, workout: workout.uuid, count: matches.count,
            samples: samples.count)
          try JournalFile<HealthEvidence>("audit-" + externalID + ".json").save(evidence)
        #endif
      } catch { Instrument.note("audit failed \(error)") }
    }
  #endif
  func authorize() async {
    Instrument.note(
      "HK requesting; workout sharing=\(store.authorizationStatus(for: .workoutType()).rawValue)")
    do {
      try await store.requestAuthorization(
        toShare: [HKObjectType.workoutType(), energy], read: [heart, energy, .workoutType()])
      Instrument.note(
        "HK auth returned; workout sharing=\(store.authorizationStatus(for: .workoutType()).rawValue)"
      )
    } catch { Instrument.note("HK auth error \(error)") }
  }

  #if os(iOS)
    func listen() {
      store.workoutSessionMirroringStartHandler = { [weak self] session in
        Task { @MainActor in
          self?.session = session
          session.delegate = self
          Instrument.note("HK mirrored session received")
        }
      }
    }
  #else
    private(set) var recovering = false
    @discardableResult func recover() async -> UUID? {
      if session != nil { return external }
      guard !recovering else { return nil }
      recovering = true
      defer { recovering = false }
      do {
        guard let active = try await store.recoverActiveWorkoutSession() else {
          Instrument.note("HK recovery empty")
          return nil
        }
        session = active
        active.delegate = self
        builder = active.associatedWorkoutBuilder()
        builder?.delegate = self
        external = (builder?.metadata[HKMetadataKeyExternalUUID] as? String).flatMap(
          UUID.init(uuidString:))
        Instrument.note(
          "HK recovered \(active.state.rawValue) external=\(String(describing:external))")
        return external
      } catch {
        Instrument.note("HK recovery error \(error)")
        return nil
      }
    }

    func begin(_ config: HKWorkoutConfiguration, externalID: UUID? = nil) async {
      guard session == nil else { return }
      do {
        let live = try HKWorkoutSession(healthStore: store, configuration: config)
        session = live
        live.delegate = self
        let collection = live.associatedWorkoutBuilder()
        builder = collection
        collection.delegate = self
        collection.dataSource = HKLiveWorkoutDataSource(
          healthStore: store, workoutConfiguration: config)
        let now = Date()
        live.startActivity(with: now)
        try await collection.beginCollection(at: now)
        external = externalID ?? UUID()
        let id = external!.uuidString
        try await collection.addMetadata([HKMetadataKeyExternalUUID: id])
        Instrument.note("HK collected external=\(id)")
        try await live.startMirroringToCompanionDevice()
        Instrument.note("HK started mirroring")
        #if WATCH_LAB
          rtts = []
          if externalID == nil {
            for attempt in 1...8 {
              do {
                try await sendPing(0)
                break
              } catch {
                Instrument.note("mirror ping attempt=\(attempt) error=\(error)")
                if attempt == 8 { throw error }
                try await Task.sleep(for: .seconds(1))
              }
            }
          }
        #endif
      } catch {
        Instrument.note("HK start error \(error)")
        if store.authorizationStatus(for: .workoutType()) != .sharingAuthorized {
          builder?.discardWorkout()
          session?.end()
          session = nil
          builder = nil
        }
      }
    }

    #if WATCH_LAB
      private func sendPing(_ n: Int) async throws {
        sent = Date()
        try await session?.sendToRemoteWorkoutSession(data: Data(String(n).utf8))
      }
    #endif
    /// End the session without leaving a workout in Health.
    func discard() async {
      guard let session, let builder else { return }
      session.end()
      builder.discardWorkout()
      Instrument.note("HK discarded")
      self.session = nil
      self.builder = nil
    }
    func finish() async {
      guard let session, let builder else { return }
      session.end()
      do {
        try await builder.endCollection(at: Date())
        if let workout = try await builder.finishWorkout() {
          if let id = workout.metadata?[HKMetadataKeyExternalUUID] as? String,
            let sessionID = UUID(uuidString: id)
          {
            onSaved?(
              sessionID, workout.uuid,
              workout.statistics(for: heart)?.averageQuantity()?.doubleValue(
                for: HKUnit.count().unitDivided(by: .minute())))
          }
          Instrument.note(
            "HK saved uuid=\(workout.uuid) external=\(String(describing: workout.metadata?[HKMetadataKeyExternalUUID]))"
          )
        }
      } catch { Instrument.note("HK finish error \(error)") }
      self.session = nil
      self.builder = nil
    }
  #endif

  nonisolated func workoutSession(
    _ session: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
    from fromState: HKWorkoutSessionState, date: Date
  ) {
    Instrument.note("HK transition \(fromState.rawValue)->\(toState.rawValue)")
  }
  nonisolated func workoutSession(_ session: HKWorkoutSession, didFailWithError error: Error) {
    Instrument.note("HK session failed \(error)")
  }
  nonisolated func workoutSession(
    _ session: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]
  ) {
    Task { @MainActor in
      for packet in data {
        if packet.first == 1 || packet.first == 2 {
          inbound?(packet)
          continue
        }
        #if WATCH_LAB
          do {
            #if os(iOS)
              try await session.sendToRemoteWorkoutSession(data: packet)
            #else
              guard let sent, String(decoding: packet, as: UTF8.self) == String(rtts.count) else {
                continue
              }
              rtts.append(Date().timeIntervalSince(sent) * 1000)
              if rtts.count < 200 {
                try await sendPing(rtts.count)
              } else {
                let times = rtts.sorted()
                Instrument.note(
                  "HK 200 RTT ms median=\(times[99]) p95=\(times[189]) max=\(times[199])")
              }
            #endif
          } catch { Instrument.note("HK send error \(error)") }
        #endif
      }
    }
  }
}
#if os(watchOS)
  extension WristWorkout: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
    nonisolated func workoutBuilder(
      _ builder: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>
    ) {
      let bpm = HKUnit.count().unitDivided(by: .minute())
      // A reading older than half a minute (watch off the wrist, sensor lost) is no reading.
      let pulse = builder.statistics(for: HKQuantityType(.heartRate))
      let fresh = (pulse?.mostRecentQuantityDateInterval()?.end).map { $0.timeIntervalSinceNow > -30 } ?? false
      let heart = fresh ? pulse?.mostRecentQuantity()?.doubleValue(for: bpm) : nil
      let kcal = builder.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?
        .doubleValue(for: .kilocalorie())
      Task { @MainActor in
        let now = Date()
        if now.timeIntervalSince(lastVitals) >= 1 {
          lastVitals = now
          onVitals?(heart, kcal)
        }
      }
      #if WATCH_LAB
        for case let type as HKQuantityType in types {
          let count = builder.statistics(for: type)?.mostRecentQuantity() != nil
          Instrument.note("HK sample type=\(type.identifier) recent=\(count)")
        }
      #endif
    }
  }
#endif

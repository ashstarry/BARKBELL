// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import HealthKit

enum HealthAccess {
    static let shared: Set<HKSampleType> = [HKWorkoutType.workoutType(),HKQuantityType(.distanceWalkingRunning),HKQuantityType(.distanceCycling)]
    /// b29: body mass, height and body fat join the read set (the weight sheet, BMI). Read only; kept on this device.
    static let bodyRead: Set<HKObjectType> = [HKQuantityType(.bodyMass),HKQuantityType(.height),HKQuantityType(.bodyFatPercentage)]
    /// What the connection has always read (the sleep check, the watch's heart rate): "connected" is judged on these.
    static let coreRead: Set<HKObjectType> = [HKCategoryType(.sleepAnalysis),HKQuantityType(.heartRate)]
    static let read: Set<HKObjectType> = coreRead.union(bodyRead)

    /// Request both optional integrations in one user-initiated sheet. Asking never switches either feature on:
    /// the sleep check (`sleepCheckEnabled`) and saving workouts (`healthWriteEnabled`) each have their own switch.
    /// (`defaults` stays in the signature for the existing callers.)
    static func request(defaults: UserDefaults = .standard) async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw CocoaError(.featureUnsupported) }
        try await HKHealthStore().requestAuthorization(toShare:shared,read:read)
    }

    /// What Settings can truthfully say about the connection. HealthKit never reveals read access, only whether
    /// the sheet has been shown and whether saving workouts is allowed.
    enum Status: Equatable { case unavailable, notAsked, connected, savingBlocked }

    static func status() async -> Status {
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
        let store = HKHealthStore()
        // b29: the body types are asked where they are used (the weight sheet, `HealthBodyReader.askIfNeeded`), so a
        // gym connected before them still reads as connected (no second "connect" offer).
        let asked = (try? await store.statusForAuthorizationRequest(toShare:shared,read:coreRead)) == .unnecessary
        guard asked else { return .notAsked }
        return store.authorizationStatus(for:HKWorkoutType.workoutType()) == .sharingAuthorized ? .connected : .savingBlocked
    }

    static func fromWatch(_ sample: HKSample) -> Bool {
        sample.sourceRevision.productType?.hasPrefix("Watch") == true ||
        (sample.device?.manufacturer == "Apple Inc." && sample.device?.model?.lowercased().contains("watch") == true)
    }
}

@MainActor struct AppleWorkoutStore: WorkoutHealthStore {
    let health = HKHealthStore()
    func contains(sampleID: UUID) async throws -> Bool {
        let predicate = HKQuery.predicateForObject(with:sampleID)
        let samples = try await HKSampleQueryDescriptor(predicates:[.workout(predicate)],sortDescriptors:[],limit:1).result(for:health)
        return !samples.isEmpty
    }
    func savedWorkout(externalID: UUID) async throws -> UUID? {
        let predicate = HKQuery.predicateForObjects(withMetadataKey:HKMetadataKeyExternalUUID,allowedValues:[externalID.uuidString])
        let rows = try await HKSampleQueryDescriptor(predicates:[.workout(predicate)],sortDescriptors:[],limit:1).result(for:health)
        return rows.first?.uuid
    }
    func save(_ plan: WorkoutWritePlan, externalID: UUID) async throws -> UUID {
        let activities: [String:HKWorkoutActivityType] = ["traditionalStrengthTraining":.traditionalStrengthTraining,"running":.running,"walking":.walking,"hiking":.hiking,"cycling":.cycling,"rowing":.rowing,"crossCountrySkiing":.crossCountrySkiing,"swimming":.swimming,"elliptical":.elliptical,"stairClimbing":.stairClimbing,"jumpRope":.jumpRope,"highIntensityIntervalTraining":.highIntensityIntervalTraining]
        let config = HKWorkoutConfiguration()
        config.activityType = activities[plan.activity] ?? .other
        config.locationType = plan.indoor ? .indoor : .outdoor
        let builder = HKWorkoutBuilder(healthStore:health,configuration:config,device:nil)
        do {
            try await builder.beginCollection(at:plan.start)
            try await builder.addMetadata([HKMetadataKeyExternalUUID:externalID.uuidString,HKMetadataKeyIndoorWorkout:plan.indoor])
            if let meters = plan.distanceMeters, let type = plan.distanceType {
                let quantity = HKQuantity(unit:.meter(),doubleValue:meters)
                let sample = HKQuantitySample(type:HKQuantityType(type == "distanceCycling" ? .distanceCycling : .distanceWalkingRunning),
                                              quantity:quantity,start:plan.start,end:plan.end)
                try await builder.addSamples([sample])
            }
            // TASK-027: paused time is not part of the workout's length.
            if !plan.pauses.isEmpty {
                let events = plan.pauses.flatMap { span in
                    [HKWorkoutEvent(type:.pause,dateInterval:DateInterval(start:span.start,duration:0),metadata:nil),
                     HKWorkoutEvent(type:.resume,dateInterval:DateInterval(start:span.end,duration:0),metadata:nil)]
                }
                try await builder.addWorkoutEvents(events)
            }
            try await builder.endCollection(at:plan.end)
            guard let result = try await builder.finishWorkout() else { throw CocoaError(.fileWriteUnknown) }
            return result.uuid
        } catch { builder.discardWorkout(); throw error }
    }
    func canDeleteWorkouts() -> Bool {
        HKHealthStore.isHealthDataAvailable() && health.authorizationStatus(for:HKWorkoutType.workoutType()) == .sharingAuthorized
    }
    func deleteWorkout(sampleID: UUID) async throws -> Bool {
        let predicate = HKQuery.predicateForObject(with:sampleID)
        let rows = try await HKSampleQueryDescriptor(predicates:[.workout(predicate)],sortDescriptors:[],limit:1).result(for:health)
        guard let workout = rows.first else { return false }
        // Only this app's own sample (Health refuses others anyway); the distance saved with it goes too.
        for type in [HKQuantityType(.distanceWalkingRunning),HKQuantityType(.distanceCycling)] {
            _ = try? await health.deleteObjects(of:type,predicate:HKQuery.predicateForObjects(from:workout))
        }
        try await health.delete(workout)
        return true
    }
    func isFromWatch(sampleID: UUID) async throws -> Bool? {
        let predicate = HKQuery.predicateForObject(with:sampleID)
        let rows = try await HKSampleQueryDescriptor(predicates:[.workout(predicate)],sortDescriptors:[],limit:1).result(for:health)
        return rows.first.map(HealthAccess.fromWatch)
    }
    func heartRates(from: Date,to: Date) async throws -> [Double] {
        let pred = HKQuery.predicateForSamples(withStart:from,end:to,options:[.strictStartDate,.strictEndDate])
        let rows = try await HKSampleQueryDescriptor(predicates:[.quantitySample(type:HKQuantityType(.heartRate),predicate:pred)],sortDescriptors:[]).result(for:health)
        return rows.filter(HealthAccess.fromWatch).map { $0.quantity.doubleValue(for:HKUnit.count().unitDivided(by:.minute())) }
    }
}

/// b29 (`docs/02` §5.57): body mass, height and body fat from Apple Health, for the weight sheet and the BMI. What it
/// reads is stored in the body store only (`TrainingStore.storeHealthReadings`), never in iCloud.
enum HealthBodyReader {
    /// The weights and body-fat readings of the last year are read; height: the latest reading.
    static let window: TimeInterval = 365 * 86_400

    /// Whether this device may raise Health's sheet for the body types now without surprising anyone: Health exists and
    /// the user has already answered Health's sheet once (the workouts permission is decided). A user who never
    /// connected Health is asked by Settings (`HealthAccess.request` covers the body types too).
    static func mayAsk() -> Bool {
        guard HKHealthStore.isHealthDataAvailable(), !LockedVoice.inert else { return false }
        return HKHealthStore().authorizationStatus(for: HKWorkoutType.workoutType()) != .notDetermined
    }

    /// Raises Health's sheet for the body types only if they were never asked; silent otherwise.
    static func askIfNeeded() async {
        guard mayAsk() else { return }
        let store = HKHealthStore()
        guard (try? await store.statusForAuthorizationRequest(toShare: [], read: HealthAccess.bodyRead)) == .shouldRequest else { return }
        try? await store.requestAuthorization(toShare: [], read: HealthAccess.bodyRead)
    }

    /// One read of all three types. A type whose query fails is nil (the stored rows stay as they are); a type Health
    /// has nothing for (or that the user did not allow) comes back empty.
    static func read(now: Date) async -> BodyHealthRead? {
        guard HKHealthStore.isHealthDataAvailable(), !LockedVoice.inert else { return nil }
        let health = HKHealthStore()
        let since = now.addingTimeInterval(-window)
        func samples(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, from: Date?, limit: Int, scale: Double = 1) async -> [BodyReading]? {
            let predicate = from.map { HKQuery.predicateForSamples(withStart: $0, end: nil) }
            let descriptor = HKSampleQueryDescriptor(
                predicates: [.quantitySample(type: HKQuantityType(id), predicate: predicate)],
                sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: limit)
            guard let rows = try? await descriptor.result(for: health) else { return nil }
            return rows.map { BodyReading(id: $0.uuid, at: $0.startDate, value: $0.quantity.doubleValue(for: unit) * scale) }
        }
        let weights = await samples(.bodyMass, .gramUnit(with: .kilo), from: since, limit: 2000)
        let heights = await samples(.height, .meterUnit(with: .centi), from: nil, limit: 1)
        let fat = await samples(.bodyFatPercentage, .percent(), from: since, limit: 2000, scale: 100)
        return BodyHealthRead(weights: weights, heights: heights, bodyFat: fat, since: since)
    }
}

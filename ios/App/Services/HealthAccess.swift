// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import HealthKit

enum HealthAccess {
    static let shared: Set<HKSampleType> = [HKWorkoutType.workoutType(),HKQuantityType(.distanceWalkingRunning),HKQuantityType(.distanceCycling)]
    static let read: Set<HKObjectType> = [HKCategoryType(.sleepAnalysis),HKQuantityType(.heartRate)]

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
        let asked = (try? await store.statusForAuthorizationRequest(toShare:shared,read:read)) == .unnecessary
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

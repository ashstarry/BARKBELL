// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// TASK-018: the launch flow, the status line, the delete and the device-only list against a fake remote
/// (`CloudRemoteSimulator`) — no iCloud account exists on the test simulators.
@MainActor final class CloudSyncTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() async throws {
        suite = "cloud.tests." + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
        LiveWorkoutClaims.defaults = defaults
    }

    override func tearDown() async throws {
        LiveWorkoutClaims.enforced = false
        LiveWorkoutClaims.defaults = .standard
        CloudSync.install(nil)
        UserDefaults().removePersistentDomain(forName: suite)
    }

    /// A sleep the test ends by hand (the 8-second search limit), recording what was asked for.
    final class Gate: @unchecked Sendable {
        var asked: [Duration] = []
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func sleep(_ duration: Duration) async {
            asked.append(duration)
            await withCheckedContinuation { waiting.append($0) }
        }
        func open() { let all = waiting; waiting = []; for c in all { c.resume() } }
    }

    final class Eraser: CloudGymErasing {
        var succeeds: Bool
        var calls = 0
        init(succeeds: Bool) { self.succeeds = succeeds }
        func erase() async -> Bool { calls += 1; return succeeds }
    }

    private func cloudSync(account: CloudSync.Account = .available, gate: Gate? = nil, eraser: Eraser = Eraser(succeeds: true))
        -> CloudSync
    {
        let gate = gate ?? Gate()
        let service = CloudSync(mode: .cloud("iCloud.app.barkbell.tests"), defaults: defaults, probe: FixedAccount(account),
                                eraser: eraser, sleep: { await gate.sleep($0) })
        CloudSync.install(service)
        return service
    }

    /// The other phone's gym (trained twice, starter opened), pushed to the fake remote.
    private func remoteGym(_ cloud: CloudRemoteSimulator, coach: String = "rocco") throws -> RulesGym {
        let gym = try RulesGym(days: [1, 3, 5], pactDay: 2, setUp: false)
        var setup = try gym.store.existingSetup()
        setup.pactSigned = true; setup.bodyweightKg = 80; setup.trainingDays = [1, 3, 5]; setup.cardioPreference = "none"
        setup.coachID = coach
        gym.store.chooseVenue("home", in: &setup)
        try gym.store.completeSetup(setup)
        for pack in try gym.cards.grantStarterGift() { _ = try gym.cards.open(packID: pack.id) }
        try gym.train(on: 2)
        try cloud.push(cloud.device(gym.db))
        return gym
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }

    // MARK: -

    func testLocalBuildHasNoCloudAndBehavesAsToday() async throws {
        // The test host is never a cloud build, whichever variant was built.
        XCTAssertEqual(CloudConfiguration.mode(), .local)
        let service = CloudSync(mode: .local, defaults: defaults)
        XCTAssertNil(service.storeContainerIdentifier, "the store opens without CloudKit")
        XCTAssertFalse(service.isCloudBuild)
        let container = try BarkbellStore.makeContainer(inMemory: true)
        // A store with two profiles stays as it is: nothing merges in the local build.
        let context = ModelContext(container)
        context.insert(UserProfile()); context.insert(UserProfile())
        try context.save()
        var ran = false
        service.whenReady { ran = true }
        service.start(container: container)
        XCTAssertTrue(ready(service) && ran, "the stores open at once, as before")
        XCTAssertEqual(service.lookup, .notNeeded)
        XCTAssertEqual(service.status, .localOnly)
        XCTAssertEqual(service.status.valueKey, "settings.data.where.value")
        XCTAssertEqual(service.status.noteKey, "settings.data.where.note")
        XCTAssertFalse(LiveWorkoutClaims.enforced, "every running workout is this device's")
        service.importFinished(succeeded: true)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<UserProfile>()), 2)
        XCTAssertNil(service.news)
        // The variant switch: an empty container setting is the local build (Info.plist key empty or absent).
        if CloudConfiguration.containerIdentifier == nil {
            XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: CloudConfiguration.infoKey) as? String ?? "", "")
        }
    }

    private func ready(_ service: CloudSync) -> Bool { service.ready }

    func testWelcomeBackSkipsOnboardingWhenGymArrives() async throws {
        let cloud = CloudRemoteSimulator()
        let other = try remoteGym(cloud, coach: "vera")
        let phone = try BarkbellStore.makeContainer(inMemory: true)
        defaults.set(true, forKey: "training.starterPending")
        let gate = Gate()
        let service = cloudSync(gate: gate)
        var opened = false
        service.whenReady { opened = true }
        service.start(container: phone)
        await settle()
        XCTAssertEqual(service.lookup, .looking, "no gym here, an account: look for it")
        XCTAssertFalse(service.ready, "the shell keeps the splash up")
        XCTAssertFalse(opened)
        XCTAssertEqual(gate.asked, [.seconds(8)], "at most eight seconds")
        XCTAssertEqual(service.status, .syncing)
        // The first import brings the gym (2 s in).
        try cloud.pull(cloud.device(phone))
        service.handle(MirroringEvent(kind: .importing, finished: true, succeeded: true))
        XCTAssertEqual(service.lookup, .found)
        XCTAssertTrue(service.ready)
        XCTAssertTrue(opened)
        XCTAssertEqual(service.news?.kind, .welcomeBack)
        XCTAssertEqual(service.news?.coachID, "vera")
        XCTAssertEqual(service.news?.lineKey, "cloud.welcome.vera")
        XCTAssertEqual(defaults.bool(forKey: "training.starterPending"), false, "no second starter gift")
        // Onboarding is skipped because the gym (profile) is there: the shell shows the Train tab.
        let profile = try XCTUnwrap(ModelContext(phone).fetch(FetchDescriptor<UserProfile>()).first)
        XCTAssertEqual(profile.id, try ModelContext(other.db).fetch(FetchDescriptor<UserProfile>()).first?.id)
        let cards = try CardStore(container: phone, seed: 1, now: { other.clock.date })
        let training = try TrainingStore(container: phone, cards: cards, now: { other.clock.date })
        service.attach(cards: cards, training: training)
        XCTAssertFalse(training.week.isEmpty)
        XCTAssertEqual(totalCopies(cards), totalCopies(other.cards))
        gate.open()
        await settle()
        XCTAssertEqual(service.lookup, .found, "the late timer changes nothing")
        XCTAssertEqual(service.status, .upToDate)
    }

    func testOnboardingProceedsAfterEightSecondsThenMergesLateGym() async throws {
        // (1) Nothing arrives within eight seconds: onboarding; the gym arrives while onboarding is still up.
        do {
            let cloud = CloudRemoteSimulator()
            _ = try remoteGym(cloud, coach: "mack")
            let phone = try BarkbellStore.makeContainer(inMemory: true)
            let gate = Gate()
            let service = cloudSync(gate: gate)
            service.start(container: phone)
            await settle()
            XCTAssertEqual(gate.asked, [.seconds(8)])
            gate.open()
            await settle()
            XCTAssertEqual(service.lookup, .notFound)
            XCTAssertTrue(service.ready, "onboarding as today")
            XCTAssertNil(service.news)
            try cloud.pull(cloud.device(phone))
            service.handle(MirroringEvent(kind: .importing, finished: true, succeeded: true))
            XCTAssertEqual(service.news?.kind, .arrivedLate, "it simply takes over, with one coach line")
            XCTAssertEqual(service.news?.lineKey, "cloud.arrived.mack")
            XCTAssertEqual(try ModelContext(phone).fetchCount(FetchDescriptor<UserProfile>()), 1)
        }
        // (2) The user finished onboarding on the new phone before the old gym arrived: merged, never a question.
        do {
            let cloud = CloudRemoteSimulator()
            let old = try remoteGym(cloud, coach: "roxie")
            let gate = Gate()
            let service = cloudSync(gate: gate)
            let phone = try BarkbellStore.makeContainer(inMemory: true)
            service.start(container: phone)
            await settle()
            gate.open()
            await settle()
            XCTAssertEqual(service.lookup, .notFound)
            let fresh = try RulesGym(days: [2, 4], pactDay: 9, db: phone, setUp: false)
            var setup = try fresh.store.existingSetup()
            setup.pactSigned = true; setup.trainingDays = [2, 4]; setup.coachID = "vera"; setup.cardioPreference = "none"
            fresh.store.chooseVenue("home", in: &setup)
            try fresh.store.completeSetup(setup)
            service.attach(cards: fresh.cards, training: fresh.store)
            try cloud.pull(cloud.device(phone))
            service.handle(MirroringEvent(kind: .importing, finished: true, succeeded: true))
            XCTAssertEqual(service.news?.kind, .merged)
            let profiles = try ModelContext(phone).fetch(FetchDescriptor<UserProfile>())
            XCTAssertEqual(profiles.map(\.id), try ModelContext(old.db).fetch(FetchDescriptor<UserProfile>()).map(\.id),
                           "the gym with workouts")
            XCTAssertEqual(profiles.first?.coachID, "vera", "the newer settings")
            XCTAssertEqual(try ModelContext(phone).fetchCount(FetchDescriptor<WorkoutSession>()), 1)
            XCTAssertEqual(fresh.store.week.first.map { _ in true }, true, "the stores were refreshed on the merged gym")
            XCTAssertEqual(service.news?.lineKey, "cloud.arrived.vera")
        }
    }

    func testDeleteRemovesCloudGymOrRetries() async throws {
        let container = try BarkbellStore.makeContainer(inMemory: true)
        func wipe(_ service: CloudSync) async throws {
            _ = try DemoSeed.populate(in: container, endingAt: .now)
            final class Centre: WipeNotificationCentre {
                func removeAllPendingNotificationRequests() {}
                func removeAllDeliveredNotifications() {}
            }
            let wipeSuite = "cloud.wipe." + UUID().uuidString
            try await DataWipe(container: container, defaults: UserDefaults(suiteName: wipeSuite)!, defaultsDomain: wipeSuite,
                               folders: [], notifications: Centre(), endLiveActivities: {}, resetIcon: {},
                               eraseCloud: { await service.eraseCloudGym() }).run()
            XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<UserProfile>()), 0, "the local wipe always happens")
        }
        // Reachable: the gym goes from iCloud too, nothing is left to retry.
        let reachable = Eraser(succeeds: true)
        let first = cloudSync(eraser: reachable)
        _ = try DemoSeed.populate(in: container, endingAt: .now)
        first.start(container: container)
        try await wipe(first)
        XCTAssertEqual(reachable.calls, 1)
        XCTAssertFalse(defaults.bool(forKey: CloudSync.pendingEraseKey))
        XCTAssertEqual(CloudSync(mode: .cloud("x"), defaults: defaults).storeContainerIdentifier, "x")
        // Unreachable: local wipe done, the cloud delete waits.
        let offline = Eraser(succeeds: false)
        let second = cloudSync(eraser: offline)
        try await wipe(second)
        XCTAssertEqual(offline.calls, 1)
        XCTAssertTrue(defaults.bool(forKey: CloudSync.pendingEraseKey))
        // Next launch: the store opens without CloudKit (so nothing is imported), the delete is retried first.
        let retry = Eraser(succeeds: true)
        let next = cloudSync(eraser: retry)
        XCTAssertTrue(next.eraseWaiting)
        XCTAssertNil(next.storeContainerIdentifier, "nothing imported before the old gym is gone")
        let reopened = try BarkbellStore.makeContainer(inMemory: true, cloudContainerIdentifier: next.storeContainerIdentifier)
        next.start(container: reopened)
        XCTAssertTrue(next.ready, "onboarding, without waiting for iCloud")
        XCTAssertEqual(next.lookup, .notNeeded)
        for _ in 0..<50 where defaults.bool(forKey: CloudSync.pendingEraseKey) { await Task.yield() }
        XCTAssertEqual(retry.calls, 1)
        XCTAssertFalse(defaults.bool(forKey: CloudSync.pendingEraseKey), "deleted now; sync from the next launch")
        // While it waited, an import (none can happen without CloudKit) would not have been merged either.
        let twice = ModelContext(reopened)
        twice.insert(UserProfile()); twice.insert(UserProfile()); try twice.save()
        next.importFinished(succeeded: true)
        XCTAssertEqual(try ModelContext(reopened).fetchCount(FetchDescriptor<UserProfile>()), 2)
    }

    func testDeviceOnlyStateIsNotInTheSyncedStores() throws {
        let cloud = CloudRemoteSimulator()
        let here = try BarkbellStore.makeContainer(inMemory: true)
        let context = ModelContext(here)
        let profile = UserProfile(); context.insert(profile)
        let sleep = HealthObservation(); sleep.kind = "sleepAsleep"; sleep.value = 7; context.insert(sleep)
        let sex = BodyCalibration(); sex.sex = "female"; context.insert(sex)
        let coach = CoachHistory(); coach.payload = Data([1]); context.insert(coach)
        let weight = BodyweightEntry(); weight.kg = 81.5; context.insert(weight)
        try context.save()
        try cloud.push(cloud.device(here))
        let newPhone = try BarkbellStore.makeContainer(inMemory: true)
        try cloud.pull(cloud.device(newPhone))
        let there = ModelContext(newPhone)
        XCTAssertEqual(try there.fetchCount(FetchDescriptor<UserProfile>()), 1)
        XCTAssertEqual(try there.fetchCount(FetchDescriptor<BodyweightEntry>()), 0, "body weight stays on the device (FIXLIST-002)")
        XCTAssertEqual(try ModelContext(here).fetch(FetchDescriptor<BodyweightEntry>()).map(\.kg), [81.5])
        XCTAssertEqual(try there.fetchCount(FetchDescriptor<HealthObservation>()), 0, "sleep stays on the device")
        XCTAssertEqual(try there.fetchCount(FetchDescriptor<BodyCalibration>()), 0)
        XCTAssertEqual(try there.fetchCount(FetchDescriptor<CoachHistory>()), 0, "the coach's memory is per device")
        // The single list in code and the store agree.
        let synced = Set(BarkbellStore.syncedModels.map { String(describing: $0) })
        XCTAssertTrue(synced.isDisjoint(with: DeviceOnlyState.deviceStoreModelNames))
        XCTAssertTrue(DeviceOnlyState.folders.contains(BackupExclusions.voicePacks.lastPathComponent))
        for folder in ["DeviceCoach", "DeviceSleep", "TrainingSetupDraft"] {
            XCTAssertTrue(DeviceOnlyState.folders.contains(folder), folder)
        }
        XCTAssertTrue(DeviceOnlyState.all.contains { item in
            if case .defaults(let keys) = item.storage { return keys.contains(LiveWorkoutClaims.key) }
            return false
        })
        // Downloaded voice packs and caches are kept out of the device backup.
        BackupExclusions.apply()
        let voices = try BackupExclusions.voicePacks.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(voices.isExcludedFromBackup, true)
    }

    func testStatusLineStates() async throws {
        let container = try BarkbellStore.makeContainer(inMemory: true)
        let context = ModelContext(container)
        context.insert(UserProfile()); try context.save()
        XCTAssertEqual(CloudSync(mode: .local, defaults: defaults).status, .localOnly)
        for (account, expected) in [(CloudSync.Account.signedOut, CloudSync.Status.signedOut), (.appOff, .appOff),
                                    (.unavailable, .syncing)] {
            let service = cloudSync(account: account)
            service.start(container: container)
            for _ in 0..<20 where service.account == .unknown { await Task.yield() }
            XCTAssertEqual(service.status, expected, "\(account)")
        }
        let service = cloudSync(account: .available)
        service.start(container: container)
        for _ in 0..<20 where service.account == .unknown { await Task.yield() }
        XCTAssertEqual(service.status, .syncing, "nothing heard from iCloud yet")
        service.handle(MirroringEvent(kind: .importing, finished: false, succeeded: false))
        XCTAssertEqual(service.status, .syncing)
        service.handle(MirroringEvent(kind: .importing, finished: true, succeeded: true))
        XCTAssertEqual(service.status, .upToDate)
        service.handle(MirroringEvent(kind: .exporting, finished: false, succeeded: false))
        XCTAssertEqual(service.status, .syncing)
        service.handle(MirroringEvent(kind: .exporting, finished: true, succeeded: false))
        XCTAssertEqual(service.status, .syncing, "a failed export is retried: not up to date")
        service.handle(MirroringEvent(kind: .exporting, finished: true, succeeded: true))
        XCTAssertEqual(service.status, .upToDate)
        // Every line exists in both languages and says what the task says.
        let english = TrainingCopy(locale: Locale(identifier: "en-US")), spanish = TrainingCopy(locale: Locale(identifier: "es"))
        let lines: [CloudSync.Status: String] = [
            .upToDate: "iCloud: up to date", .syncing: "iCloud: syncing…",
            .appOff: "iCloud is off for BARKBELL — data stays on this iPhone.",
            .signedOut: "Not signed in to iCloud — data stays on this iPhone.",
        ]
        for (status, line) in lines {
            let key = status == .upToDate || status == .syncing ? status.valueKey : status.noteKey
            XCTAssertEqual(english.text(key), line)
            XCTAssertNotEqual(spanish.text(key), key)
            XCTAssertNotEqual(spanish.text(key), line)
        }
        XCTAssertEqual(english.text(CloudSync.Status.localOnly.valueKey), "On this iPhone")
        for key in ["cloud.looking", "cloud.welcome.sticker", "cloud.status.note", "legal.privacy.icloud", "settings.delete.icloud",
                    "settings.delete.row.note.icloud"] + ["mack", "roxie", "rocco", "vera"].flatMap { ["cloud.welcome.\($0)", "cloud.arrived.\($0)"] } {
            XCTAssertNotEqual(english.text(key), key, key)
            XCTAssertNotEqual(spanish.text(key), key, key)
            XCTAssertNotEqual(spanish.text(key), english.text(key), key)
        }
    }

    /// Every copy of every card in the binder.
    private func totalCopies(_ cards: CardStore) -> Int {
        cards.catalog.cards.reduce(0) { $0 + cards.collection.progress($1.id).copies }
    }
}

#if DEBUG
import CoreData
import Foundation
import SwiftData

extension BarkbellStore {
    /// Development builds only: creates every synced model's CloudKit record type in the container's development
    /// environment in one go (Apple's SwiftData + CloudKit guidance), so the whole schema can then be deployed to
    /// production in the CloudKit console. Saving ordinary records would only create the types that happen to be used.
    /// Uses a throwaway store; the user's own data is not touched.
    public static func initializeCloudKitSchema(containerIdentifier: String) throws {
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: syncedModels) else {
            throw CocoaError(.featureUnsupported)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cloudkit-schema-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let description = NSPersistentStoreDescription(url: folder.appendingPathComponent("Schema.store"))
        description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: containerIdentifier)
        description.shouldAddStoreAsynchronously = false
        let container = NSPersistentCloudKitContainer(name: "Schema", managedObjectModel: model)
        container.persistentStoreDescriptions = [description]
        var failure: Error?
        container.loadPersistentStores { _, error in failure = error }
        if let failure { throw failure }
        try container.initializeCloudKitSchema(options: [])
        for store in container.persistentStoreCoordinator.persistentStores {
            try? container.persistentStoreCoordinator.remove(store)
        }
    }
}
#endif

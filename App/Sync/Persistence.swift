import Foundation
import SwiftData

/// On-device SwiftData store. It's kept in the App Group when one is available and works without it.
/// Each device reads Schoology itself, so the iPhone and the Mac each stay current
/// without iCloud. That matters when sideloading with a free Apple ID.
enum Persistence {
    static let shared: ModelContainer = {
        let schema = Schema([Assignment.self])
        let group: ModelConfiguration.GroupContainer = OrbitSnapshot.hasAppGroup ? .identifier(OrbitSnapshot.appGroup) : .none
        do {
            let config = ModelConfiguration("Orbit", schema: schema, groupContainer: group, cloudKitDatabase: .none)
            return try ModelContainer(for: schema, configurations: config)
        } catch {
            print("Orbit: shared store unavailable (\(error)); using the app's own folder.")
            if let c = try? ModelContainer(for: schema, configurations: ModelConfiguration("Orbit", schema: schema, groupContainer: .none, cloudKitDatabase: .none)) {
                return c
            }
            return try! ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        }
    }()
}

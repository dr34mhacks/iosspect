// ContainerPaths.swift - Centralized container path resolution for iOS 15-18+
//
// iOS container paths vary across versions and jailbreak types:
//   - Standard: /var/mobile/Containers/Data/Application/<UUID>
//   - iOS 18+:  /private/var/mobile/Containers/Data/Application/<UUID>
//   - Roothide: May use redirected paths under /var/containers/Bundle/Application/.jbroot-*/
//
// This module probes multiple known locations and caches the results.

import Foundation

enum ContainerPaths {

    // MARK: - Data Container Paths

    /// All possible data container base paths, ordered by likelihood
    static let dataContainerCandidates: [String] = [
        "/var/mobile/Containers/Data/Application",
        "/private/var/mobile/Containers/Data/Application",
        // iOS 18+ may use paths without /mobile/
        "/var/containers/Data/Application",
        "/private/var/containers/Data/Application",
        // Shared app groups (some apps store data here)
        "/var/mobile/Containers/Shared/AppGroup",
        "/private/var/mobile/Containers/Shared/AppGroup",
        "/var/containers/Shared/AppGroup",
        "/private/var/containers/Shared/AppGroup"
    ]

    /// Returns the first existing data container base path
    static var dataContainerBase: String? {
        dataContainerCandidates.first { FileManager.default.fileExists(atPath: $0) }
    }

    /// Returns all existing data container base paths (for thorough scanning)
    static var allDataContainerBases: [String] {
        dataContainerCandidates.filter { FileManager.default.fileExists(atPath: $0) }
    }

    // MARK: - Bundle Container Paths

    /// All possible bundle container base paths
    static let bundleContainerCandidates: [String] = [
        "/var/containers/Bundle/Application",
        "/private/var/containers/Bundle/Application"
    ]

    /// Returns the first existing bundle container base path
    static var bundleContainerBase: String? {
        bundleContainerCandidates.first { FileManager.default.fileExists(atPath: $0) }
    }

    /// Returns all existing bundle container base paths
    static var allBundleContainerBases: [String] {
        bundleContainerCandidates.filter { FileManager.default.fileExists(atPath: $0) }
    }

    // MARK: - System App Paths

    /// Jailbreak prefix (/var/jb on rootless, empty on rootful)
    static var jbPrefix: String {
        FileManager.default.fileExists(atPath: "/var/jb") ? "/var/jb" : ""
    }

    /// All possible system app locations
    static var systemAppPaths: [String] {
        var paths = ["/Applications"]
        if !jbPrefix.isEmpty {
            paths.append(jbPrefix + "/Applications")
        }
        // Roothide may have apps in randomized jbroot
        if let roothidePath = findRoothideJbroot() {
            paths.append(roothidePath + "/Applications")
        }
        return paths
    }

    // MARK: - LaunchServices Map Paths

    /// All possible LaunchServices map locations
    static let launchServicesMapCandidates: [String] = [
        "/var/mobile/Library/MobileInstallation/LastLaunchServicesMap.plist",
        "/private/var/mobile/Library/MobileInstallation/LastLaunchServicesMap.plist",
        // iOS 18+ possible locations
        "/var/containers/Data/InternalDaemon/com.apple.mobileinstallationd/LastLaunchServicesMap.plist",
        "/private/var/containers/Data/InternalDaemon/com.apple.mobileinstallationd/LastLaunchServicesMap.plist",
        "/var/db/launchservices/com.apple.launchservices.db.plist",
        "/private/var/db/launchservices/com.apple.launchservices.db.plist"
    ]

    /// Returns the first existing LaunchServices map path
    static var launchServicesMapPath: String? {
        launchServicesMapCandidates.first { FileManager.default.fileExists(atPath: $0) }
    }

    // MARK: - Container Resolution

    /// Find data container for a bundle ID by checking all known locations
    static func findDataContainer(for bundleId: String) -> String? {
        let fm = FileManager.default

        for base in allDataContainerBases {
            guard let uuids = try? fm.contentsOfDirectory(atPath: base) else { continue }

            for uuid in uuids {
                let containerPath = base + "/" + uuid

                // Try the standard metadata plist - iOS has used different names over versions
                let metaPaths = [
                    containerPath + "/.com.apple.mobile_container_manager.metadata.plist",
                    containerPath + "/.com.apple.containermanagerd.metadata.plist",
                    // iOS 18+ possible alternatives
                    containerPath + "/.com.apple.containers.metadata.plist",
                    containerPath + "/.com.apple.MobileContainerManager.metadata.plist",
                    containerPath + "/.metadata.plist"
                ]

                for metaPath in metaPaths {
                    if let meta = NSDictionary(contentsOfFile: metaPath) as? [String: Any] {
                        // Check both old and new metadata key names
                        let identifier = (meta["MCMMetadataIdentifier"] as? String)
                                      ?? (meta["Identifier"] as? String)
                                      ?? (meta["CFBundleIdentifier"] as? String)
                        if identifier == bundleId {
                            return containerPath
                        }
                    }
                }
            }
        }

        return nil
    }

    /// Find bundle path for a bundle ID by checking all known locations
    static func findBundlePath(for bundleId: String) -> String? {
        let fm = FileManager.default

        // Check system apps first (faster, fewer entries)
        for sysBase in systemAppPaths {
            if let entries = try? fm.contentsOfDirectory(atPath: sysBase) {
                for entry in entries where entry.hasSuffix(".app") {
                    let appPath = sysBase + "/" + entry
                    if let info = NSDictionary(contentsOfFile: appPath + "/Info.plist") as? [String: Any],
                       (info["CFBundleIdentifier"] as? String) == bundleId {
                        return appPath
                    }
                }
            }
        }

        // Check user app bundles
        for bundleBase in allBundleContainerBases {
            guard let uuids = try? fm.contentsOfDirectory(atPath: bundleBase) else { continue }

            for uuid in uuids {
                let uuidDir = bundleBase + "/" + uuid
                guard let appName = (try? fm.contentsOfDirectory(atPath: uuidDir))?.first(where: { $0.hasSuffix(".app") }) else { continue }

                let appPath = uuidDir + "/" + appName
                if let info = NSDictionary(contentsOfFile: appPath + "/Info.plist") as? [String: Any],
                   (info["CFBundleIdentifier"] as? String) == bundleId {
                    return appPath
                }
            }
        }

        return nil
    }

    // MARK: - Roothide Detection

    /// Detect roothide jbroot path (randomized path under /var/containers/Bundle/Application/)
    private static func findRoothideJbroot() -> String? {
        let fm = FileManager.default
        let searchBase = "/var/containers/Bundle/Application"

        guard let entries = try? fm.contentsOfDirectory(atPath: searchBase) else { return nil }

        // Roothide uses .jbroot-XXXXXXXXXXXXXXXX pattern
        for entry in entries where entry.hasPrefix(".jbroot-") {
            let path = searchBase + "/" + entry
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                return path
            }
        }

        return nil
    }

    // MARK: - Debug Info

    /// Returns diagnostic info about detected paths (useful for troubleshooting)
    static func diagnostics() -> [String: Any] {
        let fm = FileManager.default

        // Count apps found in each bundle container
        var bundleContainerCounts: [String: Int] = [:]
        for base in allBundleContainerBases {
            if let entries = try? fm.contentsOfDirectory(atPath: base) {
                let appCount = entries.filter { uuid in
                    let uuidPath = base + "/" + uuid
                    if let contents = try? fm.contentsOfDirectory(atPath: uuidPath) {
                        return contents.contains { $0.hasSuffix(".app") }
                    }
                    return false
                }.count
                bundleContainerCounts[base] = appCount
            }
        }

        // Count data containers
        var dataContainerCounts: [String: Int] = [:]
        for base in allDataContainerBases {
            if let entries = try? fm.contentsOfDirectory(atPath: base) {
                dataContainerCounts[base] = entries.count
            }
        }

        // Check all candidate paths for existence
        var pathChecks: [String: Bool] = [:]
        for path in dataContainerCandidates + bundleContainerCandidates + launchServicesMapCandidates {
            pathChecks[path] = fm.fileExists(atPath: path)
        }

        return [
            "dataContainerBase": dataContainerBase ?? "NOT FOUND",
            "allDataContainerBases": allDataContainerBases,
            "dataContainerCounts": dataContainerCounts,
            "bundleContainerBase": bundleContainerBase ?? "NOT FOUND",
            "allBundleContainerBases": allBundleContainerBases,
            "bundleContainerCounts": bundleContainerCounts,
            "launchServicesMapPath": launchServicesMapPath ?? "NOT FOUND",
            "systemAppPaths": systemAppPaths,
            "jbPrefix": jbPrefix,
            "roothideJbroot": findRoothideJbroot() ?? "NOT FOUND",
            "pathChecks": pathChecks
        ]
    }
}

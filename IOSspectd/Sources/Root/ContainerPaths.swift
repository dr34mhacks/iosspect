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
        // Shared app groups (some apps store data here)
        "/var/mobile/Containers/Shared/AppGroup",
        "/private/var/mobile/Containers/Shared/AppGroup"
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
        "/private/var/mobile/Library/MobileInstallation/LastLaunchServicesMap.plist"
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

                // Try the standard metadata plist
                let metaPaths = [
                    containerPath + "/.com.apple.mobile_container_manager.metadata.plist",
                    // iOS 18 may use different metadata locations
                    containerPath + "/.com.apple.containermanagerd.metadata.plist"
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
        return [
            "dataContainerBase": dataContainerBase ?? "NOT FOUND",
            "allDataContainerBases": allDataContainerBases,
            "bundleContainerBase": bundleContainerBase ?? "NOT FOUND",
            "allBundleContainerBases": allBundleContainerBases,
            "launchServicesMapPath": launchServicesMapPath ?? "NOT FOUND",
            "systemAppPaths": systemAppPaths,
            "jbPrefix": jbPrefix,
            "roothideJbroot": findRoothideJbroot() ?? "NOT FOUND"
        ]
    }
}

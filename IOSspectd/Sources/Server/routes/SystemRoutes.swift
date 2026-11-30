// SystemRoutes.swift - /api/status, /api/diagnostics.
import Foundation

func systemRoutes(router: Router) {
    router.get("/api/status") { _, ctx in
        let dev = DeviceInfo()
        return ctx.json([
            "app": "IOSspect",
            "version": "0.1.4",
            "buildType": "debug",
            "rootAvailable": dev.jailbroken,
            "shellUser": dev.user,
            "device": [
                "manufacturer": "Apple",
                "model": dev.model,
                "androidVersion": dev.iosVersion,  // key kept for UI parity
                "sdk": dev.sdk,
                "abi": dev.abi
            ]
        ])
    }

    // Diagnostics endpoint for troubleshooting container path issues
    // on iOS 18+ and roothide jailbreaks.
    router.get("/api/diagnostics") { _, ctx in
        let dev = DeviceInfo()
        var diag: [String: Any] = ContainerPaths.diagnostics()
        diag["iosVersion"] = dev.iosVersion
        diag["iosMajor"] = dev.sdk
        diag["model"] = dev.model
        diag["runningAsRoot"] = getuid() == 0
        return ctx.json(diag)
    }
}

private struct DeviceInfo {
    let jailbroken: Bool
    let user: String
    let model: String
    let iosVersion: String
    let sdk: Int
    let abi: String

    init() {
        // Daemon already runs as root via launchd. Use the uid/gid we
        // booted with instead of probing for "jailbreak".
        self.jailbroken = getuid() == 0
        self.user = jailbroken ? "root" : "mobile"

        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        var bytes = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.machine", &bytes, &size, nil, 0)
        self.model = String(cString: bytes)

        // Resolved by OSVersion (SystemVersion.plist with sysctl fallback).
        self.iosVersion = OSVersion.raw
        self.sdk = OSVersion.major
        self.abi = "arm64"
    }
}

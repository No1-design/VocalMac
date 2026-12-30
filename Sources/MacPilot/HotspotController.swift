import Foundation

enum HotspotController {
    private static let recipientEmail = "seanqiang1030@icloud.com"
    private static let hotspotSSID = "iPhone"
    private static let hotspotPassword = ProcessInfo.processInfo.environment["MACPILOT_HOTSPOT_PASSWORD"] ?? ""
    private static let wifiInterface = "en0"

    /// Sends the HOTSPOT_ON email via Apple Mail, then waits and retries joining the hotspot.
    static func enableAndConnect(
        initialDelay: TimeInterval = 10,
        maxRetries: Int = 3,
        retryInterval: TimeInterval = 5,
        completion: ((Bool, String) -> Void)? = nil
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let sent = sendTriggerEmail(subject: "HOTSPOT_ON")
            guard sent.success else {
                DispatchQueue.main.async {
                    completion?(false, "Failed to send trigger email: \(sent.message)")
                }
                return
            }

            Thread.sleep(forTimeInterval: initialDelay)

            var lastError = ""
            for attempt in 1...maxRetries {
                let wifiResult = runProcess(
                    executable: "/usr/sbin/networksetup",
                    arguments: ["-setairportnetwork", wifiInterface, hotspotSSID, hotspotPassword]
                )

                if wifiResult.exitCode == 0 && wifiResult.output.isEmpty {
                    DispatchQueue.main.async {
                        completion?(true, "Connected to \(hotspotSSID) on attempt \(attempt)")
                    }
                    return
                }

                lastError = wifiResult.error.isEmpty ? wifiResult.output : wifiResult.error
                if attempt < maxRetries {
                    Thread.sleep(forTimeInterval: retryInterval)
                }
            }

            DispatchQueue.main.async {
                completion?(false, "Email sent, but couldn't join \(hotspotSSID): \(lastError)")
            }
        }
    }

    /// Sends HOTSPOT_OFF if you added a matching Shortcuts automation on your iPhone.
    static func disableHotspot(completion: ((Bool, String) -> Void)? = nil) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = sendTriggerEmail(subject: "HOTSPOT_OFF")
            DispatchQueue.main.async {
                completion?(result.success, result.message)
            }
        }
    }

    private static func sendTriggerEmail(subject: String) -> (success: Bool, message: String) {
        let script = """
        tell application "Mail"
            set msg to make new outgoing message with properties {subject:"\(subject)", content:"Trigger", visible:false}
            tell msg to make new to recipient at end of to recipients with properties {address:"\(recipientEmail)"}
            send msg
        end tell
        """
        let result = runProcess(executable: "/usr/bin/osascript", arguments: ["-e", script])
        return (
            result.exitCode == 0,
            result.exitCode == 0 ? "Sent \(subject)" : result.error
        )
    }

    private static func runProcess(
        executable: String,
        arguments: [String]
    ) -> (exitCode: Int32, output: String, error: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return (-1, "", error.localizedDescription)
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        let outStr = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        return (process.terminationStatus, outStr, errStr)
    }
}

import Foundation

public struct SonFBAPI {
    public let host: String
    public let user: String
    public let port: Int
    public let identityFile: String?
    public let sshPath: String
    public let timeoutSeconds: TimeInterval

    public init(host: String,
                user: String = "root",
                port: Int = 22,
                identityFile: String? = nil,
                sshPath: String = "/usr/bin/ssh",
                timeoutSeconds: TimeInterval = 20) {
        self.host = host
        self.user = user
        self.port = port
        self.identityFile = identityFile
        self.sshPath = sshPath
        self.timeoutSeconds = timeoutSeconds
    }

    public func run(_ args: [String]) throws -> String {
        var command = [sshPath]
        command.append(contentsOf: ["-p", String(port)])
        if let identityFile = identityFile, !identityFile.isEmpty {
            command.append(contentsOf: ["-i", identityFile])
        }
        command.append("-o")
        command.append("BatchMode=yes")
        command.append("-o")
        command.append("StrictHostKeyChecking=no")
        command.append("\(user)@\(host)")
        command.append("/usr/local/bin/sonfbctl")
        command.append(contentsOf: args)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: command[0])
        process.arguments = Array(command.dropFirst())

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        try process.run()

        if timeoutSeconds > 0 {
            let deadline = Date().addingTimeInterval(timeoutSeconds)
            while process.isRunning && Date() < deadline {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
            }
            if process.isRunning {
                process.terminate()
                throw NSError(domain: "SonFBAPI", code: 1, userInfo: [NSLocalizedDescriptionKey: "SSH command timeout"])
            }
        } else {
            process.waitUntilExit()
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        let outString = String(data: outData, encoding: .utf8) ?? ""
        let errString = String(data: errData, encoding: .utf8) ?? ""

        if process.terminationStatus != 0 {
            let message = errString.isEmpty ? outString : errString
            throw NSError(domain: "SonFBAPI", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: message])
        }
        return outString
    }

    public func list() throws -> String { try run(["list"]) }
    public func backup() throws -> String { try run(["backup"]) }
    public func backup(name: String) throws -> String { try run(["backup", name]) }
    public func restore(_ name: String) throws -> String { try run(["restore", name]) }
    public func wipe() throws -> String { try run(["wipe"]) }
    public func wipeAll() throws -> String { try run(["wipeall"]) }
    public func wipeKeychain() throws -> String { try run(["wipe-keychain"]) }
    public func paths() throws -> String { try run(["paths"]) }
    public func delete(_ name: String) throws -> String { try run(["delete", name]) }
}

public func parseJSON(_ json: String) -> Any? {
    guard let data = json.data(using: .utf8) else { return nil }
    return try? JSONSerialization.jsonObject(with: data, options: [])
}

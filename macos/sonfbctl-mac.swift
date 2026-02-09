import Foundation

func printUsage() {
    let text = """
    Usage:
      sonfbctl-mac --host <ip> [--user root] [--port 22] [--identity /path/key] <command> [args]

    Commands:
      list
      backup [name]
      restore <name>
      wipe
      wipeall
      wipe-keychain
      paths
      delete <name>
    """
    print(text)
}

struct Options {
    var host: String = ""
    var user: String = "root"
    var port: Int = 22
    var identity: String? = nil
    var command: String = ""
    var args: [String] = []
}

func parseArgs(_ argv: [String]) -> Options? {
    var options = Options()
    var i = 0
    while i < argv.count {
        let arg = argv[i]
        if arg == "--host" && i + 1 < argv.count {
            options.host = argv[i + 1]
            i += 2
        } else if arg == "--user" && i + 1 < argv.count {
            options.user = argv[i + 1]
            i += 2
        } else if arg == "--port" && i + 1 < argv.count {
            options.port = Int(argv[i + 1]) ?? 22
            i += 2
        } else if arg == "--identity" && i + 1 < argv.count {
            options.identity = argv[i + 1]
            i += 2
        } else if arg.hasPrefix("--") {
            return nil
        } else {
            options.command = arg
            if i + 1 < argv.count {
                options.args = Array(argv[(i + 1)...])
            }
            break
        }
    }
    if options.host.isEmpty || options.command.isEmpty {
        return nil
    }
    return options
}

let argv = Array(CommandLine.arguments.dropFirst())
if let options = parseArgs(argv) {
    let api = SonFBAPI(host: options.host, user: options.user, port: options.port, identityFile: options.identity)
    do {
        var json = ""
        switch options.command {
        case "list":
            json = try api.list()
        case "backup":
            if let name = options.args.first, !name.isEmpty {
                json = try api.backup(name: name)
            } else {
                json = try api.backup()
            }
        case "restore":
            guard let name = options.args.first else { printUsage(); exit(1) }
            json = try api.restore(name)
        case "wipe":
            json = try api.wipe()
        case "wipeall":
            json = try api.wipeAll()
        case "wipe-keychain":
            json = try api.wipeKeychain()
        case "paths":
            json = try api.paths()
        case "delete":
            guard let name = options.args.first else { printUsage(); exit(1) }
            json = try api.delete(name)
        default:
            printUsage(); exit(1)
        }
        print(json)
    } catch {
        fputs("Error: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
} else {
    printUsage()
    exit(1)
}

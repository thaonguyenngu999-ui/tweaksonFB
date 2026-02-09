import Foundation
import Network

struct Config {
    var phoneHost: String = ""
    var phoneUser: String = "root"
    var phonePort: Int = 22
    var identity: String? = nil
    var bind: String = "0.0.0.0"
    var port: UInt16 = 9493
}

func printUsage() {
    let text = """
    Usage:
      sonfb-server --phone <ip> [--user root] [--ssh-port 22] [--identity /path/key]
                   [--bind 0.0.0.0] [--port 9493]

    Example:
      sonfb-server --phone 192.168.1.176 --port 9493

    Env (optional):
      SONFB_PHONE, SONFB_USER, SONFB_SSH_PORT, SONFB_IDENTITY, SONFB_BIND, SONFB_PORT
    """
    print(text)
}

func parseArgs(_ argv: [String]) -> Config? {
    var cfg = Config()
    var i = 0
    while i < argv.count {
        let arg = argv[i]
        if arg == "--phone" && i + 1 < argv.count {
            cfg.phoneHost = argv[i + 1]
            i += 2
        } else if arg == "--user" && i + 1 < argv.count {
            cfg.phoneUser = argv[i + 1]
            i += 2
        } else if arg == "--ssh-port" && i + 1 < argv.count {
            cfg.phonePort = Int(argv[i + 1]) ?? 22
            i += 2
        } else if arg == "--identity" && i + 1 < argv.count {
            cfg.identity = argv[i + 1]
            i += 2
        } else if arg == "--bind" && i + 1 < argv.count {
            cfg.bind = argv[i + 1]
            i += 2
        } else if arg == "--port" && i + 1 < argv.count {
            cfg.port = UInt16(argv[i + 1]) ?? 22949
            i += 2
        } else {
            return nil
        }
    }
    return cfg
}

func env(_ key: String) -> String? {
    ProcessInfo.processInfo.environment[key]
}

func applyEnv(_ cfg: inout Config) {
    if cfg.phoneHost.isEmpty, let v = env("SONFB_PHONE"), !v.isEmpty {
        cfg.phoneHost = v
    }
    if let v = env("SONFB_USER"), !v.isEmpty {
        cfg.phoneUser = v
    }
    if let v = env("SONFB_SSH_PORT"), let p = Int(v) {
        cfg.phonePort = p
    }
    if cfg.identity == nil, let v = env("SONFB_IDENTITY"), !v.isEmpty {
        cfg.identity = v
    }
    if let v = env("SONFB_BIND"), !v.isEmpty {
        cfg.bind = v
    }
    if let v = env("SONFB_PORT"), let p = UInt16(v) {
        cfg.port = p
    }
}

func httpResponse(status: String, contentType: String, body: Data) -> Data {
    var headers = "HTTP/1.1 \(status)\r\n"
    headers += "Content-Type: \(contentType)\r\n"
    headers += "Content-Length: \(body.count)\r\n"
    headers += "Connection: close\r\n\r\n"
    var data = Data(headers.utf8)
    data.append(body)
    return data
}

func jsonResponse(_ dict: [String: Any], status: String = "200 OK") -> Data {
    let data = (try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted])) ?? Data("{}".utf8)
    return httpResponse(status: status, contentType: "application/json; charset=utf-8", body: data)
}

func htmlResponse(_ html: String) -> Data {
    return httpResponse(status: "200 OK", contentType: "text/html; charset=utf-8", body: Data(html.utf8))
}

func errorJSON(_ message: String, status: String = "500 Internal Server Error") -> Data {
    return jsonResponse(["ok": false, "error": message], status: status)
}

func parseQuery(_ query: String) -> [String: String] {
    var out: [String: String] = [:]
    for pair in query.split(separator: "&") {
        let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
        if parts.count == 2 {
            let key = parts[0]
            let value = parts[1].removingPercentEncoding ?? parts[1]
            out[key] = value
        }
    }
    return out
}

let argv = Array(CommandLine.arguments.dropFirst())
guard var cfg = parseArgs(argv) else {
    printUsage()
    exit(1)
}
applyEnv(&cfg)
if cfg.phoneHost.isEmpty {
    printUsage()
    exit(1)
}

let api = SonFBAPI(host: cfg.phoneHost, user: cfg.phoneUser, port: cfg.phonePort, identityFile: cfg.identity)

let listenerQueue = DispatchQueue(label: "sonfb.server")
let listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: cfg.port)!)

listener.newConnectionHandler = { connection in
    connection.start(queue: listenerQueue)
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
        guard let data = data, let req = String(data: data, encoding: .utf8) else {
            connection.cancel()
            return
        }
        let lines = req.split(separator: "\r\n", omittingEmptySubsequences: false)
        guard let first = lines.first else {
            connection.cancel()
            return
        }
        let parts = first.split(separator: " ")
        if parts.count < 2 {
            connection.cancel()
            return
        }
        let method = String(parts[0])
        let target = String(parts[1])
        let pathAndQuery = target.split(separator: "?", maxSplits: 1).map(String.init)
        let path = pathAndQuery.first ?? "/"
        let query = pathAndQuery.count > 1 ? pathAndQuery[1] : ""
        let params = parseQuery(query)

        func send(_ data: Data) {
            connection.send(content: data, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }

        if method != "GET" {
            send(errorJSON("Method not allowed", status: "405 Method Not Allowed"))
            return
        }

        if path == "/" {
            let html = """
            <!doctype html>
            <html lang=\"en\">
            <head>
              <meta charset=\"utf-8\">
              <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">
              <title>SonFB Control</title>
              <style>
                :root {
                  --bg:#0f1115;
                  --bg2:#131722;
                  --card:#171a21;
                  --card2:#1f2430;
                  --accent:#4f9cf5;
                  --accent2:#6dd3ff;
                  --text:#e6e8ee;
                  --muted:#8b92a6;
                  --danger:#f35b5b;
                  --ok:#40d89f;
                }
                * { box-sizing: border-box; }
                body {
                  margin:0;
                  font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
                  color:var(--text);
                  background: radial-gradient(900px 500px at 10% -10%, #1a2a4a 0%, transparent 60%),
                              radial-gradient(600px 400px at 100% 0%, #1a3a2a 0%, transparent 60%),
                              linear-gradient(180deg, var(--bg), var(--bg2));
                }
                .wrap { max-width: 980px; margin: 28px auto; padding: 0 16px 40px; }
                .card {
                  background: linear-gradient(180deg, var(--card), var(--card2));
                  border: 1px solid #232a3a;
                  border-radius: 14px;
                  padding: 16px;
                  margin-bottom: 16px;
                  box-shadow: 0 12px 28px rgba(0,0,0,.35);
                }
                h1 { margin: 0 0 6px; font-size: 22px; letter-spacing: .2px; }
                .muted { color:var(--muted); font-size: 13px; }
                .row { display:flex; gap:10px; flex-wrap:wrap; align-items:center; }
                .space { justify-content: space-between; }
                .badge { display:inline-flex; align-items:center; gap:6px; padding:6px 10px; border-radius:999px; background:#111520; border:1px solid #2a3244; font-size:12px; color:var(--muted); }
                .dot { width:8px; height:8px; border-radius:50%; background:var(--ok); box-shadow:0 0 8px rgba(64,216,159,.8); }
                button {
                  background: linear-gradient(180deg, var(--accent), #3c7fe0);
                  color:white; border:none; padding:10px 14px; border-radius:10px; cursor:pointer; font-weight:700;
                }
                button.secondary { background:#2a2f3a; }
                button.danger { background: var(--danger); }
                button:disabled { opacity:.6; cursor:not-allowed; }
                input {
                  background:#0c0f14; color:var(--text); border:1px solid #2a2f3a;
                  padding:10px; border-radius:10px; min-width: 220px;
                }
                table { width:100%; border-collapse: collapse; margin-top: 8px; }
                th, td { text-align:left; padding:10px; border-bottom:1px solid #262d3d; font-size: 14px; }
                th { color:var(--muted); font-weight:600; }
                code { background:#0c0f14; padding:2px 6px; border-radius:6px; }
                pre { background:#0c0f14; padding:12px; border-radius:10px; overflow:auto; max-height: 320px; }
                .stack { display:flex; gap:10px; flex-direction:column; }
                .grid { display:grid; gap:12px; grid-template-columns: 1fr 1fr; }
                @media (max-width: 780px) { .grid { grid-template-columns: 1fr; } }
              </style>
            </head>
            <body>
              <div class=\"wrap\">
                <div class=\"card\">
                  <div class=\"row space\">
                    <div>
                      <h1>SonFB Control</h1>
                      <div class=\"muted\">Phone: \(cfg.phoneHost) | SSH: \(cfg.phoneUser)@\(cfg.phoneHost):\(cfg.phonePort)</div>
                    </div>
                    <div class=\"badge\"><span class=\"dot\"></span>online</div>
                  </div>
                </div>
                <div class=\"grid\">
                  <div class=\"card\">
                    <div class=\"stack\">
                      <div class=\"row\">
                        <button onclick=\"backup()\">Backup</button>
                        <input id=\"backupName\" placeholder=\"backup name (optional)\" />
                        <button class=\"secondary\" onclick=\"backupWithName()\">Backup With Name</button>
                      </div>
                      <div class=\"row\">
                        <button class=\"secondary\" onclick=\"loadList()\">Refresh List</button>
                        <button class=\"secondary\" onclick=\"callApi('/api/paths')\">Paths</button>
                        <button class=\"secondary\" onclick=\"confirmWipe()\">Wipe</button>
                        <button class=\"danger\" onclick=\"confirmWipeAll()\">Wipe All</button>
                      </div>
                      <div class=\"muted\">Backup folder: <code>/var/mobile/Media/SonFBBackups</code></div>
                    </div>
                  </div>
                  <div class=\"card\">
                    <div class=\"stack\">
                      <div class=\"row\">
                        <input id=\"restoreName\" placeholder=\"backup name to restore\" />
                        <button onclick=\"restore()\">Restore</button>
                        <button class=\"secondary\" onclick=\"del()\">Delete</button>
                      </div>
                      <div class=\"muted\">Tip: chọn backup từ list bên dưới để restore nhanh.</div>
                    </div>
                  </div>
                </div>

                <div class=\"card\">
                  <div class=\"row space\">
                    <div><strong>Backups</strong> <span class=\"muted\" id=\"count\"></span></div>
                    <button class=\"secondary\" onclick=\"loadList()\">Reload</button>
                  </div>
                  <div id=\"list\"></div>
                </div>

                <div class=\"card\">
                  <div class=\"muted\" style=\"margin-bottom:6px;\">Output</div>
                  <pre id=\"output\">Ready.</pre>
                </div>
              </div>
              <script>
                const output = document.getElementById('output');
                const list = document.getElementById('list');
                const count = document.getElementById('count');

                function setBusy(busy) {
                  document.querySelectorAll('button').forEach(btn => btn.disabled = busy);
                }

                function setOutput(text) {
                  output.textContent = text;
                }

                async function callApi(path) {
                  setBusy(true);
                  try {
                    const res = await fetch(path);
                    const text = await res.text();
                    setOutput(text);
                    return text;
                  } finally {
                    setBusy(false);
                  }
                }

                async function backup() {
                  await callApi('/api/backup');
                  await loadList();
                }

                async function backupWithName() {
                  const name = document.getElementById('backupName').value.trim();
                  const url = name ? `/api/backup?name=${encodeURIComponent(name)}` : '/api/backup';
                  await callApi(url);
                  await loadList();
                }

                async function restore() {
                  const name = document.getElementById('restoreName').value.trim();
                  if (!name) return;
                  await callApi(`/api/restore?name=${encodeURIComponent(name)}`);
                }

                async function del() {
                  const name = document.getElementById('restoreName').value.trim();
                  if (!name) return;
                  if (!confirm(`Delete backup ${name}?`)) return;
                  await callApi(`/api/delete?name=${encodeURIComponent(name)}`);
                  await loadList();
                }

                async function confirmWipe() {
                  if (!confirm('Wipe data container (no keychain)?')) return;
                  await callApi('/api/wipe');
                }

                async function confirmWipeAll() {
                  if (!confirm('Wipe ALL data + keychain?')) return;
                  await callApi('/api/wipeall');
                }

                function renderList(items) {
                  if (!Array.isArray(items) || items.length === 0) {
                    list.innerHTML = '<div class=\"muted\">No backups yet.</div>';
                    count.textContent = '';
                    return;
                  }
                  count.textContent = `(${items.length})`;
                  const rows = items.map(item => {
                    const name = item.name || '';
                    const created = item.created_at || '';
                    return `<tr>
                      <td><code>${name}</code></td>
                      <td class=\"muted\">${created}</td>
                      <td>
                        <button class=\"secondary\" onclick=\"quickRestore('${name}')\">Restore</button>
                        <button class=\"secondary\" onclick=\"quickDelete('${name}')\">Delete</button>
                      </td>
                    </tr>`;
                  }).join('');
                  list.innerHTML = `<table>
                    <thead><tr><th>Name</th><th>Created</th><th>Action</th></tr></thead>
                    <tbody>${rows}</tbody>
                  </table>`;
                }

                async function loadList() {
                  try {
                    const text = await callApi('/api/list');
                    const data = JSON.parse(text);
                    renderList(data.backups || []);
                  } catch (e) {
                    list.innerHTML = '<div class=\"muted\">Failed to load list.</div>';
                  }
                }

                async function quickRestore(name) {
                  document.getElementById('restoreName').value = name;
                  await restore();
                }

                async function quickDelete(name) {
                  document.getElementById('restoreName').value = name;
                  await del();
                }

                loadList();
              </script>
            </body>
            </html>
            """
            send(htmlResponse(html))
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                var result = ""
                switch path {
                case "/api/list":
                    result = try api.list()
                case "/api/backup":
                    if let name = params["name"], !name.isEmpty {
                        result = try api.backup(name: name)
                    } else {
                        result = try api.backup()
                    }
                case "/api/restore":
                    guard let name = params["name"], !name.isEmpty else {
                        send(errorJSON("Missing name", status: "400 Bad Request"))
                        return
                    }
                    result = try api.restore(name)
                case "/api/wipe":
                    result = try api.wipe()
                case "/api/wipeall":
                    result = try api.wipeAll()
                case "/api/wipe-keychain":
                    result = try api.wipeKeychain()
                case "/api/paths":
                    result = try api.paths()
                case "/api/delete":
                    guard let name = params["name"], !name.isEmpty else {
                        send(errorJSON("Missing name", status: "400 Bad Request"))
                        return
                    }
                    result = try api.delete(name)
                default:
                    send(errorJSON("Not found", status: "404 Not Found"))
                    return
                }
                send(httpResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: Data(result.utf8)))
            } catch {
                send(errorJSON(error.localizedDescription))
            }
        }
    }
}

listener.stateUpdateHandler = { state in
    switch state {
    case .ready:
        print("SonFB server running at http://\(cfg.bind):\(cfg.port)")
    case .failed(let error):
        fputs("Listener failed: \(error)\n", stderr)
        exit(1)
    default:
        break
    }
}

listener.start(queue: listenerQueue)
RunLoop.main.run()

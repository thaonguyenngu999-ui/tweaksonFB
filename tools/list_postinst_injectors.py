#!/usr/bin/env python3
import argparse
import plistlib
import subprocess
from typing import Any, Dict, List, Tuple

REMOTE_SCRIPT = r"""
set -e
find /Library/MobileSubstrate/DynamicLibraries \
  /var/jb/Library/MobileSubstrate/DynamicLibraries \
  /var/jb/usr/lib/TweakInject \
  -type f -name "*.plist" 2>/dev/null | \
while IFS= read -r p; do
  [ -f "$p" ] || continue
  printf 'PATH:%s\n' "$p"
  /usr/bin/base64 < "$p"
  printf '\nENDPATH\n'
done
"""

SUSPECT_EXECS = {"sh", "bash", "zsh", "dash", "dpkg", "apt", "apt-get", "cydia.postinst"}


def run_ssh(host: str, script: str) -> bytes:
    proc = subprocess.run(
        ["ssh", "-o", "StrictHostKeyChecking=no", host, "sh", "-s"],
        input=script.encode("utf-8"),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=True,
    )
    return proc.stdout


def extract_plists(stream: bytes) -> List[Tuple[str, bytes]]:
    text = stream.decode("utf-8", errors="ignore").splitlines()
    plists = []
    current_path = None
    current_b64: List[str] = []
    for line in text:
        if line.startswith("PATH:"):
            current_path = line[5:]
            current_b64 = []
            continue
        if line == "ENDPATH":
            if current_path and current_b64:
                import base64

                try:
                    data = base64.b64decode("".join(current_b64))
                    plists.append((current_path, data))
                except Exception:
                    pass
            current_path = None
            current_b64 = []
            continue
        if current_path is not None:
            current_b64.append(line.strip())
    return plists


def parse_plist(data: bytes) -> Dict[str, Any]:
    return plistlib.loads(data)


def has_postinst(value: Any) -> bool:
    if isinstance(value, str):
        return "cydia.postinst" in value
    if isinstance(value, (list, tuple)):
        return any(has_postinst(v) for v in value)
    if isinstance(value, dict):
        return any(has_postinst(v) for v in value.values())
    return False


def main() -> int:
    parser = argparse.ArgumentParser(description="List tweaks likely injecting into cydia.postinst")
    parser.add_argument("--host", default="root@192.168.1.176", help="SSH target")
    args = parser.parse_args()

    stream = run_ssh(args.host, REMOTE_SCRIPT)
    plists = extract_plists(stream)
    print(f"scanned_plists={len(plists)}")

    candidates = []
    exec_hits = []

    for path, data in plists:
        try:
            pl = parse_plist(data)
        except Exception:
            continue
        if not isinstance(pl, dict):
            continue
        filt = pl.get("Filter")
        reason = None
        if filt is None:
            reason = "no-filter"
        else:
            if has_postinst(filt):
                reason = "explicit"
            elif isinstance(filt, dict):
                bundles = filt.get("Bundles")
                execs = filt.get("Executables")
                if not bundles and not execs:
                    reason = "filter-no-targets"
                if isinstance(execs, list):
                    if any(isinstance(e, str) and e in SUSPECT_EXECS for e in execs):
                        exec_hits.append((path, execs))
        if reason:
            dylib = path[:-6] + ".dylib" if path.endswith(".plist") else ""
            candidates.append((path, dylib, reason))

    print("plist|dylib|reason")
    for row in sorted(candidates):
        print("|".join(row))

    print("\nexec_plist|executables")
    for path, execs in exec_hits:
        print(f"{path}|{','.join(execs)}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())

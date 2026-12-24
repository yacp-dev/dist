#!/usr/bin/env bash
# Print an installation token of the yacp-dev GitHub App, so that agent
# sessions act as yacp-dev[bot].
#
# Usage:
#   token.sh
# YACP_APP_KEY_REF is the 1Password reference (op://...) of the App's private
# key; set it in the env of .claude/settings.local.json. The token is cached
# (mode 600) under ~/.cache/yacp-dev and renewed when under 10 minutes remain,
# so 1Password is asked about once an hour. The key is never written to disk.

set -euo pipefail

: "${YACP_APP_KEY_REF:?YACP_APP_KEY_REF is unset (see .claude/bot/token.sh)}"

exec python3 -I - "$YACP_APP_KEY_REF" <<'PY'
import base64, calendar, fcntl, hashlib, json, os, subprocess, sys, time
import urllib.request

APP_ID = "5164304"
REPO = "yacp-dev/ports"  # any repository of the installation
ref = sys.argv[1]
os.umask(0o077)
cache_dir = os.path.expanduser("~/.cache/yacp-dev")
os.makedirs(cache_dir, exist_ok=True)
cache = os.path.join(cache_dir, "token-" + hashlib.sha256(ref.encode()).hexdigest()[:12])


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=")


def api(path, auth, method="GET"):
    req = urllib.request.Request(
        "https://api.github.com" + path, method=method,
        headers={"Authorization": "Bearer " + auth,
                 "Accept": "application/vnd.github+json",
                 "User-Agent": "yacp-dev-agent"})
    with urllib.request.urlopen(req, timeout=30) as res:
        return json.load(res)


def mint():
    now = int(time.time())
    claims = {"iat": now - 60, "exp": now + 540, "iss": APP_ID}
    msg = (b64(b'{"alg":"RS256","typ":"JWT"}') + b"."
           + b64(json.dumps(claims).encode()))
    key = subprocess.check_output(["op", "read", ref])
    # the key goes to openssl through a pipe, never through a file
    r, w = os.pipe()
    os.write(w, key)
    os.close(w)
    sig = subprocess.check_output(
        ["openssl", "dgst", "-sha256", "-sign", "/dev/fd/%d" % r],
        input=msg, pass_fds=[r])
    os.close(r)
    jwt = (msg + b"." + b64(sig)).decode()
    inst = api("/repos/%s/installation" % REPO, jwt)["id"]
    res = api("/app/installations/%d/access_tokens" % inst, jwt, "POST")
    expires = calendar.timegm(time.strptime(res["expires_at"], "%Y-%m-%dT%H:%M:%SZ"))
    return {"token": res["token"], "expires": expires}


try:
    # one mint at a time: concurrent callers would each prompt 1Password
    with open(cache + ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            with open(cache) as f:
                data = json.load(f)
        except (OSError, ValueError):
            data = None
        if not data or data["expires"] - time.time() < 600:
            data = mint()
            with open(cache + ".tmp", "w") as f:
                json.dump(data, f)
            os.replace(cache + ".tmp", cache)
    print(data["token"])
except Exception as e:
    sys.exit("token.sh: no yacp-dev[bot] token: %s" % e)
PY

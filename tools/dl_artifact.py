#!/usr/bin/env python3
"""下载 GitHub Actions artifact（自己处理 302，避免把 Authorization 带到 Blob 存储）。"""
import json
import os
import ssl
import sys
import urllib.request
import urllib.error
import zipfile

TOKEN_FILE = r"C:\Users\Administrator\Desktop\github_token.txt"
API = "https://api.github.com"
OWNER = "bpyrwvf9f7-ux"
REPO = "zhen-lingdongdao"


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def token():
    with open(TOKEN_FILE, "r", encoding="utf-8") as f:
        return f.read().strip()


def api_get(path, tok, raw=False, follow=True):
    url = API + path
    req = urllib.request.Request(url, headers={
        "Authorization": "Bearer " + tok,
        "Accept": "application/vnd.github+json",
        "User-Agent": "zhen-build",
        "X-GitHub-Api-Version": "2022-11-28",
    })
    ctx = ssl.create_default_context()
    opener = urllib.request.build_opener() if follow else urllib.request.build_opener(NoRedirect)
    try:
        with opener.open(req, timeout=90) as r:
            body = r.read()
            return r.status, (body if raw else json.loads(body or b"{}")), dict(r.headers)
    except urllib.error.HTTPError as e:
        return e.code, {"raw": e.read()[:300].decode("utf-8", "replace")}, dict(e.headers or {})


def main():
    tok = token()
    run_id = sys.argv[1]
    outdir = sys.argv[2]

    code, runs, _ = api_get(f"/repos/{OWNER}/{REPO}/actions/runs/{run_id}/artifacts", tok)
    arts = runs.get("artifacts") or []
    print("artifacts:", [(a["name"], a["size_in_bytes"]) for a in arts])
    if not arts:
        print("没有 artifact")
        return 1

    os.makedirs(outdir, exist_ok=True)
    for a in arts:
        aid, name = a["id"], a["name"]
        code, body, hdrs = api_get(f"/repos/{OWNER}/{REPO}/actions/artifacts/{aid}/zip", tok,
                                   raw=True, follow=False)
        loc = hdrs.get("Location") or hdrs.get("location")
        if code in (301, 302, 303, 307, 308) and loc:
            print(f"  {name}: 302 → 直连下载")
            req2 = urllib.request.Request(loc, headers={"User-Agent": "zhen-build"})
            with urllib.request.urlopen(req2, timeout=180, context=ssl.create_default_context()) as r:
                blob = r.read()
        elif isinstance(body, (bytes, bytearray)):
            blob = body
        else:
            print(f"  {name}: 失败 {code} {body}")
            continue
        zpath = os.path.join(outdir, name + ".zip")
        with open(zpath, "wb") as f:
            f.write(blob)
        print(f"  下载 {name}: {len(blob)} bytes → {zpath}")
        with zipfile.ZipFile(zpath) as z:
            z.extractall(os.path.join(outdir, name))
    return 0


if __name__ == "__main__":
    sys.exit(main())

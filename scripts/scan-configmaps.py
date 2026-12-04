#!/usr/bin/env python3
"""Scan ConfigMaps for credential-like keys and values. Prints namespace/name/key and
pattern names with counts only, never a value.
  kubectl get cm -A -o json | scripts/scan-configmaps.py
  scripts/scan-configmaps.py file.yaml ...   (YAML docs from Git)"""
import json, re, sys
KEY = re.compile(r"pass(word|wd)?|secret|token|api[_-]?key|apikey|(^|[_.-])key$|private|credential|dsn|conn(ection)?[_-]?str|auth", re.I)
VAL = {
    "pem-private-key": re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----"),
    "pem-cert": re.compile(r"-----BEGIN CERTIFICATE-----"),
    "url-with-password": re.compile(r"[a-z][a-z0-9+.-]*://[^/\s:@]+:[^/\s@]+@", re.I),
    "password-assignment": re.compile(r"(password|passwd|pwd)\s*[=:]\s*['\"]?[^\s'\"${}]{4,}", re.I),
    "token-assignment": re.compile(r"(token|secret|api[_-]?key)\s*[=:]\s*['\"]?[A-Za-z0-9_\-./+]{16,}", re.I),
    "bearer": re.compile(r"Bearer\s+[A-Za-z0-9_\-.=]{20,}"),
    "github-token": re.compile(r"gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}"),
    "slack-token": re.compile(r"xox[abposr]-[A-Za-z0-9-]{10,}"),
    "openai-style-key": re.compile(r"\bsk-[A-Za-z0-9_-]{20,}"),
    "aws-key-id": re.compile(r"\bAKIA[0-9A-Z]{16}\b"),
    "jwt": re.compile(r"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}"),
}
def items():
    if len(sys.argv) == 1:
        for i in json.load(sys.stdin)["items"]:
            yield i
    else:
        import yaml
        for f in sys.argv[1:]:
            for d in yaml.safe_load_all(open(f)):
                if isinstance(d, dict) and d.get("kind") == "ConfigMap":
                    d.setdefault("metadata", {}).setdefault("namespace", f)
                    yield d
n = hits = 0
for cm in items():
    n += 1
    md = cm.get("metadata", {})
    for k, v in {**(cm.get("data") or {}), **{f"{b}(binary)": "" for b in (cm.get("binaryData") or {})}}.items():
        v = v if isinstance(v, str) else str(v)
        found = {p: len(r.findall(v)) for p, r in VAL.items() if r.search(v)}
        if KEY.search(k) or found:
            hits += 1
            print(f"{md.get('namespace')}/{md.get('name')} key={k} key-name-match={bool(KEY.search(k))} values={found or '{}'} len={len(v)}")
print(f"scanned {n} ConfigMaps, {hits} keys flagged", file=sys.stderr)

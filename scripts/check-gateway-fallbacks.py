#!/usr/bin/env python3
"""Check the LiteLLM gateway's fallback graph (platform/llm-gateway/config.yaml).

A fallback exists so a refused request (OpenRouter 402 when credits run low)
gets one cheaper try, not a chain. This fails CI when:
- a fallback names a model alias that isn't in model_list;
- the graph has a cycle (e.g. code -> fast plus fast -> code), which would
  bounce one request between models;
- a fallback target has fallbacks of its own (depth must stay 1);
- router_settings.max_fallbacks isn't set to 1.

Usage: scripts/check-gateway-fallbacks.py [config.yaml]
"""

import sys

import yaml

DEFAULT = "platform/llm-gateway/config.yaml"


def problems(cfg):
    out = []
    aliases = {m["model_name"] for m in cfg.get("model_list", [])}
    router = cfg.get("router_settings") or {}
    graph = {}
    for entry in router.get("fallbacks") or []:
        for src, targets in entry.items():
            graph.setdefault(src, []).extend(targets)
    if not graph:
        return out
    if router.get("max_fallbacks") != 1:
        out.append(f"router_settings.max_fallbacks is {router.get('max_fallbacks')!r}, want 1")
    for src, targets in graph.items():
        for name in [src, *targets]:
            if name not in aliases:
                out.append(f"fallback {src} -> {targets}: {name!r} is not a model_name in model_list")
        for t in targets:
            if t == src:
                out.append(f"fallback {src} -> {t} falls back to itself")
            elif t in graph:
                out.append(f"fallback {src} -> {t}, but {t} has fallbacks too ({t} -> {graph[t]}): depth must be 1")

    # cycle check (also catches longer loops if the depth rule is ever relaxed)
    state = {}

    def visit(node, path):
        if state.get(node) == "done":
            return
        if state.get(node) == "active":
            out.append("fallback cycle: " + " -> ".join([*path, node]))
            return
        state[node] = "active"
        for nxt in graph.get(node, []):
            visit(nxt, [*path, node])
        state[node] = "done"

    for node in graph:
        visit(node, [])
    return out


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else DEFAULT
    with open(path) as fh:
        cfg = yaml.safe_load(fh)
    found = problems(cfg)
    for p in found:
        print(f"FAIL: {p}", file=sys.stderr)
    if not found:
        print(f"OK: {path} fallbacks are acyclic, depth 1, max_fallbacks 1")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())

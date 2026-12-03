#!/usr/bin/env python3
"""Check the gateway route table (src/main/resources/modules/RouteTable.dwl) against the OAS contracts.

The gateway routes by this table, not by APIkit: a spec operation with no table entry answers 404 at runtime,
and a table entry with no spec operation is an undocumented route. This reports both, plus entries whose
sub-flow does not exist in src/main/mule or has no dispatch branch in api-gateway-flow, and entries whose body rule (none / optional / required), required
fields or additionalProperties:false field list differ from the spec. It does not check response fields or
field types, so it does not replace updating the specs by hand (see CLAUDE.md).

Usage: python3 tools/check-api-specs.py [specs-dir]     (exit 1 when they differ)
Needs PyYAML (pip install pyyaml).
"""
import glob
import os
import re
import sys

import yaml

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TABLE = os.path.join(ROOT, "src/main/resources/modules/RouteTable.dwl")
MULE = os.path.join(ROOT, "src/main/mule")
SPECS = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "src/main/resources/api")
METHODS = ("get", "put", "post", "patch", "delete")
# specs that are documentation only, not routed
NOT_ROUTED = {"sys-emburse-api.oas.yaml"}

# ---- route table -------------------------------------------------------------------------------------------
text = open(TABLE).read()
text = text[text.index("var table = ["):text.index("fun segments")]
entries = {}
for chunk in re.split(r"(?m)^\t\{ api:", text)[1:]:
    chunk = "api:" + chunk

    def field(name):
        m = re.search(name + r':\s*"([^"]*)"', chunk)
        return m.group(1) if m else None

    def names(name):
        m = re.search(name + r":\s*\[([^\]]*)\]", chunk)
        return sorted(re.findall(r'"([^"]+)"', m.group(1))) if m else None

    body = re.search(r"body:\s*(null|\"\w+\")", chunk).group(1).strip('"')
    entries[(field("api"), field("method"), field("path"))] = {
        "flow": field("flow"),
        "body": None if body == "null" else body,
        "required": names("required") or [],
        "allowed": names("allowed"),
    }

# ---- specs -------------------------------------------------------------------------------------------------
spec = {}
for fn in sorted(glob.glob(os.path.join(SPECS, "*.oas.yaml"))):
    base = os.path.basename(fn)
    if base in NOT_ROUTED or not base.startswith("prc-"):
        continue
    api = base[: -len(".oas.yaml")]
    d = yaml.safe_load(open(fn))

    def resolve(s):
        while isinstance(s, dict) and "$ref" in s:
            node = d
            for part in s["$ref"].lstrip("#/").split("/"):
                node = node[part]
            s = node
        return s

    for path, item in d["paths"].items():
        for method, op in item.items():
            if method not in METHODS:
                continue
            rb = op.get("requestBody")
            schema = resolve(rb["content"]["application/json"]["schema"]) if rb else {}
            spec[(api, method.upper(), path)] = {
                "body": None if not rb else ("required" if rb.get("required") else "optional"),
                "required": sorted(schema.get("required", [])),
                "allowed": sorted(schema.get("properties", {})) if schema.get("additionalProperties") is False else None,
            }

# ---- compare -----------------------------------------------------------------------------------------------
flows = set(re.findall(r'<(?:sub-)?flow name="([^"]+)"', "".join(open(f).read() for f in glob.glob(os.path.join(MULE, "*.xml")))))
gateway = open(os.path.join(MULE, "api-gateway.xml")).read()
fails = []
for key in sorted(spec.keys() - entries.keys()):
    fails.append("spec operation without route table entry: %s %s (%s)" % (key[1], key[2], key[0]))
for key in sorted(entries.keys() - spec.keys()):
    fails.append("route table entry without spec operation: %s %s (%s)" % (key[1], key[2], key[0]))
for key in sorted(entries.keys() & spec.keys()):
    e, s = entries[key], spec[key]
    where = "%s %s (%s)" % (key[1], key[2], key[0])
    if e["flow"] not in flows:
        fails.append("sub-flow not found for %s: %s" % (where, e["flow"]))
    elif ("<flow-ref name=\"%s\"" % e["flow"]) not in gateway or ("route.flow == '%s'" % e["flow"]) not in gateway:
        fails.append("no dispatch branch in api-gateway-flow for %s: %s" % (where, e["flow"]))
    for attr in ("body", "required", "allowed"):
        if e[attr] != s[attr]:
            fails.append("%s differs for %s: route table %s, spec %s" % (attr, where, e[attr], s[attr]))

for f in fails:
    print("FAIL  " + f)
print("%d route table entries, %d spec operations, %d differences" % (len(entries), len(spec), len(fails)))
sys.exit(1 if fails else 0)

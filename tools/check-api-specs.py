#!/usr/bin/env python3
"""Check the APIkit resource flows in src/main/mule/api-resources.xml against the OAS contracts.

APIkit routes by flow name (<method>:\\<path>[:<media type>]:<config>) and only logs a warning for an
operation with no flow, so a path added to a spec without its flow answers 501 at runtime. This reports
spec operations with no resource flow, and resource flows with no spec operation. It checks method and
path (and the config name), not request/response fields, so it does not replace updating the specs by
hand (see CLAUDE.md).

Usage: python3 tools/check-api-specs.py [specs-dir]     (exit 1 when they differ)
Needs PyYAML (pip install pyyaml).
"""
import os
import re
import sys

import yaml

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FLOWS = os.path.join(ROOT, "src/main/mule/api-resources.xml")
SPECS = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "src/main/resources/api")
SPEC_FILES = {
    "prc-invoice-to-ledger-config": "prc-invoice-to-ledger.oas.yaml",
    "prc-workday-skills-config": "prc-workday-skills.oas.yaml",
    "prc-fx-rates-config": "prc-fx-rates.oas.yaml",
    "prc-payment-status-config": "prc-payment-status.oas.yaml",
    "prc-revenue-journal-config": "prc-revenue-journal.oas.yaml",
    "prc-project-sync-config": "prc-project-sync.oas.yaml",
    "sys-certinia-config": "sys-certinia-api.oas.yaml",
    "sys-netsuite-config": "sys-netsuite-api.oas.yaml",
}
METHODS = ("get", "put", "post", "patch", "delete")

# flow name -> (config, METHOD, path), e.g. put:\invoices\(externalId):application\json:sys-netsuite-config
code = set()
for name in re.findall(r'<flow name="([^"]+)"', open(FLOWS).read()):
    m = re.match(r"^(\w+):(\\[^:]*)(?::[^:]+)?:([\w-]+)$", name)
    if not m or m.group(3) not in SPEC_FILES:
        continue  # not a resource flow (the gateway listener flow, the scheduler)
    path = m.group(2).replace("\\", "/")
    path = re.sub(r"\((\w+)\)", r"{\1}", path)
    code.add((m.group(3), m.group(1).upper(), path))

spec = set()
for cfg, fn in SPEC_FILES.items():
    d = yaml.safe_load(open(os.path.join(SPECS, fn)))
    for path, item in d["paths"].items():
        for method in item:
            if method in METHODS:
                spec.add((cfg, method.upper(), path))

missing_flow = sorted(spec - code)
missing_spec = sorted(code - spec)
for c, m, p in missing_flow:
    print(f"FAIL  spec operation without resource flow: {m} {p} ({c})")
for c, m, p in missing_spec:
    print(f"FAIL  resource flow without spec operation: {m} {p} ({c})")
print(f"{len(code)} resource flows, {len(spec)} spec operations, {len(missing_flow) + len(missing_spec)} differences")
sys.exit(1 if (missing_flow or missing_spec) else 0)

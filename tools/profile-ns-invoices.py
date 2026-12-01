#!/usr/bin/env python3
"""Profile which NetSuite invoice fields are populated on existing invoices, and which of those the integration does not send.

Read-only and offline. Inputs are exports you save from the SuiteQL tool (CSV or JSON, any column case):
  --header  SELECT * of recent invoices (one row per invoice)
  --lines   SELECT * of the lines of the same invoices (one row per line; main line and tax lines excluded)
  --out     CSV with one row per field: scope, field, populated_n, populated_pct, we_send, category, sample values

A value counts as "not populated" when it is empty, null, "F", "false" or zero, so unticked checkboxes and zero amounts
do not hide the fields people really fill in. Categories are a guess from the field name (Avalara, SuiteProjects Pro,
bundle, Coalfire custom, standard, system); the review of what to start populating is still a human decision.

Usage: python3 tools/profile-ns-invoices.py --header inv.csv --lines lines.csv --out profile.csv
"""
import argparse
import collections
import csv
import json
import re
import sys

# What the integration writes today (src/main/resources/dwl/prc-to-netsuite.dwl and modules/NetSuiteModel.dwl)
SENT_HEADER = {
    "customform", "tranid", "entity", "subsidiary", "currency", "exchangerate", "trandate", "duedate", "otherrefnum",
    "custbody_cfs_sosrvordernum", "custbodycustbody_inv_sonum", "custbody_ava_disable_tax_calculation", "externalid",
}
MAPPED_NOT_FED_HEADER = {  # the NetSuite mapping supports them, but the process layer never supplies a value
    "startdate", "enddate", "memo", "terms", "job", "custbody_cfs_customer_contract_nbr", "custbody_cfs_cust_invoice_recipient",
}
SENT_LINE = {
    "item", "memo", "quantity", "rate", "taxcode", "location", "custcol_ava_udf1", "custcol_certinia_line_id",
}
MAPPED_NOT_FED_LINE = {  # config or mapping exists, no Certinia source yet
    "class", "department", "custcol_spp_po", "custcol_ava_item",
}
SYSTEM = {
    "id", "createddate", "lastmodifieddate", "createdby", "lastmodifiedby", "status", "total", "taxtotal", "totalaftertaxes",
    "amountpaid", "amountremaining", "foreignamount", "netamount", "uniquekey", "linesequencenumber", "lineid",
    "type", "abbrevtype", "number", "transactionnumber", "posting", "postingperiod", "nexus", "source",
}


def kind_of(name):
    n = name.lower()
    if n in SYSTEM:
        return "system or derived"
    if re.match(r"cust(body|col)_ava_|^custbody_avalara", n) or "ava_" in n:
        return "Avalara (NetSuite fills)"
    if re.search(r"cust(body|col)_oa_|_oa_", n):
        return "SuiteProjects Pro legacy"
    if re.search(r"cust(body|col)_dcaa", n):
        return "DCAA bundle"
    if re.search(r"cust(body|col)_(cfs|acs)", n) or n.startswith("custbodycfs") or n.startswith("custcolcfs"):
        return "Coalfire custom"
    if n.startswith("cust"):
        return "other custom or bundle"
    return "standard NetSuite"


def empty(v):
    if v is None:
        return True
    s = str(v).strip()
    if s in ("", "F", "f", "false", "False", "null", "None"):
        return True
    try:
        return float(s) == 0.0
    except ValueError:
        return False


def read_rows(path):
    if path.lower().endswith(".json"):
        data = json.load(open(path))
        if isinstance(data, dict):
            data = data.get("items") or data.get("records") or data.get("data") or []
        rows = data
    else:
        rows = list(csv.DictReader(open(path, newline="", encoding="utf-8-sig")))
    return [{(k or "").strip().lower(): v for k, v in r.items()} for r in rows]


def profile(rows, scope, sent, notfed):
    n = len(rows)
    cols = collections.OrderedDict()
    for r in rows:
        for k in r:
            cols.setdefault(k, None)
    out = []
    for c in cols:
        vals = [r.get(c) for r in rows if not empty(r.get(c))]
        top = collections.Counter(str(v)[:40] for v in vals).most_common(3)
        status = "sent" if c in sent else ("mapped, no value supplied" if c in notfed else "no")
        out.append({
            "scope": scope, "field": c, "populated_n": len(vals),
            "populated_pct": round(100.0 * len(vals) / n, 1) if n else 0,
            "we_send": status, "category": kind_of(c),
            "sample_values": " | ".join(f"{v} ({k})" for v, k in top),
        })
    return n, out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--header", required=True)
    ap.add_argument("--lines", required=True)
    ap.add_argument("--out", required=True)
    a = ap.parse_args()

    hn, h = profile(read_rows(a.header), "header", SENT_HEADER, MAPPED_NOT_FED_HEADER)
    ln, l = profile(read_rows(a.lines), "line", SENT_LINE, MAPPED_NOT_FED_LINE)
    allrows = sorted(h + l, key=lambda r: (-r["populated_pct"], r["scope"], r["field"]))
    with open(a.out, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(allrows[0].keys()) if allrows else ["field"])
        w.writeheader()
        w.writerows(allrows)

    print(f"{hn} invoices, {ln} lines profiled; wrote {a.out}")
    for scope, rows in (("header", h), ("line", l)):
        gap = [r for r in rows if r["we_send"] != "sent" and r["populated_pct"] >= 5 and r["category"] != "system or derived"]
        gap.sort(key=lambda r: -r["populated_pct"])
        print(f"\n{scope} fields populated on 5% or more of rows that we do not send ({len(gap)}):")
        for r in gap[:40]:
            print(f"  {r['populated_pct']:5.1f}%  {r['field']:<44} {r['category']:<26} {r['we_send']:<26} {r['sample_values'][:60]}")


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Propose Salesforce Accounts for NetSuite customers that have no Salesforce Account Id (read-only, offline).

Inputs are two files you export yourself, so nothing here writes to NetSuite or Salesforce:
  --netsuite   CSV or JSON of NetSuite customers. Columns (any case): id, entityid, companyname, phone, email, url,
               subsidiary, datecreated. Only id and a name column (companyname or entityid) are required.
  --salesforce CSV of Salesforce Accounts: Id, Name, Phone, Website, BillingCity, BillingState, BillingCountry, Type
               (extra columns are ignored).
  --out        CSV of proposals, one row per NetSuite customer.

Matching, strongest first: normalised name (legal suffixes, punctuation and the "(CC)" suffix removed), then website or
email domain, then phone (last 10 digits), then fuzzy name. Every row gets a confidence (high, medium, low, none) and the
reasons; a person must review the file before anything is loaded into NetSuite.

Usage: python3 tools/match-ns-customers.py --netsuite ns.csv --salesforce accounts.csv --out proposals.csv
"""
import argparse
import collections
import csv
import difflib
import json
import re
import sys

SUFFIXES = {
    "inc", "incorporated", "llc", "llp", "lp", "ltd", "limited", "corp", "corporation", "co", "company", "plc", "pty",
    "gmbh", "ag", "sa", "bv", "nv", "ab", "oy", "as", "na", "dba", "the", "of", "and",
}
GENERIC_DOMAINS = {
    "gmail.com", "yahoo.com", "hotmail.com", "outlook.com", "aol.com", "icloud.com", "live.com", "msn.com",
    # Coalfire's own invoice mailboxes (invoicesmb@coalfire.com and similar) are stored as the customer contact email
    "coalfire.com",
}


def norm_name(s):
    s = (s or "").lower()
    s = re.sub(r"\(\s*cc\s*\)", " ", s)
    s = re.sub(r"\bcc\b$", " ", s)
    s = re.sub(r"&", " and ", s)
    s = re.sub(r"[^a-z0-9 ]+", " ", s)
    words = [w for w in s.split() if w not in SUFFIXES]
    return " ".join(words)


def domain(v):
    v = (v or "").strip().lower()
    if not v:
        return ""
    if "@" in v:
        v = v.split("@")[-1]
    v = re.sub(r"^[a-z]+://", "", v)
    v = v.split("/")[0].split("?")[0]
    v = re.sub(r"^www\d*\.", "", v)
    return "" if v in GENERIC_DOMAINS else v


def phone_key(v):
    d = re.sub(r"\D", "", v or "")
    return d[-10:] if len(d) >= 10 else ""


def read_rows(path):
    if path.lower().endswith(".json"):
        data = json.load(open(path))
        if isinstance(data, dict):
            data = data.get("items") or data.get("records") or data.get("data") or []
        rows = data
    else:
        rows = list(csv.DictReader(open(path, newline="", encoding="utf-8-sig")))
    return [{(k or "").strip().lower(): ("" if v is None else str(v)) for k, v in r.items()} for r in rows]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--netsuite", required=True)
    ap.add_argument("--salesforce", required=True)
    ap.add_argument("--out", required=True)
    a = ap.parse_args()

    ns = read_rows(a.netsuite)
    sf = read_rows(a.salesforce)

    by_name = collections.defaultdict(list)
    by_domain = collections.defaultdict(list)
    by_phone = collections.defaultdict(list)
    by_token = collections.defaultdict(set)
    accounts = []
    for i, r in enumerate(sf):
        n = norm_name(r.get("name"))
        acct = {
            "id": r.get("id", ""), "name": r.get("name", ""), "norm": n, "type": r.get("type", ""),
            "domain": domain(r.get("website")), "phone": phone_key(r.get("phone")),
            "city": r.get("billingcity", ""), "country": r.get("billingcountry", ""),
        }
        accounts.append(acct)
        if n:
            by_name[n].append(i)
            for t in n.split():
                if len(t) >= 4:
                    by_token[t].add(i)
        if acct["domain"]:
            by_domain[acct["domain"]].append(i)
        if acct["phone"]:
            by_phone[acct["phone"]].append(i)

    def show(idxs, n=3):
        return "; ".join(f"{accounts[i]['name']} [{accounts[i]['id']}]" for i in idxs[:n]) + (" ..." if len(idxs) > n else "")

    out_rows = []
    for r in ns:
        raw = r.get("companyname") or r.get("entityid") or ""
        is_cc = bool(re.search(r"\(\s*cc\s*\)|\bcc$", (r.get("entityid", "") + " " + raw).lower().strip()))
        n = norm_name(raw)
        n_alt = norm_name(r.get("entityid"))
        dom = domain(r.get("url")) or domain(r.get("email"))
        ph = phone_key(r.get("phone"))
        reasons, cands, mtype, conf = [], [], "none", "none"

        name_hits = list(dict.fromkeys((by_name.get(n, []) if n else []) + (by_name.get(n_alt, []) if n_alt and n_alt != n else [])))
        dom_hits = by_domain.get(dom, []) if dom else []
        ph_hits = by_phone.get(ph, []) if ph else []

        if len(name_hits) == 1:
            cands, mtype, conf = name_hits, "name-exact", "high"
            reasons.append("normalised name")
        elif len(name_hits) > 1:
            narrowed = [i for i in name_hits if (dom and accounts[i]["domain"] == dom) or (ph and accounts[i]["phone"] == ph)]
            if len(narrowed) == 1:
                cands, mtype, conf = narrowed, "name+contact", "high"
                reasons.append("normalised name, narrowed by domain or phone")
            else:
                cands, mtype, conf = name_hits, "name-ambiguous", "low"
                reasons.append(f"{len(name_hits)} accounts share the name")
        if not cands and len(dom_hits) == 1:
            cands, mtype, conf = dom_hits, "domain", "medium"
            reasons.append("website or email domain")
        if not cands and len(dom_hits) > 1:
            cands, mtype, conf = dom_hits, "domain-ambiguous", "low"
            reasons.append(f"{len(dom_hits)} accounts share the domain")
        if not cands and len(ph_hits) == 1:
            cands, mtype, conf = ph_hits, "phone", "medium"
            reasons.append("phone")
        if not cands and n:
            pool = set()
            for t in n.split():
                if len(t) >= 4:
                    pool |= by_token.get(t, set())
            scored = sorted(
                ((difflib.SequenceMatcher(None, n, accounts[i]["norm"]).ratio(), i) for i in pool),
                reverse=True,
            )[:3]
            good = [i for s, i in scored if s >= 0.86]
            if good:
                cands, mtype, conf = good, "fuzzy", "low"
                reasons.append("fuzzy name " + ", ".join(f"{s:.2f}" for s, i in scored if s >= 0.86))
        if cands and dom and accounts[cands[0]]["domain"] == dom and mtype in ("name-exact", "fuzzy"):
            reasons.append("domain also matches")
            if mtype == "fuzzy":
                conf = "medium"
        best = accounts[cands[0]] if cands else None
        out_rows.append({
            "ns_id": r.get("id", ""), "ns_entityid": r.get("entityid", ""), "ns_companyname": r.get("companyname", ""),
            "ns_subsidiary": r.get("subsidiary", ""), "ns_is_cc": "yes" if is_cc else "",
            "ns_phone": r.get("phone", ""), "ns_domain": dom,
            "match_type": mtype, "confidence": conf, "reasons": "; ".join(reasons),
            "note": "internal or intercompany customer? check" if "coalfire" in n or "accordion" in n else "",
            "sf_account_id": best["id"] if best else "", "sf_name": best["name"] if best else "",
            "sf_type": best["type"] if best else "", "sf_domain": best["domain"] if best else "",
            "sf_city": best["city"] if best else "", "sf_country": best["country"] if best else "",
            "other_candidates": show(cands[1:], 3) if len(cands) > 1 else "",
        })

    # two NetSuite customers (for example Inc and "(CC)") on one Account is expected; report it
    per_account = collections.Counter(o["sf_account_id"] for o in out_rows if o["sf_account_id"] and o["confidence"] in ("high", "medium"))
    for o in out_rows:
        o["shared_account_count"] = per_account.get(o["sf_account_id"], "") if o["sf_account_id"] else ""

    with open(a.out, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(out_rows[0].keys()) if out_rows else ["ns_id"])
        w.writeheader()
        w.writerows(out_rows)

    c = collections.Counter(o["confidence"] for o in out_rows)
    t = collections.Counter(o["match_type"] for o in out_rows)
    print(f"{len(out_rows)} NetSuite customers against {len(accounts)} Salesforce accounts")
    print("confidence:", dict(c))
    print("match type:", dict(t))
    print("accounts shared by 2+ netsuite customers:", sum(1 for k, v in per_account.items() if v > 1))
    print("wrote", a.out)


if __name__ == "__main__":
    sys.exit(main())

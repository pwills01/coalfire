#!/usr/bin/env python3
"""Reference client for POST /prc-workday-skills/api/v1/skill-loads.

Standard library only. It shows the parts that matter: building rows, splitting a snapshot into
batches, sending them one at a time, retrying only what is safe to retry, and keeping the exceptions.
Adapt it to the existing middleware (the Snowpark session, logging, scheduling); do not run it in
production as is.

  MULE_BASE_URL   https://<host>/prc-workday-skills/api/v1      (no trailing slash)
  MULE_APIM_ID    the X-APIM-ID shared secret for that environment (never commit it)

  python3 example_client.py --file samples/01-dry-run-creates.json            # dry run (default)
  python3 example_client.py --file rows.json --live                           # writes to Certinia
"""
import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request
import uuid

BATCH_SIZE = 500          # the API accepts up to 1000 rows per call
MAX_ATTEMPTS = 5
TIMEOUT_SECONDS = 120

# Rows come from the same view the SPP job reads. Do NOT filter on API_METHOD and do NOT apply the
# "limit 100": Mule needs the full snapshot and decides create, update or unchanged itself.
# SKILL_LEVEL must reach the API as a JSON number (cast it); EMPLOYEE_ID must stay a string.
# Language rows (category '(PSA)Language') are included; their level is the SPP language level, 1 to 4.
# Work Experience, Government Clearance and Location are left out until their handling is decided.
SNOWFLAKE_QUERY = """
SELECT  EMPLOYEE_ID                       AS employee_id,
        WORKDAY_SKILL_CATEGORY            AS category,
        SPP_SKILL_NAME                    AS skill_name,
        SKILL_ITEM                        AS workday_skill_name,
        TRY_TO_DOUBLE(SKILL_LEVEL::string) AS level
FROM    CFS_OPENAIR.INTEGRATIONS.WORKDAY_SKILLS
WHERE   WORKDAY_SKILL_CATEGORY LIKE '(PSA%'
AND     WORKDAY_SKILL_CATEGORY NOT LIKE '(PSA%Inactive%'
AND     WORKDAY_SKILL_CATEGORY NOT IN ('(PSA)Work Experience', '(PSA)Government Clearance', '(PSA)Location')
"""


def to_row(r):
    """One Snowflake row (dict-like, lower-case keys) -> one API row."""
    row = {
        "employeeId": str(r["employee_id"]).strip(),
        "category": r["category"],
        "skillName": r["skill_name"],
        "level": float(r["level"]),
    }
    if r.get("workday_skill_name"):
        row["workdaySkillName"] = r["workday_skill_name"]
    return row


def fetch_rows(session):
    """With the existing Snowpark session: rows = fetch_rows(self.session)."""
    return [to_row({k.lower(): v for k, v in rec.as_dict().items()}) for rec in session.sql(SNOWFLAKE_QUERY).collect()]


def post_batch(base_url, api_key, body, correlation_id):
    """POST one batch. Retries connection errors, timeouts and 503 only; anything else is final."""
    req = urllib.request.Request(
        base_url.rstrip("/") + "/skill-loads",
        data=json.dumps(body).encode(),
        method="POST",
        headers={"Content-Type": "application/json", "X-APIM-ID": api_key, "X-Correlation-ID": correlation_id},
    )
    delay = 2
    for attempt in range(1, MAX_ATTEMPTS + 1):
        try:
            with urllib.request.urlopen(req, timeout=TIMEOUT_SECONDS) as resp:
                return json.load(resp)
        except urllib.error.HTTPError as e:
            detail = e.read().decode(errors="replace")
            if e.code == 503 and attempt < MAX_ATTEMPTS:        # Certinia unavailable: retryable
                time.sleep(delay); delay *= 2
                continue
            # 400 = bad body (fix the data), 401 = wrong X-APIM-ID, 500 = report with the correlationId
            raise RuntimeError(f"HTTP {e.code} for batch {body.get('batch')}: {detail}") from None
        except (urllib.error.URLError, TimeoutError):
            if attempt == MAX_ATTEMPTS:
                raise
            time.sleep(delay); delay *= 2


def send_snapshot(rows, base_url, api_key, dry_run=True, run_id=None, batch_size=BATCH_SIZE):
    """Send a full snapshot in sequential batches (never in parallel). Returns (totals, exceptions)."""
    run_id = run_id or time.strftime("snowflake-%Y%m%dT%H%M%S")
    batches = [rows[i:i + batch_size] for i in range(0, len(rows), batch_size)] or []
    totals, exceptions = {}, []
    for n, chunk in enumerate(batches, start=1):
        body = {"runId": run_id, "dryRun": dry_run, "batch": {"number": n, "of": len(batches)}, "rows": chunk}
        result = post_batch(base_url, api_key, body, f"{run_id}-{n}-{uuid.uuid4().hex[:8]}")
        for k, v in result["summary"].items():
            totals[k] = totals.get(k, 0) + v
        for kind in ("creates", "updates"):
            for k, v in result["written"][kind].items():
                if k != "errors":
                    totals[f"{kind}_{k}"] = totals.get(f"{kind}_{k}", 0) + v
        exceptions.extend(result["exceptions"])
        print(f"batch {n}/{len(batches)}: {result['summary']}", file=sys.stderr)
    return totals, exceptions


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--file", required=True, help="JSON file: either a request body ({rows: [...]}) or a plain list of rows")
    ap.add_argument("--live", action="store_true", help="dryRun=false: writes to Certinia (default is a dry run)")
    args = ap.parse_args()
    data = json.load(open(args.file))
    rows = data["rows"] if isinstance(data, dict) else data
    totals, exceptions = send_snapshot(rows, os.environ["MULE_BASE_URL"], os.environ["MULE_APIM_ID"], dry_run=not args.live)
    print(json.dumps({"totals": totals, "exceptionCount": len(exceptions)}, indent=2))
    if exceptions:
        json.dump(exceptions, open("exceptions.json", "w"), indent=2)
        print("exceptions written to exceptions.json", file=sys.stderr)


if __name__ == "__main__":
    main()

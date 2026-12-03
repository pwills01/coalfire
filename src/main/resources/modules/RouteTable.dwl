%dw 2.0
/**
 * Route table for api-gateway-flow. One entry per operation of the prc-* OAS specs (src/main/resources/api).
 * It replaces the APIkit resource flows (api-resources.xml, removed): the gateway resolves the request here and
 * flow-refs the sub-flow named in `flow`, so a route costs no licensed flow.
 *
 *   api      first path segment, /{api}/api/v1/...
 *   method   HTTP method
 *   path     path after /{api}/api/v1, {param} = one segment (the value becomes vars.route.id)
 *   op       value of vars.route.op (read by the sub-flows and the response log)
 *   flow     sub-flow to call
 *   body     null for no body, "required" or "optional" for a JSON object body
 *   required top-level fields that must be present (the spec's `required`)
 *   allowed  when set, the only fields accepted (the spec's additionalProperties: false)
 *
 * Keep it in step with the specs: tools/check-api-specs.py compares method, path, required and allowed.
 */
import drop from dw::core::Arrays

var table = [
	{ api: "prc-invoice-to-ledger", method: "GET",  path: "/health",                   op: "health",             flow: "common-health-subflow",                 body: null },
	{ api: "prc-invoice-to-ledger", method: "POST", path: "/invoice-exports",          op: "prc.start",          flow: "prc-start-export-subflow",              body: "required", required: ["trigger", "documentType"] },
	{ api: "prc-invoice-to-ledger", method: "GET",  path: "/invoice-exports/{runId}",  op: "prc.get",            flow: "prc-get-export-run-subflow",            body: null },

	{ api: "prc-workday-skills",    method: "POST", path: "/skill-loads",              op: "workday.skills.load", flow: "prc-workday-skills-run-subflow",       body: "required", required: ["rows"] },

	{ api: "prc-fx-rates",          method: "POST", path: "/syncs",                    op: "fx.sync.start",      flow: "prc-fx-rates-start-subflow",            body: "required" },
	{ api: "prc-fx-rates",          method: "GET",  path: "/syncs/{runId}",            op: "fx.sync.get",        flow: "prc-fx-rates-get-subflow",              body: null },

	{ api: "prc-payment-status",    method: "POST", path: "/syncs",                    op: "ps.sync.start",      flow: "prc-payment-status-start-subflow",      body: "required" },
	{ api: "prc-payment-status",    method: "GET",  path: "/syncs/{runId}",            op: "ps.sync.get",        flow: "prc-payment-status-get-subflow",        body: null },

	{ api: "prc-revenue-journal",   method: "POST", path: "/postings",                 op: "rj.posting.start",   flow: "prc-revenue-journal-start-subflow",     body: "required", required: ["period"] },
	{ api: "prc-revenue-journal",   method: "GET",  path: "/postings/{runId}",         op: "rj.posting.get",     flow: "prc-revenue-journal-get-subflow",       body: null },

	{ api: "prc-project-sync",      method: "POST", path: "/project-syncs",            op: "pj.sync.start",      flow: "prc-project-sync-start-subflow",        body: "optional" },

	// CRTN-234/245 Emburse to Certinia expense import. The run report is read by the shared get-run sub-flow.
	{ api: "prc-expense-import",    method: "POST", path: "/expense-imports",          op: "expense.start",      flow: "prc-expense-import-start-subflow",      body: "required",
	  allowed: ["dryRun", "lookbackDays", "trigger", "requestedBy", "reportIds", "employeeIds", "projectKeys", "lineStatuses", "milestoneKeys"] },
	{ api: "prc-expense-import",    method: "GET",  path: "/expense-imports/{runId}",  op: "expense.get",        flow: "prc-get-export-run-subflow",            body: null },

	// CRTN-265/246 Certinia to Emburse project feed. The run report is read by the shared get-run sub-flow.
	{ api: "prc-project-feed",      method: "POST", path: "/feed-runs",                op: "feed.start",         flow: "prc-project-feed-start-subflow",        body: "required",
	  allowed: ["dryRun", "mode", "projectIds", "milestoneIds", "trigger", "requestedBy"] },
	{ api: "prc-project-feed",      method: "GET",  path: "/feed-runs/{runId}",        op: "feed.get",           flow: "prc-get-export-run-subflow",            body: null }
]

fun segments(p: String): Array<String> = (p splitBy "/") filter ($ != "")

// the part of the request path after /{api}/api/v1
fun rest(requestPath: String): Array<String> = segments(requestPath) drop 3

// true when every segment of the pattern is a {param} or equals the request segment
fun matches(pattern: Array<String>, parts: Array<String>): Boolean =
	sizeOf(pattern) == sizeOf(parts) and
	isEmpty((pattern zip parts) filter (pr) -> not ((pr[0] startsWith "{") or pr[0] == pr[1]))

/**
 * Returns { route, id } for a known operation, otherwise { error: "NOT_FOUND" | "METHOD_NOT_ALLOWED", allow }.
 * A path that exists under another method is METHOD_NOT_ALLOWED, like APIkit.
 */
fun resolve(api: String, method: String, requestPath: String) = do {
	var parts = rest(requestPath)
	var onPath = table filter ((e) -> e.api == api and matches(segments(e.path), parts))
	var hit = onPath filter ($.method == method)
	---
	if (not isEmpty(hit)) do {
		var entry = hit[0]
		var param = (segments(entry.path) zip parts) filter (pr) -> pr[0] startsWith "{"
		---
		{ route: entry, id: if (isEmpty(param)) null else param[0][1] }
	}
	else if (not isEmpty(onPath)) { error: "METHOD_NOT_ALLOWED", allow: (onPath map $.method) distinctBy $ }
	else { error: "NOT_FOUND" }
}

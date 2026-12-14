%dw 2.0
// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (new file)
/**
 * From decisions (AllocationLifecycle::decide) and the Emburse bulk answers to the outcomes and the run report.
 * Business rejects are outcomes (FAILED with a reason), not Mule exceptions.
 *
 * Counts invariant: received = sent + closed + wouldSend + wouldClose + unchanged + held + skipped + failed
 */

fun clip(v, max: Number) = do {
	var s = (v default "") as String
	---
	if (sizeOf(s) > max) s[0 to max - 1] else s
}

// results = Emburse ApiResponse list: { allocationId, result: SUCCESS|FAIL|DRY_RUN, errorMessage }
fun finalize(decisions, results, dryRun: Boolean, writeActive: Boolean) =
	decisions map ((d) ->
		if (d.outcome != "PENDING") d
		else if (not writeActive)
			d update {
				case .outcome -> if (d.closed) "WOULD_CLOSE" else "WOULD_SEND"
				case .reason -> if (dryRun) d.reason else "WRITE_DISABLED"
			}
		else do {
			var r = (results default []) filter ((x) -> x.allocationId == d.allocationId)
			---
			if (isEmpty(r)) d update { case .outcome -> "FAILED"  case .reason -> "NO_RESULT" }
			else if (r[0].result == "SUCCESS") d update { case .outcome -> if (d.closed) "CLOSED" else "SENT" }
			else d update { case .outcome -> "FAILED"  case .reason -> clip(r[0].errorMessage default "Emburse rejected the allocation", 200) }
		}
	)

// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (requested milestones that the query did not return, 2026-12-11)
// A BY_ID run can name milestones that the query leaves out (not a revenue milestone, or not found). Without a result they would stay
// "Queued" in Salesforce, so each one gets a SKIPPED outcome. Compared on the first 15 characters (15 and 18 character ids are the same record).
fun notReturned(req, records, cfg) = do {
	var requested = if ((cfg.granularity == "MILESTONE") and (req.mode == "BY_ID")) (req.milestoneIds default []) else []
	var found = (records default []) map ((r) -> (r.Id as String)[0 to 14])
	var why = if (isEmpty(cfg.revenueMilestoneNameSuffix default "")) "MILESTONE_NOT_FOUND" else "NOT_REVENUE_MILESTONE"
	---
	((requested filter ((id) -> not (found contains (id as String)[0 to 14]))) distinctBy $) map ((id) -> {
		recordId: id, key: id, outcome: "SKIPPED", reason: why
	})
}
// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (requested milestones that the query did not return, 2026-12-11)

fun countOf(outcomes, name) = sizeOf(outcomes filter ((o) -> o.outcome == name))

fun counts(outcomes) = {
	received: sizeOf(outcomes),
	sent: countOf(outcomes, "SENT"),
	closed: countOf(outcomes, "CLOSED"),
	wouldSend: countOf(outcomes, "WOULD_SEND"),
	wouldClose: countOf(outcomes, "WOULD_CLOSE"),
	unchanged: countOf(outcomes, "UNCHANGED"),
	held: countOf(outcomes, "HELD"),
	skipped: countOf(outcomes, "SKIPPED"),
	failed: countOf(outcomes, "FAILED")
}

// Reasons that come with a send that still went through (2026-12-14): the allocation was sent, but data is missing and a person should fix it
fun noticeReasons() = ["APPROVER_OMITTED", "RESOURCE_ID_MISSING"]
fun reasons(outcomes) =
	(outcomes filter ((o) -> (o.reason != null) and ((["HELD", "SKIPPED", "FAILED"] contains o.outcome) or ((["SENT", "WOULD_SEND"] contains o.outcome) and (noticeReasons() contains o.reason)))))
		groupBy ((o) -> o.reason) mapObject ((v, k) -> (k): sizeOf(v))

fun exceptions(outcomes) =
	(outcomes filter ((o) -> ["HELD", "FAILED"] contains o.outcome))
		map ((o) -> { key: o.key, recordId: o.recordId, outcome: o.outcome, reason: o.reason })

// Records whose send succeeded in a real run: their hash is saved so the next run can say UNCHANGED
fun toRemember(outcomes) = outcomes filter ((o) -> ["SENT", "CLOSED"] contains o.outcome)

// One entry per record of the run for the Salesforce Project Sync console (key, recordId, outcome, reason only), capped
fun reportOutcomes(outcomes, max: Number) = do {
	var all = (outcomes default []) map ((o) -> { key: o.key, recordId: o.recordId, outcome: o.outcome, reason: o.reason })
	---
	if (sizeOf(all) > max) all[0 to max - 1] else all
}

// The report saved in Run_State_Store under the runId and returned by GET /feed-runs/{runId}
// outcomesMax caps the outcomes list (allocationSync.reportOutcomesMax); outcomesTotal is always the full count
fun runState(runId, status, req, cfg, writeActive: Boolean, startedAt, finishedAt, outcomes, runError, outcomesMax: Number = 2000, people = null) = do {
	var ex = exceptions(outcomes default [])
	---
	{
		runId: runId,
		status: status,
		dryRun: req.dryRun,
		writeActive: writeActive,
		mode: req.mode,
		granularity: cfg.granularity,
		trigger: req.trigger,
		startedAt: startedAt,
		finishedAt: finishedAt,
		counts: counts(outcomes default []),
		reasons: reasons(outcomes default []),
		exceptionsTotal: sizeOf(ex),
		exceptions: if (sizeOf(ex) > 1000) ex[0 to 999] else ex,
		outcomesTotal: sizeOf(outcomes default []),
		outcomes: reportOutcomes(outcomes, outcomesMax),
		(error: runError) if (runError != null)
		// CRTN-265/246 - Sudarshan - persons and person entities of this run (PersonMap::section), absent when the people step is off
		, (personSync: people) if (people != null)
	}
}
// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed

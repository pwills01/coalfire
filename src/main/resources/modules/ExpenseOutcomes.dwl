%dw 2.0
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (new file)
/**
 * Run counts and the reconciliation invariant.
 * outcomes: array of { lineKey, outcome, reason } where outcome is one of
 * CREATED, UPDATED, SKIPPED_DUPLICATE, EXCLUDED, REJECTED, FAILED.
 * received = created + updated + skippedDuplicate + excluded + rejected + failed
 */
fun countOf(outcomes, name) = sizeOf(outcomes filter ($.outcome == name))

fun counts(outcomes) = do {
	var list = outcomes default []
	var c = {
		created: countOf(list, "CREATED"),
		updated: countOf(list, "UPDATED"),
		// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (ADJUSTED outcome, 2026-11-24)
		adjusted: countOf(list, "ADJUSTED"), // an imported line whose amount changed in Emburse: offset line plus new version (batch 2b)
		// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (ADJUSTED outcome, 2026-11-24)
		skippedDuplicate: countOf(list, "SKIPPED_DUPLICATE"),
		excluded: countOf(list, "EXCLUDED"),
		rejected: countOf(list, "REJECTED"),
		failed: countOf(list, "FAILED")
	}
	---
	{ received: sizeOf(list) } ++ c ++ {
		invariantHolds: sizeOf(list) == (c.created + c.updated + c.adjusted + c.skippedDuplicate + c.excluded + c.rejected + c.failed)
	}
}

// Rejects and exclusions grouped by reason code, for the run report
fun byReason(outcomes) = do {
	var problems = (outcomes default []) filter ($.outcome == "REJECTED" or $.outcome == "EXCLUDED" or $.outcome == "FAILED")
	var reasons = (problems map (p) -> (p.reason default "UNKNOWN") as String) distinctBy $
	---
	reasons reduce ((r, acc = {}) -> acc ++ { (r): sizeOf(problems filter ((p) -> ((p.reason default "UNKNOWN") as String) == r)) })
}

// Watermark may advance only when nothing FAILED
fun mayAdvanceWatermark(outcomes) = countOf(outcomes default [], "FAILED") == 0
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration

%dw 2.0
import modules::AllocationMap
// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (new file)
/**
 * Open or closed, and what to do about it. State based: the desired state is recomputed from the CURRENT Certinia
 * record on every run (an event only says "look at this record"), then compared with what was last sent.
 *
 * Closed (first match wins; every list is a property, FQ-04 is open and these are assumed defaults):
 *   PROJECT_STAGE_<x>              Stage is in allocationSync.closeOnProjectStages (default Completed, Canceled)
 *   PROJECT_INACTIVE               Active is false
 *   PROJECT_CLOSED_FOR_EXPENSE     Closed for Expense Entry is true
 *   PROJECT_NOT_SENDABLE           allocationSync.useSendFlag and the Send to Third-Party Expenses formula is false
 *   MILESTONE_CLOSED_FOR_EXPENSE   (granularity MILESTONE) milestone Closed for Expense Entry is true
 *   MILESTONE_STATUS_<x>           (granularity MILESTONE) status is in allocationSync.closeOnMilestoneStatuses
 * A field that is not configured, or whose value is null, never closes anything.
 *
 * decide returns one item per record:
 *   { recordId, key, clientNumber, allocationId, outcome, reason, closed, hash, allocation }
 *   outcome PENDING = send it (AllocationOutcomes turns PENDING into SENT, CLOSED, WOULD_SEND, WOULD_CLOSE or FAILED);
 *   HELD (a person must decide or the data is incomplete), SKIPPED (nothing to do), UNCHANGED (same as last sent).
 * prior = { hash, closed } of the last successful send, or null.
 */

fun listOf(csv) = if (isEmpty(csv default "")) [] else ((csv as String) splitBy ",") map trim($)
fun inCsv(v, csv) = (v != null) and (listOf(csv) contains trim(v as String))

fun projectCloseReason(rec, cfg) = do {
	var stage = AllocationMap::pf(rec, cfg, cfg.stageField)
	var active = AllocationMap::pf(rec, cfg, cfg.activeField)
	var closedExp = AllocationMap::pf(rec, cfg, cfg.closedForExpenseField)
	var send = AllocationMap::pf(rec, cfg, cfg.sendFlagField)
	---
	if (inCsv(stage, cfg.closeOnProjectStages)) "PROJECT_STAGE_" ++ upper((stage as String) replace " " with "_")
	else if (active == false) "PROJECT_INACTIVE"
	else if (closedExp == true) "PROJECT_CLOSED_FOR_EXPENSE"
	else if (cfg.useSendFlag and (send == false)) "PROJECT_NOT_SENDABLE"
	else null
}

fun milestoneCloseReason(rec, cfg) =
	if (not AllocationMap::onMilestone(cfg)) null
	else do {
		var status = AllocationMap::pathGet(rec, cfg.milestoneStatusField)
		var closedExp = AllocationMap::pathGet(rec, cfg.milestoneClosedForExpenseField)
		---
		if (closedExp == true) "MILESTONE_CLOSED_FOR_EXPENSE"
		else if (inCsv(status, cfg.closeOnMilestoneStatuses)) "MILESTONE_STATUS_" ++ upper((status as String) replace " " with "_")
		else null
	}

fun closeReason(rec, cfg) = projectCloseReason(rec, cfg) default milestoneCloseReason(rec, cfg)

fun item(rec, key, client, outcome, reason, closed, hash, allocation) = {
	recordId: rec.Id default null,
	key: key default (rec.Id default null),
	clientNumber: client,
	allocationId: if ((key != null) and (client != null)) key ++ "_" ++ client else null,
	outcome: outcome,
	reason: reason,
	closed: closed,
	hash: hash,
	allocation: allocation
}

fun decide(rec, cfg, prior, runNow) = do {
	var key = AllocationMap::keyOf(rec, cfg)
	var client = AllocationMap::clientNumberOf(rec, cfg)
	var why = closeReason(rec, cfg)
	var closed = why != null
	var alloc = AllocationMap::toAllocation(rec, cfg, closed, runNow)
	// 2026-12-14: a close whose date is not in Certinia (no Actual Date, no project End Date) carries the run time. The run time must not change the hash (the close would be sent again every day), so such a close is hashed without closedDate.
	var hashBody = if (closed and AllocationMap::blank(AllocationMap::closedDateSource(rec, cfg))) (alloc - "closedDate") else alloc
	var h = AllocationMap::hashOf(hashBody)
	// 2026-12-14 (QA test): Emburse does not reopen an allocation when closedDate is left out; an empty closedDate does. Only a reopen carries it (the hash is of the body without it, so open allocations are not re-sent).
	var reopening = (not closed) and (prior != null) and (prior.closed == true)
	var sendAlloc = if (reopening) (alloc ++ { closedDate: "" }) else alloc
	// 2026-12-14: onMissingApprover OMIT still sends the allocation (without udaPersons) but now says so: reason APPROVER_OMITTED (no approver on the milestone, or the approver has no Employee ID)
	var approverOmitted = ((cfg.personsEnabled default false) == true) and (not AllocationMap::blank(cfg.approverIdField)) and (AllocationMap::approverId(rec, cfg) == null)
	// 2026-12-14: an assigned resource without an id is left out of filterTerms1; the allocation still goes, and says so (RESOURCE_ID_MISSING)
	var resourcesMissing = AllocationMap::resourcesWithoutId(rec, cfg) > 0
	var sendReason = if (why != null) why else (if (approverOmitted) "APPROVER_OMITTED" else (if (resourcesMissing) "RESOURCE_ID_MISSING" else null))
	---
	if (AllocationMap::blank(key)) item(rec, null, client, "HELD", "KEY_MISSING", false, null, null)
	else if (AllocationMap::blank(client)) item(rec, key, null, "HELD", "CLIENT_MISSING", false, null, null)
	// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (type and approver holds, 2026-12-11)
	else if ((not AllocationMap::blank(cfg.typeField)) and (AllocationMap::typeCodeOf(rec, cfg) == null)) item(rec, key, client, "HELD", "TYPE_UNKNOWN", false, null, null)
	else if (((cfg.onMissingApprover default "OMIT") == "HOLD") and ((cfg.personsEnabled default false) == true) and (not AllocationMap::blank(cfg.approverIdField)) and (AllocationMap::approverId(rec, cfg) == null)) item(rec, key, client, "HELD", "APPROVER_MISSING", false, null, null)
	// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (type and approver holds, 2026-12-11)
	else if (closed and (prior == null) and (not cfg.closeUnknown)) item(rec, key, client, "SKIPPED", "NOT_OPEN_NOT_SENT", true, null, null)
	else if ((not closed) and (prior != null) and (prior.closed == true) and (cfg.reopenPolicy == "HOLD")) item(rec, key, client, "HELD", "REOPEN_NOT_CONFIRMED", false, null, null)
	else if ((prior != null) and (prior.hash == h) and (prior.closed == closed)) item(rec, key, client, "UNCHANGED", null, closed, h, null)
	else item(rec, key, client, "PENDING", sendReason, closed, h, sendAlloc)
}

// One decision per record. A key used by more than one record is HELD DUPLICATE_KEY for all of them (never guess which wins).
// req (optional, the run request) switches on the sweep for milestones that left Certinia (vanishedItems).
fun decideAll(records, cfg, state, runNow, req = null) = do {
	var keys = records map ((r) -> AllocationMap::keyOf(r, cfg))
	var counts = (keys filter (not AllocationMap::blank($))) groupBy ((k) -> k) mapObject ((v, k) -> (k): sizeOf(v))
	var decided = records map ((r) -> do {
		var k = AllocationMap::keyOf(r, cfg)
		var dup = (not AllocationMap::blank(k)) and ((counts[k as String] default 0) > 1)
		var prior = if (AllocationMap::blank(k)) null else state[("alloc:" ++ k)]
		---
		if (dup) item(r, k, AllocationMap::clientNumberOf(r, cfg), "HELD", "DUPLICATE_KEY", false, null, null)
		else decide(r, cfg, prior, runNow)
	})
	---
	if (req == null) decided else (decided ++ vanishedItems(records, state, cfg, req, runNow))
}

// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (milestones that left Certinia, 2026-12-14)
// Open allocations this feed sent that Certinia no longer returns (the milestone was deleted, or renamed so it is no longer a revenue milestone) are closed.
// Only in a full run (mode ALL, no scopeWhere) that read at least one record and fewer than maxRecords (so the list is complete). More than maxVanishedClose
// at once is HELD (VANISHED_TOO_MANY), never closed: a wrong query must not close the workforce. A state entry without the allocation snapshot
// (sent before 2026-12-14) is left alone: there is nothing to build the close from. cfg.closeVanished switches it off.
fun vanishedItems(records, state, cfg, req, runNow) = do {
	var max = (cfg.maxRecords default 0) as Number
	var complete = ((cfg.closeVanished default false) == true) and (req.mode == "ALL") and AllocationMap::blank(cfg.scopeWhere) and (max > 0) and (not isEmpty(records)) and (sizeOf(records) < max)
	var present = (records map ((r) -> AllocationMap::keyOf(r, cfg))) filter (not AllocationMap::blank($))
	var entries = ((state default {}) pluck ((v, k) -> { name: (k as String), prior: v })) filter ((e) -> e.name startsWith "alloc:")
	var gone = ((entries map ((e) -> { key: e.name[6 to -1], prior: e.prior })) filter ((e) -> (e.prior.closed != true) and (e.prior.allocation != null) and not (present contains e.key)))
	var limit = (cfg.maxVanishedClose default 25) as Number
	---
	if (not complete) []
	else gone map ((e) -> do {
		var snap = e.prior.allocation
		---
		if (sizeOf(gone) > limit) item({ Id: e.key }, e.key, snap.clientNumber, "HELD", "VANISHED_TOO_MANY", false, null, null)
		else item({ Id: e.key }, e.key, snap.clientNumber, "PENDING", "MILESTONE_NOT_IN_CERTINIA", true, AllocationMap::hashOf(snap), snap ++ { closedDate: AllocationMap::closedDateText(null, cfg, runNow) })
	})
}
// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (milestones that left Certinia, 2026-12-14)
// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed

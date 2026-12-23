%dw 2.0
import every from dw::core::Arrays
import divideBy from dw::core::Arrays
import modules::AllocationMap
// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (persons and person entities, new file, 2026-12-11)
/**
 * Certinia resource (Contact) -> Emburse person and person entities. Pure functions, unit tested in
 * src/test/munit/project-feed-person-test-suite.xml. Every source field, constant and switch comes from the personSync.*
 * properties through `cfg` (dwl/prc-person-sync-config.dwl): a later client confirmation is a property change, not a code change.
 *
 * Flow of one run (prc-project-feed-people-subflow): the people a run of milestones needs (approver + assigned resources, as Paylocity ids)
 *   -> Contact query -> decide (this module) -> POST /v4/persons/batch and PATCH status Deleted -> person entities -> allocations.
 * Outcomes per person: SENT, DELETED, WOULD_SEND, WOULD_DELETE, UNCHANGED, HELD, SKIPPED, FAILED.
 * Outcomes per person's entities: SYNCED, WOULD_SYNC, UNCHANGED, SKIPPED, FAILED.
 * Names, e-mail addresses and ids are never logged or put in the run report (only the Paylocity id, which the run report needs to be useful).
 */

fun blank(v) = AllocationMap::blank(v)
fun str(v) = if (v == null) null else trim(v as String)
fun get(rec, path) = AllocationMap::pathGet(rec, path)
fun validId(id) = (id default "") matches /^[A-Za-z0-9._-]{1,60}$/
// Emburse error text can quote an e-mail address; the run report must not hold one
fun maskEmail(v) = ((v default "") as String) replace /[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+/ with "<email>"
fun clip(v, max: Number) = do {
	var s = (v default "") as String
	---
	if ((max > 0) and (sizeOf(s) > max)) s[0 to max - 1] else s
}

// ---- reading the Contacts -----------------------------------------------------------------------------------------
fun fieldNames(cfg) = (["Id"] ++ ([cfg.personIdField, cfg.firstNameField, cfg.lastNameField, cfg.emailField, cfg.currencyField,
	cfg.titleField, cfg.activeField, cfg.inactiveField, cfg.practiceCodeField, cfg.costCodeField] filter (not blank($)))) distinctBy $

// ids: Paylocity ids that passed validId (own query, never external text). Result: { invalid, soql }
fun soql(cfg, ids) = do {
	var fields = fieldNames(cfg)
	var bad =
		if (not AllocationMap::isIdentifier(cfg.contactObject)) "personSync.contactObject is not a valid API name"
		else if (blank(cfg.personIdField)) "personSync.personIdField is required"
		else if (not (fields every AllocationMap::isFieldPath($))) "a personSync field name is not a valid API name"
		else if (not (ids every validId($))) "a person id has characters that are not allowed"
		else null
	---
	{
		invalid: bad,
		soql: if (bad != null) null
			else "SELECT " ++ (fields joinBy ", ") ++ " FROM " ++ cfg.contactObject ++ " WHERE " ++ cfg.personIdField ++ " IN " ++ AllocationMap::inList(ids) ++ " ORDER BY Id"
	}
}

fun idChunks(ids, size: Number) = if (isEmpty(ids)) [] else (ids divideBy (if (size < 1) 150 else size))

// ---- the person ----------------------------------------------------------------------------------------------------
// Active unless the resource is flagged inactive. A blank flag never makes a person inactive.
fun isActive(rec, cfg) = do {
	var a = if (blank(cfg.activeField)) null else get(rec, cfg.activeField)
	var i = if (blank(cfg.inactiveField)) null else get(rec, cfg.inactiveField)
	---
	(a != false) and (i != true)
}

// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (legacy person map, FQ-80, 2026-12-23)
// legacyMap (default {}) is vars.legacyPersonMap built by sys-certinia-get-legacy-person-map-subflow from Emburse_Legacy_Person_Map__mdt.
// Emburse ignores a PATCH of personUniqueId, so an existing Emburse person can never be re-keyed through the API: a resource whose Emburse
// identity differs from its current Employee_ID__c must be addressed by that legacy identity, found first by Employee_ID__c, then by e-mail.
// A resource not in the map sends its current Employee_ID__c as before (a genuinely new person, or one already keyed correctly).
fun personUniqueIdFor(rec, cfg, legacyMap) = do {
	var id = str(get(rec, cfg.personIdField))
	var email = str(get(rec, cfg.emailField))
	var byEmployeeId = ((legacyMap default {}).byEmployeeId default {})[(id default "") as String]
	var byEmail = if (email == null) null else ((legacyMap default {}).byEmail default {})[lower(email)]
	---
	byEmployeeId default (byEmail default id)
}
// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (legacy person map, FQ-80, 2026-12-23)

// The body of POST /v4/persons/batch (one element). Empty values are left out (an empty array or value can give a 400). Fixed key order, so the hash is stable.
fun toPerson(rec, cfg, legacyMap = {}) = do {
	var email = str(get(rec, cfg.emailField))
	var currency = str(get(rec, cfg.currencyField))
	var title = str(get(rec, cfg.titleField))
	var obj = {
		personUniqueId: personUniqueIdFor(rec, cfg, legacyMap),
		firstName: str(get(rec, cfg.firstNameField)),
		lastName: str(get(rec, cfg.lastNameField)),
		username: email,
		primaryEmailAddress: email,
		primaryCurrency: currency,
		status: cfg.statusActive,
		numberFormat: cfg.numberFormat,
		defaultMosaic: cfg.defaultMosaic,
		title: if (title == null) null else clip(title, (cfg.maxTitleLength default "255") as Number),
		vatLocation: if ((currency != null) and (currency == cfg.vatLocationCurrency)) cfg.vatLocation else null
	}
	---
	obj filterObject ((v, k) -> (v != null) and not ((v is String) and isEmpty(v)))
}

fun requiredMissing(person) =
	["personUniqueId", "firstName", "lastName", "username", "primaryEmailAddress", "primaryCurrency"] filter ((k) -> person[k] == null)

// replaces outcome (and reason) on a decision; a plain ++ would add a second key with the same name
fun patched(d, patch) = ((d - "outcome") - "reason") ++ patch

fun item(id, outcome, reason, action, body, hash, status) = {
	personUniqueId: id,
	outcome: outcome,
	reason: reason,
	action: action,
	body: body,
	hash: hash,
	status: status
}

// prior = { hash, status } of the last successful send, or null.
// action UPSERT = POST /v4/persons/batch, PATCH = PATCH /v4/persons/{id} with status Deleted, null = nothing to send.
fun decideOne(id, contacts, cfg, prior, legacyMap = {}) = do {
	var rec = (contacts filter ((c) -> str(get(c, cfg.personIdField)) == id))[0]
	var active = if (rec == null) true else isActive(rec, cfg)
	var person = if (rec == null) {} else toPerson(rec, cfg, legacyMap)
	var missing = requiredMissing(person)
	var deleteBody = { status: cfg.statusInactive }
	var deleteHash = AllocationMap::hashOf(deleteBody)
	var hash = AllocationMap::hashOf(person)
	---
	if (not validId(id)) item(id, "HELD", "PERSON_ID_INVALID", null, null, null, null)
	else if (rec == null) item(id, "HELD", "PERSON_NOT_FOUND", null, null, null, null)
	else if (not active)
		(if ((prior != null) and (prior.status == cfg.statusInactive) and (prior.hash == deleteHash)) item(id, "UNCHANGED", null, null, null, deleteHash, cfg.statusInactive)
		else if ((prior == null) and (cfg.inactiveWithoutPrior == "SKIP")) item(id, "SKIPPED", "INACTIVE_NOT_SENT", null, null, null, null)
		else item(id, "PENDING", null, "PATCH", deleteBody, deleteHash, cfg.statusInactive))
	else if (not isEmpty(missing)) item(id, "HELD", "PERSON_DATA_MISSING", null, null, null, null)
	else if (sizeOf(person.username as String) > ((cfg.maxUsernameLength default "50") as Number)) item(id, "HELD", "PERSON_USERNAME_TOO_LONG", null, null, null, null)
	else if ((prior != null) and (prior.status == cfg.statusActive) and (prior.hash == hash)) item(id, "UNCHANGED", null, null, null, hash, cfg.statusActive)
	else item(id, "PENDING", null, "UPSERT", person, hash, cfg.statusActive)
}

// state = object keyed "person:<id>" -> { hash, status }
fun decideAll(ids, contacts, cfg, state, legacyMap = {}) = (ids distinctBy $) map ((id) -> decideOne(id, contacts, cfg, state[("person:" ++ id)], legacyMap))

// results = per person { personUniqueId, result: SUCCESS|FAIL, errorMessage } (batch answer, and one per PATCH)
fun finalize(decisions, results, dryRun: Boolean, writeActive: Boolean) =
	decisions map ((d) ->
		if (d.outcome != "PENDING") d
		else if (not writeActive)
			patched(d, { outcome: (if (d.action == "PATCH") "WOULD_DELETE" else "WOULD_SEND"), reason: (if (dryRun) null else "WRITE_DISABLED") })
		else do {
			var r = (results default []) filter ((x) -> x.personUniqueId == d.personUniqueId)
			---
			if (isEmpty(r)) patched(d, { outcome: "FAILED", reason: "NO_RESULT" })
			else if (r[0].result == "SUCCESS") patched(d, { outcome: (if (d.action == "PATCH") "DELETED" else "SENT") })
			else patched(d, { outcome: "FAILED", reason: clip(maskEmail(r[0].errorMessage default "Emburse rejected the person"), 200) })
		}
	)

fun toRemember(outcomes) = outcomes filter ((o) -> ["SENT", "DELETED"] contains o.outcome)

// ---- person entities -----------------------------------------------------------------------------------------------
fun subsidiaryCode(rec, cfg) = do {
	var currency = str(get(rec, cfg.currencyField))
	var pairs = if (blank(cfg.subsidiaryByCurrency)) []
		else ((cfg.subsidiaryByCurrency as String) splitBy ",") map ((e) -> do {
			var kv = e splitBy "="
			---
			{ c: trim(kv[0] default ""), v: trim(kv[1] default "") }
		})
	var hit = (pairs filter ((x) -> (x.c == currency) and not isEmpty(x.v)))[0]
	---
	if (hit == null) null else hit.v
}

// SUBSIDIARY from the currency table, PRACTICE and COST from their configured fields. A missing code means no entity of that type (pushed later when it is filled).
fun desiredEntities(rec, cfg) = ([
	{ entityTypeCode: cfg.entityTypeSubsidiary, entityCode: subsidiaryCode(rec, cfg) },
	{ entityTypeCode: cfg.entityTypePractice, entityCode: str(get(rec, cfg.practiceCodeField)) },
	{ entityTypeCode: cfg.entityTypeCost, entityCode: str(get(rec, cfg.costCodeField)) }
] filter (not blank($.entityCode))) map ((e) -> { roleName: cfg.entityRoleName, entityTypeCode: e.entityTypeCode, entityCode: e.entityCode as String })

// One decision per person that was sent, kept or is about to be sent as Active. state = object keyed "entities:<id>" -> { hash }
fun entityDecisions(personItems, contacts, cfg, state) =
	(personItems filter ((p) -> (["SENT", "WOULD_SEND", "UNCHANGED"] contains p.outcome) and (p.status == cfg.statusActive))) map ((p) -> do {
		var rec = (contacts filter ((c) -> str(get(c, cfg.personIdField)) == p.personUniqueId))[0]
		var desired = if (rec == null) [] else desiredEntities(rec, cfg)
		var h = AllocationMap::hashOf(desired)
		var prior = state[("entities:" ++ p.personUniqueId)]
		// a person created in this very run has no entities yet: the read of its entities is skipped (Emburse answers that read with a 500)
		var createdNow = (p.outcome == "SENT") and (p.action == "UPSERT")
		// 2026-12-14: a currency without a subsidiary code (EUR in QA: the entity exists in PROD only) is reported as a warning, never silently dropped. The other entities still go.
		var warn = if ((rec != null) and (subsidiaryCode(rec, cfg) == null)) { warning: "SUBSIDIARY_NOT_MAPPED" } else {}
		---
		if (isEmpty(desired)) { personUniqueId: p.personUniqueId, outcome: "SKIPPED", reason: "NO_ENTITY_CODES", desired: [], hash: null } ++ warn
		else if ((prior != null) and (prior.hash == h)) { personUniqueId: p.personUniqueId, outcome: "UNCHANGED", reason: null, desired: desired, hash: h } ++ warn
		else { personUniqueId: p.personUniqueId, outcome: "PENDING", reason: null, desired: desired, hash: h, createdNow: createdNow } ++ warn
	})

// TODO(VERIFY) the answer of GET /v4/persons/{id}/person-entities is not specified (the spec says only "object"): a plain list, or an object
// holding the list (any key), is accepted, and the id of a person entity may be called personEntityId or id.
fun entityList(resp) =
	if (resp is Array) resp
	else if (resp is Object) ((resp pluck ((v) -> v)) filter ((v) -> v is Array))[0] default []
	else []
fun entityIdOf(c) = (c.personEntityId default c.id) as String default null

// What to call for one person: current = GET /v4/persons/{id}/person-entities. POST a missing type, PUT a changed code, never DELETE.
fun plan(desired, current) = desired map ((d) -> do {
	var c = (entityList(current) filter ((x) -> x.entityTypeCode == d.entityTypeCode))[0]
	---
	if (c == null) { op: "POST", entityTypeCode: d.entityTypeCode, personEntityId: null, body: d }
	else if (str(c.entityCode) == d.entityCode) { op: "NONE", entityTypeCode: d.entityTypeCode, personEntityId: entityIdOf(c), body: d }
	else { op: "PUT", entityTypeCode: d.entityTypeCode, personEntityId: entityIdOf(c), body: d }
})

// results = per call { personUniqueId, entityTypeCode, op, result: SUCCESS|FAIL|NONE, errorMessage }
fun finalizeEntities(decisions, results, dryRun: Boolean, writeActive: Boolean) =
	decisions map ((d) ->
		if (d.outcome != "PENDING") d
		else if (not writeActive) patched(d, { outcome: "WOULD_SYNC", reason: (if (dryRun) null else "WRITE_DISABLED") })
		else do {
			var r = (results default []) filter ((x) -> x.personUniqueId == d.personUniqueId)
			var failed = r filter ((x) -> x.result == "FAIL")
			---
			if (not isEmpty(failed)) patched(d, { outcome: "FAILED", reason: clip(maskEmail(failed[0].errorMessage default "Emburse rejected the entity"), 200) })
			else patched(d, { outcome: "SYNCED" })
		}
	)

fun entitiesToRemember(outcomes) = outcomes filter ((o) -> o.outcome == "SYNCED")

// ---- look up before writing (CRTN-265/246, 2026-12-14) --------------------------------------------------------------
// Best practice for an upsert against a system that may already hold the record under another key: READ first (by the Certinia id, then by e-mail), then
// UPDATE (PATCH, only the changed fields), RE-KEY (PATCH of the person found by e-mail, sending the new personUniqueId) or CREATE (POST batch). A person that
// is the same in Emburse is left alone (UNCHANGED, reason ALREADY_IN_EMBURSE). Reads happen only in a real run (personWriteActive).
fun sameText(a, b) = lower(trim((a default "") as String)) == lower(trim((b default "") as String))
// The persons inside an answer: a plain list, one person, or an object holding the list (any key). Not specified by the API, so tolerant (TODO(VERIFY)).
fun personsIn(resp) =
	if (resp is Array) resp
	else if (resp is Object) (if (resp.personUniqueId != null) [resp] else (((resp pluck ((v) -> v)) filter ((v) -> v is Array))[0] default []))
	else []
fun idText(p) = if (p == null) null else (if (p.personUniqueId == null) null else trim(p.personUniqueId as String))
// GET /v4/persons/{id}: the person when the answer is 200 and it is that person, else null
fun foundById(id, status, resp) = (if (status == 200) (personsIn(resp) filter ((p) -> sameText(idText(p), id)))[0] else null) default null
fun emailQueryPath(email) = "/v4/persons?emailAddress=" ++ dw::core::URL::encodeURIComponent((email default "") as String)
// GET /v4/persons?emailAddress=...: the person with that e-mail and a DIFFERENT id, else null
fun foundByEmail(id, email, status, resp) =
	(if (status == 200) (personsIn(resp) filter ((p) -> sameText(p.primaryEmailAddress default p.username, email) and not sameText(idText(p), id)))[0] else null) default null
// the fields of body that differ from what Emburse holds (PATCH sends only these)
fun diffBody(body, existing) = (body default {}) filterObject ((v, k) -> not sameText(existing[k], v))
// lookup = { personUniqueId, byId, byEmail } (persons found in Emburse or null). Result: the decision, now UPDATE, REID, a hold, unchanged, or still UPSERT (create).
fun resolveOne(d, lookup, cfg) =
	if ((d.outcome != "PENDING") or (d.action != "UPSERT") or (lookup == null)) d
	else if (lookup.byId != null) do {
		var changed = diffBody(d.body - "personUniqueId", lookup.byId)
		---
		if (isEmpty(changed)) item(d.personUniqueId, "UNCHANGED", "ALREADY_IN_EMBURSE", null, null, d.hash, d.status)
		else (d - "action" - "body") ++ { action: "UPDATE", body: changed, pathId: d.personUniqueId, via: "UPDATE" }
	}
	else if (lookup.byEmail != null)
		(if (cfg.reidByPatch == true)
			(d - "action" - "body") ++ { action: "REID", body: diffBody(d.body, lookup.byEmail), pathId: idText(lookup.byEmail), via: "REID" }
		else item(d.personUniqueId, "HELD", "PERSON_EXISTS_UNDER_OTHER_ID", null, null, null, null))
	else d
fun resolveAll(decisions, lookups, cfg) = decisions map ((d) -> resolveOne(d, ((lookups default []) filter ((l) -> l.personUniqueId == d.personUniqueId))[0], cfg))

// ---- report --------------------------------------------------------------------------------------------------------
fun outcomeCounts(outcomes) = ({ received: sizeOf(outcomes) } ++ ((outcomes groupBy ((o) -> o.outcome)) mapObject ((v, k) -> (k): sizeOf(v))))

fun reasonCounts(outcomes) =
	(outcomes filter ((o) -> (["HELD", "SKIPPED", "FAILED"] contains o.outcome) and (o.reason != null))) groupBy ((o) -> o.reason) mapObject ((v, k) -> (k): sizeOf(v))

// One section of the run report (no names, no e-mail addresses)
fun section(outcomes) = do {
	var list = outcomes default []
	var ex = list filter ((o) -> ["HELD", "FAILED"] contains o.outcome)
	---
	{
		counts: outcomeCounts(list),
		reasons: reasonCounts(list),
		// warnings: a person or entity that went through but is incomplete (for example SUBSIDIARY_NOT_MAPPED), counted per warning
		warnings: ((list filter ((o) -> o.warning != null)) groupBy ((o) -> o.warning)) mapObject ((v, k) -> (k): sizeOf(v)),
		via: ((list filter ((o) -> o.via != null)) groupBy ((o) -> o.via)) mapObject ((v, k) -> (k): sizeOf(v)),
		exceptions: (if (sizeOf(ex) > 500) ex[0 to 499] else ex) map ((o) -> { personUniqueId: o.personUniqueId, outcome: o.outcome, reason: o.reason })
	}
}
// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (persons and person entities, new file, 2026-12-11)

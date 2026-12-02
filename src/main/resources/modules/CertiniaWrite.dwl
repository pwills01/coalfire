%dw 2.0
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (new file)
/**
 * Helpers for writing expense records to Certinia (Salesforce).
 */

// Write guard: real writes are allowed only when the Salesforce token URL matches the sandbox pattern
// (certinia_guard.allowedWriteHostPattern). An empty pattern allows nothing.
fun guardAllows(url, pattern) =
	if (isEmpty(pattern default "")) false
	else (url default "") matches (pattern as Regex)

/**
 * One normalized result per input record, in the same order (Salesforce answers in request order).
 * records:  the records that were sent
 * items:    result.items from the Salesforce upsert (null when nothing was sent)
 * extField: external ID field name (used to report the key)
 * dryRun:   true = nothing was sent; every record reports successful with dryRun true
 */
fun results(records, items, extField, dryRun) =
	(records default []) map (r, i) -> do {
		var it = (items default [])[i]
		// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (bulk upsert errors come as it.exception, 2026-11-18)
		// The Salesforce connector's bulk upsert reports a failed record as { successful: false, exception: { message } }
		// ("<text> <STATUS_CODE>"), not as errors[]. Read errors[] first, then the exception, so the reason is never blank.
		var excMsg = it.exception.message default null
		var excCode = if (excMsg == null) null else (((excMsg as String) match /.*\s([A-Z][A-Z_]{4,})$/)[1] default "EXCEPTION")
		// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (bulk upsert errors come as it.exception, 2026-11-18)
		---
		{
			key: r[extField],
			successful: if (dryRun) true else (it.successful default false),
			created: if (dryRun) null else (it.created default null),
			id: if (dryRun) null else (it.id default null),
			errorCode: if (dryRun) null else (it.errors[0].statusCode default excCode),
			errorMessage: if (dryRun) null else (it.errors[0].message default excMsg),
			dryRun: dryRun
		}
	}
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (date fields as Date, 2026-11-18)
/**
 * The Salesforce connector rejects a plain string for a date field (INVALID_TYPE_ON_FIELD_IN_RECORD,
 * "Expense Date: value not of required type"). Fields whose API name ends in "Date__c" and whose value looks like
 * yyyy-MM-dd are sent as DataWeave Dates. Everything else is passed through unchanged.
 */
fun typedRecords(records) =
	(records default []) map (r) -> (r mapObject ((v, k) ->
		if (((k as String) endsWith "Date__c") and (v is String) and ((v as String) matches /^\d{4}-\d{2}-\d{2}$/))
			{ (k): (v as Date {format: "yyyy-MM-dd"}) }
		else { (k): v }))
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (date fields as Date, 2026-11-18)

// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration

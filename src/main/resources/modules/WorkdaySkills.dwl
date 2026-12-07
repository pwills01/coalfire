%dw 2.0
/**
 * Workday skill rows from the middleware -> Certinia pse__Skill_Certification_Rating__c.
 * Business rules live here once. Anything configurable arrives in `props` (built by
 * dwl/workday-props.dwl from Mule properties), because modules cannot call Mule::p.
 *
 * rows (request body, see api/prc-workday-skills.oas.yaml):
 *   { employeeId, category, skillName, level, workdaySkillName?, sourceKey? }
 *   skillName is the middleware's mapped name (SPP_SKILL_NAME); level is the raw Workday 2-5,
 *   or the SPP language level 1-4 for the Language category.
 * props: { ratingMap, languageRatingMap, approvalStatus, allowUpdate }
 *
 * The middleware's WORKDAY_SKILLS view already applies the category and level filters, and the
 * same rules are applied here again so a different caller cannot write bad rows:
 *   - category starts "(PSA", excluding Inactive categories
 *   - levels 0 and 1 (and blank) are ignored, except in a Language category (see below)
 *   - Language categories: levels 1-4 (Beginner, Intermediate, Expert (Fluent), Native) are kept and use
 *     their own rating map (props.languageRatingMap); level 0 is ignored; a level with no mapping is an exception
 *   - Workday employee ID with leading zeros removed = Contact.Employee_ID__c
 *   - skill name matched case-insensitively, trimmed; non-breaking spaces count as spaces (Workday PM
 *     names end in one, for example "Initiation and Planning")
 * Nothing is dropped silently: misses go to exceptions, rule-based skips are counted as ignored.
 * Writes are keyed on resource + skill because the rating object has no external ID (query-and-diff).
 * Not sent by the middleware and not used: OpenAir/SPP ids and API_METHOD (they describe OpenAir state).
 */
fun norm(s) = lower(trim(((s default "") as String) replace /[\u00A0\u2007\u202F]/ with " "))
fun stripZeros(id) = (trim((id default "") as String)) replace /^0+/ with ""
fun categoryOf(row) = row.category default ""
fun ratingOf(row) = do {
	var raw = trim((row.level default "") as String)
	---
	if (raw == "") 0 else floor(raw as Number)
}
fun isLanguage(row) = categoryOf(row) contains "Language"
fun isEligible(row) =
	(categoryOf(row) startsWith "(PSA")
	and (not (categoryOf(row) contains "Inactive"))
	and (ratingOf(row) >= (if (isLanguage(row)) 1 else 2))
fun ratingMapFor(row, props) = if (isLanguage(row)) props.languageRatingMap else props.ratingMap

fun pairKey(resourceId, skillId) = resourceId ++ "|" ++ skillId

fun plan(rows, resources, catalog, existing, props) = do {
	var resourceByEmp = (resources default []) groupBy (r) -> stripZeros(r.Employee_ID__c)
	var skillByName = (catalog default []) groupBy (c) -> norm(c.Name)
	var existingByPair = (existing default []) groupBy (e) -> pairKey(e.pse__Resource__c, e.pse__Skill_Certification__c)

	var received = rows default []
	var eligible = received filter (row) -> isEligible(row)

	var matched = eligible map (row) -> do {
		var resource = resourceByEmp[stripZeros(row.employeeId)][0]
		var skill = skillByName[norm(row.skillName)][0]
		var label = ratingMapFor(row, props)[ratingOf(row) as String]
		---
		{ row: row, resource: resource, skill: skill, rating: label }
	}

	var failed = matched filter (m) -> m.resource == null or m.skill == null or m.rating == null
	var ready = matched filter (m) -> m.resource != null and m.skill != null and m.rating != null

	// A worker/skill pair can appear twice in a batch: keep the highest rating.
	var pairs = (ready groupBy (m) -> pairKey(m.resource.Id, m.skill.Id)) pluck (group, key) -> do {
		var best = (group orderBy -ratingOf($.row))[0]
		---
		{ key: key, resourceId: best.resource.Id, skillId: best.skill.Id, rating: best.rating, sourceKey: best.row.sourceKey, duplicates: sizeOf(group) - 1 }
	}

	var withAction = pairs map (p) -> do {
		var current = existingByPair[p.key][0]
		---
		p ++ {
			existingId: current.Id,
			existingRating: current.pse__Rating__c,
			action: if (current == null) "CREATE" else if (current.pse__Rating__c == p.rating) "UNCHANGED" else "UPDATE"
		}
	}
	---
	{
		summary: {
			rowsReceived: sizeOf(received),
			ignored: sizeOf(received) - sizeOf(eligible),
			eligible: sizeOf(eligible),
			distinctWorkerSkillPairs: sizeOf(pairs),
			toCreate: sizeOf(withAction filter ($.action == "CREATE")),
			toUpdate: sizeOf(withAction filter ($.action == "UPDATE")),
			unchanged: sizeOf(withAction filter ($.action == "UNCHANGED")),
			exceptions: sizeOf(failed)
		},
		creates: (withAction filter ($.action == "CREATE")) map (p) -> {
			pse__Resource__c: p.resourceId,
			pse__Skill_Certification__c: p.skillId,
			pse__Rating__c: p.rating
		} ++ (if (isEmpty(props.approvalStatus default "")) {} else { pse__Approval_Status__c: props.approvalStatus }),
		updates: (withAction filter ($.action == "UPDATE")) map (p) -> {
			Id: p.existingId,
			pse__Rating__c: p.rating
		},
		// Updates overwrite ratings that may have been entered by hand (128 exist in staging, entered by hand),
		// so they are only written when allowUpdate is true. They are always counted and listed.
		updatePreview: (withAction filter ($.action == "UPDATE")) map (p) -> {
			ratingId: p.existingId, from: p.existingRating, to: p.rating, sourceKey: p.sourceKey
		},
		exceptions: failed map (m) -> {
			employeeId: m.row.employeeId,
			skillName: m.row.skillName,
			workdaySkillName: m.row.workdaySkillName,
			category: m.row.category,
			sourceKey: m.row.sourceKey,
			reason: if (m.resource == null) "No active Certinia resource for this Employee ID"
				else if (m.skill == null) "Skill not in Certinia catalog"
				else if (isLanguage(m.row)) "No Certinia rating mapped for language level " ++ (ratingOf(m.row) as String)
				else "No Certinia rating mapped for Workday rating " ++ (ratingOf(m.row) as String)
		}
	}
}

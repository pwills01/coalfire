%dw 2.0
output application/java
// Groups the Committed recognition lines into NetSuite journals: one journal per recognition transaction (header) and subsidiary, so a transaction
// has one journal number (decision of the Coalfire team, 9 Dec 2026). Lines of different projects sit on separate journal lines (project, class, location per line).
// Inputs: vars.rjHeaders, rjLines, rjProjects (by Id), rjCompanies ({byId, byName}), rjCompanySub (company Id -> subsidiary),
// rjGla (normalised GLA text -> {revenue, deferred}), rjPeriod, rjProps, rjRun.
var p = vars.rjProps
var run = vars.rjRun
// mode "reversal" (vars.rjMode) plans the reversing journals of Discarded/Replaced headers: the same lines with the amounts negated, one journal per
// header x subsidiary x project, dated in the reversal period (vars.rjRevPeriod, first day of run.reversalPeriod). Inputs are then rjRevHeaders and rjRevLines.
var rev = (vars.rjMode default "post") == "reversal"
var period = if (rev) vars.rjRevPeriod else vars.rjPeriod
var inHeaders = if (rev) (vars.rjRevHeaders default []) else (vars.rjHeaders default [])
var inLines = if (rev) (vars.rjRevLines default []) else (vars.rjLines default [])
var sign = if (rev) -1 else 1
var revDate = if (rev) (run.reversalPeriod ++ "-01") else ""
fun r2(n) = round(n * 100) / 100
fun idx(arr, field) = (arr groupBy ((x) -> x[field] as String)) mapObject ((v, k) -> { (k): v[0] })
// ids from numeric Salesforce fields can arrive as 756224.0: drop the ".0"
fun txt(v) = trim(((v default "") as String) replace /\.0+$/ with "")
fun norm(v) = lower(trim(((v default "") as String) replace /\s+/ with " "))
fun sumOf(a) = (a reduce ((x, acc = 0) -> acc + x))
fun uniq(a) = (a distinctBy ((x) -> x))

var headersById = idx(inHeaders, "Id")
// a header with no originating process (Certinia leaves it blank on ordinary recognition) is eligible
fun isEligible(h) = isEmpty(txt(h[p.hf.process])) or (p.eligibleProcesses contains txt(h[p.hf.process]))
var eligibleHeaders = inHeaders filter ((h) -> isEligible(h))
var skippedHeaders = inHeaders filter ((h) -> not isEligible(h))
var eligibleById = idx(eligibleHeaders, "Id")
var lines = inLines filter ((l) -> eligibleById[txt(l[p.lf.header])] != null)

var periodProblem =
	if (period == null) "PERIOD_NOT_FOUND"
	else if ((period.closed == "T") or (period.alllocked == "T")) "PERIOD_CLOSED"
	else null

var enriched = lines map ((l) -> do {
	var h = eligibleById[txt(l[p.lf.header])]
	// milestone lines have no project of their own: take it from the milestone
	var projectId = if (not isEmpty(txt(l[p.lf.project]))) txt(l[p.lf.project]) else txt(l[p.lf.milestoneRel][p.lf.milestoneProject])
	var proj = vars.rjProjects[projectId]
	var companyText = txt(l[p.lf.company])
	var companyFromLine = if (vars.rjCompanies.byId[companyText] != null) companyText else vars.rjCompanies.byName[norm(companyText)]
	var projectCompanyName = if ((proj == null) or isEmpty(p.pf.companyRel)) "" else txt(proj[p.pf.companyRel][p.pf.companyName])
	var companyId = if (companyFromLine != null) companyFromLine else vars.rjCompanies.byName[norm(projectCompanyName)]
	var subsidiary = if (companyId != null) vars.rjCompanySub[companyId] else null
	var gla = vars.rjGla[norm(l[p.lf.account])]
	var nsProject = if (proj == null) "" else txt(proj[p.pf.nsId])
	var practiceViaPractice = if ((proj == null) or isEmpty(p.pf.practiceRel)) "" else txt(proj[p.pf.practiceRel][p.pf.practiceClass])
	var practice = if (proj == null) "" else (if (not isEmpty(practiceViaPractice)) practiceViaPractice else txt(proj[p.pf.practice]))
	var costCenter = if (proj == null) "" else txt(proj[p.pf.costCenter])
	// home amount; when it is blank (single-currency orgs) the document amount stands in if the line is in the home currency
	var homeAmt = l[p.lf.amount]
	var amountOk = (homeAmt != null) or ((l[p.lf.amountDoc] != null) and (txt(l[p.lf.currency]) == p.homeCurrency))
	var amount = r2(((if (homeAmt != null) homeAmt else (l[p.lf.amountDoc] default 0)) as Number) * sign)
	var problems = []
		++ (if (not amountOk) ["MISSING_HOME_AMOUNT"] else [])
		++ (if (subsidiary == null) ["UNMAPPED_COMPANY"] else [])
		++ (if (gla == null) ["MISSING_ACCOUNT_MAPPING"] else [])
		++ (if ((isEmpty(nsProject)) or (isEmpty(practice))) ["MISSING_PROJECT_MAPPING"] else [])
	---
	{
		lineId: l.Id,
		headerId: h.Id,
		headerName: h.Name,
		headerStatus: txt(h[p.hf.status]),
		date: if (rev) revDate else txt(h[p.hf.recDate]),
		amount: amount,
		project: projectId,
		nsProject: nsProject,
		practice: practice,
		location: if (isEmpty(costCenter)) p.defaultLocation else costCenter,
		subsidiary: subsidiary,
		revenue: gla.revenue,
		deferred: gla.deferred,
		accountText: txt(l[p.lf.account]),
		companyText: companyText,
		linked: (not isEmpty(p.lf.link)) and (not isEmpty(txt(l[p.lf.link]))),
		linkedJournalId: if (isEmpty(p.lf.link)) "" else (((txt(l[p.lf.link]) match /.*[?&]id=(\d+).*/)[1]) default ""),
		problems: problems
	}
})

var groups = enriched groupBy ((l) -> (l.subsidiary default "NA") ++ "|" ++ l.headerId)

var journals = (groups pluck ((ls, key) -> do {
	var first = ls[0]
	var problemsBase = uniq(flatten(ls map ((l) -> l.problems))) ++ (if (periodProblem != null) [periodProblem] else [])
	// some lines already carry a journal link and some do not (a header posted by the earlier per-project grouping): sending it again would double count
	var partlyPosted = (not rev) and (not isEmpty(ls filter ((l) -> l.linked))) and (not isEmpty(ls filter ((l) -> not l.linked)))
	var problems = problemsBase ++ (if (partlyPosted) ["PARTIALLY_POSTED"] else [])
	var headerNames = uniq(ls map ((l) -> l.headerName)) orderBy ((n) -> n)
	var headerIds = uniq(ls map ((l) -> l.headerId))
	var pairs = ls filter ((l) -> isEmpty(l.problems)) groupBy ((l) -> l.revenue ++ "|" ++ l.deferred ++ "|" ++ l.project)
	var nsLines = flatten(pairs pluck ((pl, pk) -> do {
		var net = r2(sumOf(pl map ((l) -> l.amount)))
		var revAcc = pl[0].revenue
		var def = pl[0].deferred
		var lp = pl[0]
		---
		if (net == 0) []
		else if (net > 0) [
			{ account: revAcc, credit: net, role: "revenue", project: lp.project, nsProject: lp.nsProject, practice: lp.practice, location: lp.location },
			{ account: def, debit: net, role: "deferred", project: lp.project, nsProject: lp.nsProject, practice: lp.practice, location: lp.location }
		]
		else [
			{ account: revAcc, debit: abs(net), role: "revenue", project: lp.project, nsProject: lp.nsProject, practice: lp.practice, location: lp.location },
			{ account: def, credit: abs(net), role: "deferred", project: lp.project, nsProject: lp.nsProject, practice: lp.practice, location: lp.location }
		]
	}))
	var debitTotal = r2(sumOf(nsLines map ((x) -> x.debit default 0)))
	var creditTotal = r2(sumOf(nsLines map ((x) -> x.credit default 0)))
	// revenue booked in NetSuite, signed like the Certinia amount: credits to revenue minus debits to revenue
	var revenueEffect = r2(sumOf((nsLines filter ((x) -> x.role == "revenue")) map ((x) -> (x.credit default 0) - (x.debit default 0))))
	var allProblems = problems ++ (if ((isEmpty(problems)) and (abs(debitTotal - creditTotal) > 0.005)) ["UNBALANCED_JOURNAL"] else [])
	var ext = if (rev) (p.externalIdPrefix ++ "-REV-" ++ headerNames[0] ++ "-" ++ (first.subsidiary default "NA"))
		else (p.externalIdPrefix ++ "-" ++ (run.period replace "-" with "") ++ "-" ++ (first.subsidiary default "NA") ++ "-" ++ headerNames[0])
	var projectIds = uniq(ls map ((l) -> l.project))
	---
	{
		externalId: ext,
		subsidiary: first.subsidiary,
		project: if (sizeOf(projectIds) == 1) first.project else null,
		nsProject: if (sizeOf(projectIds) == 1) first.nsProject else null,
		practice: if (sizeOf(projectIds) == 1) first.practice else null,
		location: if (sizeOf(projectIds) == 1) first.location else null,
		projectCount: sizeOf(projectIds),
		projects: uniq(ls map ((l) -> { project: l.project, nsProject: l.nsProject })),
		linkedJournalIds: uniq((ls map ((l) -> l.linkedJournalId)) filter ((i) -> not isEmpty(i))),
		tranDate: ((ls map ((l) -> l.date)) orderBy ((d) -> d))[-1],
		kind: if (rev) "reversal" else "journal",
		periodId: if (period == null) null else (period.id as String),
		headerStatus: first.headerStatus,
		memo: if (rev) ("Reversal of " ++ headerNames[0] ++ " (" ++ first.headerStatus ++ ") / " ++ run.reversalPeriod)
			else (headerNames[0] ++ (if (sizeOf(headerNames) > 1) (" +" ++ (sizeOf(headerNames) - 1)) else "") ++ " / " ++ run.period),
		headerIds: headerIds,
		headerNames: headerNames,
		lineIds: ls map ((l) -> l.lineId),
		lineCount: sizeOf(ls),
		nsLines: nsLines,
		debitTotal: debitTotal,
		creditTotal: creditTotal,
		revenueEffect: revenueEffect,
		recognized: r2(sumOf(ls map ((l) -> l.amount))),
		problems: allProblems,
		problemLines: (ls filter ((l) -> not isEmpty(l.problems))) map ((l) -> { lineId: l.lineId, account: l.accountText, company: l.companyText, project: l.project, problems: l.problems }),
		allLinked: isEmpty(ls filter ((l) -> not l.linked)),
		action: if (not isEmpty(allProblems)) "error" else if ((not rev) and isEmpty(ls filter ((l) -> not l.linked))) "posted" else "post"
	}
})) orderBy ((j) -> j.externalId)

var subsetIds = (run.subsidiaryIds default [])
var scoped = if (isEmpty(subsetIds)) journals else (journals filter ((j) -> subsetIds contains (j.subsidiary default "")))
var postable = scoped filter ((j) -> j.action == "post")
// reversals are planned first and count against maxJournals
var revPosts = if (rev) 0 else sizeOf((vars.rjRevPlan.journals default []) filter ((j) -> j.action == "post"))
var limit = (run.maxJournals default p.maxJournals) as Number
var cap = if (run.dryRun) sizeOf(postable) else (if (rev) limit else (if (limit - revPosts < 0) 0 else (limit - revPosts)))
var postableIds = (postable filter ($$ < cap)) map ((j) -> j.externalId)
var finalJournals = scoped map ((j) -> if ((j.action == "post") and (not (postableIds contains j.externalId))) ((j - "action") ++ { action: "deferred" }) else j)

var finalByExt = idx(finalJournals, "externalId")
// every journal of the month (also those outside subsidiaryIds), so a header is only acknowledged when all its journals are done
var allActions = journals map ((j) -> {
	externalId: j.externalId,
	headerIds: j.headerIds,
	linkedJournalIds: j.linkedJournalIds,
	tranDate: j.tranDate,
	action: if (finalByExt[j.externalId] != null) finalByExt[j.externalId].action else if (j.action == "post") "open" else j.action
})
var headerLineCounts = enriched groupBy ((l) -> l.headerId)
var noLines = eligibleHeaders filter ((h) -> headerLineCounts[h.Id] == null)
var noLinesReason = if (rev) "NO_LINES_TO_REVERSE" else "NO_LINES"
---
{
	journals: finalJournals,
	skipped: (skippedHeaders map ((h) -> { id: h.Id, name: h.Name, process: txt(h[p.hf.process]), reason: "PROCESS_NOT_ELIGIBLE" }))
		++ (noLines map ((h) -> { id: h.Id, name: h.Name, process: txt(h[p.hf.process]), reason: noLinesReason })),
	summary: {
		headers: sizeOf(inHeaders),
		eligibleHeaders: sizeOf(eligibleHeaders),
		lines: sizeOf(lines),
		journals: sizeOf(finalJournals),
		toPost: sizeOf(finalJournals filter ((j) -> j.action == "post")),
		alreadyPosted: sizeOf(finalJournals filter ((j) -> j.action == "posted")),
		deferred: sizeOf(finalJournals filter ((j) -> j.action == "deferred")),
		errors: sizeOf(finalJournals filter ((j) -> j.action == "error")),
		skippedHeaders: sizeOf(skippedHeaders) + sizeOf(noLines),
		debitTotal: r2(sumOf(finalJournals filter ((j) -> j.action != "error") map ((j) -> j.debitTotal))),
		creditTotal: r2(sumOf(finalJournals filter ((j) -> j.action != "error") map ((j) -> j.creditTotal)))
	},
	allActions: allActions,
	period: period
}

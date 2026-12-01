%dw 2.0
output application/java
// Groups the Committed recognition lines into NetSuite journals: one journal per subsidiary x project x month.
// Inputs: vars.rjHeaders, rjLines, rjProjects (by Id), rjCompanies ({byId, byName}), rjCompanySub (company Id -> subsidiary),
// rjGla (normalised GLA text -> {revenue, deferred}), rjPeriod, rjProps, rjRun.
var p = vars.rjProps
var run = vars.rjRun
var period = vars.rjPeriod
fun r2(n) = round(n * 100) / 100
fun idx(arr, field) = (arr groupBy ((x) -> x[field] as String)) mapObject ((v, k) -> { (k): v[0] })
// ids from numeric Salesforce fields can arrive as 756224.0: drop the ".0"
fun txt(v) = trim(((v default "") as String) replace /\.0+$/ with "")
fun norm(v) = lower(trim(((v default "") as String) replace /\s+/ with " "))
fun sumOf(a) = (a reduce ((x, acc = 0) -> acc + x))
fun uniq(a) = (a distinctBy ((x) -> x))

var headersById = idx((vars.rjHeaders default []), "Id")
// a header with no originating process (Certinia leaves it blank on ordinary recognition) is eligible
fun isEligible(h) = isEmpty(txt(h[p.hf.process])) or (p.eligibleProcesses contains txt(h[p.hf.process]))
var eligibleHeaders = (vars.rjHeaders default []) filter ((h) -> isEligible(h))
var skippedHeaders = (vars.rjHeaders default []) filter ((h) -> not isEligible(h))
var eligibleById = idx(eligibleHeaders, "Id")
var lines = (vars.rjLines default []) filter ((l) -> eligibleById[txt(l[p.lf.header])] != null)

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
	var amount = r2((if (homeAmt != null) homeAmt else (l[p.lf.amountDoc] default 0)) as Number)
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
		date: txt(h[p.hf.recDate]),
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
		problems: problems
	}
})

var groups = enriched groupBy ((l) -> (l.subsidiary default "NA") ++ "|" ++ l.project)

var journals = (groups pluck ((ls, key) -> do {
	var first = ls[0]
	var problems = uniq(flatten(ls map ((l) -> l.problems))) ++ (if (periodProblem != null) [periodProblem] else [])
	var headerNames = uniq(ls map ((l) -> l.headerName)) orderBy ((n) -> n)
	var headerIds = uniq(ls map ((l) -> l.headerId))
	var pairs = ls filter ((l) -> isEmpty(l.problems)) groupBy ((l) -> l.revenue ++ "|" ++ l.deferred)
	var nsLines = flatten(pairs pluck ((pl, pk) -> do {
		var net = r2(sumOf(pl map ((l) -> l.amount)))
		var rev = pl[0].revenue
		var def = pl[0].deferred
		---
		if (net == 0) []
		else if (net > 0) [
			{ account: rev, credit: net, role: "revenue" },
			{ account: def, debit: net, role: "deferred" }
		]
		else [
			{ account: rev, debit: abs(net), role: "revenue" },
			{ account: def, credit: abs(net), role: "deferred" }
		]
	}))
	var debitTotal = r2(sumOf(nsLines map ((x) -> x.debit default 0)))
	var creditTotal = r2(sumOf(nsLines map ((x) -> x.credit default 0)))
	// revenue booked in NetSuite, signed like the Certinia amount: credits to revenue minus debits to revenue
	var revenueEffect = r2(sumOf((nsLines filter ((x) -> x.role == "revenue")) map ((x) -> (x.credit default 0) - (x.debit default 0))))
	var allProblems = problems ++ (if ((isEmpty(problems)) and (abs(debitTotal - creditTotal) > 0.005)) ["UNBALANCED_JOURNAL"] else [])
	var ext = p.externalIdPrefix ++ "-" ++ (run.period replace "-" with "") ++ "-" ++ (first.subsidiary default "NA") ++ "-" ++ (if (isEmpty(first.nsProject)) "X" else first.nsProject) ++ "-" ++ headerNames[0]
	---
	{
		externalId: ext,
		subsidiary: first.subsidiary,
		project: first.project,
		nsProject: first.nsProject,
		practice: first.practice,
		location: first.location,
		tranDate: ((ls map ((l) -> l.date)) orderBy ((d) -> d))[-1],
		memo: headerNames[0] ++ (if (sizeOf(headerNames) > 1) (" +" ++ (sizeOf(headerNames) - 1)) else "") ++ " / " ++ run.period,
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
		action: if (not isEmpty(allProblems)) "error" else if (isEmpty(ls filter ((l) -> not l.linked))) "posted" else "post"
	}
})) orderBy ((j) -> j.externalId)

var subsetIds = (run.subsidiaryIds default [])
var scoped = if (isEmpty(subsetIds)) journals else (journals filter ((j) -> subsetIds contains (j.subsidiary default "")))
var postable = scoped filter ((j) -> j.action == "post")
var cap = if (run.dryRun) sizeOf(postable) else (run.maxJournals default p.maxJournals)
var postableIds = (postable filter ($$ < cap)) map ((j) -> j.externalId)
var finalJournals = scoped map ((j) -> if ((j.action == "post") and (not (postableIds contains j.externalId))) ((j - "action") ++ { action: "deferred" }) else j)

var finalByExt = idx(finalJournals, "externalId")
// every journal of the month (also those outside subsidiaryIds), so a header is only acknowledged when all its journals are done
var allActions = journals map ((j) -> {
	externalId: j.externalId,
	headerIds: j.headerIds,
	tranDate: j.tranDate,
	action: if (finalByExt[j.externalId] != null) finalByExt[j.externalId].action else if (j.action == "post") "open" else j.action
})
var headerLineCounts = enriched groupBy ((l) -> l.headerId)
var noLines = eligibleHeaders filter ((h) -> headerLineCounts[h.Id] == null)
---
{
	journals: finalJournals,
	skipped: (skippedHeaders map ((h) -> { id: h.Id, name: h.Name, process: txt(h[p.hf.process]), reason: "PROCESS_NOT_ELIGIBLE" }))
		++ (noLines map ((h) -> { id: h.Id, name: h.Name, process: txt(h[p.hf.process]), reason: "NO_LINES" })),
	summary: {
		headers: sizeOf(vars.rjHeaders default []),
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

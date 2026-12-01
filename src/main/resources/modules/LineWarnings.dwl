%dw 2.0
import modules::CertiniaModel
/**
 * Gaps in the class / project data (modules/CertiniaModel.dwl toLine, headerProject). Missing class or project never
 * blocks an export unless netsuite.project.required is true: the document goes to NetSuite without it and the gap is
 * reported in the document result.
 */
fun warn(l, code, message) = { code: code, lineId: l.id, lineNumber: l.lineNumber, message: message }

fun forLines(lines) = flatten((lines default []) map (l) -> ([
	(if (l.projectId == null) warn(l, "PROJECT_MISSING", "No project reachable from this line (billing event item has no project), so no project is sent" ++ (if (l.netsuiteClassId == null) " and no class" else ", but the class comes from the line's Dimension 2"))
	 else if (l.netsuiteClassId == null) warn(l, "CLASS_MISSING", "No class: the line has no Dimension 2 Practice with a NetSuite class id, and project " ++ (l.projectName default l.projectId) ++ " has no Practice, or its Practice has no NetSuite class id; no class sent")
	 else null),
	(if (l.shipToAddress == null) null
	 else if (CertiniaModel::shipToEmpty(l.shipToAddress)) warn(l, "SHIP_TO_MISSING", "The line has no ship-to address, so NetSuite uses the customer's default shipping address for tax")
	 else if (not CertiniaModel::shipToComplete(l.shipToAddress)) warn(l, "SHIP_TO_INCOMPLETE", "The line ship-to address is incomplete (street, city, state, postal code and country are all needed), so none is sent and NetSuite uses the customer's default shipping address for tax")
	 else null),
	(if (l.projectId != null and l.projectNetsuiteId == null) warn(l, "NS_PROJECT_MISSING", "Project " ++ (l.projectName default l.projectId) ++ " has no NetSuite project id") else null)
] filter ($ != null)))

// Header level (no line): the header Project has no NetSuite id, or the document has no project anywhere
fun forHeader(d) = [
	(if (d.project != null and d.project.netsuiteId == null)
		{ code: "HEADER_PROJECT_NOT_IN_NETSUITE", lineId: null, lineNumber: null, message: "Header project " ++ (d.project.name default d.project.id) ++ " has no NetSuite project id" }
	 else if (d.project == null and isEmpty((d.lines default []) filter ($.projectId != null)))
		{ code: "NO_PROJECT", lineId: null, lineNumber: null, message: "The document has no project on the header or on any line, so no project is sent" }
	 else null)
] filter ($ != null)

fun forDocument(d) = forHeader(d) ++ forLines(d.lines)

// Projects without a NetSuite id that block the document when netsuite.project.required is true. Empty = fine.
// A line is covered when it has its own NetSuite project id or the header project has one.
fun missingProjects(d) = do {
	var headerOk = d.project.netsuiteId != null
	var headerGap = if (d.project != null and d.project.netsuiteId == null) [(d.project.name default d.project.id) as String] else []
	var lineGaps = if (headerOk) [] else ((d.lines default []) filter ($.projectNetsuiteId == null) map ((l) -> (if (l.projectId == null) ("line " ++ ((l.lineNumber default l.id) as String) ++ " (no project)") else ((l.projectName default l.projectId) as String))))
	---
	(headerGap ++ lineGaps) distinctBy $
}

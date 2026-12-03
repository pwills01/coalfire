%dw 2.0
import every, divideBy from dw::core::Arrays
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (new file)
/**
 * Builds the SOQL for "find these records by an external key" lookups.
 * spec = {
 *   object:     "Contact"                       Salesforce object API name (from config, validated)
 *   fields:     ["Id", "Employee_ID__c"]        fields to return (validated)
 *   keyField:   "Employee_ID__c"                field matched against keys (validated)
 *   keys:       ["E1", "E2"]                    values to look up (escaped, never concatenated raw)
 *   extraWhere: "pse__Is_Resource__c = true"    optional, written by our own code only, never external data
 * }
 * Keys are split into chunks (import.lookupChunkSize) so a query never gets too long.
 */

// Salesforce API names: letters, digits, underscore. Anything else is refused (SOQL injection guard)
fun isIdentifier(name) = (name default "") matches /^[A-Za-z][A-Za-z0-9_]*$/

// SOQL string literal: escape backslash first, then the single quote
fun quote(value) = "'" ++ (((value as String) replace "\\" with "\\\\") replace "'" with "\\'") ++ "'"

// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (parent field in a SELECT, 2026-12-01)
// A returned field may also be one parent field (Parent__r.Field), e.g. pse__Salesforce_User__r.IsActive. Object and keyField stay plain names.
fun isFieldPath(name) = (name default "") matches /^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)?$/
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (parent field in a SELECT, 2026-12-01)

fun invalidReason(spec) =
	if (not isIdentifier(spec.object)) "object is not a valid API name"
	else if (not isIdentifier(spec.keyField)) "keyField is not a valid API name"
	else if (isEmpty(spec.fields default []) or not ((spec.fields default []) every isFieldPath($))) "fields must be valid API names"
	else null

// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (ExpenseAdjust prefix lookup, 2026-11-25)
// spec.likePrefix = true: every key also matches the lines that start with it (key LIKE 'key%'), so adjustment lines <key>~A1-USD, <key>~V1 are found.
// LIKE wildcards in a key (% and _) are escaped.
fun quoteLike(value) = "'" ++ (((((value as String) replace "\\" with "\\\\") replace "'" with "\\'") replace "%" with "\\%") replace "_" with "\\_") ++ "%'"
fun keyCondition(spec, chunk) =
	if (spec.likePrefix default false)
		"(" ++ ((chunk map ((k) -> spec.keyField ++ " LIKE " ++ quoteLike(k))) joinBy " OR ") ++ ")"
	else spec.keyField ++ " IN (" ++ ((chunk map quote($)) joinBy ",") ++ ")"
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (ExpenseAdjust prefix lookup, 2026-11-25)

fun soqlFor(spec, chunk) =
	"SELECT " ++ (spec.fields joinBy ", ") ++ " FROM " ++ spec.object ++
	" WHERE " ++ keyCondition(spec, chunk) ++
	(if (isEmpty(spec.extraWhere default "")) "" else " AND (" ++ spec.extraWhere ++ ")")

// Result: { invalid: String | null, soql: [String] }. No keys means no queries (empty soql list).
fun queries(spec, chunkSize) = do {
	var bad = invalidReason(spec)
	var keys = (spec.keys default []) filter (not isEmpty($ default "")) distinctBy $
	---
	{
		invalid: bad,
		soql: if (bad != null) [] else (keys divideBy chunkSize) map (chunk) -> soqlFor(spec, chunk)
	}
}
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration

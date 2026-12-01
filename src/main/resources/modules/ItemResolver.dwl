%dw 2.0
/**
 * Resolves the NetSuite item for a document line. Order (first hit wins):
 *   1. line.netsuiteItemId already supplied by the caller
 *   2. table.byProduct   (Item_Mapping__mdt row with a Product Id -> NetSuite item id)
 *   3. table.byComponent (Item_Mapping__mdt row with only an Offering Component; keys normalised like names)
 *   4. NetSuite item whose external id is the Salesforce product id
 *   5. NetSuite item whose name equals the product's Offering Component (case, spacing and punctuation ignored)
 * Returns { itemId, via } or null when nothing matches (the caller rejects the document).
 * table = { byProduct: { <product id>: <item id> }, byComponent: { <norm(component)>: <item id> } } from sub-flow sys-netsuite-get-item-overrides-subflow
 * index = { byExternalId: { <externalid>: <id> }, byName: { <normalised itemid>: <id> } }
 */
fun norm(s) = if (s == null) "" else lower(trim((s as String) replace /[^A-Za-z0-9]+/ with " "))

fun resolve(line, index, table) = do {
	var productId = line.productId default ""
	var component = line.productComponent default ""
	var byProduct = table.byProduct default {}
	var byComponent = table.byComponent default {}
	---
	if ((line.netsuiteItemId default "") != "") { itemId: line.netsuiteItemId, via: "provided" }
	else if (byProduct[productId] != null) { itemId: byProduct[productId], via: "product-override" }
	else if (component != "" and byComponent[norm(component)] != null) { itemId: byComponent[norm(component)], via: "component-override" }
	else if (index.byExternalId[productId] != null) { itemId: index.byExternalId[productId], via: "product-external-id" }
	else if (component != "" and index.byName[norm(component)] != null) { itemId: index.byName[norm(component)], via: "component-name" }
	else null
}

// Subsidiary ids from the item's "3, 6" string
fun subsOf(v) = (v default "") splitBy /[\s,]+/ filter (x) -> x != ""

// The subsidiary and its ancestors (child subsidiaries inherit items flagged "include children"); depth-limited
fun lineage(sub, parents, depth = 0) =
	if (sub == null or depth > 10) [] else [sub] ++ lineage(parents[sub], parents, depth + 1)

/**
 * Can this NetSuite item be sold by the subsidiary? True when the item lists the subsidiary, or lists an ancestor and
 * includes children. True too when the item or the subsidiary is unknown to the index (an index cached before this
 * check existed, or an inactive item): NetSuite itself then decides.
 */
fun allowedIn(itemId, subsidiary, index) = do {
	var rec = index.subsidiaries[itemId as String]
	var listed = subsOf(rec.s)
	---
	if (rec == null or isEmpty(subsidiary) or isEmpty(listed)) true
	else if (listed contains (subsidiary as String)) true
	else rec.c == true and sizeOf(lineage((subsidiary as String), index.subsidiaryParent default {}) filter (a) -> listed contains a) > 0
}

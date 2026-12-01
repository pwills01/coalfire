%dw 2.0
output application/java
var map = readUrl("classpath://mappings/company-subsidiary.json", "application/json")
---
map[vars.doc.company] default vars.customer.subsidiaryId

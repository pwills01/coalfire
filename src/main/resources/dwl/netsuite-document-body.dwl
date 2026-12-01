%dw 2.0
import modules::NetSuiteModel
output application/json skipNullOn="everywhere"
---
NetSuiteModel::toNetSuite(vars.docIn, vars.route.kind, vars.netsuiteProps)

%dw 2.0
import modules::CertiniaModel
output application/java
var b = vars.statusBody
var kind = vars.route.kind
var props = vars.certiniaProps
fun opt(field, value) = if ((field default "") != "" and value != null) { (field): value } else {}
---
[
	{ Id: vars.route.id }
	++ opt(props.syncStatus, b.syncStatus)
	++ opt(props.lastSyncTime, if ((props.lastSyncTime default "") != "") (b.lastSyncTime default now()) else null)
	++ opt(props.lastError, b.lastError)
	++ opt(CertiniaModel::nsId(kind, props), b.netsuiteId)
	++ opt(CertiniaModel::nsNumber(kind, props), b.netsuiteNumber)
	++ opt(CertiniaModel::nsTotal(kind, props), b.netsuiteTotal)
]

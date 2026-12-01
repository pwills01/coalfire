%dw 2.0
output application/java
var f = vars.certiniaProps.avalaraTaxTotal default ""
---
if (f != "") [{ Id: vars.route.id, (f): vars.taxBody.taxTotal }] else []

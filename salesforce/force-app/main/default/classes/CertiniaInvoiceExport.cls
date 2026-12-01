/**
 * Starts a Certinia -> NetSuite export run for one invoice (POST /invoice-exports, trigger MANUAL).
 * Called by the Send_Invoice_To_NetSuite screen flow behind the "Send to NetSuite" quick action.
 * The Named Credential Certinia_Invoice_API carries the base URL and the X-APIM-ID header.
 * The run is asynchronous: the outcome lands on syncStatus__c / lastError__c of the invoice.
 */
public with sharing class CertiniaInvoiceExport {

    public class Request {
        @InvocableVariable(label='Invoice Id' required=true)
        public Id invoiceId;
    }

    public class Result {
        @InvocableVariable(label='Accepted') public Boolean accepted;
        @InvocableVariable(label='Run Id') public String runId;
        @InvocableVariable(label='Message') public String message;
    }

    @InvocableMethod(label='Start NetSuite invoice export' description='Posts a MANUAL export request for the invoice to the Mule invoice-to-ledger API')
    public static List<Result> start(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Request r : requests) {
            results.add(send(r.invoiceId));
        }
        return results;
    }

    private static Result send(Id invoiceId) {
        Result res = new Result();
        res.accepted = false;
        HttpRequest req = new HttpRequest();
        req.setEndpoint('callout:Certinia_Invoice_API/invoice-exports');
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/json');
        req.setTimeout(30000);
        req.setBody(JSON.serialize(new Map<String, Object>{
            'trigger' => 'MANUAL',
            'documentType' => 'INVOICE',
            'documentIds' => new List<String>{ String.valueOf(invoiceId) },
            'dryRun' => false
        }));
        try {
            HttpResponse resp = new Http().send(req);
            Map<String, Object> body = new Map<String, Object>();
            try {
                body = (Map<String, Object>) JSON.deserializeUntyped(resp.getBody());
            } catch (Exception ignore) {
                // non-JSON body: reported below with the status code
            }
            if (resp.getStatusCode() == 202) {
                res.accepted = true;
                res.runId = (String) body.get('runId');
                res.message = 'Export started.';
            } else {
                Object msg = body.containsKey('message') ? body.get('message') : resp.getBody();
                res.message = 'HTTP ' + resp.getStatusCode() + ': ' + msg;
            }
        } catch (Exception e) {
            res.message = 'Callout failed: ' + e.getMessage();
        }
        return res;
    }
}

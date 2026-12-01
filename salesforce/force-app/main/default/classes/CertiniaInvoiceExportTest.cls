@IsTest
private class CertiniaInvoiceExportTest {

    private class Mock implements HttpCalloutMock {
        Integer code;
        String body;
        Mock(Integer code, String body) { this.code = code; this.body = body; }
        public HttpResponse respond(HttpRequest req) {
            System.assertEquals('POST', req.getMethod());
            System.assert(req.getEndpoint().endsWith('/invoice-exports'));
            Map<String, Object> sent = (Map<String, Object>) JSON.deserializeUntyped(req.getBody());
            System.assertEquals('MANUAL', sent.get('trigger'));
            System.assertEquals('INVOICE', sent.get('documentType'));
            System.assertEquals(false, sent.get('dryRun'));
            HttpResponse r = new HttpResponse();
            r.setStatusCode(code);
            r.setBody(body);
            return r;
        }
    }

    private static CertiniaInvoiceExport.Result run(Integer code, String body) {
        Test.setMock(HttpCalloutMock.class, new Mock(code, body));
        CertiniaInvoiceExport.Request rq = new CertiniaInvoiceExport.Request();
        rq.invoiceId = '001000000000001AAA';
        Test.startTest();
        List<CertiniaInvoiceExport.Result> out = CertiniaInvoiceExport.start(new List<CertiniaInvoiceExport.Request>{ rq });
        Test.stopTest();
        return out[0];
    }

    @IsTest static void accepted() {
        CertiniaInvoiceExport.Result r = run(202, '{"runId":"abc-123"}');
        System.assert(r.accepted);
        System.assertEquals('abc-123', r.runId);
    }

    @IsTest static void rejected() {
        CertiniaInvoiceExport.Result r = run(401, '{"message":"Missing or invalid X-APIM-ID"}');
        System.assert(!r.accepted);
        System.assert(r.message.contains('HTTP 401'));
    }

    @IsTest static void nonJson() {
        CertiniaInvoiceExport.Result r = run(500, 'boom');
        System.assert(!r.accepted);
        System.assert(r.message.contains('boom'));
    }
}

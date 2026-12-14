/**
 * Test data and mocks shared by the Emburse import tests (CRTN-234/245). Test-only class.
 */
@IsTest
public class EmburseImportTestDataFactory {

    /** Requests seen by MockResponse, in order. Reset at the start of each test that inspects them. */
    public static List<HttpRequest> capturedRequests = new List<HttpRequest>();

    /** Alias of the operator-only user: gets a permission set built inside the test (see assignOperatorOnly), because the deployed set Emburse_Certinia_Integration carries both operator and admin rights. */
    public static final String OPERATOR_ALIAS = 'embop';
    /** Alias of the user that holds the deployed permission set Emburse_Certinia_Integration (operator and admin rights). */
    public static final String ADMIN_ALIAS = 'embadm';
    /** Alias of a user without any Emburse permission set. */
    public static final String NONE_ALIAS = 'embnone';

    /**
     * Configurable HttpCalloutMock: fixed status and body, or a thrown CalloutException (timeout).
     */
    public class MockResponse implements HttpCalloutMock {
        private final Integer statusCode;
        private final String body;
        private final Boolean throwTimeout;

        public MockResponse(Integer statusCode, String body) {
            this.statusCode = statusCode;
            this.body = body;
            this.throwTimeout = false;
        }

        public MockResponse(Boolean throwTimeout) {
            this.statusCode = null;
            this.body = null;
            this.throwTimeout = throwTimeout;
        }

        public HttpResponse respond(HttpRequest request) {
            EmburseImportTestDataFactory.capturedRequests.add(request);
            if (throwTimeout == true) {
                throw new CalloutException('Read timed out');
            }
            HttpResponse response = new HttpResponse();
            response.setStatusCode(statusCode);
            response.setHeader('Content-Type', 'application/json');
            response.setBody(body);
            return response;
        }
    }

    /**
     * Gives the user that runs the tests read and write rights on the Run object and its fields, through a throwaway
     * permission set built here. A validation or deployment runs the tests as the deploying user, who has no field access
     * on brand-new fields, and the deployed set Emburse_Certinia_Integration is read-only on purpose (the Run is written by
     * system code). Call from @TestSetup (permission set records are setup objects, so no mixed DML with the test data).
     */
    public static void grantRunnerAccess() {
        PermissionSet runnerSet = new PermissionSet(Name = 'Emburse_Runner_Test_Only', Label = 'Emburse Runner Test Only');
        insert runnerSet;
        // CRTN-234/245 2026-12-04: the data-gap object gets the same access (the purge test deletes gaps in user mode)
        List<FieldPermissions> fieldAccess = new List<FieldPermissions>();
        for (Schema.SObjectType objectType : new List<Schema.SObjectType>{ Emburse_Import_Run__c.SObjectType, Emburse_Data_Gap__c.SObjectType }) {
            String objectName = objectType.getDescribe().getName();
            insert new ObjectPermissions(
                ParentId = runnerSet.Id,
                SobjectType = objectName,
                PermissionsCreate = true,
                PermissionsRead = true,
                PermissionsEdit = true,
                PermissionsDelete = true,
                PermissionsViewAllRecords = true,
                PermissionsModifyAllRecords = objectName == 'Emburse_Data_Gap__c'
            );
            Map<String, Schema.SObjectField> fieldMap = objectType.getDescribe().fields.getMap();
            for (String fieldName : fieldMap.keySet()) {
                Schema.DescribeFieldResult field = fieldMap.get(fieldName).getDescribe();
                if (field.isCustom() && field.isPermissionable()) {
                    fieldAccess.add(new FieldPermissions(
                        ParentId = runnerSet.Id,
                        SobjectType = objectName,
                        Field = objectName + '.' + field.getName(),
                        PermissionsRead = true,
                        PermissionsEdit = !field.isCalculated()
                    ));
                }
            }
        }
        insert fieldAccess;
        // CRTN-234/245 2026-12-04: EmburseDataGapService.sync refuses a user without this custom permission
        for (CustomPermission permission : [SELECT Id FROM CustomPermission WHERE DeveloperName = 'Emburse_Import_Run' LIMIT 1]) {
            insert new SetupEntityAccess(ParentId = runnerSet.Id, SetupEntityId = permission.Id);
        }
        insert new PermissionSetAssignment(AssigneeId = UserInfo.getUserId(), PermissionSetId = runnerSet.Id);
    }

    /**
     * @return the user that runs the tests. Wrap the body of every test in System.runAs(runner()): permissions granted in
     *         @TestSetup (grantRunnerAccess) only reach the running user inside a runAs block.
     */
    public static User runner() {
        return new User(Id = UserInfo.getUserId());
    }

    /**
     * Creates the three test users: operator, admin and one without permissions. Call from @TestSetup.
     */
    public static void createUsers() {
        Id profileId = [
            SELECT Id FROM Profile
            WHERE Name IN ('Standard User', 'Minimum Access - Salesforce')
            LIMIT 1
        ].Id;
        List<User> users = new List<User>{
            buildUser(profileId, OPERATOR_ALIAS),
            buildUser(profileId, ADMIN_ALIAS),
            buildUser(profileId, NONE_ALIAS)
        };
        insert users;
        grantRunnerAccess();
        assignOperatorOnly(users[0].Id);
        assignPermissionSets(users[1].Id, new List<String>{ 'Emburse_Certinia_Integration' });
        assignViewSetup(users[1].Id);
    }

    /**
     * @param alias one of the alias constants
     * @return the user created by createUsers
     */
    public static User getUser(String alias) {
        return [SELECT Id FROM User WHERE Alias = :alias LIMIT 1];
    }

    /**
     * @param status Run status
     * @param triggerType Run trigger
     * @return an unsaved Run
     */
    public static Emburse_Import_Run__c buildRun(String status, String triggerType) {
        return new Emburse_Import_Run__c(
            Status__c = status,
            Trigger__c = triggerType,
            Dry_Run__c = true,
            Lookback_Days__c = 90,
            Started_At__c = System.now(),
            Poll_Attempts__c = 0
        );
    }

    /**
     * @param count number of Runs
     * @param status status of every Run
     * @return inserted Runs
     */
    public static List<Emburse_Import_Run__c> insertRuns(Integer count, String status) {
        List<Emburse_Import_Run__c> runs = new List<Emburse_Import_Run__c>();
        for (Integer i = 0; i < count; i++) {
            runs.add(buildRun(status, EmburseImportService.TRIGGER_MANUAL_STANDARD));
        }
        insert runs;
        return runs;
    }

    /**
     * @param enabled Enabled flag
     * @param days Days_Of_Week__c value
     * @param notifyEmail notification address, may be null
     * @return settings for EmburseImportService.settingsOverride
     */
    public static EmburseImportService.Settings buildSettings(Boolean enabled, String days, String notifyEmail) {
        EmburseImportService.Settings settings = new EmburseImportService.Settings();
        settings.enabled = enabled;
        settings.daysOfWeek = days;
        settings.notifyEmail = notifyEmail;
        settings.defaultDryRun = true;
        settings.lookbackDays = 90;
        settings.maxPollAttempts = 3;
        settings.showDryRun = true; // tests exercise dry runs; the hidden case has its own test
        return settings;
    }

    /**
     * @param status Mule run status
     * @param withExceptions true to include two exception entries
     * @return a Mule run report body
     */
    public static String reportJson(String status, Boolean withExceptions) {
        Map<String, Object> counts = new Map<String, Object>{
            'received' => 10, 'created' => 3, 'updated' => 1, 'skippedDuplicate' => 2, 'adjusted' => 1,
            'excluded' => 1, 'rejected' => 1, 'failed' => 1
        };
        List<Object> exceptions = new List<Object>();
        if (withExceptions == true) {
            exceptions.add(new Map<String, Object>{ 'lineKey' => 'L1-1', 'outcome' => 'REJECTED', 'reason' => 'NO_RESOURCE' });
            exceptions.add(new Map<String, Object>{ 'lineKey' => 'L2-1', 'outcome' => 'FAILED', 'reason' => 'WRITE_ERROR' });
        }
        return JSON.serialize(new Map<String, Object>{
            'runId' => 'mule-run-1', 'status' => status, 'dryRun' => true, 'counts' => counts, 'exceptions' => exceptions,
            'finishedAt' => '2026-11-24T15:00:00.000Z'
        });
    }

    // ---------------------------------------------------------------- private

    private static User buildUser(Id profileId, String alias) {
        return new User(
            Alias = alias,
            Username = alias + '.emburse@emburse-import-test.example.com',
            Email = alias + '@emburse-import-test.example.com',
            LastName = 'EmburseTest' + alias,
            ProfileId = profileId,
            TimeZoneSidKey = 'America/New_York',
            LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );
    }

    private static void assignPermissionSets(Id userId, List<String> permissionSetNames) {
        List<PermissionSetAssignment> assignments = new List<PermissionSetAssignment>();
        for (PermissionSet permissionSet : [SELECT Id FROM PermissionSet WHERE Name IN :permissionSetNames]) {
            assignments.add(new PermissionSetAssignment(AssigneeId = userId, PermissionSetId = permissionSet.Id));
        }
        insert assignments;
    }

    /**
     * Reading the scheduled job (CronTrigger) needs View Setup and Configuration. Real administrators have it; the test
     * admin gets it through a throwaway set so that the Reschedule tests can run.
     */
    private static void assignViewSetup(Id userId) {
        PermissionSet viewSetup = new PermissionSet(
            Name = 'Emburse_Admin_View_Setup_Test_Only', Label = 'Emburse Admin View Setup Test Only', PermissionsViewRoles = true, PermissionsViewSetup = true
        );
        insert viewSetup;
        insert new PermissionSetAssignment(AssigneeId = userId, PermissionSetId = viewSetup.Id);
    }

    /**
     * Operator-only rights for the negative tests (an operator must not reach the admin methods). The deployed set
     * Emburse_Certinia_Integration holds both operator and admin rights, so this user gets a throwaway set built here:
     * Emburse_Import_Run custom permission, the controller class and read on the Run object and its fields.
     */
    private static void assignOperatorOnly(Id userId) {
        PermissionSet operatorSet = new PermissionSet(Name = 'Emburse_Operator_Test_Only', Label = 'Emburse Operator Test Only');
        insert operatorSet;
        List<SetupEntityAccess> access = new List<SetupEntityAccess>();
        for (CustomPermission customPermission : [SELECT Id FROM CustomPermission WHERE DeveloperName = 'Emburse_Import_Run']) {
            access.add(new SetupEntityAccess(ParentId = operatorSet.Id, SetupEntityId = customPermission.Id));
        }
        for (ApexClass controller : [SELECT Id FROM ApexClass WHERE Name = 'EmburseImportController']) {
            access.add(new SetupEntityAccess(ParentId = operatorSet.Id, SetupEntityId = controller.Id));
        }
        insert access;
        insert new ObjectPermissions(
            ParentId = operatorSet.Id,
            SobjectType = 'Emburse_Import_Run__c',
            PermissionsCreate = true,
            PermissionsRead = true,
            PermissionsEdit = true,
            PermissionsViewAllRecords = true
        );
        List<FieldPermissions> fieldAccess = new List<FieldPermissions>();
        for (String fieldName : Schema.SObjectType.Emburse_Import_Run__c.fields.getMap().keySet()) {
            Schema.DescribeFieldResult field = Schema.SObjectType.Emburse_Import_Run__c.fields.getMap().get(fieldName).getDescribe();
            if (field.isCustom() && field.isPermissionable()) {
                fieldAccess.add(new FieldPermissions(
                    ParentId = operatorSet.Id,
                    SobjectType = 'Emburse_Import_Run__c',
                    Field = 'Emburse_Import_Run__c.' + field.getName(),
                    PermissionsRead = true,
                    PermissionsEdit = !field.isCalculated()
                ));
            }
        }
        insert fieldAccess;
        insert new PermissionSetAssignment(AssigneeId = userId, PermissionSetId = operatorSet.Id);
    }
}

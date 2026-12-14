/**
 * Test data and mocks shared by the Emburse project sync tests (CRTN-265/246). Test-only class.
 *
 * Permissions are built from throwaway permission sets (custom permission, controller class, object and field access),
 * so the tests do not depend on the contents of the deployed permission sets, only on the names of the custom
 * permissions and of the controller class. Users and permission sets are setup objects: create them in @TestSetup
 * (createUsers) and create Account, Project, Milestone and Run records inside the tests (separate transaction).
 */
@IsTest
public class EmburseProjectSyncTestDataFactory {

    /** Requests seen by MockResponse, in order. Reset at the start of each test that inspects them. */
    public static List<HttpRequest> capturedRequests = new List<HttpRequest>();

    /** Alias of the operator user: custom permission Emburse_Project_Sync_Run only. */
    public static final String OPERATOR_ALIAS = 'epsop';
    /** Alias of the admin user: Emburse_Project_Sync_Run and Emburse_Project_Sync_Admin. */
    public static final String ADMIN_ALIAS = 'epsad';
    /** Alias of a user without any Emburse permission. */
    public static final String NONE_ALIAS = 'epsno';

    private static final String CONTROLLER_CLASS = 'EmburseProjectSyncController';
    private static final Set<String> MILESTONE_FIELDS = new Set<String>{
        'pse__Project__c', 'pse__Status__c', 'pse__Closed_for_Expense_Entry__c',
        'Emburse_Allocation_Sync_Status__c', 'Emburse_Allocation_Last_Synced__c', 'Emburse_Allocation_Sync_Message__c',
        'Emburse_Allocation_Last_Run__c'
    };
    /** Fields the tests write on milestones: the new sync fields (no field access for the deploying user in a check-only deploy). */
    private static final Set<String> RUNNER_MILESTONE_FIELDS = new Set<String>{
        'Emburse_Allocation_Sync_Status__c', 'Emburse_Allocation_Last_Synced__c',
        'Emburse_Allocation_Sync_Message__c', 'Emburse_Allocation_Last_Run__c', 'Emburse_Allocation_Synced__c'
    };
    /** Project fields the tests read: the customer lookup (the console lists the Account name). */
    private static final Set<String> PROJECT_FIELDS = new Set<String>{ 'pse__Account__c' };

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
            EmburseProjectSyncTestDataFactory.capturedRequests.add(request);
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

    // ---------------------------------------------------------------- users and permissions

    /**
     * Gives the user that runs the tests create, read, edit and delete rights on the Run and Item objects, the new
     * milestone and project fields, through a throwaway permission set. A validation or deployment runs the tests as the deploying user, who
     * has no field access on brand-new fields. Call from @TestSetup.
     */
    public static void grantRunnerAccess() {
        PermissionSet runnerSet = new PermissionSet(Name = 'Emburse_Project_Sync_Runner_Test_Only', Label = 'Emburse Project Sync Runner Test Only');
        insert runnerSet;
        grantObjectAndFields(runnerSet.Id, 'Emburse_Project_Sync_Run__c', true, true, null);
        grantObjectAndFields(runnerSet.Id, 'Emburse_Project_Sync_Item__c', true, true, null);
        grantObjectAndFields(runnerSet.Id, 'pse__Milestone__c', true, true, RUNNER_MILESTONE_FIELDS);
        grantObjectAndFields(runnerSet.Id, 'pse__Proj__c', true, true, PROJECT_FIELDS);
        insert new PermissionSetAssignment(AssigneeId = UserInfo.getUserId(), PermissionSetId = runnerSet.Id);
    }

    /**
     * @return the user that runs the tests. Wrap the body of every test in System.runAs(runner()): permissions granted
     *         in @TestSetup only reach the running user inside a runAs block.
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
        assignPackageLicense(users);
        grantRunnerAccess();
        assignAccess(users[0].Id, 'Emburse_Project_Sync_Operator_Test_Only', new List<String>{ EmburseProjectSyncService.PERMISSION_RUN });
        assignAccess(
            users[1].Id, 'Emburse_Project_Sync_Admin_Test_Only',
            new List<String>{ EmburseProjectSyncService.PERMISSION_RUN, EmburseProjectSyncService.PERMISSION_ADMIN }
        );
        assignViewSetup(users[1].Id);
    }

    /**
     * @param alias one of the alias constants
     * @return the user created by createUsers
     */
    public static User getUser(String alias) {
        return [SELECT Id FROM User WHERE Alias = :alias LIMIT 1];
    }

    // ---------------------------------------------------------------- records

    /**
     * @return an inserted active, non-template project with its account (the project rules require an account)
     */
    public static pse__Proj__c insertProject() {
        Account account = new Account(Name = 'EPS Test Account ' + String.valueOf(Crypto.getRandomInteger()));
        Database.DMLOptions options = new Database.DMLOptions();
        options.duplicateRuleHeader.allowSave = true;
        Database.insert(account, options);
        pse__Proj__c project = new pse__Proj__c(
            Name = 'EPS Test Project',
            pse__Account__c = account.Id,
            pse__Is_Active__c = true
        );
        insert project;
        return project;
    }

    /**
     * @param project the parent project
     * @param count number of milestones
     * @return inserted revenue milestones named "EPS 1 Revenue Milestone" .. "EPS <count> Revenue Milestone", status Planned
     */
    public static List<pse__Milestone__c> insertMilestones(pse__Proj__c project, Integer count) {
        return insertMilestonesNamed(project, count, ' Revenue Milestone');
    }

    /**
     * @param project the parent project
     * @param count number of milestones
     * @param nameSuffix text after "EPS <n>" in the name; the console lists only names ending with "Revenue Milestone"
     * @return inserted milestones, status Planned
     */
    public static List<pse__Milestone__c> insertMilestonesNamed(pse__Proj__c project, Integer count, String nameSuffix) {
        List<pse__Milestone__c> milestones = new List<pse__Milestone__c>();
        for (Integer i = 1; i <= count; i++) {
            milestones.add(new pse__Milestone__c(
                Name = 'EPS ' + i + nameSuffix,
                pse__Project__c = project.Id,
                pse__Target_Date__c = Date.today().addDays(30),
                pse__Status__c = 'Planned'
            ));
        }
        // The event hooks read the org setting Event_Sync_Enabled__c: keep the test data inserts out of them so that no test depends on it.
        EmburseTriggerHandler.bypass(EmburseEventSyncService.BYPASS_ALL);
        try {
            insert milestones;
        } finally {
            EmburseTriggerHandler.clearBypass(EmburseEventSyncService.BYPASS_ALL);
        }
        return milestones;
    }

    /**
     * @param count number of milestones
     * @return inserted revenue milestones on a new project
     */
    public static List<pse__Milestone__c> insertMilestones(Integer count) {
        return insertMilestones(insertProject(), count);
    }

    /**
     * @param milestoneIds ids of milestones
     * @return the milestones with the sync fields
     */
    public static Map<Id, pse__Milestone__c> reloadMilestones(Set<Id> milestoneIds) {
        return new Map<Id, pse__Milestone__c>([
            SELECT Id, Emburse_Allocation_Sync_Status__c, Emburse_Allocation_Sync_Message__c,
                   Emburse_Allocation_Last_Synced__c, Emburse_Allocation_Last_Run__c
            FROM pse__Milestone__c
            WHERE Id IN :milestoneIds
        ]);
    }

    /**
     * @param status Run status
     * @param triggerType Run trigger
     * @param mode ALL or BY_ID
     * @param dryRun dry run flag
     * @return an unsaved Run
     */
    public static Emburse_Project_Sync_Run__c buildRun(String status, String triggerType, String mode, Boolean dryRun) {
        return new Emburse_Project_Sync_Run__c(
            Status__c = status,
            Trigger__c = triggerType,
            Mode__c = mode,
            Dry_Run__c = dryRun,
            Requested_By__c = UserInfo.getUserId(),
            Started_At__c = System.now(),
            Poll_Attempts__c = 0,
            Retry_Attempt__c = 0
        );
    }

    /**
     * @param status Run status
     * @param triggerType Run trigger
     * @param mode ALL or BY_ID
     * @param dryRun dry run flag
     * @return the inserted Run, re-read through the service
     */
    public static Emburse_Project_Sync_Run__c insertRun(String status, String triggerType, String mode, Boolean dryRun) {
        Emburse_Project_Sync_Run__c run = buildRun(status, triggerType, mode, dryRun);
        insert run;
        return EmburseProjectSyncService.getRunForJob(run.Id);
    }

    /**
     * Inserts a BY_ID Run with one pending Item per milestone (what startByMilestones creates), without enqueueing a job.
     * @param milestones the milestones of the request
     * @param status Run status
     * @param triggerType Run trigger
     * @param dryRun dry run flag
     * @return the inserted Run, re-read through the service
     */
    public static Emburse_Project_Sync_Run__c insertRunWithPendingItems(
        List<pse__Milestone__c> milestones, String status, String triggerType, Boolean dryRun
    ) {
        Emburse_Project_Sync_Run__c run = insertRun(status, triggerType, EmburseProjectSyncService.MODE_BY_ID, dryRun);
        List<Emburse_Project_Sync_Item__c> items = new List<Emburse_Project_Sync_Item__c>();
        for (pse__Milestone__c milestone : milestones) {
            items.add(new Emburse_Project_Sync_Item__c(
                Run__c = run.Id, Milestone__c = milestone.Id, Milestone_Id__c = String.valueOf(milestone.Id),
                Project__c = milestone.pse__Project__c, Allocation_Key__c = String.valueOf(milestone.Id)
            ));
        }
        insert items;
        return run;
    }

    /**
     * Inserts a finished Item for a milestone.
     * @param runRecordId parent Run
     * @param milestone the milestone
     * @param outcome Item outcome
     * @param reason Item reason
     * @param isLatest value of Is_Latest__c
     * @return the inserted Item
     */
    public static Emburse_Project_Sync_Item__c insertItem(
        Id runRecordId, pse__Milestone__c milestone, String outcome, String reason, Boolean isLatest
    ) {
        Emburse_Project_Sync_Item__c item = new Emburse_Project_Sync_Item__c(
            Run__c = runRecordId, Milestone__c = milestone.Id, Milestone_Id__c = String.valueOf(milestone.Id),
            Project__c = milestone.pse__Project__c, Allocation_Key__c = String.valueOf(milestone.Id),
            Outcome__c = outcome, Reason__c = reason,
            Retry_Class__c = EmburseProjectSyncService.classify(outcome, reason), Is_Latest__c = isLatest
        );
        insert item;
        return item;
    }

    // ---------------------------------------------------------------- settings and report

    /**
     * @param enabled Enabled flag
     * @param days Days_Of_Week__c value
     * @param notifyEmail notification address, may be null
     * @return settings for EmburseProjectSyncService.settingsOverride (dry run default true, auto retry 2)
     */
    public static EmburseProjectSyncService.Settings buildSettings(Boolean enabled, String days, String notifyEmail) {
        EmburseProjectSyncService.Settings settings = new EmburseProjectSyncService.Settings();
        settings.enabled = enabled;
        settings.daysOfWeek = days;
        settings.notifyEmail = notifyEmail;
        settings.defaultDryRun = true;
        settings.maxPollAttempts = 3;
        settings.autoRetryMax = 2;
        settings.retentionDays = 30;
        return settings;
    }

    /**
     * @param recordId milestone id
     * @param outcome Mule outcome
     * @param reason reason, may be null
     * @return one entry of the `outcomes` list of a Mule report
     */
    public static Map<String, Object> outcomeEntry(Id recordId, String outcome, String reason) {
        return new Map<String, Object>{ 'key' => 'K-' + recordId, 'recordId' => String.valueOf(recordId), 'outcome' => outcome, 'reason' => reason };
    }

    /**
     * @param milestones milestones that get a result
     * @param outcome the same outcome for each
     * @param reason the same reason for each, may be null
     * @return parsed outcomes as EmburseProjectSyncService.applyOutcomes takes them
     */
    public static List<EmburseProjectSyncService.Outcome> outcomesFor(List<pse__Milestone__c> milestones, String outcome, String reason) {
        List<EmburseProjectSyncService.Outcome> result = new List<EmburseProjectSyncService.Outcome>();
        for (pse__Milestone__c milestone : milestones) {
            EmburseProjectSyncService.Outcome entry = new EmburseProjectSyncService.Outcome();
            entry.milestoneId = milestone.Id;
            entry.key = String.valueOf(milestone.Id);
            entry.outcome = outcome;
            entry.reason = reason;
            result.add(entry);
        }
        return result;
    }

    /**
     * Builds a Mule run report. The counts follow the entries; `outcomes` is only included when asked for, to test an
     * older Mule build that sends `exceptions` only.
     * @param status Mule run status
     * @param entries entries made with outcomeEntry
     * @param includeOutcomes true to include the `outcomes` list and `outcomesTotal`
     * @return the report body
     */
    public static String reportJson(String status, List<Map<String, Object>> entries, Boolean includeOutcomes) {
        Map<String, Integer> counts = new Map<String, Integer>{
            'received' => entries.size(), 'sent' => 0, 'closed' => 0, 'wouldSend' => 0, 'wouldClose' => 0,
            'unchanged' => 0, 'held' => 0, 'skipped' => 0, 'failed' => 0
        };
        Map<String, String> countKeys = new Map<String, String>{
            'SENT' => 'sent', 'CLOSED' => 'closed', 'WOULD_SEND' => 'wouldSend', 'WOULD_CLOSE' => 'wouldClose',
            'UNCHANGED' => 'unchanged', 'HELD' => 'held', 'SKIPPED' => 'skipped', 'FAILED' => 'failed'
        };
        List<Object> exceptions = new List<Object>();
        for (Map<String, Object> entry : entries) {
            String key = countKeys.get((String) entry.get('outcome'));
            counts.put(key, counts.get(key) + 1);
            if (entry.get('outcome') == 'HELD' || entry.get('outcome') == 'FAILED') {
                exceptions.add(entry);
            }
        }
        Map<String, Object> report = new Map<String, Object>{
            'runId' => 'mule-run-1', 'status' => status, 'dryRun' => false, 'writeActive' => true,
            'counts' => counts, 'reasons' => new Map<String, Object>{ 'KEY_MISSING' => 1 },
            'exceptionsTotal' => exceptions.size(), 'exceptions' => exceptions,
            'finishedAt' => '2026-12-08T05:00:00.000Z'
        };
        if (includeOutcomes == true) {
            report.put('outcomes', entries);
            report.put('outcomesTotal', entries.size());
        }
        return JSON.serialize(report);
    }

    // ---------------------------------------------------------------- private

    private static User buildUser(Id profileId, String alias) {
        return new User(
            Alias = alias,
            Username = alias + '.emburse@emburse-project-sync-test.example.com',
            Email = alias + '@emburse-project-sync-test.example.com',
            LastName = 'EmburseSyncTest' + alias,
            ProfileId = profileId,
            TimeZoneSidKey = 'America/New_York',
            LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );
    }

    /**
     * The Certinia PSA objects (namespace pse) are only usable with a package license. Assigns one to each test user
     * while seats are free; a test that needs milestone access fails visibly when the org has no free seat.
     */
    private static void assignPackageLicense(List<User> users) {
        List<PackageLicense> licenses = [
            SELECT Id, AllowedLicenses, UsedLicenses FROM PackageLicense WHERE NamespacePrefix = 'pse' LIMIT 1
        ];
        if (licenses.isEmpty()) {
            return;
        }
        Integer free = licenses[0].AllowedLicenses == -1 ? users.size() : licenses[0].AllowedLicenses - licenses[0].UsedLicenses;
        List<UserPackageLicense> assignments = new List<UserPackageLicense>();
        for (Integer i = 0; i < users.size() && i < free; i++) {
            assignments.add(new UserPackageLicense(UserId = users[i].Id, PackageLicenseId = licenses[0].Id));
        }
        insert assignments;
    }

    /**
     * Throwaway permission set: the custom permissions, the controller class and read access on the objects and fields
     * the controller reads (Run, Item, Milestone, Project).
     */
    private static void assignAccess(Id userId, String permissionSetName, List<String> customPermissionNames) {
        PermissionSet permissionSet = new PermissionSet(Name = permissionSetName, Label = permissionSetName.replace('_', ' '));
        insert permissionSet;
        List<SetupEntityAccess> access = new List<SetupEntityAccess>();
        for (CustomPermission customPermission : [SELECT Id FROM CustomPermission WHERE DeveloperName IN :customPermissionNames]) {
            access.add(new SetupEntityAccess(ParentId = permissionSet.Id, SetupEntityId = customPermission.Id));
        }
        for (ApexClass controller : [SELECT Id FROM ApexClass WHERE Name = :CONTROLLER_CLASS]) {
            access.add(new SetupEntityAccess(ParentId = permissionSet.Id, SetupEntityId = controller.Id));
        }
        insert access;
        // Create and edit are test-only: a test user whose set lacks Create on an object gets "DML operation INSERT not
        // allowed" even from system-mode service code (the same workaround as EmburseImportTestDataFactory.assignOperatorOnly).
        grantObjectAndFields(permissionSet.Id, 'Emburse_Project_Sync_Run__c', true, false, null);
        grantObjectAndFields(permissionSet.Id, 'Emburse_Project_Sync_Item__c', true, false, null);
        Set<String> milestoneFields = new Set<String>(MILESTONE_FIELDS);
        milestoneFields.addAll(RUNNER_MILESTONE_FIELDS);
        grantObjectAndFields(permissionSet.Id, 'pse__Milestone__c', true, false, milestoneFields);
        grantObjectAndFields(permissionSet.Id, 'pse__Proj__c', false, false, PROJECT_FIELDS);
        grantObjectAndFields(permissionSet.Id, 'Account', false, false, new Set<String>()); // the console lists the customer name
        insert new PermissionSetAssignment(AssigneeId = userId, PermissionSetId = permissionSet.Id);
    }

    /**
     * Object permission (view all records, so sharing does not hide test data) and field permissions.
     * @param onlyFields API names to grant; null grants every custom permissionable field of the object
     */
    private static void grantObjectAndFields(Id permissionSetId, String sobjectType, Boolean canEdit, Boolean canDelete, Set<String> onlyFields) {
        insert new ObjectPermissions(
            ParentId = permissionSetId,
            SobjectType = sobjectType,
            PermissionsCreate = canEdit,
            PermissionsRead = true,
            PermissionsEdit = canEdit,
            PermissionsDelete = canDelete,
            PermissionsViewAllRecords = true
        );
        Map<String, Schema.SObjectField> fieldMap = Schema.describeSObjects(new List<String>{ sobjectType })[0].fields.getMap();
        List<FieldPermissions> fieldAccess = new List<FieldPermissions>();
        for (String fieldName : fieldMap.keySet()) {
            Schema.DescribeFieldResult field = fieldMap.get(fieldName).getDescribe();
            Boolean wanted = onlyFields == null ? field.isCustom() : onlyFields.contains(field.getName());
            if (wanted && field.isPermissionable()) {
                fieldAccess.add(new FieldPermissions(
                    ParentId = permissionSetId,
                    SobjectType = sobjectType,
                    Field = sobjectType + '.' + field.getName(),
                    PermissionsRead = true,
                    PermissionsEdit = canEdit && !field.isCalculated()
                ));
            }
        }
        insert fieldAccess;
    }

    /**
     * Reading the scheduled job (CronTrigger) needs View Setup and Configuration. Real administrators have it; the test
     * admin gets it through a throwaway set.
     */
    private static void assignViewSetup(Id userId) {
        PermissionSet viewSetup = new PermissionSet(
            Name = 'Emburse_Project_Sync_View_Setup_Test_Only', Label = 'Emburse Project Sync View Setup Test Only',
            PermissionsViewRoles = true, PermissionsViewSetup = true
        );
        insert viewSetup;
        insert new PermissionSetAssignment(AssigneeId = userId, PermissionSetId = viewSetup.Id);
    }
}

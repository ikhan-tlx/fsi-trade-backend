using FSI.Trade.Compliance.Domain.Entities;
using FSI.Trade.Compliance.Domain.Entities.Application;
using FSI.Trade.Compliance.Domain.Entities.Customer;
using FSI.Trade.Compliance.Domain.Entities.Documents;
using FSI.Trade.Compliance.Domain.Entities.Flags;
using FSI.Trade.Compliance.Domain.Entities.Forms;
using FSI.Trade.Compliance.Domain.Entities.Reference;
using FSI.Trade.Compliance.Domain.Entities.Reports;
using FSI.Trade.Compliance.Domain.Entities.Transaction;
using FSI.Trade.Compliance.Domain.Entities.Workflow;
using Microsoft.EntityFrameworkCore;

namespace FSI.Trade.Compliance.Application.Contracts.Persistence;

public interface IApplicationDbContext
{
    DbSet<ApplicationUser>      Users                { get; }
    DbSet<RefreshToken>         RefreshTokens        { get; }
    DbSet<Role>                 Roles                  { get; }
    DbSet<Privilege>            Privileges             { get; }
    DbSet<RolePrivilegeMapping> RolePrivilegeMappings  { get; }
    DbSet<UserRoleMapping>      UserRoleMappings       { get; }
    DbSet<PasswordChangeAudit>  PasswordChangeAudits   { get; }
    DbSet<Lookup>               Lookups                { get; }
    DbSet<LookupTypeRegistration> LookupTypeRegistrations { get; }
    DbSet<AppConfiguration>     AppConfigurations      { get; }
    DbSet<KycCaseRequest>       KycCaseRequests        { get; }
    DbSet<CstmBrains>           CstmBrains             { get; }
    DbSet<CustomerReviewSchedule> CustomerReviewSchedules { get; }
    DbSet<CustomerReviewHistory>  CustomerReviewHistories { get; }
    DbSet<CustomerInsightDaily>   CustomerInsightDailies  { get; }
    DbSet<UserDevice>           UserDevices          { get; }
    DbSet<UserOtp>              UserOtps             { get; }
    DbSet<LoginAuditEntry>      LoginAudit           { get; }

    // Product master — read-mostly; workflow product-mapping endpoint
    // mutates only the WorkflowSchemeCode column on the row.
    DbSet<Product>              Products             { get; }

    // Slice 6: Transaction grid + location/branch scoping.
    DbSet<TransactionListView>     TransactionList         { get; }
    DbSet<CompanyBranchUserMapping> CompanyBranchUserMappings { get; }
    DbSet<CompanyBranch>           CompanyBranches         { get; }
    // Branch↔product entitlement link — scopes the product LOV to the caller's branches.
    DbSet<BranchProductMapping>    BranchProductMappings   { get; }
    DbSet<Location>                Locations               { get; }
    DbSet<Company>                 Companies               { get; }
    DbSet<Request>                 Requests                { get; }
    DbSet<Notification>            Notifications           { get; }
    DbSet<NotificationPref>        NotificationPrefs       { get; }
    DbSet<AuditLog>             AuditLogs            { get; }
    DbSet<UserHoliday>             UserHolidays            { get; }

    // Slice 6 Step 2: Transaction detail (the actual row + children).
    DbSet<Domain.Entities.Transaction.Transaction> Transactions { get; }
    DbSet<TransactionDetail>       TransactionDetails       { get; }
    DbSet<BeneficiaryDetail>       BeneficiaryDetails       { get; }
    DbSet<TransactionStakeholder>  TransactionStakeholders  { get; }
    DbSet<TransactionCustomerSnapshot> TransactionCustomerSnapshots { get; }
    DbSet<CustomerBankingDetail>   CustomerBankingDetails   { get; }
    // ApplicationChecklist / ApplicationDeviationView removed (DB cleanup wave 5):
    // legacy rule-engine + attachment-checklist payload; tables quarantined.
    DbSet<ApplicationRemark>       ApplicationRemarks       { get; }

    // Slice 6 Step 2: Dynamic-form (tabs + fields per product).
    DbSet<Tab>                     Tabs                     { get; }
    DbSet<EntityTabProductMapping> EntityTabProductMappings { get; }
    DbSet<TenantFieldSetup>        TenantFieldSetups        { get; }

    // OptimaJet-owned tables (read-only from our side).
    DbSet<WorkflowProcessScheme>             WorkflowProcessSchemes             { get; }
    DbSet<WorkflowProcessInstance>           WorkflowProcessInstances           { get; }
    DbSet<WorkflowInbox>                     WorkflowInboxes                    { get; }
    DbSet<WorkflowProcessTransitionHistory>  WorkflowProcessTransitionHistories { get; }

    // Slice 7: Reports. Templates store the Liquid HTML for each report
    // type (joined to TmX_Lookup REPORT_TYPE rows via Template_Type_Lkp_ID).
    DbSet<Template>                Templates                { get; }

    // Slice 8: Flag catalogue + generic document store.
    DbSet<Document>                Documents                { get; }
    // Slice 10 §7.4 — Transaction ↔ Document bridge (many-to-many).
    DbSet<TransactionDocument>     TransactionDocuments     { get; }
    DbSet<FlagCatalogue>           FlagCatalogues           { get; }
    DbSet<FlagCatalogueLocale>     FlagCatalogueLocales     { get; }
    DbSet<FlagScope>               FlagScopes               { get; }
    DbSet<TransactionFlag>         TransactionFlags         { get; }
    DbSet<TransactionFlagHistory>  TransactionFlagHistories { get; }
    // 2026_06_040 — Auto Flag rule engine.
    DbSet<FlagRule>                FlagRules                { get; }
    // ReferenceList / ReferenceListValue / ScreeningGood / SanctionedCountry removed
    // (DB cleanup waves 3-4): superseded by the normalized ReferenceType/Value model;
    // tables quarantined. Sanctioned-country checks read TypeCode SANCTIONED_COUNTRIES.
    DbSet<ReferenceType>           ReferenceTypes           { get; }
    DbSet<ReferenceValue>          ReferenceValues          { get; }
    DbSet<ReferenceValueTypeMap>   ReferenceValueTypeMaps   { get; }
    // 2026_07_002 — aggregate auto-flag engine.
    DbSet<AutoFlagJob>             AutoFlagJobs             { get; }

    // 2026_07_036 — Configuration Management (DB-driven settings).
    DbSet<Domain.Entities.Configuration.ConfigurationCategory>   ConfigurationCategories  { get; }
    DbSet<Domain.Entities.Configuration.ConfigurationDefinition> ConfigurationDefinitions { get; }
    DbSet<Domain.Entities.Configuration.ConfigurationValue>      ConfigurationValues      { get; }
    DbSet<Domain.Entities.Configuration.ConfigurationHistory>    ConfigurationHistories   { get; }

    Task<int> SaveChangesAsync(CancellationToken cancellationToken = default);

    /// <summary>
    /// EF Core database facade — exposes explicit transactions and raw-SQL execution
    /// (<c>BeginTransactionAsync</c>, <c>SqlQueryRaw</c>). Needed by handlers that must
    /// serialise a check-then-insert atomically (e.g. the KYC create gate uses a
    /// transaction-scoped <c>sp_getapplock</c> so two concurrent creates for the same
    /// customer cannot both pass). <see cref="DbContext"/> satisfies this implicitly.
    /// </summary>
    Microsoft.EntityFrameworkCore.Infrastructure.DatabaseFacade Database { get; }
}

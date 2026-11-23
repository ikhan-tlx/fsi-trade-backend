using System.Text.Json.Nodes;
using FSI.Trade.Compliance.Application.Common.Exceptions;
using FSI.Trade.Compliance.Application.Common.Logging;
using FSI.Trade.Compliance.Application.Common.Options;
using FSI.Trade.Compliance.Application.Contracts.Identity;
using FSI.Trade.Compliance.Application.Contracts.Integrations;
using FSI.Trade.Compliance.Application.Contracts.Persistence;
using FSI.Trade.Compliance.Application.Contracts.Kyc;
using FSI.Trade.Compliance.Application.Features.Dashboard.Summary;
using FSI.Trade.Compliance.Domain.Entities;
using FSI.Trade.Compliance.Domain.Entities.Customer;
using FSI.Trade.Compliance.Infrastructure.Integrations.Fccm.Mapping;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace FSI.Trade.Compliance.Infrastructure.Integrations.Fccm;

/// <summary>
/// FCCM-backed implementation of <see cref="IKycCaseService"/>. Composes:
///   • <see cref="FccmHttpClient"/> for case submission.
///   • <see cref="IApplicationDbContext"/> for the local KycCaseRequest CRUD.
///
/// The Oracle-side polling lives in <see cref="FccmCaseIdPoller"/>
/// (a hosted service) — this class doesn't poll; it just submits and reads.
/// </summary>
public class FccmKycCaseService : IKycCaseService
{
    private readonly IApplicationDbContext   _db;
    private readonly FccmHttpClient          _http;
    private readonly ICurrentUserService     _current;
    private readonly IntegrationOptions      _integration;
    private readonly FccmOnboardingOptions   _onboarding;
    private readonly KycOnboardingFieldResolver _resolver;
    private readonly IOnboardingMappingProvider _mappingProvider;
    private readonly OnboardingPayloadMapper    _mapper;
    private readonly INextReviewDateCalculator  _nextReview;
    private readonly PeriodicReviewOptions       _review;
    private readonly ILogger<FccmKycCaseService> _log;

    public FccmKycCaseService(
        IApplicationDbContext         db,
        FccmHttpClient                http,
        ICurrentUserService           current,
        IOptions<IntegrationOptions>  integration,
        KycOnboardingFieldResolver    resolver,
        IOnboardingMappingProvider    mappingProvider,
        OnboardingPayloadMapper       mapper,
        INextReviewDateCalculator     nextReview,
        IOptions<PeriodicReviewOptions> review,
        ILogger<FccmKycCaseService>   log)
    {
        _db          = db;
        _http        = http;
        _current     = current;
        _integration = integration.Value;
        _onboarding  = integration.Value.Onboarding;
        _resolver    = resolver;
        _mappingProvider = mappingProvider;
        _mapper      = mapper;
        _nextReview  = nextReview;
        _review      = review.Value;
        _log         = log;
    }

    public async Task<KycCaseSubmissionResult> SubmitAsync(KycCaseSubmissionRequest req, CancellationToken ct = default)
    {
        var now    = DateTime.UtcNow;
        var actor  = _current.UserName ?? _current.UserId ?? "unknown";

        // 1. Insert the local record in Submitted state. Returns immediately to FE.
        var entity = new KycCaseRequest
        {
            TenantId      = _current.TenantId ?? 1,
            CustomerId    = req.CustomerId,
            TransactionId = req.TransactionId,
            SubmittedBy   = actor,
            SubmittedAt   = now,
            Status        = KycCaseStatus.Submitted,
            LastUpdatedAt = now
        };
        _db.KycCaseRequests.Add(entity);
        await _db.SaveChangesAsync(ct);

        // 2. Fire the onboarding submit on the freshly-inserted row.
        return await FireOnboardingAsync(entity, ct);
    }

    /// <summary>
    /// Re-fires the FCCM onboarding submit for a Failed/Timeout case ON THE SAME
    /// KycCaseRequest row — a transient-failure retry (e.g. FCCM was unreachable).
    /// It does NOT create a new row or a new transaction: onboarding still fires
    /// at most once per transaction. A genuine periodic re-assessment of a
    /// customer is a NEW KYC transaction (the analyst wizard flow), which yields
    /// its own execution row and lets the customer's KYC data + risk evolve over
    /// time — that is what the Risk Assessment history shows one row per.
    /// </summary>
    public async Task<KycCaseSubmissionResult> ResubmitAsync(long requestId, CancellationToken ct = default)
    {
        var entity = await _db.KycCaseRequests.FirstOrDefaultAsync(x => x.Id == requestId, ct)
            ?? throw new NotFoundException("kyc_case_not_found", $"KYC case {requestId} not found.");

        if (entity.Status != KycCaseStatus.Failed && entity.Status != KycCaseStatus.Timeout)
            throw new ConflictException("kyc_retry_not_allowed",
                $"Retry is only available for Failed or Timeout executions (current: {entity.Status}).");

        // Reset the row to a fresh in-flight state (same row, same transaction).
        entity.Status          = KycCaseStatus.Submitted;
        entity.ErrorDetail     = null;
        entity.FccmRequestId   = null;
        entity.FccmCaseId      = null;
        entity.RiskCategoryKey = null;
        entity.CaseCreatedAt   = null;
        entity.RiskAssessedAt  = null;
        entity.LastPolledAt    = null;
        entity.FccmResponsePayload = FccmExchangeLog.Append(entity.FccmResponsePayload, "---- RETRY (resubmit) ----");
        entity.LastUpdatedAt   = DateTime.UtcNow;
        await _db.SaveChangesAsync(ct);

        _log.LogInformation("KYC onboarding RETRY on same row {RequestId} (customer {Customer}, txn {Txn}).",
            entity.Id, entity.CustomerId, entity.TransactionId);
        return await FireOnboardingAsync(entity, ct);
    }

    /// <summary>
    /// Builds the onboarding payload from the transaction's customer snapshot,
    /// POSTs it to FCCM, and drives the supplied row to AwaitingCaseId (success)
    /// or Failed (error). Shared by the first submit and the same-row retry.
    /// </summary>
    private async Task<KycCaseSubmissionResult> FireOnboardingAsync(KycCaseRequest entity, CancellationToken ct)
    {
        using var wf = WorkflowLog.Begin(_log, "KYC FCCM Onboarding",
            ("RequestId", entity.Id), ("TransactionId", entity.TransactionId), ("CustomerId", entity.CustomerId));
        wf.Step("Onboarding submit started — resolving customer snapshot + building payload.");

        var actor = _current.UserName ?? _current.UserId ?? "unknown";
        var req   = new KycCaseSubmissionRequest { CustomerId = entity.CustomerId, TransactionId = entity.TransactionId };

        // 2. Build the onboarding payload from the transaction's customer
        //    snapshot (legacy KYCRequestModel parity). Customer-identity +
        //    classification fields are populated here; the risk-parameter and
        //    multi-value-grid-derived fields remain a documented follow-up
        //    (they need the KYC Section-A capture + the FCCM Oracle
        //    FCC_OB_RISK_PRMS_CODE_SCRE_MAP max-score lookup).
        var snap = await _db.TransactionCustomerSnapshots
            .AsNoTracking()
            .FirstOrDefaultAsync(c => c.TransactionId == req.TransactionId, ct);
        var applicantId = snap?.CustomerCode ?? req.CustomerId;
        var name = snap?.CustomerName ?? applicantId;

        // All static defaults + field-inclusion toggles come from
        // Integration:Onboarding (FccmOnboardingOptions) — switching FCCM
        // environments (e.g. legacy REQUIRES CustomerName, current env REJECTS
        // it) is a config change, not a code edit. Null fields are omitted on
        // the wire (FccmHttpClient.WireJson), so a disabled toggle drops the key.
        var fmt = string.IsNullOrWhiteSpace(_onboarding.ApplicationIdFormat)
            ? "{0}" : _onboarding.ApplicationIdFormat;
        var payload = new FccmOnboardingPayload
        {
            applicationId = string.Format(fmt, applicantId),
            requestUserId = actor,
            OnboardingCustomer = new FccmOnboardingCustomer
            {
                ApplicantID        = applicantId,
                CustomerType       = _onboarding.CustomerType,
                Jurisdiction       = _onboarding.Jurisdiction,
                CountryOfResidence = _onboarding.CountryOfResidence,
                BusinessDomain     = _onboarding.BusinessDomain,
                DisplayName        = name,
                OrganizationName   = name,
                // CustomerName: legacy schema requires it; current env rejects
                // it (HTTP 400). Toggled via IncludeCustomerName.
                CustomerName       = _onboarding.IncludeCustomerName ? name : null,
                // Name parts — the verified sample sends FirstName + empty
                // Last/Middle even for an org. Toggled via IncludeNameParts.
                FirstName          = _onboarding.IncludeNameParts ? name : null,
                LastName           = _onboarding.IncludeNameParts ? "" : null,
                MiddleName         = _onboarding.IncludeNameParts ? "" : null,
            },
        };

        // 2b. Legacy parity — derive the risk-parameter / classification fields
        //     from the KYC grids (KycOnboardingFieldResolver mirrors the legacy
        //     SetRealtimeValues: hidden-value resolution + the Oracle
        //     FCC_OB_RISK_PRMS_CODE_SCRE_MAP max-score lookup). Best-effort: a
        //     null derivation leaves the configured static fallback in place.
        if (req.TransactionId is long txnIdRaw && string.IsNullOrWhiteSpace(_onboarding.MappingProfile))
        {
            var d = await _resolver.ResolveAsync((int)txnIdRaw, ct);
            var oc = payload.OnboardingCustomer;

            // Toggle-OFF safe overlay: only fields present in the verified
            // sample the strict env accepts (CountryOfResidence + OrganizationName).
            // Overlay the derived value when present, else keep the static default.
            // Everything else is gated — the strict env rejects unknown properties
            // (it 400'd on CustomerName), and Industry / CountryOfIncorporation /
            // OrganizationLegalStructure / RelationshipTeamCode / TypeofRequest are
            // NOT in the proven sample, so they must not be sent by default.
            oc.CountryOfResidence = d.CountryOfResidence ?? oc.CountryOfResidence;
            oc.OrganizationName   = d.OrganizationName   ?? oc.OrganizationName;

            // Full legacy risk-parameter / classification set — only emitted when
            // the target environment's schema accepts it (IncludeRiskParameterFields).
            if (_onboarding.IncludeRiskParameterFields)
            {
                oc.Industry                   = d.Industry;
                oc.OrganizationLegalStructure = d.OrganizationLegalStructure;
                oc.CountryOfIncorporation     = d.CountryOfIncorporation;
                oc.RelationshipTeamCode       = d.RelationshipTeamCode;
                oc.TypeofRequest              = d.TypeofRequest;
                oc.EmploymentType       = d.EmploymentType;
                oc.CountryOfBirth       = d.CountryOfBirth;
                oc.WealthSource         = d.WealthSource;
                oc.EmployerName         = d.EmployerName;
                oc.CitizenshipStatus    = d.CitizenshipStatus;
                oc.PrimaryCitizenship   = d.PrimaryCitizenship;
                oc.SecondaryCitizenship = d.SecondaryCitizenship;
                oc.CustomerNAICSCode    = d.CustomerNAICSCode;
                oc.Occupation           = d.Occupation;
                oc.NumberOfDependents   = d.NumberOfDependents;
                oc.JobTitle             = d.JobTitle;
                oc.Age                  = d.Age;
                oc.RetirementYear       = d.RetirementYear;
                oc.EmploymentStatus     = d.EmploymentStatus;
                oc.Alias                = d.Alias;
                oc.CUST_PERF            = d.CustPerf;
                oc.DEF_SECT             = d.DefSect;
                oc.HS_CD                = d.HsCode;
                oc.StructBus            = d.StructBus;
                oc.OVER_IMP             = d.OverImp;
            }
        }

        // Verbose diagnostics — summary of the resolved customer + classification
        // fields going to FCCM (identity from the snapshot, classification from the
        // derivation / config defaults, risk-param set gated by IncludeRiskParameterFields).
        {
            var oc = payload.OnboardingCustomer;
            _log.LogDebug(
                "KYC onboarding payload for txn {TxnId}: applicationId={AppId} applicant={Applicant} " +
                "type={Type} jurisdiction={Jur} countryOfResidence={Cor} businessDomain={Bd} " +
                "displayName={Name} riskParamFieldsIncluded={RiskInc}",
                req.TransactionId, payload.applicationId, oc.ApplicantID, oc.CustomerType,
                oc.Jurisdiction, oc.CountryOfResidence, oc.BusinessDomain, oc.DisplayName,
                _onboarding.IncludeRiskParameterFields);
        }

        // 3. Fire HTTP submit to upstream. If it fails, mark Failed and surface
        //    the upstream error detail — the FE will see Status=Failed + reason.
        string? upstreamRequestId;
        string? submitError;
        try
        {
            // Config-driven path: the payload shape is ALWAYS built from the active
            // mapping profile (Integration:Onboarding:MappingProfile; defaults to "v1").
            // Switching shapes (v1 / v2 / any client profile) is a config change, not a
            // code edit. The hardcoded builder above remains only as an internal fallback.
            var mapped = await BuildMappedPayloadAsync(req, snap, applicantId, actor, entity.Id, ct);
            wf.Step("Submitting onboarding case to FCCM InitiateOnboardingService.");
            var submit = await wf.ExternalAsync("FCCM InitiateOnboarding (HTTP POST)",
                () => _http.SubmitCaseAsync(mapped, req.CustomerId, ct));
            wf.Detail($"FCCM responded: HTTP {(submit.StatusCode?.ToString() ?? "n/a")}.");

            // Diagnostics — persist EXACTLY what we sent and what FCCM returned.
            entity.FccmRequestPayload  = submit.RequestBody;
            entity.FccmResponsePayload = FccmExchangeLog.Append(entity.FccmResponsePayload,
                submit.StatusCode is int sc
                    ? $"SUBMIT HTTP {sc}: {submit.ResponseBody}"
                    : $"SUBMIT: {(submit.Error ?? submit.ResponseBody ?? "(no response)")}");

            upstreamRequestId = submit.RequestId;
            submitError       = submit.Error;
        }
        catch (Exception ex)
        {
            _log.LogError(ex, "FCCM submit threw for KycCaseRequest {RequestId}.", entity.Id);
            entity.Status        = KycCaseStatus.Failed;
            entity.ErrorDetail   = $"Submit threw: {ex.Message}";
            entity.FccmResponsePayload = FccmExchangeLog.Append(entity.FccmResponsePayload, $"SUBMIT threw: {ex.Message}");
            entity.LastUpdatedAt = DateTime.UtcNow;
            await _db.SaveChangesAsync(ct);
            wf.EndFailure("FCCM InitiateOnboarding", $"Submit threw: {ex.Message}");
            return new KycCaseSubmissionResult { RequestId = entity.Id, Status = entity.Status };
        }

        if (string.IsNullOrWhiteSpace(upstreamRequestId))
        {
            entity.Status        = KycCaseStatus.Failed;
            entity.ErrorDetail   = submitError ?? "Upstream returned no requestId.";
            entity.LastUpdatedAt = DateTime.UtcNow;
            await _db.SaveChangesAsync(ct);

            // No upstream requestId => FCCM rejected the submit (e.g. HTTP 401
            // expired/invalid credentials, or a 400 schema rejection). This is the
            // exact "case not created" gap — now it terminates the trail loudly.
            wf.Failed("FCCM onboarding submit", entity.ErrorDetail!);
            wf.EndFailure("FCCM InitiateOnboarding", entity.ErrorDetail!);
            return new KycCaseSubmissionResult { RequestId = entity.Id, Status = entity.Status };
        }

        entity.FccmRequestId = upstreamRequestId;
        entity.Status        = KycCaseStatus.AwaitingCaseId;
        entity.LastUpdatedAt = DateTime.UtcNow;
        await _db.SaveChangesAsync(ct);

        wf.Success($"FCCM accepted the onboarding — upstream RequestId={upstreamRequestId}.");
        wf.EndSuccess($"RequestId={entity.Id} Status=AwaitingCaseId FccmRequestId={upstreamRequestId} " +
                      "(background poller will resolve the FCCM case id).");
        return new KycCaseSubmissionResult { RequestId = entity.Id, Status = entity.Status };
    }

    /// <summary>
    /// Builds the onboarding payload declaratively from the active mapping profile
    /// (<c>Integration:Onboarding:MappingProfile</c>). Reads the transaction-detail
    /// UDF + customer snapshot/grids, assembles the runtime context, and runs the
    /// generic <see cref="OnboardingPayloadMapper"/>.
    /// </summary>
    private async Task<JsonNode> BuildMappedPayloadAsync(
        KycCaseSubmissionRequest req,
        TransactionCustomerSnapshot? snap,
        string applicantId, string actor, long requestId, CancellationToken ct)
    {
        var profile = _mappingProvider.Get(_onboarding.EffectiveMappingProfile);

        string? detailUdf = null;
        if (req.TransactionId is long txnId)
        {
            var tid = (int)txnId;
            detailUdf = await _db.TransactionDetails.AsNoTracking()
                .Where(d => d.TransactionId == tid)
                .Select(d => d.UdfData)
                .FirstOrDefaultAsync(ct);
        }

        var appIdFmt = string.IsNullOrWhiteSpace(_onboarding.ApplicationIdFormat) ? "{0}" : _onboarding.ApplicationIdFormat;
        var mctx = new OnboardingMappingContext
        {
            Snapshot    = snap,
            DetailUdf   = detailUdf,
            CustomerUdf = snap?.UdfData,
            Context = new Dictionary<string, string?>(StringComparer.OrdinalIgnoreCase)
            {
                ["actor"]         = actor,
                ["applicationId"] = string.Format(appIdFmt, applicantId),
                ["requestId"]     = requestId.ToString(),
                ["transactionId"] = req.TransactionId?.ToString(),
                ["customerId"]    = req.CustomerId,
            }
        };

        _log.LogInformation("KYC onboarding: building payload via mapping profile '{Profile}' (contract {Contract}) for txn {Txn}.",
            _onboarding.EffectiveMappingProfile, profile.Metadata.TargetContract, req.TransactionId);
        return await _mapper.MapAsync(profile, mctx, ct);
    }

    public async Task<KycCaseStatusDto?> GetStatusAsync(long requestId, CancellationToken ct = default)
    {
        var row = await _db.KycCaseRequests
            .AsNoTracking()
            .FirstOrDefaultAsync(x => x.Id == requestId, ct);
        if (row is null) return null;

        return new KycCaseStatusDto
        {
            RequestId       = row.Id,
            Status          = row.Status,
            FccmCaseId      = row.FccmCaseId,
            RiskCategoryKey = row.RiskCategoryKey,
            SubmittedAt     = row.SubmittedAt,
            LastPolledAt    = row.LastPolledAt,
            ErrorDetail     = row.ErrorDetail
        };
    }

    public async Task<KycCallbackResult> HandleCallbackAsync(KycCaseCallback payload, CancellationToken ct = default)
    {
        if (string.IsNullOrWhiteSpace(payload.CaseID))
            throw new ConflictException("invalid_callback", "FCCM callback missing caseID.");

        var result = new KycCallbackResult();

        // Load the KycCaseRequest row ONCE (FCCM callback → KYC tracking
        // row → originating transaction id; per FSI direction "we can
        // directly query from the KycCaseRequests to fetch the transaction
        // id"). FccmCaseId is indexed. The result feeds both:
        //   (1) ApplyToKycCaseAsync — mutates the row in place (KYC
        //       lifecycle update).
        //   (2) ApplyToTradeTransactionAsync — uses row.TransactionId to
        //       hit TmX_Transaction.Transaction_Status_Lkp directly. No
        //       JSON_VALUE scan against TmX_Transaction_Detail.UDF_Data.
        //
        // Fallback for Trade-only submissions (Slice 9 path doesn't write
        // a KycCaseRequest row): if the row is null, ApplyToTradeTransactionAsync
        // looks up the transaction by Transaction.FccmCaseId, which Slice 9
        // persists at submission time (indexed by IX_TmX_Transaction_FccmCaseId).
        var caseRow = await _db.KycCaseRequests
            .FirstOrDefaultAsync(x => x.FccmCaseId == payload.CaseID, ct);

        var kycReason = await ApplyToKycCaseAsync(payload, caseRow, ct, result);
        var txnReason = await ApplyToTradeTransactionAsync(payload, caseRow, ct, result);
        await UpsertReviewScheduleAsync(payload, caseRow, ct);

        // Matched = a KYC tracking row existed, or a Trade transaction was linked
        // (set inside ApplyToTradeTransactionAsync when a transaction id resolves).
        result.Matched = result.Matched || caseRow is not null;

        var reasons = new List<string>();
        if (!result.Matched)
            reasons.Add($"No KYC case or Trade transaction matches caseID '{payload.CaseID}' — nothing to update.");
        if (!string.IsNullOrEmpty(kycReason)) reasons.Add(kycReason);
        if (!string.IsNullOrEmpty(txnReason)) reasons.Add(txnReason);
        result.Detail = string.Join(" ", reasons);

        _log.LogInformation(
            "FCCM callback {CaseID} action {ActionCode}: applied={Applied} matched={Matched} — {Detail}",
            payload.CaseID, payload.ActionCode, result.Applied, result.Matched, result.Detail);

        return result;
    }

    // -------------------------------------------------------------------
    // Periodic Customer Review — upsert the per-customer review schedule on
    // ANY terminal KYC decision (approve 30004 / reject 30003), using the
    // assessed reconciled risk. Best-effort: never fails the callback.
    // -------------------------------------------------------------------
    private async Task UpsertReviewScheduleAsync(KycCaseCallback payload, KycCaseRequest? caseRow, CancellationToken ct)
    {
        var actionCode = (payload.ActionCode ?? "").Trim();
        if (actionCode != "30004" && actionCode != "30003") return;   // only terminal decisions
        if (caseRow is null || string.IsNullOrWhiteSpace(caseRow.CustomerId)) return;

        try
        {
            var now          = DateTime.UtcNow;
            var tenantId     = caseRow.TenantId;
            var customerCode = caseRow.CustomerId;

            // Assessed risk: prefer the reconciled Cstm_Brains.Final_Score for the
            // transaction, else the KYC row's Risk_Category_Key.
            string? riskRaw = caseRow.RiskCategoryKey;
            if (caseRow.TransactionId is long txnId)
            {
                var finalScore = await _db.CstmBrains.AsNoTracking()
                    .Where(c => c.TransactionId == (int)txnId)
                    .Select(c => c.FinalScore)
                    .FirstOrDefaultAsync(ct);
                if (!string.IsNullOrWhiteSpace(finalScore)) riskRaw = finalScore;
            }

            var band      = RiskBandClassifier.Classify(riskRaw);
            var bandLabel = band switch
            {
                RiskBand.Pep => "PEP", RiskBand.High => "High",
                RiskBand.Medium => "Medium", RiskBand.Low => "Low", _ => null
            };
            int? riskScore = band switch
            {
                RiskBand.Pep => 0, RiskBand.High => 1,
                RiskBand.Medium => 2, RiskBand.Low => 3, _ => (int?)null
            };

            var next = _nextReview.Compute(bandLabel, now);

            var sched = await _db.CustomerReviewSchedules
                .FirstOrDefaultAsync(s => s.TenantId == tenantId && s.CustomerCode == customerCode, ct);
            if (sched is null)
            {
                sched = new CustomerReviewSchedule
                {
                    TenantId     = tenantId,
                    CustomerCode = customerCode,
                    CreatedBy    = "PERIODIC REVIEWER",
                    CreatedDate  = now,
                };
                _db.CustomerReviewSchedules.Add(sched);
            }

            sched.CurrentRiskCategory  = bandLabel;
            sched.CurrentRiskScore     = riskScore;
            sched.LastReviewedDate     = now;
            sched.LastKycTransactionId = caseRow.TransactionId is long t ? (int?)t : null;
            sched.NextReviewDate       = next;
            sched.Status               = ReviewScheduleStatus.Scheduled;
            sched.LastRemark           = actionCode == "30004"
                ? "Scheduled after KYC approval" : "Scheduled after KYC rejection";
            sched.LastUpdatedBy        = "PERIODIC REVIEWER";
            sched.LastUpdatedDate      = now;
            await _db.SaveChangesAsync(ct);

            _log.LogInformation(
                "Periodic review schedule upserted for customer {Cust}: risk={Risk} nextReview={Next:o} (action {Action}).",
                customerCode, bandLabel, next, actionCode);
        }
        catch (Exception ex)
        {
            // Best-effort: a schedule-upsert failure must not fail the FCCM callback.
            _log.LogError(ex, "Periodic review schedule upsert failed for customer {Cust}.", caseRow.CustomerId);
        }
    }

    // -------------------------------------------------------------------
    // (1) KYC case-creation tracking row — original Slice 4 behaviour.
    // -------------------------------------------------------------------
    private async Task<string> ApplyToKycCaseAsync(KycCaseCallback payload, KycCaseRequest? row, CancellationToken ct, KycCallbackResult result)
    {
        if (row is null)
        {
            _log.LogDebug("FCCM callback {CaseID} does not match a KycCaseRequest — skipping KYC update.",
                          payload.CaseID);
            return $"No KYC tracking row found for caseID '{payload.CaseID}'.";
        }

        // Map upstream action codes to terminal statuses. 30004 = approve,
        // 30003 = reject. Compared as strings to match the legacy contract
        // (FCCM wires action codes as quoted strings). The Trade-side
        // mapping uses the configurable FccmActionCodeStatusMap; the KYC
        // tracking row is a fixed two-state machine so we keep the
        // hardcoded mapping here.
        var actionCode = (payload.ActionCode ?? "").Trim();
        if (actionCode == "30004")
        {
            row.Status      = KycCaseStatus.RiskAssessed;
            row.ErrorDetail = null;
        }
        else if (actionCode == "30003")
        {
            row.Status      = KycCaseStatus.Failed;
            row.ErrorDetail = string.IsNullOrWhiteSpace(payload.ActionReason) ? "Rejected by FCCM" : payload.ActionReason;
        }
        else
        {
            _log.LogInformation("FCCM callback action {ActionCode} on KYC case {CaseID} — no KYC transition mapped.",
                                payload.ActionCode, payload.CaseID);
            return $"KYC case found but action code '{payload.ActionCode}' maps to no KYC transition (expected 30004/30003).";
        }

        row.LastUpdatedAt = DateTime.UtcNow;
        await _db.SaveChangesAsync(ct);
        result.KycCaseUpdated = true;
        return $"KYC case for caseID '{payload.CaseID}' set to {row.Status}.";
    }

    // -------------------------------------------------------------------
    // (2) Trade transaction verdict — mirrors legacy
    //     updateTransactionStatusAPIController. Matches the callback's
    //     case id against TransactionCode embedded in
    //     TmX_Transaction_Detail.UDF_Data, then writes the resolved
    //     APPLICATION_STATUS lookup id to Transaction.Transaction_Status_Lkp
    //     and drops an audit-trail remark.
    // -------------------------------------------------------------------
    private async Task<string> ApplyToTradeTransactionAsync(KycCaseCallback payload, KycCaseRequest? caseRow, CancellationToken ct, KycCallbackResult result)
    {
        // Map action code → APPLICATION_STATUS Visible_Value via config.
        // Action code is a string per the legacy contract; the config map
        // key matches. Any unmapped code (e.g. legacy "back to analyst"
        // path) gets a log line and no status mutation — the FE's analyst
        // inbox will continue to show the transaction in its current
        // workflow state.
        var actionCode = (payload.ActionCode ?? "").Trim();
        if (actionCode.Length == 0
            || !_integration.FccmActionCodeStatusMap.TryGetValue(actionCode, out var targetStatusName)
            || string.IsNullOrWhiteSpace(targetStatusName))
        {
            _log.LogInformation(
                "FCCM callback action {ActionCode} on case {CaseID} — no Trade status mapping configured; skipping Transaction_Status_Lkp update.",
                payload.ActionCode, payload.CaseID);
            return $"Action code '{payload.ActionCode}' is not mapped to a Trade status (configured codes: {string.Join(", ", _integration.FccmActionCodeStatusMap.Keys)}).";
        }

        // Resolve TransactionId via the indexed paths — no JSON_VALUE scan.
        //
        // (1) Primary: KycCaseRequest.TransactionId. Populated at KYC
        //     submission time (Slice 4). FccmCaseId index already used by
        //     the caller above; we just read the column.
        //
        // (2) Fallback: Transaction.FccmCaseId direct lookup. Populated by
        //     the Slice 9 Trade-submission pipeline, which doesn't write
        //     a KycCaseRequest row. Indexed by IX_TmX_Transaction_FccmCaseId.
        int? transactionId = null;
        if (caseRow?.TransactionId is long txnId && txnId > 0)
        {
            transactionId = (int)txnId;
        }
        else
        {
            var caseId = payload.CaseID!;
            transactionId = await _db.Transactions.AsNoTracking()
                .Where(t => t.FccmCaseId == caseId)
                .Select(t => (int?)t.TransactionId)
                .FirstOrDefaultAsync(ct);
        }

        if (transactionId is null)
        {
            _log.LogDebug("FCCM callback {CaseID} does not match a Trade transaction — skipping status update.",
                          payload.CaseID);
            return $"No Trade transaction is linked to caseID '{payload.CaseID}' (checked KycCaseRequest.Transaction_Id and Transaction.Fccm_Case_Id).";
        }

        // A transaction matched the caseID — even if the status can't be resolved
        // below, the callback DID hit a real record.
        result.Matched = true;

        // Resolve the target lookup row by (LOOKUP_TYPE='APPLICATION_STATUS',
        // Visible_Value=name). Cross-tenant cascade: prefer caller's tenant
        // when context exists, else fall back to Tenant 1.
        var callerTenantId = _current.TenantId ?? 1;

        var statusLkpId = await ResolveApplicationStatusLookupAsync(
            targetStatusName, callerTenantId, ct);

        if (statusLkpId is null)
        {
            _log.LogWarning(
                "FCCM callback {CaseID}: APPLICATION_STATUS Visible_Value='{Status}' not found in TmX_Lookup; cannot update transaction {TransactionId}.",
                payload.CaseID, targetStatusName, transactionId);
            return $"Action '{payload.ActionCode}' maps to status '{targetStatusName}', but no active APPLICATION_STATUS lookup has that Visible_Value — transaction {transactionId} was NOT updated (check the FccmActionCodeStatusMap value vs TmX_Lookup).";
        }

        // Load the transaction row tracked so we can mutate + SaveChanges.
        var txId = transactionId.Value;
        var tx = await _db.Transactions.FirstOrDefaultAsync(t => t.TransactionId == txId, ct);
        if (tx is null)
        {
            _log.LogWarning(
                "FCCM callback {CaseID}: TransactionDetail pointed at Transaction {TransactionId} which no longer exists.",
                payload.CaseID, txId);
            return $"Linked transaction {txId} no longer exists — not updated.";
        }

        var previous = tx.TransactionStatusLkp;
        tx.TransactionStatusLkp = statusLkpId.Value;
        tx.LastUpdatedBy        = "FCCM Callback";
        tx.LastUpdatedDate      = DateTime.UtcNow;

        // Audit-trail remark so the verdict shows on the Transaction Detail
        // Page's Audit Trail tab + Notes list. Module_Code "5" = Transaction
        // (matches GetTransactionByIdQueryHandler / GetAuditTrailQueryHandler).
        var remark = new Domain.Entities.Application.ApplicationRemark
        {
            TransactionId = txId,
            ModuleCode    = "5",
            TenantId      = tx.TenantId,
            ActionType    = $"FCCM:{payload.ActionCode}",
            RemarksLkp    = 0,
            Comments      = string.IsNullOrWhiteSpace(payload.ActionReason)
                                ? $"FCCM verdict received → {targetStatusName} (prev status lkp = {previous})"
                                : $"FCCM verdict → {targetStatusName}: {payload.ActionReason}",
            // User_ID is FK'd to TmX_User (XFKTmX_App_Remark_To_User) and NOT NULL,
            // so a placeholder string like "fccm-callback" violates the constraint.
            // The FCCM callback is a SYSTEM action, so attribute the audit remark to
            // the periodic-review SERVICE principal (a real TmX_User created for this
            // purpose). Fallback to the transaction owner if the service id is unset.
            UserId        = string.IsNullOrWhiteSpace(_review.ReviewerUserId) ? tx.UserId : _review.ReviewerUserId,
            CreatedBy     = "FCCM Callback",
            CreatedDate   = DateTime.UtcNow
        };
        _db.ApplicationRemarks.Add(remark);

        await _db.SaveChangesAsync(ct);

        _log.LogInformation(
            "FCCM callback {CaseID}: transaction {TransactionId} Transaction_Status_Lkp {Previous} → {New} ({StatusName}).",
            payload.CaseID, txId, previous, statusLkpId.Value, targetStatusName);

        result.TransactionUpdated = true;
        return $"Transaction {txId} status updated to '{targetStatusName}' (Transaction_Status_Lkp {previous} → {statusLkpId.Value}).";
    }

    /// <summary>
    /// Resolves an APPLICATION_STATUS row to its Lookup_Id with the same
    /// tenant cascade used by GetLookupsByCultureQueryHandler:
    /// caller's tenant first, fall back to Tenant 1, else lowest tenant
    /// that has a matching row. Returns null on no match.
    /// </summary>
    private async Task<int?> ResolveApplicationStatusLookupAsync(
        string            visibleValue,
        int               callerTenantId,
        CancellationToken ct)
    {
        const string applicationStatusType = "APPLICATION_STATUS";
        const int    platformDefaultTenant = 1;

        var candidates = await _db.Lookups.AsNoTracking()
            .Where(l => l.LookupType == applicationStatusType
                     && l.VisibleValue != null
                     && l.VisibleValue == visibleValue
                     && l.IsActive == true)
            .Select(l => new { l.Id, l.TenantId })
            .ToListAsync(ct);

        if (candidates.Count == 0) return null;

        // Prefer caller's tenant.
        var hit = candidates.FirstOrDefault(x => x.TenantId == callerTenantId);
        if (hit is not null) return hit.Id;

        // Then platform default.
        hit = candidates.FirstOrDefault(x => x.TenantId == platformDefaultTenant);
        if (hit is not null) return hit.Id;

        // Then lowest tenant with data.
        return candidates.OrderBy(x => x.TenantId).First().Id;
    }
}

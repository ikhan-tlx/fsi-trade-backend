namespace FSI.Trade.Compliance.Application.Contracts.Integrations;

/// <summary>
/// Asynchronous KYC case lifecycle. Submission returns immediately; status
/// transitions are driven by a background poller against the upstream
/// (today: FCCM via Oracle <c>FCC_OB_RA</c>). The legacy 20-second blocking
/// poll inside <c>caseInsertionController.GetCaseIdByRequestId</c> is
/// replaced by this async surface.
/// </summary>
public interface IKycCaseService
{
    /// <summary>
    /// Persists a new KYC case request, fires the upstream submit, and
    /// returns the local request ID + initial status. Does NOT block waiting
    /// for the upstream's case ID — that's the poller's job.
    /// </summary>
    Task<KycCaseSubmissionResult> SubmitAsync(KycCaseSubmissionRequest req, CancellationToken ct = default);

    /// <summary>Reads the current state of a previously-submitted case. Returns null if request_id unknown.</summary>
    Task<KycCaseStatusDto?>      GetStatusAsync(long requestId, CancellationToken ct = default);

    /// <summary>
    /// Re-fires the FCCM onboarding submit for a Failed/Timeout case ON THE SAME
    /// KycCaseRequest row (transient-failure retry). Does NOT create a new row or
    /// transaction — onboarding fires at most once per transaction. Throws when
    /// the row isn't Failed/Timeout.
    /// </summary>
    Task<KycCaseSubmissionResult> ResubmitAsync(long requestId, CancellationToken ct = default);

    /// <summary>
    /// Handles the inbound webhook from FCCM with a final action code
    /// (approve / reject). Updates local state. The endpoint that calls this
    /// is anonymous (FCCM has no JWT); authenticate the payload via
    /// <c>Auth:FccmCallbackSharedSecret</c> header.
    ///
    /// Returns a <see cref="KycCallbackResult"/> that explains exactly what the
    /// callback did — and, critically, WHY nothing changed when it didn't
    /// (unknown caseID, unmapped action code, unresolved status). The old
    /// contract returned void, so a callback that matched nothing still looked
    /// like success; the result makes a no-op self-diagnosing.
    /// </summary>
    Task<KycCallbackResult>      HandleCallbackAsync(KycCaseCallback payload, CancellationToken ct = default);
}

/// <summary>
/// Outcome of an FCCM callback. <see cref="Applied"/> is true only when a real
/// state change was persisted. <see cref="Detail"/> is a human-readable summary
/// — the root-cause description when nothing updated (surfaced in the callback
/// HTTP response so the caller/log can see why a 200 had no effect).
/// </summary>
public class KycCallbackResult
{
    /// <summary>A KYC tracking row and/or a Trade transaction matched the caseID.</summary>
    public bool   Matched            { get; set; }
    public bool   KycCaseUpdated     { get; set; }
    public bool   TransactionUpdated { get; set; }
    /// <summary>True when any state change was persisted (KYC row and/or transaction).</summary>
    public bool   Applied            => KycCaseUpdated || TransactionUpdated;
    /// <summary>One or more sentences: what happened, or why nothing did.</summary>
    public string Detail             { get; set; } = "";
}

public class KycCaseSubmissionRequest
{
    public string  CustomerId    { get; set; } = "";
    public long?   TransactionId { get; set; }
}

public class KycCaseSubmissionResult
{
    public long    RequestId { get; set; }
    public string  Status    { get; set; } = "";    // KycCaseStatus.* constant
}

public class KycCaseStatusDto
{
    public long      RequestId       { get; set; }
    public string    Status          { get; set; } = "";
    public string?   FccmCaseId      { get; set; }
    public string?   RiskCategoryKey { get; set; }
    public DateTime  SubmittedAt     { get; set; }
    public DateTime? LastPolledAt    { get; set; }
    public string?   ErrorDetail     { get; set; }
}

public class KycCaseCallback
{
    /// <summary>
    /// Inbound FCCM case ID. Wire field is <c>caseID</c> per the legacy
    /// <c>updateTrnRequest</c> contract. For the KYC tracking row this
    /// matches <c>KycCaseRequest.FccmCaseId</c>; for Trade transactions
    /// this is matched against <c>TransactionCode</c> in
    /// <c>TmX_Transaction_Detail.UDF_Data</c>.
    /// </summary>
    public string?  CaseID       { get; set; }

    /// <summary>
    /// Legacy action code as a string ("30004", "30003", "983", "984", …).
    /// Kept as string to match the legacy <c>updateTrnRequest.actionCode</c>
    /// shape — FCCM sometimes wires these as quoted strings. The handler
    /// matches against <c>IntegrationOptions.FccmActionCodeStatusMap</c>
    /// (keyed by string) for the Trade verdict path.
    /// </summary>
    public string?  ActionCode   { get; set; }
    public string?  ActionReason { get; set; }
}

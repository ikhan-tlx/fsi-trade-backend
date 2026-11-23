using FSI.Trade.Compliance.Application.Contracts.Integrations;
using MediatR;

namespace FSI.Trade.Compliance.Application.Features.Kyc.HandleCallback;

public class HandleKycCaseCallbackCommandHandler : IRequestHandler<HandleKycCaseCallbackCommand, KycCallbackResult>
{
    private readonly IKycCaseService _cases;
    public HandleKycCaseCallbackCommandHandler(IKycCaseService cases) => _cases = cases;

    public async Task<KycCallbackResult> Handle(HandleKycCaseCallbackCommand req, CancellationToken ct)
    {
        return await _cases.HandleCallbackAsync(new KycCaseCallback
        {
            CaseID       = req.caseID,
            ActionCode   = req.actionCode,
            ActionReason = req.actionReason
        }, ct);
    }
}

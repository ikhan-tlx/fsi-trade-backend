using FSI.Trade.Compliance.Application.Common.Exceptions;
using FSI.Trade.Compliance.Application.Contracts.Identity;
using FSI.Trade.Compliance.Application.Contracts.Persistence;
using FSI.Trade.Compliance.Application.Features.Products.List;
using MediatR;
using Microsoft.EntityFrameworkCore;

namespace FSI.Trade.Compliance.Application.Features.Products.ByBranch;

public class ListProductsByBranchQueryHandler
    : IRequestHandler<ListProductsByBranchQuery, IReadOnlyList<ProductListItemDto>>
{
    private readonly IApplicationDbContext _db;
    private readonly ICurrentUserService   _current;

    public ListProductsByBranchQueryHandler(IApplicationDbContext db, ICurrentUserService current)
    {
        _db      = db;
        _current = current;
    }

    public async Task<IReadOnlyList<ProductListItemDto>> Handle(ListProductsByBranchQuery req, CancellationToken ct)
    {
        var now = DateTime.UtcNow;
        var userId = _current.UserId
                     ?? throw new AuthenticationException("unauthenticated", "Product LOV requires an authenticated caller.");

        // The branch must be one the caller is actively mapped to AND itself active
        // (within its effective window) AND under an active location (if it has one).
        // Mirrors the branch LOV so an inactive branch / inactive location yields no
        // products — consistent with it being hidden from the picker (UAT issue: an
        // inactive branch used to still return products via the mapping-only check).
        var ownsBranch = await (
            from m in _db.CompanyBranchUserMappings.AsNoTracking()
            join b in _db.CompanyBranches.AsNoTracking() on m.CompanyBranchId equals b.CompanyBranchId
            join loc in _db.Locations.AsNoTracking() on b.LocationId equals loc.Id into locs
            from loc in locs.DefaultIfEmpty()
            where m.UserId             == userId
               && m.CompanyBranchId    == req.BranchId
               && m.ActiveFlag
               && m.EffectiveStartDate <= now
               && m.EffectiveEndDate   >= now
               && b.ActiveFlag
               && b.EffectiveStartDate <= now
               && b.EffectiveEndDate   >= now
               && (b.LocationId == null
                   || (loc != null && loc.ActiveFlag
                       && loc.EffectiveStartDate <= now
                       && loc.EffectiveEndDate   >= now))
            select m.CompanyBranchId)
            .AnyAsync(ct);
        if (!ownsBranch) return Array.Empty<ProductListItemDto>();

        // Products this branch is entitled to (active mapping).
        var allowedProductIds = _db.BranchProductMappings.AsNoTracking()
            .Where(bp => bp.CompanyBranchId == req.BranchId && bp.ActiveFlag == true)
            .Select(bp => bp.ProductId);

        return await _db.Products
            .AsNoTracking()
            .Where(p => p.ActiveFlag
                     && p.EffectiveStartDate <= now
                     && p.EffectiveEndDate   >= now
                     && allowedProductIds.Contains(p.ProductId))
            .OrderBy(p => p.ProductName)
            .Select(p => new ProductListItemDto
            {
                productId          = p.ProductId,
                productCode        = p.ProductCode,
                productName        = p.ProductName,
                productDescription = p.ProductDescription,
                productTypeLkp     = p.ProductTypeLkp,
                workflowSchemeCode = p.WorkflowSchemeCode,
                currencyId         = p.CurrencyId
            })
            .ToListAsync(ct);
    }
}

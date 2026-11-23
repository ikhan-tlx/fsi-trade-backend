using System.Security.Cryptography;
using FSI.Trade.Compliance.Application.Common.Exceptions;
using FSI.Trade.Compliance.Application.Contracts.Identity;
using FSI.Trade.Compliance.Application.Contracts.Persistence;
using FSI.Trade.Compliance.Domain.Entities;
using MediatR;
using Microsoft.EntityFrameworkCore;

namespace FSI.Trade.Compliance.Application.Features.Users.Create;

public class CreateUserCommandHandler : IRequestHandler<CreateUserCommand, string>
{
    private readonly IApplicationDbContext      _db;
    private readonly IUserAuthenticationService _userAuth;
    private readonly ICurrentUserService        _current;

    public CreateUserCommandHandler(
        IApplicationDbContext      db,
        IUserAuthenticationService userAuth,
        ICurrentUserService        current)
    {
        _db       = db;
        _userAuth = userAuth;
        _current  = current;
    }

    public async Task<string> Handle(CreateUserCommand req, CancellationToken ct)
    {
        var name = req.userName.Trim();

        var taken = await _db.Users.AsNoTracking().AnyAsync(u => u.UserName == name, ct);
        if (taken)
            throw new ConflictException("user_name_taken", $"A user named '{name}' already exists.");

        if (!string.IsNullOrWhiteSpace(req.emailAddress))
        {
            var email = req.emailAddress.Trim();
            var emailTaken = await _db.Users.AsNoTracking().AnyAsync(u => u.Email == email, ct);
            if (emailTaken)
                throw new ConflictException("user_email_taken", $"A user with email '{email}' already exists.");
        }

        // Validate role IDs upfront — fail loud rather than silently dropping.
        var requestedRoleIds = req.roleIds.Where(id => id > 0).Distinct().ToList();
        if (requestedRoleIds.Count > 0)
        {
            var validRoleIds = await _db.Roles.AsNoTracking()
                .Where(r => requestedRoleIds.Contains(r.Id))
                .Select(r => r.Id)
                .ToListAsync(ct);
            var missing = requestedRoleIds.Except(validRoleIds).ToList();
            if (missing.Count > 0)
                throw new NotFoundException("role_not_found", $"Unknown role IDs: {string.Join(", ", missing)}.");
        }

        var actor = _current.UserName ?? _current.UserId ?? "unknown";
        var now   = DateTime.UtcNow;
        var far   = new DateTime(9999, 12, 31);

        var user = new ApplicationUser
        {
            Id                  = Guid.NewGuid().ToString(),
            UserName            = name,
            Email               = string.IsNullOrWhiteSpace(req.emailAddress) ? null : req.emailAddress.Trim(),
            FirstName           = req.firstName?.Trim(),
            MiddleName          = req.middleName?.Trim(),
            LastName            = req.lastName?.Trim(),
            PhoneNumber         = req.phoneNumber?.Trim(),
            LocationId          = req.locationId,
            TenantId            = 1,
            Status              = "Active",
            ActiveFlag          = true,
            LockoutEnabled      = true,
            FirstPasswordChange = true,                    // force change on first login
            EffectiveStartDate  = now,
            EffectiveEndDate    = far,
            CreatedBy           = actor,
            CreatedDate         = now
        };

        // The create form (and the maker-checker approval that replays this command)
        // does not collect a password. When none is supplied, generate a secure
        // temporary one so the account can be created; FirstPasswordChange=true (set
        // above) forces a change at first login. The admin hands the user a known
        // password via POST /User/{id}/ResetPassword — the generated value is never
        // returned or logged.
        var passwordToUse = string.IsNullOrWhiteSpace(req.password)
            ? GenerateTemporaryPassword()
            : req.password;

        // Hashes the password and inserts the row via UserManager + TmxUserStore.
        var (ok, errors) = await _userAuth.CreateUserAsync(user, passwordToUse, ct);
        if (!ok)
            throw new ConflictException("user_create_failed", string.Join("; ", errors));

        // Assign roles in a second SaveChanges. The user row is committed by
        // CreateUserAsync above; failures here would leave a user without
        // roles — the FE can re-call PUT /User/{id} to repair.
        if (requestedRoleIds.Count > 0)
        {
            foreach (var rid in requestedRoleIds)
            {
                _db.UserRoleMappings.Add(new UserRoleMapping
                {
                    TenantId           = user.TenantId,
                    UserId             = user.Id,
                    RoleId             = rid,
                    IsActive           = true,
                    EffectiveStartDate = now,
                    EffectiveEndDate   = null,
                    CreatedBy          = actor,
                    CreatedDate        = now,
                    LastUpdatedBy      = null,
                    LastUpdatedDate    = null
                });
            }
            await _db.SaveChangesAsync(ct);
        }

        // Company-branch assignments (legacy "Company & Branch Association").
        // Mirrors the legacy TmX_Company_Branch_Users_Mapping insert: a wide
        // effective-date window so the mapping is always "current" for scoping.
        var branchRows = req.companyBranchMappings
            .Where(m => m.companyBranchId > 0)
            .GroupBy(m => m.companyBranchId)        // de-dup on branch
            .Select(g => g.First())
            .ToList();

        if (branchRows.Count > 0)
        {
            foreach (var m in branchRows)
            {
                _db.CompanyBranchUserMappings.Add(new CompanyBranchUserMapping
                {
                    CompanyBranchId    = m.companyBranchId,
                    TenantId           = user.TenantId,
                    UserId             = user.Id,
                    ReportingBossId    = string.IsNullOrWhiteSpace(m.reportingBossId) ? null : m.reportingBossId,
                    EffectiveStartDate = m.effectiveStartDate ?? now,
                    EffectiveEndDate   = m.effectiveEndDate   ?? far,
                    ActiveFlag         = m.isActive ?? true,
                    CreatedBy          = actor,
                    CreatedDate        = now
                });
            }
            await _db.SaveChangesAsync(ct);
        }

        return user.Id;
    }

    /// <summary>
    /// Generates a cryptographically-secure temporary password used when a user is
    /// created without one (maker-checker create). Length 20 with guaranteed upper,
    /// lower, digit and symbol so it comfortably satisfies the Identity policy
    /// (RequiredLength=6, no complexity) and any stricter future policy. The value is
    /// never returned or logged — the account is reached via admin ResetPassword +
    /// enforced first-login change.
    /// </summary>
    private static string GenerateTemporaryPassword()
    {
        const string upper  = "ABCDEFGHJKLMNPQRSTUVWXYZ";   // no I/O
        const string lower  = "abcdefghijkmnpqrstuvwxyz";   // no l/o
        const string digits = "23456789";                   // no 0/1
        const string symbols = "!@#$%^&*?-_";
        const string all = upper + lower + digits + symbols;

        var chars = new char[20];
        // Guarantee at least one of each class.
        chars[0] = upper[RandomNumberGenerator.GetInt32(upper.Length)];
        chars[1] = lower[RandomNumberGenerator.GetInt32(lower.Length)];
        chars[2] = digits[RandomNumberGenerator.GetInt32(digits.Length)];
        chars[3] = symbols[RandomNumberGenerator.GetInt32(symbols.Length)];
        for (var i = 4; i < chars.Length; i++)
            chars[i] = all[RandomNumberGenerator.GetInt32(all.Length)];

        // Fisher–Yates shuffle so the guaranteed classes aren't always in front.
        for (var i = chars.Length - 1; i > 0; i--)
        {
            var j = RandomNumberGenerator.GetInt32(i + 1);
            (chars[i], chars[j]) = (chars[j], chars[i]);
        }
        return new string(chars);
    }
}

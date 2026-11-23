using FluentValidation;

namespace FSI.Trade.Compliance.Application.Features.Users.Create;

public class CreateUserCommandValidator : AbstractValidator<CreateUserCommand>
{
    public CreateUserCommandValidator()
    {
        RuleFor(x => x.userName)
            .NotEmpty()
            .MaximumLength(256);

        // Password is OPTIONAL on create. The create form (and the maker-checker
        // approval that replays this command) does not collect one — the handler
        // generates a secure temporary password server-side and forces a change on
        // first login. Only validate length/complexity when a password IS supplied.
        RuleFor(x => x.password)
            .MinimumLength(6)
            .MaximumLength(128)
            .When(x => !string.IsNullOrWhiteSpace(x.password));

        RuleFor(x => x.emailAddress).MaximumLength(256)
            .EmailAddress().When(x => !string.IsNullOrWhiteSpace(x.emailAddress));

        RuleFor(x => x.firstName).MaximumLength(100);
        RuleFor(x => x.middleName).MaximumLength(100);
        RuleFor(x => x.lastName).MaximumLength(100);
        RuleFor(x => x.phoneNumber).MaximumLength(20);

        RuleFor(x => x.roleIds)
            .NotNull()
            .Must(ids => ids.Count <= 50)
            .WithMessage("Cannot assign more than 50 roles to a single user.");

        RuleForEach(x => x.roleIds).GreaterThan(0);
    }
}

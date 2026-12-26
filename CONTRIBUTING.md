# Contributing to Ash Jido

Thank you for your interest in contributing to Ash Jido! This document provides guidelines for contributing to the project.

## Getting Started

1. Fork the repository
2. Clone your fork locally
3. Install dependencies: `mix deps.get`
4. Run tests: `mix test`
5. Run quality checks: `mix quality`

## Development Workflow

1. Create a feature branch from `main`
2. Make your changes
3. Add tests for new functionality
4. Ensure all tests pass: `mix test`
5. Run quality checks: `mix quality`
6. Submit a pull request

## Code Style

- Follow the existing code style and patterns
- Use `mix format` to format your code
- Ensure Dialyzer passes: `mix dialyzer`
- Follow Credo guidelines: `mix credo`

## Quality Checks

The `mix quality` command runs the full quality check suite:

- Format verification (`mix format --check-formatted`)
- Compilation with warnings as errors
- Credo static analysis
- Dialyzer type checking
- Documentation coverage (`mix doctor --raise`)

## Testing

- Add tests for all new functionality
- Maintain existing test coverage
- Use property-based testing where appropriate
- Include integration tests for complex features

Check coverage locally:
```bash
mix coveralls.html
```

## Documentation

- Update documentation for any API changes
- Add examples for new features
- Ensure `mix docs` builds without errors

All public APIs must be properly documented:

- **@moduledoc**: All public modules must have module documentation
- **@doc**: All public functions must have function documentation
- **@spec**: All public functions must have type specifications

## Commit Message Format

We follow [Conventional Commits](https://www.conventionalcommits.org/):

```
<type>[optional scope]: <description>

[optional body]

[optional footer(s)]
```

### Types

| Type | Description |
|------|-------------|
| `feat` | A new feature |
| `fix` | A bug fix |
| `docs` | Documentation only changes |
| `style` | Changes that don't affect code meaning |
| `refactor` | Code change that neither fixes a bug nor adds a feature |
| `perf` | Performance improvement |
| `test` | Adding or correcting tests |
| `chore` | Changes to build process or auxiliary tools |
| `ci` | CI configuration changes |

### Examples

```bash
# Feature
git commit -m "feat(actions): add new Jido action resource"

# Bug fix
git commit -m "fix(extension): resolve action registration"

# Breaking change
git commit -m "feat(api)!: change action schema"
```

## Pull Request Guidelines

- Provide a clear description of the changes
- Use commit messages following conventional commits
- Reference any related issues
- Include tests and documentation updates
- Ensure CI passes

## Release Checklist

Before cutting a release:

1. Confirm release notes and conventional commits cover the release content.
2. Run `mix test`, `mix quality`, `mix docs`, and `mix coveralls`.
3. Confirm README, guides, and `usage-rules.md` match the released behavior and
   dependency baseline.
4. Run the GitHub release workflow with `dry_run` first and inspect the
   generated `CHANGELOG.md` output.
5. For V3, complete the dependency checks below before publication.
6. Publish through the release workflow when the dry run is clean.

Do not edit `CHANGELOG.md` directly in normal PRs; release automation generates
it from conventional commits.

### V3 Hex release check

1. Confirm that a Jido Hex release includes the pre-commit API and
   `Jido.Joi.Adapter`. Replace the Git pin and override in `mix.exs` with
   a Hex requirement. Use the first release with both APIs as the lower
   bound. Update the lock file and enable Hex package validation for V3 in CI.
2. Run `mix test test/integration/hex_consumer_test.exs` before publication.
   The normal test suite also runs this test.
3. After Hex lists the AshJido release, run the command below. Replace both
   arguments with exact versions without a leading `v`. Test the Jido lower
   bound first. Record the first passing pair in the README.

```sh
scripts/check-hex-pair JIDO_VERSION ASH_JIDO_VERSION
```

The script creates a temporary Mix project with no lock file or overrides.
It installs both Hex packages and the solver for Ash policies. It compiles
the project and runs the same test as CI. The test grants write access,
creates a note through a generated Action, and revokes access. The next
call must return `:forbidden` and leave all notes unchanged.

To run the check outside the checkout, copy `scripts/check-hex-pair` and
`test/integration/hex_consumer_test.exs`. Keep their relative paths.
The script removes the temporary project on exit.

## Questions?

Feel free to open an issue for questions or discussion about potential contributions.

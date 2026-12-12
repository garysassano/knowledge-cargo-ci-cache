# Knowledge: CI/CD

Agent-oriented reference notes, research, and copyable examples for CI/CD pipelines, organized by topic.

Maintenance rules for agents are in [AGENTS.md](AGENTS.md); each topic adds its own.

## Topics

| Topic          | Start with                                                | Announcement inbox                                                                   | Scope                                                                                                                                                                                 |
| -------------- | --------------------------------------------------------- | ------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Cargo Cache    | [topics/cargo-cache/](topics/cargo-cache/README.md)       | [news/](news/README.md) (Cargo and Rust releases, Rust Blog)                         | Rust/Cargo CI caching research, decisions, benchmarks, runner-provider cache capabilities, and copyable caching workflows                                                             |
| GitHub Actions | [topics/github-actions/](topics/github-actions/README.md) | [news/github-actions.md](news/github-actions.md), [news/runs-on.md](news/runs-on.md) | Copyable workflows for IaC deployments (CDK, Terraform), container builds, and repository maintenance; measured runner behavior, RunsOn runners, security, and workflow-feature notes |

A topic for another CI platform, such as GitLab CI or Azure Pipelines, gets its own `topics/<platform>/` directory when its first note exists.

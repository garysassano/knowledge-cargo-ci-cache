# Announcement Inboxes

Daily filtered inboxes of announcements relevant to each topic, synced from `garysassano/news-archive` by `news/update.sh` using `news/filters.yaml`. Each inbox names its archive sources and the topic docs whose cited URLs mark a post as documented.

| Inbox                                     | Sources                                                | Topic          |
| ----------------------------------------- | ------------------------------------------------------ | -------------- |
| [Cargo & Rust releases](cargo-caching.md) | `cargo-changelog`, `rust-releases`                     | cargo-cache    |
| [Rust Blog](rust-blog.md)                 | `rust-blog`                                            | cargo-cache    |
| [RunsOn releases](runs-on.md)             | `runs-on-releases`, `runs-on-action-releases` (2025+) | github-actions, cargo-cache |
| [GitHub Actions](github-actions.md)       | `github-changelog` (2025+)                             | github-actions |

Status markers: `🆕` untriaged, `👀` watching or preview, `✅` documented in the topic, `⏭️` not applicable or superseded by a later entry.

Run `news/update.sh all --archives <dir>` with `news-archive` checked out under `<dir>` (default: this repository's parent directory). Pass `--explain` to list matches without editing.

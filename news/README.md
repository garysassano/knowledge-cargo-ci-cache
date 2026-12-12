# Announcement Inboxes

Daily filtered inboxes of announcements relevant to each topic, synced by `news/update.sh` using `news/filters.yaml`. Each inbox names its raw archive repository and the topic docs whose cited URLs mark a post as documented.

| Inbox                                     | Archive                         | Sources                             | Topic          |
| ----------------------------------------- | ------------------------------- | ----------------------------------- | -------------- |
| [Cargo & Rust releases](cargo-caching.md) | `garysassano/toolchain-news`    | `cargo-changelog`, `rust-releases`  | cargo-cache    |
| [Rust Blog](rust-blog.md)                 | `garysassano/toolchain-news`    | `rust-blog`                         | cargo-cache    |
| [GitHub Actions](github-actions.md)       | `garysassano/provider-news`     | `github-changelog` (since 2025)     | github-actions |

Status markers: `🆕` untriaged, `👀` watching or preview, `✅` documented in the topic, `⏭️` not applicable or superseded by a later entry.

Run `news/update.sh all --archives <dir>` with both archive repositories checked out under `<dir>` (default: this repository's parent directory). Pass `--explain` to list matches without editing.

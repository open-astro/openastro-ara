### Changed (CI)

- **The review bot runs on labelled fork pull requests again**: `claude-code-action` v1.0.290 (bumped by #2207) skips every fork pull request unless `allow_fork_prs` is `"true"`, so the review of a fork PR carrying `safe-to-review` failed with "The review agent finished without posting its comment" (#2212). The fork review job now sets it; the label and the contributor list stay the gates.

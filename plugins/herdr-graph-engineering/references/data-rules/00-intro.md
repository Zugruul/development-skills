# Data rules (PHI, PII, BAA)

The data rules of a computer say which agent profiles may handle protected data, and which sources and vendors hold it. A source is where an ingest (intake) lane reads items, for example ClickUp or Jira. A vendor is a system a monitor or an agent reads, for example Datadog or Sentry.

- Script: `scripts/data-rules.sh`. Skill: `skills/data-rules/SKILL.md`. Tests: `tests/section-datarules.sh`, `section-datarulessetup.sh`, `section-datarulesblock.sh`, `section-datarulesguard.sh`, `section-datarulesstart.sh`, `section-datarulessanitize.sh`, `section-ingestsanitize.sh`.
- This release is phase 4: the intake sanitizer of ingest lanes (section "The intake sanitizer"), on top of phases 1 to 3 (the rule file, the setup with the typed line, the tool guard's first rules, agent profiles at start). Monitor marks and the other guards come in later phases (see "Phases").
- The tags are `phi`, `pii` and `baa`. `baa` means: only an agent covered by a Business Associate Agreement may read it.


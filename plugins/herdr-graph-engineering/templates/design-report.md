<!--
  design-report.md -- the template of the Markdown twin of a design-report lane's HTML report
  (role ui-reporter). Copy it to docs/ui-reports/<lane>.md and replace every __NAME__. It holds the
  same sections and the same ui-option markers as the HTML report: scripts/ui-report-check.sh
  compares them and refuses an option with no recorded approval.
-->
# __TITLE__: design report

Design report, __DATE__. Only options the user approved on the hub. HTML version: [__LANE__.html](__LANE__.html).

## Summary

__SUMMARY__

## Design system

- Name: __DESIGN_SYSTEM__
- Source: __DESIGN_SYSTEM_SOURCE__
- Tokens: __TOKENS__
- Components: __COMPONENTS__
- Deviations: __DEVIATIONS_OR_NONE__

## Taste profile

__TASTE_PROFILE__

## Screen: __SCREEN_TITLE__

### Primary: __OPTION__

<!-- ui-option design="__DESIGN_ID__" option="__OPTION__" screen="__SCREEN__" role="primary" origin="__ORIGIN__" -->

- Origin: __ORIGIN__
- Approved: [__PAGE__](../ui-options/__PAGE__), __PICK_DATE__
- Deviation: __DEVIATION_OR_NONE__
- Description: __MOCK_DESCRIPTION__

### Alternative: __ALT_OPTION__

<!-- ui-option design="__ALT_DESIGN_ID__" option="__ALT_OPTION__" screen="__SCREEN__" role="alternative" origin="__ALT_ORIGIN__" -->

- Origin: __ALT_ORIGIN__
- Approved: [__ALT_PAGE__](../ui-options/__ALT_PAGE__), __ALT_PICK_DATE__
- Deviation: __ALT_DEVIATION_OR_NONE__
- Description: __ALT_MOCK_DESCRIPTION__

## Sources

| Link | Kind | Note |
| --- | --- | --- |
| [__URL__](__URL__) | __SHIPPED_OR_GALLERY__ | __NOTE__ |

Links only: no image or design of a reference is copied here.

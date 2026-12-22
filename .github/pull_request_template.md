## What and why

<!-- What does this change, and what problem does it fix? Link the issue if there is one. -->

## Checklist

- [ ] `./build.ps1` passes (PSScriptAnalyzer and the offline tests)
- [ ] `./build.ps1 -Task Stage, Smoke` passes
- [ ] `./build.ps1 -Task Live` passes (if a lookup path changed)
- [ ] `npm run site` and `npm run test:site` pass (if `site/` changed)
- [ ] Tests added for new behaviour
- [ ] Commit messages start with a type (`feat:`, `fix:`, `docs:`...), see CONTRIBUTING.md
- [ ] README updated (if behaviour or parameters changed)
